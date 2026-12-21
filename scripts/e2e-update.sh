#!/bin/bash
# End-to-end update test: a test build 1001 of AI YouTube Player updates itself to build 1002 through Sparkle, from a local feed. No clicks, no keyboard.
# It tests the committed HEAD (a detached worktree), on an Apple-silicon Mac, and takes several minutes (two Release builds).
# Run it from a checkout with no other AI YouTube Player test copy using the bundle id below. It never touches /Applications/YTPlayer.app.
#
# How it works (read in Sparkle 2.11.0's source, confirmed by running this script):
# - The test copy's Info.plist gets SUAutomaticallyUpdate = YES. A background check then uses SPUAutomaticUpdateDriver: it downloads, verifies,
#   extracts and prepares the update without any window, and ends the cycle with no error ("update check done"). Autoupdate finishes the install
#   when the app's process exits, and relaunches nothing, so the script quits the app with SIGTERM (an AppleScript quit would raise an
#   Automation prompt), waits for the new CFBundleVersion and launches the new build itself. Sparkle's own Install and Relaunch is not exercised.
# - The copy is launched with -SULastCheckTime none: Sparkle reads the last check through the argument domain, an unreadable date counts as
#   overdue, so every launch checks at once and no container is touched.
# - The second Info.plist patch is NSAppTransportSecurity {NSAllowsLocalNetworking}, because the feed is http://127.0.0.1. The feed address and
#   the public key are build settings. The shipped Info.plist has neither patch.
# - The test signs its own feeds with sign_update and builds them with scripts/write-appcast.sh, so the shipped template is what Sparkle parses.
#   release.sh appcast is not used: it refuses a test bundle id and a feed that is not the real one.
# Scenarios: S1 unsigned feed, S2 altered feed, S3 valid feed with an altered archive signature, S4 the good update. Checks: A updater starts,
# B 1002 installed, C no prompt, D no quarantine attribute, E valid ad hoc signature, F relaunch runs from the install folder,
# G the queue and History survive, H the altered archive is refused and the old build keeps running.
set -euo pipefail
cd "$(dirname "$0")/.."

bundle_id=pl.com.c1.ytplayer.dbg8
scheme=aiytplayer-dbg
port=8766
feed_url=http://127.0.0.1:$port/appcast.xml
cycle_wait=90
install_wait=60

work=
install=
src=
server_pid=
sign_update=

fail() {
  echo "e2e: $1 failed: $2" >&2
  exit 1
}

app_pids() { pgrep -f "$install/YTPlayer.app/Contents/MacOS/YTPlayer" || true; }

# Only processes started from the install folder, by PID.
stop_app() {
  local pid
  for pid in $(app_pids); do kill -TERM "$pid" 2>/dev/null || true; done
  wait_until 15 no_app || for pid in $(app_pids); do kill -KILL "$pid" 2>/dev/null || true; done
  wait_until 5 no_app || fail "cleanup" "the test app is still running"
}

no_app() { [ -z "$(app_pids)" ]; }

cleanup() {
  local status=$? pid
  trap - EXIT
  trap '' INT TERM
  set +e
  # Autoupdate is a launchd job of the test id, not a child of the app, and its argv does not hold the install path.
  launchctl remove "$bundle_id-sparkle-updater" 2>/dev/null
  launchctl remove "$bundle_id-sparkle-progress" 2>/dev/null
  if [ -n "$install" ]; then
    for pid in $(pgrep -f "$install/"); do kill -TERM "$pid" 2>/dev/null; done
    sleep 1
    for pid in $(pgrep -f "$install/"); do kill -KILL "$pid" 2>/dev/null; done
  fi
  [ -z "$server_pid" ] || kill "$server_pid" 2>/dev/null
  case "$install" in /Applications/YTPlayer-e2e.??????) rm -rf "$install" ;; esac
  if [ -n "$src" ] && [ -d "$src" ]; then
    git worktree remove --force "$src"
    git worktree prune
  fi
  [ -z "$work" ] || rm -rf "$work"
  [ "$status" = 0 ] || echo "e2e: ~/Library/Containers/$bundle_id and ~/Library/Caches/$bundle_id are left in place" >&2
  exit "$status"
}
trap cleanup EXIT
trap 'exit 130' INT TERM

