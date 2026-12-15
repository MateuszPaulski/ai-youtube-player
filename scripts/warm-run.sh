#!/bin/bash
# Runs one headless start-time harness process: scripts/warm-run.sh <run-name> -warm <mode> [args…]
# Writes build/warm-logs/<run-name>.{log,oslog,net}; refuses to start while another instance of this build runs.
set -u
cd "$(dirname "$0")/.."
BIN="$PWD/build/Build/Products/Release/YTPlayer.app/Contents/MacOS/YTPlayer"
OUT=build/warm-logs
mkdir -p "$OUT"
NAME=$1; shift
if pgrep -f "$BIN" >/dev/null; then echo "an instance of this build is already running"; exit 1; fi

log stream --level info --predicate 'subsystem == "local.yt-player.StartTimeWarm"' > "$OUT/$NAME.oslog" 2>&1 &
LOGPID=$!
"$BIN" "$@" > "$OUT/$NAME.log" 2>&1 &
PID=$!
# nettop counts bytes per process; the last sample before exit is the run's total.
# The harness is headless; if it ever becomes the frontmost app, kill it and flag the run.
( while kill -0 "$PID" 2>/dev/null; do
    if lsappinfo info -only bundleid "$(lsappinfo front)" 2>/dev/null | grep -q StartTimeWarm; then
      echo "FRONTMOST VIOLATION" >&2; kill "$PID"
    fi
    echo "NET $(perl -MTime::HiRes=time -e 'printf "%.2f", time') $(nettop -P -L 1 -x -J bytes_in,bytes_out -p "$PID" 2>/dev/null | tail -1)"
    sleep 0.3
  done ) > "$OUT/$NAME.net" &
NETPID=$!
wait "$PID"; echo "exit=$?" >> "$OUT/$NAME.log"
wait "$NETPID"
kill "$LOGPID" 2>/dev/null
grep -v '^$' "$OUT/$NAME.log"
grep -E "Watch page blocked|captcha|429|bot" "$OUT/$NAME.oslog" | head -5
echo "--- net (last sample with bytes):"; grep -E ',[0-9]+,[0-9]+,' "$OUT/$NAME.net" | tail -1
