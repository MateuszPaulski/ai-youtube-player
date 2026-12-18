#!/bin/bash
# Both modes leave dist/YTPlayer-<MARKETING_VERSION>.zip; sign also writes its .sha256.
#   scripts/release.sh package [setting=value …]          ad hoc Release build (settings go to xcodebuild), zipped; fails unless the built app has the feed and the EdDSA public key it was asked for
#   scripts/release.sh sign --adhoc                       re-signs the zipped app ad hoc (the app only, never --deep; Sparkle's code keeps its signatures) and checks the bundle: what pull requests check and ad hoc releases ship
#   scripts/release.sh sign --developer-id                signs Sparkle's code, then the app, with the Developer ID; notarisation, stapling (release workflow only; untested)
#   scripts/release.sh appcast --adhoc|--developer-id vX.Y [YTP_ED_PUBLIC_KEY=<base64>]  with the EdDSA private key on standard input: signs the zip, checks the signature against the app's own key, writes dist/appcast.xml signed (release workflow and CI)
#   scripts/release.sh draft --adhoc|--developer-id vX.Y  puts the zip, its .sha256 and appcast.xml on the tag's draft release; refuses an appcast that does not describe the zip (release workflow only)
set -euo pipefail
cd "$(dirname "$0")/.."

fail() { echo "release: $*" >&2; exit 1; }

entitlements=Sources/YTPlayer/YTPlayer.entitlements
version=$(sed -n 's/^ *MARKETING_VERSION: *"\(.*\)"$/\1/p' project.yml)
[ -n "$version" ] || fail "MARKETING_VERSION not found in project.yml"
zip_name="YTPlayer-$version.zip"
zip="dist/$zip_name"

usage="usage: scripts/release.sh package [setting=value …] | sign --adhoc | sign --developer-id | appcast --adhoc|--developer-id vX.Y [YTP_ED_PUBLIC_KEY=<base64>] | draft --adhoc|--developer-id vX.Y"
repo_url=https://github.com/MateuszPaulski/ai-youtube-player
real_feed=$repo_url/releases/latest/download/appcast.xml
# ditto keeps the bundle's symlinks, modes and extended attributes. A new archive voids the signed feed that described the old one.
zip_app() { rm -f "$2" dist/appcast.xml; ditto -c -k --keepParent "$1" "$2"; }

# Mach-O files that a bundle may hold besides Contents/MacOS/YTPlayer, relative to the app.
sparkle_code=(
  Contents/Frameworks/Sparkle.framework/Versions/B/Sparkle
  Contents/Frameworks/Sparkle.framework/Versions/B/Autoupdate
  Contents/Frameworks/Sparkle.framework/Versions/B/Updater.app/Contents/MacOS/Updater
  Contents/Frameworks/Sparkle.framework/Versions/B/XPCServices/Downloader.xpc/Contents/MacOS/Downloader
  Contents/Frameworks/Sparkle.framework/Versions/B/XPCServices/Installer.xpc/Contents/MacOS/Installer
)

# Xcode fills $(PRODUCT_BUNDLE_IDENTIFIER) into the entitlements file; codesign does not.
filled_entitlements() {
  local id
  id=$(plutil -extract CFBundleIdentifier raw "$1/Contents/Info.plist")
  [[ "$id" =~ ^[A-Za-z0-9.-]+$ ]] || { rm -f "$2"; fail "the bundle id is not made of letters, digits, dots and hyphens"; }
  sed "s/\$(PRODUCT_BUNDLE_IDENTIFIER)/$id/g" "$entitlements" > "$2"
  if grep -q '\$(' "$2"; then rm -f "$2"; fail "$entitlements has a build setting that is not filled in"; fi
}

# Top-level keys of an entitlements plist on standard input, sorted; empty input means none.
entitlement_keys() {
  local plist
  plist=$(cat)
  [ -z "$plist" ] || plutil -p - <<<"$plist" | sed -n 's/^  "\(.*\)" => .*/\1/p' | sort
}

