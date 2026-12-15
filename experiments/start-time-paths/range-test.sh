#!/bin/bash
# Download-speed probe for a googlevideo stream URL read from a file (never printed).
# usage: range-test.sh <url-file> [user-agent]
set -uo pipefail
url="$(cat "$1")"; ua="${2:-}"
w='http=%{http_code} bytes=%{size_download} ttfb=%{time_starttransfer}s total=%{time_total}s speed=%{speed_download}B/s\n'
args=(-sS -o /dev/null)
[ -n "$ua" ] && args+=(-A "$ua")

run() { local label="$1"; shift; printf '%-34s ' "$label"; curl "${args[@]}" -w "$w" "$@" "$url" 2>&1 | tail -1; }

run 'bounded 0-1MiB'            -H 'Range: bytes=0-1048575'
run 'bounded 1MiB again (warm?)' -H 'Range: bytes=1048576-2097151'
run 'bounded deep 10-11MiB'     -H 'Range: bytes=10485760-11534335'
run 'bounded 4MiB (12-16MiB)'   -H 'Range: bytes=12582912-16777215'
run 'bounded tail last 256KiB'  -H 'Range: bytes=-262144'
run 'open-ended 0- (8s cap)'    -H 'Range: bytes=0-' --max-time 8
run 'open-ended 5MiB- (8s cap)' -H 'Range: bytes=5242880-' --max-time 8
run 'no Range header (8s cap)'  --max-time 8
