#!/bin/bash
# Both modes leave dist/YTPlayer-<MARKETING_VERSION>.zip; sign also writes its .sha256.
#   scripts/release.sh package [setting=value …]          ad hoc Release build (settings go to xcodebuild), zipped
#   scripts/release.sh sign --adhoc                       re-signs the zipped app ad hoc: what pull requests check and ad hoc releases ship
#   scripts/release.sh sign --developer-id                Developer ID, notarisation, stapling (release workflow only)
#   scripts/release.sh draft --adhoc|--developer-id vX.Y  puts the zip and its .sha256 on the tag's draft release (release workflow only)
set -euo pipefail
cd "$(dirname "$0")/.."

fail() { echo "release: $*" >&2; exit 1; }

entitlements=Sources/YTPlayer/YTPlayer.entitlements
version=$(sed -n 's/^ *MARKETING_VERSION: *"\(.*\)"$/\1/p' project.yml)
[ -n "$version" ] || fail "MARKETING_VERSION not found in project.yml"
zip_name="YTPlayer-$version.zip"
zip="dist/$zip_name"

usage="usage: scripts/release.sh package [setting=value …] | sign --adhoc | sign --developer-id | draft --adhoc|--developer-id vX.Y"
# ditto keeps the bundle's symlinks, modes and extended attributes.
zip_app() { rm -f "$2"; ditto -c -k --keepParent "$1" "$2"; }

check() {
  codesign --verify --deep --strict --verbose=2 "$1"
  info=$(codesign -dvv "$1" 2>&1)
  grep -q 'flags=.*runtime' <<<"$info" || fail "hardened runtime is off"
  # Exactly the file's entitlements: nothing injected (get-task-allow), nothing dropped by re-signing.
  diff <(codesign -d --entitlements - --xml "$1" 2>/dev/null | plutil -p -) <(plutil -p "$entitlements") \
    || fail "entitlements differ from $entitlements"
  # One codesign --force on the bundle would leave other code with its old signature.
  files=$(find "$1" -type f ! -path "$1/Contents/MacOS/YTPlayer" -exec file {} +)
  code=$(grep Mach-O <<<"$files" || true)
  [ -z "$code" ] || fail "the bundle holds code besides Contents/MacOS/YTPlayer: $code"
}

package() {
  scripts/build-app.sh CURRENT_PROJECT_VERSION="$(git rev-list --count HEAD)" "$@"
  mkdir -p dist
  zip_app build/Build/Products/Release/YTPlayer.app "$zip"
}

notarise() {
  creds=(--key "$NOTARY_KEY_PATH" --key-id "$NOTARY_KEY_ID" --issuer "$NOTARY_ISSUER_ID")
  zip_app "$1" "$2/notarise.zip"
  # Only the JSON status counts, not the exit status.
  xcrun notarytool submit "$2/notarise.zip" "${creds[@]}" --wait --timeout 1h --output-format json > "$2/notary.json" || true
  status=$(plutil -extract status raw "$2/notary.json" 2>/dev/null || echo unknown)
  if [ "$status" != Accepted ]; then
    id=$(plutil -extract id raw "$2/notary.json" 2>/dev/null || true)
    [ -z "$id" ] || xcrun notarytool log "$id" "${creds[@]}" >&2 || true
    fail "notarisation status: $status"
  fi
}

