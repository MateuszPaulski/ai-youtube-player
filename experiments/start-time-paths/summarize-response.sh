#!/bin/bash
# Offline summary of a saved `player` response; prints no signed URL, only its shape.
# usage: summarize-response.sh <response.json>...
set -euo pipefail
for f in "$@"; do
  echo "== $(basename "$f")"
  jq -r '
    def qs: (split("?")[1] // "") | split("&") | map(split("=") | {(.[0]): (.[1] // "")}) | add // {};
    def shape(u): (u | qs) as $q
      | "host=\(u | split("/")[2] | sub("^rr[0-9]+---"; "rrN---")) c=\($q.c // "-") n=\(if $q.n then "present(\($q.n | length))" else "absent" end) pot=\(if $q.pot then "present" else "absent" end) sig=\(if ($q.sig // $q.lsig) then "present" else "absent" end) ratebypass=\($q.ratebypass // "-") expire_in=\((($q.expire // "0") | tonumber) - now | floor)s";
    "playability: \(.playabilityStatus.status // "-") reason=\(.playabilityStatus.reason // "-")",
    "videoId: \(.videoDetails.videoId // "-") len=\(.videoDetails.lengthSeconds // "-")s live=\(.videoDetails.isLive // false)",
    "streamingData keys: \((.streamingData // {}) | keys | join(","))",
    "expiresInSeconds: \(.streamingData.expiresInSeconds // "-")",
    "hlsManifestUrl: \(if .streamingData.hlsManifestUrl then "present host=\(.streamingData.hlsManifestUrl | split("/")[2]) n_in_path=\(.streamingData.hlsManifestUrl | test("/n/")) kind=\(.streamingData.hlsManifestUrl | split("/")[5]) path_keys=\([.streamingData.hlsManifestUrl | split("/")[6:] | to_entries[] | select(.key % 2 == 0) | .value] | join(","))" else "ABSENT" end)",
    "serverAbrStreamingUrl: \(if .streamingData.serverAbrStreamingUrl then "present" else "absent" end)",
    "formats(muxed): \([(.streamingData.formats // [])[] | "\(.itag):\(if .url then "url" elif .signatureCipher then "cipher" else "none" end)"] | join(" "))",
    "adaptive: \([(.streamingData.adaptiveFormats // [])[] | "\(.itag):\(if .url then "url" elif .signatureCipher then "cipher" else "none" end)"] | join(" "))",
    ((.streamingData.adaptiveFormats // [])[] | select(.itag == 140 or .itag == 251 or .itag == 137 or .itag == 299)
      | "itag \(.itag): mime=\(.mimeType) bitrate=\(.bitrate) len=\(.contentLength // "-") audioTrack=\(.audioTrack.displayName // "-") drm=\(.drmFamilies // [] | join(",")) " + (if .url then shape(.url) elif .signatureCipher then "SIGNATURE-CIPHER" else "NO-URL" end)),
    "ads: adPlacements=\((.adPlacements // []) | length) adSlots=\((.adSlots // []) | length) startKinds=\([(.adPlacements // [])[] | .adPlacementRenderer.config.adPlacementConfig.kind] | join(","))",
    "poToken hints: \([paths(scalars) as $p | select(($p | map(tostring) | join(".")) | test("poToken|PoToken|pot"; "i")) | $p | map(tostring) | join(".")] | unique | .[0:5] | join(" | "))",
    "responseContext.visitorData: \(if .responseContext.visitorData then "present" else "absent" end)"
  ' "$f"
done
