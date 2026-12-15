#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

xcodegen generate
xcodebuild -project YTPlayer.xcodeproj -scheme YTPlayer -configuration Release \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath build build
echo "$PWD/build/Build/Products/Release/YTPlayer.app"
