#!/bin/bash
# Installs Sparkle's pinned command-line tools (sign_update, generate_appcast) from its release tarball, checked against a SHA-256, and puts bin on the PATH of later steps.
set -euo pipefail

version=2.11.0
# https://github.com/sparkle-project/Sparkle/releases/download/2.11.0/Sparkle-2.11.0.tar.xz, recomputed from a download on 2026-12-18, equals GitHub's reported digest.
sha256=34940e60a4f8a0b1c3bcbb8a6ecc15a0708b55d0b667e9a3bfc732df354bb89e

dir=${RUNNER_TEMP:-$(mktemp -d)}/sparkle-$version
mkdir -p "$dir"
curl -fsSL -o "$dir/Sparkle.tar.xz" "https://github.com/sparkle-project/Sparkle/releases/download/$version/Sparkle-$version.tar.xz"
echo "$sha256  $dir/Sparkle.tar.xz" | shasum -a 256 -c -
tar -xJf "$dir/Sparkle.tar.xz" -C "$dir" ./bin
[ -x "$dir/bin/sign_update" ] || { echo "install-sparkle-tools: bin/sign_update is missing from the archive" >&2; exit 1; }
echo "$dir/bin" >> "${GITHUB_PATH:-/dev/null}"
echo "$dir/bin"
