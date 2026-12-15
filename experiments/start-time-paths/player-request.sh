#!/bin/bash
# One InnerTube `player` request with a given client context, no cookies, no JS.
# usage: player-request.sh <client> <videoId> [visitorData]
# Always pass visitorData: without it YouTube answered LOGIN_REQUIRED "Sign in to confirm you're not a bot"
# (2026-12-15, see measurements.txt). Do not run this from the owner's IP without their go-ahead.
# Writes the raw response to $OUT_DIR (default: <repo>/build/responses, gitignored — the
# signed URLs embed the caller's IP, never commit them) and prints curl's timing breakdown.
# Client contexts copied from yt-dlp yt_dlp/extractor/youtube/_base.py @ 484e9d2 (INNERTUBE_CLIENTS).
set -euo pipefail
client="$1"; id="$2"; visitor="${3:-}"
out_dir="${OUT_DIR:-$(cd "$(dirname "$0")/../.." && pwd)/build/responses}"
mkdir -p "$out_dir"

case "$client" in
  visionos)
    name_id=101; version="1.02"
    ua='Mozilla/5.0 (Macintosh; Intel Mac OS X 15_7_3) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15'
    ctx='"clientName":"VISIONOS","clientVersion":"1.02","deviceMake":"Apple","deviceModel":"RealityDevice17,1","osName":"visionOS","osVersion":"26.5.23O471"' ;;
  tv_samsung)
    name_id=7; version="5.20260707"
    ua='Mozilla/5.0 (SMART-TV; Linux; Tizen 2.4.0) AppleWebKit/538.1 (KHTML, like Gecko) Version/2.4.0 TV Safari/538.1'
    ctx='"clientName":"TVHTML5","clientVersion":"5.20260707","deviceMake":"Samsung","deviceModel":"UKS9800","osName":"Tizen","osVersion":"2.4.0"' ;;
  tv)
    name_id=7; version="7.20260707.07.00"
    ua='Mozilla/5.0 (ChromiumStylePlatform) Cobalt/25.lts.30.1034943-gold (unlike Gecko), Unknown_TV_Unknown_0/Unknown (Unknown, Unknown)'
    ctx='"clientName":"TVHTML5","clientVersion":"7.20260707.07.00"' ;;
  ios)
    name_id=5; version="21.26.4"
    ua='com.google.ios.youtube/21.26.4 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)'
    ctx='"clientName":"IOS","clientVersion":"21.26.4","deviceMake":"Apple","deviceModel":"iPhone16,2","osName":"iPhone","osVersion":"18.3.2.22D82"' ;;
  ios_producer)
    name_id=92; version="0.147.945"
    ua='com.google.ios.youtubeproducer/0.147.945 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)'
    ctx='"clientName":"IOS_PRODUCER","clientVersion":"0.147.945","deviceMake":"Apple","deviceModel":"iPhone16,2","osName":"iPhone","osVersion":"18.3.2.22D82"' ;;
  web_safari)
    name_id=1; version="2.20260708.00.00"
    ua='Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/15.5 Safari/605.1.15,gzip(gfe)'
    ctx='"clientName":"WEB","clientVersion":"2.20260708.00.00"' ;;
  *) echo "unknown client $client" >&2; exit 64 ;;
esac

body="{\"context\":{\"client\":{$ctx,\"userAgent\":\"$ua\",\"hl\":\"en\"}},\"videoId\":\"$id\",\"playbackContext\":{\"contentPlaybackContext\":{\"html5Preference\":\"HTML5_PREF_WANTS\"}},\"contentCheckOk\":true,\"racyCheckOk\":true}"

stamp="$(date +%H%M%S)"
out="$out_dir/$client-$id-$stamp.json"
headers=(-H 'Content-Type: application/json' -H "User-Agent: $ua" -H "X-YouTube-Client-Name: $name_id"
         -H "X-YouTube-Client-Version: $version" -H 'Origin: https://www.youtube.com' -H 'Accept-Language: en-US,en')
[ -n "$visitor" ] && headers+=(-H "X-Goog-Visitor-Id: $visitor")

curl -sS --compressed -o "$out" "${headers[@]}" --data-binary "$body" \
  -w "client=$client id=$id http=%{http_code} bytes=%{size_download} dns=%{time_namelookup} connect=%{time_connect} tls=%{time_appconnect} ttfb=%{time_starttransfer} total=%{time_total} file=$out\n" \
  'https://www.youtube.com/youtubei/v1/player?prettyPrint=false'
