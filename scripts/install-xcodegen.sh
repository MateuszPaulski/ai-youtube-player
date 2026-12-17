#!/bin/bash
# CI only: installs the pinned XcodeGen release from its zip, checked against a SHA-256, and puts it on the PATH of later steps.
set -euo pipefail

version=2.48.0
sha256=620c9f0dc10849f94728ab5df52d225ebab8187439dd6fee1925e59e80dff892

dir=${RUNNER_TEMP:-$(mktemp -d)}/xcodegen-$version
mkdir -p "$dir"
curl -fsSL -o "$dir/xcodegen.zip" "https://github.com/yonaskolb/XcodeGen/releases/download/$version/xcodegen.zip"
echo "$sha256  $dir/xcodegen.zip" | shasum -a 256 -c -
unzip -oq "$dir/xcodegen.zip" -d "$dir"
# The binary finds its presets in share/xcodegen, beside bin.
echo "$dir/xcodegen/bin" >> "${GITHUB_PATH:-/dev/null}"