# One codesign --force on the bundle leaves other code with its old signature, so the code is an exact list.
check() {
  local app=$1 mode=$2 filled status info note found expected unexpected missing app_keys path key
  case "$mode" in
    --adhoc) ;;
    --developer-id) [ -n "${APPLE_TEAM_ID:-}" ] || fail "APPLE_TEAM_ID is not set" ;;
    *) fail "$usage" ;;
  esac
  codesign --verify --deep --strict --verbose=2 "$app"
  info=$(codesign -dvv "$app" 2>&1)
  grep -q 'flags=.*runtime' <<<"$info" || fail "hardened runtime is off: Contents/MacOS/YTPlayer"
  filled=$(mktemp)
  filled_entitlements "$app" "$filled"
  app_keys=$(entitlement_keys < "$filled")
  # Exactly the file's entitlements: nothing injected (get-task-allow), nothing dropped by re-signing.
  status=0
  diff <(codesign -d --entitlements - --xml "$app" 2>/dev/null | plutil -p -) <(plutil -p "$filled") || status=1
  rm -f "$filled"
  [ "$status" = 0 ] || fail "entitlements differ from $entitlements with the bundle id filled in"

  # Each path comes from find and is classified alone: file's combined output cannot be parsed for paths. file -b puts "setuid" before the type, so match anywhere.
  note="(only the app's executable and Sparkle's five files may be code)"
  found=
  while IFS= read -r -d '' path; do
    case "$(file -b -- "$app/$path")" in
      *Mach-O*)
        path=${path#./}
        case "$path" in *$'\n'*) fail "unexpected code in the bundle: $path $note" ;; esac
        found+="$path"$'\n' ;;
    esac
  done < <(cd "$app" && find . -type f -print0)
  found=$(printf '%s' "$found" | sort)
  expected=$(printf '%s\n' Contents/MacOS/YTPlayer "${sparkle_code[@]}" | sort)
  unexpected=$(comm -13 <(printf '%s\n' "$expected") <(printf '%s\n' "$found") | grep . | sed -n 1p || true)
  [ -z "$unexpected" ] || fail "unexpected code in the bundle: $unexpected $note"
  missing=$(comm -23 <(printf '%s\n' "$expected") <(printf '%s\n' "$found") | grep . | sed -n 1p || true)
  [ -z "$missing" ] || fail "missing code in the bundle: $missing (Sparkle's five files must all be there)"

  for path in "${sparkle_code[@]}"; do
    info=$(codesign -dvv "$app/$path" 2>&1) || fail "cannot read the signature of $path: $info"
    grep -q 'flags=.*runtime' <<<"$info" || fail "hardened runtime is off: $path"
    case "$mode" in
      --adhoc) grep -qx 'Signature=adhoc' <<<"$info" || fail "$path is not signed ad hoc" ;;
      --developer-id) grep -qx "TeamIdentifier=$APPLE_TEAM_ID" <<<"$info" || fail "$path is not signed by team $APPLE_TEAM_ID" ;;
    esac
    # Autoupdate has an entitlement of its own, so "none at all" would be wrong; the app's keys must not reach it.
    key=$(comm -12 <(printf '%s\n' "$app_keys") <(codesign -d --entitlements - --xml "$app/$path" 2>/dev/null | entitlement_keys) | grep . | sed -n 1p || true)
    [ -z "$key" ] || fail "$path has the app's entitlement $key"
  done
}

# The last NAME=value among the arguments after the default, else the default.
setting() {
  local name=$1 value=$2 arg
  shift 2
  for arg in "$@"; do
    case "$arg" in "$name="*) value=${arg#*=} ;; esac
  done
  printf '%s' "$value"
}

# The public key a build or a release is expected to have: the last YTP_ED_PUBLIC_KEY= among the arguments, else project.yml's.
expected_key() {
  local key
  key=$(setting YTP_ED_PUBLIC_KEY "$(sed -n 's/^ *YTP_ED_PUBLIC_KEY: *"\(.*\)"$/\1/p' project.yml)" "$@")
  [ -n "$key" ] || fail "no EdDSA public key: set YTP_ED_PUBLIC_KEY in project.yml or pass YTP_ED_PUBLIC_KEY="
  printf '%s' "$key"
}