# wait_until <seconds> <command…>: runs the command every half second until it succeeds.
wait_until() {
  local limit=$1 i
  shift
  for ((i = 0; i < limit * 2; i++)); do
    "$@" && return 0
    sleep 0.5
  done
  return 1
}

log_has() { grep -Eq "$2" "$1"; }

# The first update-cycle line of a log.
cycle_line() { sed -n -E '/^update (check done|none|cancelled|failed)/{p;q;}' "$1"; }
cycle_seen() { [ -n "$(cycle_line "$1")" ]; }

# launch <log> [argument…]: a new instance of the test copy, its output in the log.
launch() {
  local log=$1
  shift
  : > "$log"
  if [ $# = 0 ]; then
    open -g -n -a "$app" --stdout "$log" --stderr "$log"
  else
    open -g -n -a "$app" --stdout "$log" --stderr "$log" --args "$@"
  fi
  wait_until 20 app_running || fail "launch" "the test app did not start"
}

app_running() { [ -n "$(app_pids)" ]; }
app_pid() { app_pids | sed -n 1p; }
build_is_1002() { [ "$(installed_build)" = 1002 ]; }
installed_build() { plutil -extract CFBundleVersion raw "$app/Contents/Info.plist" 2>/dev/null || true; }

# store_counts saved|loaded: the counts of the last such "store" line on standard input.
store_counts() { sed -n -E "s/^store $1 (queue=[0-9]+ played=[0-9]+ history=[0-9]+).*/\1/p" | tail -n 1; }

server_requests() { grep -c "$1" "$work/server.log" || true; }

# build_variant <build number> <out zip>: package, patch the test copy's Info.plist, re-sign ad hoc, keep the zip.
build_variant() {
  local build=$1 out=$2 tmp plist log="$work/build-$1.log"
  echo "e2e: building $build"
  (cd "$src" && scripts/release.sh package "CURRENT_PROJECT_VERSION=$build" "PRODUCT_BUNDLE_IDENTIFIER=$bundle_id" "YTP_URL_SCHEME=$scheme" \
    "YTP_FEED_URL=$feed_url" "YTP_ED_PUBLIC_KEY=$pub") > "$log" 2>&1 || { tail -n 30 "$log" >&2; fail "build" "package of $build failed"; }
  tmp=$(mktemp -d "$work/patch.XXXXXX")
  ditto -x -k "$src/dist/$zip_name" "$tmp"
  plist="$tmp/YTPlayer.app/Contents/Info.plist"
  [ "$(plutil -extract CFBundleVersion raw "$plist")" = "$build" ] || fail "build" "the built CFBundleVersion is not $build"
  plutil -replace SUAutomaticallyUpdate -bool YES "$plist"
  plutil -replace NSAppTransportSecurity -json '{"NSAllowsLocalNetworking":true}' "$plist"
  rm -f "$src/dist/$zip_name"
  ditto -c -k --keepParent "$tmp/YTPlayer.app" "$src/dist/$zip_name"
  (cd "$src" && scripts/release.sh sign --adhoc) >> "$log" 2>&1 || { tail -n 30 "$log" >&2; fail "build" "signing $build failed"; }
  cp "$src/dist/$zip_name" "$out"
  rm -rf "$tmp"
}

# write_feed <enclosure signature>: appcast.xml for build 1002, not yet signed.
write_feed() {
  "$src/scripts/write-appcast.sh" "$version" 1002 "http://127.0.0.1:$port/$zip_name" "$length" "$1" "http://127.0.0.1:$port/notes" > "$work/feed/appcast.xml"
}

sign_feed() {
  "$sign_update" --ed-key-file "$work/key" "$work/feed/appcast.xml" > /dev/null 2>&1 || fail "setup" "sign_update could not sign the feed"
  "$sign_update" --verify --ed-key-file "$work/key" "$work/feed/appcast.xml" > /dev/null 2>&1 || fail "setup" "the signed feed does not verify"
}

# expect_refused <name> <expected prefix>: launch 1001 against the feed and expect a failed cycle; sets line and zips_after.
expect_refused() {
  local name=$1 prefix=$2 log="$work/$1.log"
  launch "$log" -SULastCheckTime none
  wait_until "$cycle_wait" cycle_seen "$log" || fail "$name" "no update cycle line within $cycle_wait s: $(tail -n 3 "$log" | tr '\n' '|')"
  line=$(cycle_line "$log")
  [[ "$line" == "$prefix"* ]] || fail "$name" "expected \"$prefix\", got \"$line\""
  zips_after=$(server_requests "GET /$zip_name")
}

after_scenario() {
  local name=$1
  stop_app
  [ "$(installed_build)" = 1001 ] || fail "$name" "the installed build is $(installed_build), not 1001"
}

# ---- setup ----
[ "$(uname -m)" = arm64 ] || fail "setup" "this test needs an Apple-silicon Mac"
! lsof -nP -iTCP:$port -sTCP:LISTEN > /dev/null 2>&1 || fail "setup" "port $port is in use"
[ -z "$(git status --porcelain)" ] || echo "e2e: note: uncommitted changes are not tested; the test builds HEAD"

work=$(mktemp -d)
src="$work/src"
git worktree add --detach "$src" HEAD > /dev/null 2>&1 || fail "setup" "git worktree add failed"
version=$(sed -n 's/^ *MARKETING_VERSION: *"\(.*\)"$/\1/p' "$src/project.yml")
[ -n "$version" ] || fail "setup" "MARKETING_VERSION not found in project.yml"
zip_name="YTPlayer-$version.zip"

# The throwaway key stays in a mode-600 file and is never printed.
(umask 077 && head -c 32 /dev/urandom | base64 > "$work/key")
pub=$(xcrun swift "$src/scripts/ed25519.swift" public-key < "$work/key") || fail "setup" "could not derive the public key"

mkdir "$work/zips" "$work/feed"
build_variant 1001 "$work/zips/1001.zip"
sign_update="$src/build/SourcePackages/artifacts/sparkle/Sparkle/bin/sign_update"
[ -x "$sign_update" ] || fail "setup" "sign_update is missing from the Sparkle package"
build_variant 1002 "$work/zips/1002.zip"

# ---- install and serve ----
install=$(mktemp -d /Applications/YTPlayer-e2e.XXXXXX)
app="$install/YTPlayer.app"
[ "$app" != /Applications/YTPlayer.app ] || fail "setup" "refusing to touch /Applications/YTPlayer.app"
ditto -x -k "$work/zips/1001.zip" "$install"
[ "$(installed_build)" = 1001 ] || fail "setup" "the installed build is not 1001"

cp "$work/zips/1002.zip" "$work/feed/$zip_name"
length=$(stat -f %z "$work/feed/$zip_name")
sig2=$("$sign_update" --ed-key-file "$work/key" -p "$work/feed/$zip_name" 2> /dev/null) || fail "setup" "sign_update could not sign the 1002 zip"
sig1=$("$sign_update" --ed-key-file "$work/key" -p "$work/zips/1001.zip" 2> /dev/null) || fail "setup" "sign_update could not sign the 1001 zip"
xcrun swift "$src/scripts/ed25519.swift" verify "$pub" "$sig2" "$work/feed/$zip_name" || fail "setup" "the 1002 signature does not verify with the public key"
[ "$sig1" != "$sig2" ] || fail "setup" "the two zips have the same signature"

python3 -I -m http.server $port --bind 127.0.0.1 --directory "$work/feed" > "$work/server.log" 2>&1 &
server_pid=$!
disown "$server_pid"
wait_until 10 curl -fs -o /dev/null "http://127.0.0.1:$port/" || fail "setup" "the local server did not start"

# ---- S1: an unsigned feed is refused (also A, and the seed for G) ----
write_feed "$sig2"
log="$work/S1.log"
launch "$log" -SULastCheckTime none
wait_until 30 log_has "$log" '^updater (started|skipped|start failed)' || fail "A" "no updater line within 30 s"
log_has "$log" '^updater started' || fail "A" "$(sed -n -E '/^updater (skipped|start failed)/{p;q;}' "$log")"
echo "e2e: A ok"
wait_until "$cycle_wait" cycle_seen "$log" || fail "S1" "no update cycle line within $cycle_wait s"
line=$(cycle_line "$log")
[[ "$line" == "update failed error=SUSparkleErrorDomain:1000"* ]] || fail "S1" "expected SUSparkleErrorDomain:1000, got \"$line\""
[ "$(server_requests "GET /$zip_name")" = 0 ] || fail "S1" "the archive was requested although the feed is unsigned"
echo "e2e: S1 ok ($line)"
open -g -a "$app" "$scheme://add?url=aqz-KE-bpKQ"
wait_until 20 log_has "$log" '^store saved ' || fail "G" "the seeded link was not saved to the queue"
sleep 2
after_scenario S1

# ---- S2: a signed feed that was altered afterwards is refused ----
write_feed "$sig2"
sign_feed
cp "$work/feed/appcast.xml" "$work/feed/appcast.good"
sed -i '' "s|<title>AI YouTube Player $version</title>|<title>AI YouTube Player $version altered</title>|" "$work/feed/appcast.xml"
! cmp -s "$work/feed/appcast.xml" "$work/feed/appcast.good" || fail "S2" "the feed was not altered"
rm "$work/feed/appcast.good"
expect_refused S2 "update failed error=SUSparkleErrorDomain:1000"
[ "$zips_after" = 0 ] || fail "S2" "the archive was requested although the feed was altered"
echo "e2e: S2 ok ($line)"
after_scenario S2

# ---- S3 (H): a signed feed whose archive signature belongs to another file ----
write_feed "$sig1"
sign_feed
expect_refused S3 "update failed error="
[ "$zips_after" -gt 0 ] || fail "H" "the archive was never requested"
app_running || fail "H" "the old build is no longer running"
echo "e2e: S3 ok ($line)"
echo "e2e: H ok"
after_scenario S3

# ---- S4: the good update ----
write_feed "$sig2"
sign_feed
log="$work/S4.log"
launch "$log" -SULastCheckTime none
wait_until "$cycle_wait" cycle_seen "$log" || fail "B" "no update cycle line within $cycle_wait s"
line=$(cycle_line "$log")
[ "$line" = "update check done" ] || fail "B" "expected \"update check done\", got \"$line\""
pid=$(app_pid)
kill -TERM "$pid"
wait_until $install_wait build_is_1002 || fail "B" "the installed build is $(installed_build), not 1002 after $install_wait s (a prompt may be waiting)"
wait_until 15 no_app || fail "B" "the old build is still running"
sleep 3
echo "e2e: B ok"
echo "e2e: C ok"

quarantined=$(xattr -r "$app" 2> /dev/null | grep -c com.apple.quarantine || true)
[ "$quarantined" = 0 ] || fail "D" "$quarantined files carry com.apple.quarantine"
echo "e2e: D ok"

codesign --verify --deep --strict "$app" || fail "E" "codesign --verify failed"
signature=$(codesign -dv "$app" 2>&1)
grep -qx 'Signature=adhoc' <<< "$signature" || fail "E" "the signature is not ad hoc"
echo "e2e: E ok"

# ---- F and G: the new build, launched without an argument ----
saved=$(cat "$work"/S1.log "$work"/S2.log "$work"/S3.log "$work"/S4.log | store_counts saved)
[ -n "$saved" ] && [ "$saved" != "queue=0 played=0 history=0" ] || fail "G" "build 1001 saved no queue (\"$saved\")"
log="$work/F.log"
launch "$log"
wait_until 30 log_has "$log" '^updater (started|skipped|start failed)' || fail "F" "no updater line within 30 s"
log_has "$log" '^updater started' || fail "F" "$(sed -n -E '/^updater (skipped|start failed)/{p;q;}' "$log")"
pid=$(app_pid)
exe=$(lsof -a -p "$pid" -d txt -Fn 2> /dev/null | sed -n 's/^n//p' | sed -n 1p)
[ "$exe" = "$app/Contents/MacOS/YTPlayer" ] || fail "F" "the running executable is \"$exe\""
echo "e2e: F ok"

wait_until 20 log_has "$log" '^store loaded ' || fail "G" "no store loaded line"
loaded=$(store_counts loaded < "$log")
[ "$loaded" = "$saved" ] || fail "G" "1001 saved \"$saved\", 1002 loaded \"$loaded\""
echo "e2e: G ok"
stop_app

echo "e2e: ~/Library/Containers/$bundle_id and ~/Library/Caches/$bundle_id are left in place"
echo "e2e: all checks passed"
