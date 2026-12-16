#!/bin/bash
# project.yml pins YouTubeKit by commit; this second check fails the build if the resolved checkout is anything else.
set -euo pipefail
cd "$(dirname "$0")/.."

expected=7618e15c0fe10c8b0aff86b7241cd90cbe447f35
actual=$(git -C build/SourcePackages/checkouts/YouTubeKit rev-parse HEAD)
if [ "$actual" != "$expected" ]; then
  echo "YouTubeKit is at $actual, expected $expected" >&2
  exit 1
fi
