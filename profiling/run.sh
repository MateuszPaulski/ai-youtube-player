#!/bin/bash
# Usage: profiling/run.sh <log-name> <executable> [args...]
# Runs one headless profiling process (no window), hard-killed after 90 s; output kept in profiling/logs/<log-name>.log.
set -uo pipefail
cd "$(dirname "$0")"
name=$1; shift
log="logs/$name.log"
perl -e 'select(undef, undef, undef, 4)' # a few seconds between extractions, to stay gentle with YouTube
echo "# $(date '+%Y-%m-%d %H:%M:%S') $*" > "$log"
perl -e 'alarm 90; exec @ARGV' "$@" >> "$log" 2>&1
echo "# exit=$?" >> "$log"
grep -E "RESULT|WARNING|ERROR|exit=" "$log"
