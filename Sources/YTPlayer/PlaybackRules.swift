import Foundation

enum PlaybackRules {
    /// A restart in another player resumes where the old one was, except at the end, where it starts over.
    static func resumeTime(currentTime: Double, duration: Double, fallback: Double) -> Double {
        duration > 0 && duration - currentTime < 1 ? fallback : currentTime
    }

    /// True within a quarter second of a known duration, for players whose own item duration can't be trusted.
    static func reachedEnd(time: Double, duration: Double) -> Bool {
        duration > 0 && time >= duration - 0.25
    }

    /// 403 is YouTube refusing a stream URL that expired or was requested too early.
    static func playbackMessage(domain: String, code: Int, httpStatus: Int?) -> String {
        if httpStatus == 403 || (domain == "CoreMediaErrorDomain" && code == -12660) {
            return "YouTube refused the stream; try again."
        }
        if domain == NSURLErrorDomain { return "Network error while playing." }
        return "Playback failed (\(domain) \(code))."
    }

    /// `kind` is the name of a `YouTubeKitError` case; nil for any other error.
    static func extractMessage(kind: String?, isNetworkError: Bool) -> String {
        switch kind {
        case "videoUnavailable": "Video unavailable."
        case "videoAgeRestricted": "Age-restricted videos can't play in the native player."
        case "videoPrivate": "This video is private."
        case "membersOnly": "This video is for channel members only."
        case "videoRegionBlocked": "This video is blocked in your region."
        case "liveStreamError": "This live stream can't play in the native player."
        default: isNetworkError ? "Network error while loading the video." : "Couldn't read this video's streams (YouTube may have changed)."
        }
    }

    enum FetchRecovery: Equatable {
        case retry(after: Duration)
        case refresh
        case fail
    }

    /// What a re-fetch of a dropped chunk does after a failed reply. `status` 0 is no HTTP reply, which a 5xx reply is treated like; `failures` counts this fetch's earlier ones; `staleAddress` says the address it used was replaced meanwhile; `sinceRefresh` is how long ago the address was last re-read (nil: never). A 403 is an expired address; the floor keeps a stream that refuses even a fresh address from re-reading the video page again and again.
    static func fetchRecovery(status: Int, failures: Int, staleAddress: Bool, sinceRefresh: Duration?) -> FetchRecovery {
        guard failures < 3 else { return .fail }
        if staleAddress { return .retry(after: .zero) }
        switch status {
        case 0, 500...599: return .retry(after: .seconds(1 << failures))
        case 403: return sinceRefresh.map { $0 < .seconds(600) } == true ? .fail : .refresh
        default: return .fail
        }
    }
}
