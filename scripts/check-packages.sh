#!/bin/bash
# project.yml pins each package by commit; this second check fails the build if a resolved checkout is anything else.
set -euo pipefail
cd "$(dirname "$0")/.."

check_pin() {
  actual=$(git -C "build/SourcePackages/checkouts/$1" rev-parse HEAD)
  if [ "$actual" != "$2" ]; then
    echo "$1 is at $actual, expected $2" >&2
    exit 1
  fi
}

check_pin YouTubeKit 7618e15c0fe10c8b0aff86b7241cd90cbe447f35
check_pin Sparkle bef2743ccad93e1c04e70c44cd80252d90d2637f
