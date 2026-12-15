#!/bin/zsh
# One invisible harness launch with the focus self-check and an outside CPU sampler.
# Usage: scripts/ho-run.sh <out-dir> <harness arguments…>   e.g. scripts/ho-run.sh build/ho-runs/dry1 -handover none -hoMode dry
zmodload zsh/datetime
cd "$(dirname "$0")/.."
BIN="$PWD/build/Build/Products/Release/YTPlayer.app/Contents/MacOS/YTPlayer"
OUT=$1; shift
mkdir -p "$OUT"
if pgrep -f "$BIN" >/dev/null; then echo "an instance of this build is already running" >&2; exit 9; fi
pgrep -f 'com.apple.WebKit' | sort > "$OUT/webkit-before.txt"

"$BIN" "$@" > "$OUT/log.txt" 2> "$OUT/stderr.txt" &
pid=$!
( sleep 80; kill $pid 2>/dev/null ) &
killer=$!

i=0
while kill -0 $pid 2>/dev/null; do
  # 1 when this harness is the front app; the owner's own front app is deliberately not recorded.
  echo "$EPOCHREALTIME $(lsappinfo info "$(lsappinfo front)" | grep -c -i 'StartTimeHandover')" >> "$OUT/front.txt"
  if (( i % 2 == 0 )); then
    helpers=$(comm -13 "$OUT/webkit-before.txt" <(pgrep -f 'com.apple.WebKit' | sort) | paste -sd, -)
    ps -o pid=,time=,comm= -p "$pid${helpers:+,$helpers}" 2>/dev/null | sed "s|^|$EPOCHREALTIME |" >> "$OUT/ps.txt"
  fi
  (( i++ ))
  sleep 0.2
done
wait $pid; code=$?
kill $killer 2>/dev/null

polls=$(wc -l < "$OUT/front.txt" | tr -d ' ')
front=$(awk '$2 != 0' "$OUT/front.txt" | wc -l | tr -d ' ')
activated=$(grep -c '^activated' "$OUT/log.txt")
echo "exit=$code frontPolls=$polls harnessWasFront=$front activatedLines=$activated leftRunning=$(pgrep -f "$BIN" | wc -l | tr -d ' ')"
# A run a person asked to watch (-hoVisible) is meant to come to the front.
[[ " $* " == *" -hoVisible "* ]] && exit $code
(( front == 0 && activated == 0 )) || { echo "FOCUS SELF-CHECK FAILED: stop windowed runs" >&2; exit 86; }
exit $code