package() {
  local feed key built plist=build/Build/Products/Release/YTPlayer.app/Contents/Info.plist
  feed=$(setting YTP_FEED_URL "$real_feed" "$@")
  key=$(expected_key "$@")
  scripts/build-app.sh CURRENT_PROJECT_VERSION="$(git rev-list --count HEAD)" YTP_FEED_URL="$real_feed" "$@"
  built=$(plutil -extract SUFeedURL raw "$plist" 2>/dev/null || true)
  [ "$built" = "$feed" ] || fail "the built app's SUFeedURL is \"$built\", not \"$feed\""
  built=$(plutil -extract SUPublicEDKey raw "$plist" 2>/dev/null || true)
  [ "$built" = "$key" ] || fail "the built app's SUPublicEDKey is \"$built\", not \"$key\""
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
  filled="$work/entitlements.plist"
  case "${1:-}" in
    --adhoc)
      filled_entitlements "$app" "$filled"
      codesign --force --sign - --options runtime --entitlements "$filled" "$app" ;;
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
      filled_entitlements "$app" "$filled"
      # Never --deep. Untested: it needs a certificate. Inside-out, as Sparkle's sandboxing guide has it.
      sparkle="$app/Contents/Frameworks/Sparkle.framework"
      sign_with_identity() { codesign --force --sign "$identity" --keychain "$YTP_KEYCHAIN" --timestamp --options runtime "$@"; }
      sign_with_identity "$sparkle/Versions/B/XPCServices/Installer.xpc"
      sign_with_identity --preserve-metadata=entitlements "$sparkle/Versions/B/XPCServices/Downloader.xpc"
      sign_with_identity "$sparkle/Versions/B/Autoupdate"
      sign_with_identity "$sparkle/Versions/B/Updater.app"
      sign_with_identity "$sparkle"
      sign_with_identity --entitlements "$filled" "$app" ;;
    *) fail "$usage" ;;
  esac
  check "$app" "$1"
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

