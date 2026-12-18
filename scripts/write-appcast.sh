#!/bin/bash
# Prints the one-item appcast: write-appcast.sh <short version> <build> <enclosure url> <length> <ed signature> <release page url>
set -euo pipefail

fail() { echo "write-appcast: $*" >&2; exit 1; }

[ $# = 6 ] || fail "usage: scripts/write-appcast.sh <short version> <build> <enclosure url> <length> <ed signature> <release page url>"
[[ "$2" =~ ^[0-9]+$ ]] || fail "the build is not digits only"
[[ "$4" =~ ^[0-9]+$ ]] || fail "the length is not digits only"
[[ "$5" =~ ^[A-Za-z0-9+/]+=*$ ]] || fail "the signature is not base64"

cat <<XML
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>AI YouTube Player</title>
    <item>
      <title>AI YouTube Player $1</title>
      <link>$6</link>
      <sparkle:version>$2</sparkle:version>
      <sparkle:shortVersionString>$1</sparkle:shortVersionString>
      <sparkle:fullReleaseNotesLink>$6</sparkle:fullReleaseNotesLink>
      <pubDate>$(LC_ALL=C date -u '+%a, %d %b %Y %H:%M:%S +0000')</pubDate>
      <sparkle:minimumSystemVersion>14.0</sparkle:minimumSystemVersion>
      <sparkle:hardwareRequirements>arm64</sparkle:hardwareRequirements>
      <enclosure url="$3" length="$4" type="application/octet-stream" sparkle:edSignature="$5"/>
    </item>
  </channel>
</rss>
XML