sign() {
  [ -f "$zip" ] || fail "$zip is missing; run package first"
  work=$(mktemp -d)
  trap 'rm -rf "$work"' EXIT
  ditto -x -k "$zip" "$work"
  app="$work/YTPlayer.app"
  case "${1:-}" in
    --adhoc)
      codesign --force --sign - --options runtime --entitlements "$entitlements" "$app" ;;
    --developer-id)
      for name in YTP_KEYCHAIN APPLE_TEAM_ID NOTARY_KEY_ID NOTARY_ISSUER_ID NOTARY_KEY_PATH; do
        [ -n "${!name:-}" ] || fail "$name is not set"
      done
      [ "$(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist")" = \
        "$(sed -n 's/^ *PRODUCT_BUNDLE_IDENTIFIER: *//p' project.yml)" ] || fail "a test build cannot be released"
      # By certificate hash, from the release keychain only, and only an identity of the expected team.
      ids=$(security find-identity -v -p codesigning "$YTP_KEYCHAIN")
      identity=$(grep "\"Developer ID Application: .*($APPLE_TEAM_ID)\"$" <<<"$ids" | awk '{print $2}' || true)
      [ "$(printf '%s' "$identity" | grep -c .)" = 1 ] \
        || fail "YTP_KEYCHAIN must hold exactly one Developer ID Application identity of team APPLE_TEAM_ID"
      codesign --force --sign "$identity" --keychain "$YTP_KEYCHAIN" --timestamp --options runtime \
        --entitlements "$entitlements" "$app" ;;
    *) fail "$usage" ;;
  esac
  check "$app"
  if [ "$1" = --developer-id ]; then
    info=$(codesign -dvv "$app" 2>&1)
    grep -qx "TeamIdentifier=$APPLE_TEAM_ID" <<<"$info" || fail "signed by another team"
    grep -qx 'Authority=Developer ID Certification Authority' <<<"$info" || fail "the signature lacks the Developer ID chain"
    notarise "$app" "$work"
    xcrun stapler staple "$app"
    xcrun stapler validate "$app"
    # With assessments off, spctl -a reports override=security disabled instead of the source.
    status=$(spctl --status 2>&1) || true
    echo "$status"
    case "$status" in
      "assessments enabled")
        # The origin= line names the certificate holder and the Actions log is public.
        gatekeeper=$(spctl -a -vv -t exec "$app" 2>&1) && grep -qx 'source=Notarized Developer ID' <<<"$gatekeeper" \
          || { grep -v '^origin=' <<<"$gatekeeper" >&2 || true; fail "Gatekeeper does not accept the app as a notarised Developer ID app"; } ;;
      "assessments disabled")
        echo "release: Gatekeeper assessment skipped: assessments are off on this machine" ;;
      *) fail "unexpected spctl --status: $status" ;;
    esac
  fi
  zip_app "$app" "$zip"
  (cd dist && shasum -a 256 "$zip_name" > "$zip_name.sha256")
  echo "$zip"
}

# Notes of an ad hoc draft; GitHub's generated notes follow them.
adhoc_notes() {
  cat <<EOF
**Not notarised.** This build is signed ad hoc, not with a Developer ID: Apple has not checked it, and macOS blocks it the first time. For Macs with Apple silicon and macOS 14 or later.

1. Unzip $zip_name and drag YTPlayer.app to Applications in the Finder.
2. Open it. macOS refuses: close the alert without moving the app to the Trash.
3. Within the hour, open System Settings, Privacy & Security, click Open Anyway under Security and confirm with your login password.

\`shasum -a 256 -c $zip_name.sha256\` shows that the download is intact. The checksum comes from this same page, so it says nothing about who built the file or what the code does.
EOF
}

draft() {
  case "${1:-}" in
    --adhoc) title="YT Player $version (not notarised)" ;;
    --developer-id) title="YT Player $version" ;;
    *) fail "$usage" ;;
  esac
  tag=${2:-}
  [ "$tag" = "v$version" ] || fail "the tag must be v$version"
  [ -f "$zip.sha256" ] || fail "$zip.sha256 is missing; run sign first"
  # In the run log, so a download can be checked against something other than the draft itself.
  cat "$zip.sha256"
  errs=$(mktemp)
  trap 'rm -f "$errs"' EXIT
  status=0
  found=$(gh release view "$tag" --json isDraft,name --jq '"\(.isDraft) \(.name)"' 2>"$errs") || status=$?
  if [ "$status" = 0 ]; then
    [ "${found%% *}" = true ] || fail "$tag is already published; tag a new version"
    # The title names the mode; a draft from the other mode would keep the wrong notes.
    [ "${found#* }" = "$title" ] || fail "the draft of $tag is titled \"${found#* }\", not \"$title\"; delete it (gh release delete $tag) and re-run"
    gh release upload "$tag" "$zip" "$zip.sha256" --clobber
  else
    # A failure of the whole lookup (network, auth) must not create a second draft; only gh's "release not found" goes on to create one.
    grep -qx 'release not found' "$errs" || fail "gh release view $tag failed: $(cat "$errs")"
    if [ "$1" = --adhoc ]; then
      gh release create "$tag" "$zip" "$zip.sha256" --draft --verify-tag --title "$title" --notes "$(adhoc_notes)" --generate-notes
    else
      gh release create "$tag" "$zip" "$zip.sha256" --draft --verify-tag --title "$title" --generate-notes
    fi
  fi
}

case "${1:-}" in
  package) shift; package "$@" ;;
  sign) sign "${2:-}" ;;
  draft) draft "${2:-}" "${3:-}" ;;
  *) fail "$usage" ;;
esac
