#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

xcodegen generate
xcodebuild -resolvePackageDependencies -project YTPlayer.xcodeproj -scheme YTPlayer -derivedDataPath build
scripts/check-packages.sh
xcodebuild -project YTPlayer.xcodeproj -scheme YTPlayer -configuration Release \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath build build "$@"
APP="$PWD/build/Build/Products/Release/YTPlayer.app"
echo "claims scheme: $(plutil -extract CFBundleURLTypes.0.CFBundleURLSchemes.0 raw "$APP/Contents/Info.plist")"
feed=$(plutil -extract SUFeedURL raw "$APP/Contents/Info.plist")
echo "update feed: ${feed:-none}"
echo "$APP"