# The key arrives on standard input and goes only through pipes: never into an argument, a message or a file.
appcast() {
  local mode=${1:-} tag=${2:-} key plist expected built app_key build sig
  case "$mode" in --adhoc|--developer-id) ;; *) fail "$usage" ;; esac
  shift $(( $# > 2 ? 2 : $# ))
  work=
  signed=0
  trap 'rm -rf "$work"; [ "$signed" = 1 ] || rm -f dist/appcast.xml' EXIT
  rm -f dist/appcast.xml

  IFS= read -r key || true
  key=${key%$'\r'}
  [ -n "$key" ] || fail "no key on standard input"
  [[ "$key" =~ ^[A-Za-z0-9+/]{42}[AEIMQUYcgkosw048]=$ ]] && [ "$(printf '%s\n' "$key" | base64 -D 2>/dev/null | wc -c | tr -d ' ')" = 32 ] \
    || fail "the key on standard input is not base64 of 32 bytes"

  [ "$tag" = "v$version" ] || fail "the tag must be v$version"
  [ -f "$zip" ] || fail "$zip is missing; run sign first"

  work=$(mktemp -d)
  ditto -x -k "$zip" "$work"
  app="$work/YTPlayer.app"
  plist="$app/Contents/Info.plist"
  check "$app" "$mode"
  [ "$(plutil -extract CFBundleIdentifier raw "$plist")" = "$(sed -n 's/^ *PRODUCT_BUNDLE_IDENTIFIER: *//p' project.yml)" ] || fail "a test build cannot be released"
  built=$(plutil -extract CFBundleShortVersionString raw "$plist" 2>/dev/null || true)
  [ "$built" = "$version" ] || fail "the app's version is $built, not $version"
  expected=$(expected_key "$@")
  app_key=$(plutil -extract SUPublicEDKey raw "$plist" 2>/dev/null || true)
  [ "$app_key" = "$expected" ] || fail "the app's SUPublicEDKey is not the expected key"
  [ "$(plutil -extract SUFeedURL raw "$plist" 2>/dev/null || true)" = "$real_feed" ] || fail "the app's SUFeedURL is not $real_feed"
  ! plutil -type NSAppTransportSecurity "$plist" >/dev/null 2>&1 || fail "the app has an NSAppTransportSecurity key"
  build=$(plutil -extract CFBundleVersion raw "$plist" 2>/dev/null || true)
  [[ "$build" =~ ^[0-9]+$ ]] || fail "the app's CFBundleVersion is not digits only"

  command -v sign_update >/dev/null || fail "sign_update not found; run scripts/install-sparkle-tools.sh"
  sig=$(printf '%s\n' "$key" | sign_update --ed-key-file - -p "$zip" 2>/dev/null) || fail "sign_update could not sign $zip"
  xcrun swift scripts/ed25519.swift verify "$app_key" "$sig" "$zip" \
    || fail "the zip's signature does not verify with the app's SUPublicEDKey; SPARKLE_ED_PRIVATE_KEY is not the key for YTP_ED_PUBLIC_KEY"

  mkdir -p dist
  scripts/write-appcast.sh "$version" "$build" "$repo_url/releases/download/$tag/$zip_name" "$(stat -f %z "$zip")" "$sig" "$repo_url/releases/tag/$tag" > dist/appcast.xml
  printf '%s\n' "$key" | sign_update --ed-key-file - dist/appcast.xml >/dev/null 2>&1 || fail "sign_update could not sign dist/appcast.xml"
  printf '%s\n' "$key" | sign_update --verify --ed-key-file - dist/appcast.xml >/dev/null 2>&1 || fail "appcast.xml's signature does not verify"
  signed=1
  cat dist/appcast.xml
}

# Notes of an ad hoc draft; GitHub's generated notes follow them.
adhoc_notes() {
  cat <<EOF
**Not notarised.** This build is signed ad hoc, not with a Developer ID: Apple has not checked it, and macOS blocks it the first time. For Macs with Apple silicon and macOS 14 or later.

1. Unzip $zip_name and drag YTPlayer.app to Applications in the Finder.
2. Open it. macOS refuses: close the alert without moving the app to the Trash.
3. Within the hour, open System Settings, Privacy & Security, click Open Anyway under Security and confirm with your login password.

\`shasum -a 256 -c $zip_name.sha256\` shows that the download is intact. The checksum comes from this same page, so it says nothing about who built the file or what the code does.

Copies that already have the updater (every version after 1.1) offer the next version themselves: choose Check for Updates… in the app menu. A copy of 1.1 has no updater: replace it by hand, as above.
EOF
}

draft() {
  case "${1:-}" in
    --adhoc) title="AI YouTube Player $version (not notarised)" ;;
    --developer-id) title="AI YouTube Player $version" ;;
    *) fail "$usage" ;;
  esac
  tag=${2:-}
  [ "$tag" = "v$version" ] || fail "the tag must be v$version"
  [ -f "$zip.sha256" ] || fail "$zip.sha256 is missing; run sign first"
  [ -f dist/appcast.xml ] || fail "dist/appcast.xml is missing; run appcast first"
  # The feed's signature covers this exact zip, so nothing may have rewritten it since appcast measured it.
  [ -f "$zip" ] || fail "$zip is missing; run package first"
  length=$(sed -n 's/.*<enclosure [^>]*length="\([0-9]*\)".*/\1/p' dist/appcast.xml)
  [ "$length" = "$(stat -f %z "$zip")" ] || fail "dist/appcast.xml says the zip is \"$length\" bytes, not $(stat -f %z "$zip"); run appcast again"
  (cd dist && shasum -a 256 -c "$zip_name.sha256" > /dev/null) || fail "$zip.sha256 does not match $zip; run sign again"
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
    gh release upload "$tag" "$zip" "$zip.sha256" dist/appcast.xml --clobber
  else
    # A failure of the whole lookup (network, auth) must not create a second draft; only gh's "release not found" goes on to create one.
    grep -qx 'release not found' "$errs" || fail "gh release view $tag failed: $(cat "$errs")"
    if [ "$1" = --adhoc ]; then
      gh release create "$tag" "$zip" "$zip.sha256" dist/appcast.xml --draft --verify-tag --title "$title" --notes "$(adhoc_notes)" --generate-notes
    else
      gh release create "$tag" "$zip" "$zip.sha256" dist/appcast.xml --draft --verify-tag --title "$title" --generate-notes
    fi
  fi
}

case "${1:-}" in
  package) shift; package "$@" ;;
  sign) sign "${2:-}" ;;
  appcast) shift; appcast "$@" ;;
  draft) draft "${2:-}" "${3:-}" ;;
  *) fail "$usage" ;;
esac
