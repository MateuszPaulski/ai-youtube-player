import XCTest

final class PlaybackRulesTests: XCTestCase {
    func testResumeKeepsTheOldPositionExceptNearTheEnd() {
        XCTAssertEqual(PlaybackRules.resumeTime(currentTime: 42.5, duration: 100, fallback: 7), 42.5)
        XCTAssertEqual(PlaybackRules.resumeTime(currentTime: 42.5, duration: 0, fallback: 7), 42.5)
        XCTAssertEqual(PlaybackRules.resumeTime(currentTime: 99.5, duration: 100, fallback: 7), 7)
        XCTAssertEqual(PlaybackRules.resumeTime(currentTime: 100, duration: 100, fallback: 7), 7)
        XCTAssertEqual(PlaybackRules.resumeTime(currentTime: 98.9, duration: 100, fallback: 7), 98.9)
    }

    func testPlaybackMessages() {
        XCTAssertEqual(PlaybackRules.playbackMessage(domain: "CoreMediaErrorDomain", code: -12660, httpStatus: nil), "YouTube refused the stream; try again.")
        XCTAssertEqual(PlaybackRules.playbackMessage(domain: "AVFoundationErrorDomain", code: -11800, httpStatus: 403), "YouTube refused the stream; try again.")
        XCTAssertEqual(PlaybackRules.playbackMessage(domain: NSURLErrorDomain, code: -1009, httpStatus: nil), "Network error while playing.")
        XCTAssertEqual(PlaybackRules.playbackMessage(domain: "AVFoundationErrorDomain", code: -11800, httpStatus: nil), "Playback failed (AVFoundationErrorDomain -11800).")
    }

    func testExtractMessages() {
        XCTAssertEqual(PlaybackRules.extractMessage(kind: "videoUnavailable", isNetworkError: false), "Video unavailable.")
        XCTAssertEqual(PlaybackRules.extractMessage(kind: "videoAgeRestricted", isNetworkError: false), "Age-restricted videos can't play in the native player.")
        XCTAssertEqual(PlaybackRules.extractMessage(kind: nil, isNetworkError: true), "Network error while loading the video.")
        XCTAssertEqual(PlaybackRules.extractMessage(kind: "extractError", isNetworkError: false), "Couldn't read this video's streams (YouTube may have changed).")
        let known = ["videoUnavailable", "videoAgeRestricted", "videoPrivate", "membersOnly", "videoRegionBlocked", "liveStreamError"]
        XCTAssertEqual(Set(known.map { PlaybackRules.extractMessage(kind: $0, isNetworkError: false) }).count, known.count)
    }

    func testReachedEnd() {
        XCTAssertFalse(PlaybackRules.reachedEnd(time: 5, duration: 0))
        XCTAssertTrue(PlaybackRules.reachedEnd(time: 99.8, duration: 100))
        XCTAssertFalse(PlaybackRules.reachedEnd(time: 99, duration: 100))
    }

    func testANoReplyOrAServerErrorIsTriedAgainAfterGrowingPauses() {
        for status in [0, 500, 503] {
            XCTAssertEqual(PlaybackRules.fetchRecovery(status: status, failures: 0, staleAddress: false, sinceRefresh: nil), .retry(after: .seconds(1)), "\(status)")
            XCTAssertEqual(PlaybackRules.fetchRecovery(status: status, failures: 1, staleAddress: false, sinceRefresh: nil), .retry(after: .seconds(2)), "\(status)")
            XCTAssertEqual(PlaybackRules.fetchRecovery(status: status, failures: 2, staleAddress: false, sinceRefresh: nil), .retry(after: .seconds(4)), "\(status)")
            XCTAssertEqual(PlaybackRules.fetchRecovery(status: status, failures: 3, staleAddress: false, sinceRefresh: nil), .fail, "\(status)")
        }
    }

    func testARefusedAddressIsReadAgainAtMostOnceInTenMinutes() {
        XCTAssertEqual(PlaybackRules.fetchRecovery(status: 403, failures: 0, staleAddress: false, sinceRefresh: nil), .refresh)
        XCTAssertEqual(PlaybackRules.fetchRecovery(status: 403, failures: 0, staleAddress: false, sinceRefresh: .seconds(600)), .refresh)
        XCTAssertEqual(PlaybackRules.fetchRecovery(status: 403, failures: 0, staleAddress: false, sinceRefresh: .seconds(599)), .fail)
        XCTAssertEqual(PlaybackRules.fetchRecovery(status: 403, failures: 3, staleAddress: false, sinceRefresh: nil), .fail)
    }

    func testAFetchThatUsedAReplacedAddressTriesAgainAtOnce() {
        XCTAssertEqual(PlaybackRules.fetchRecovery(status: 403, failures: 1, staleAddress: true, sinceRefresh: .seconds(1)), .retry(after: .zero))
        XCTAssertEqual(PlaybackRules.fetchRecovery(status: 0, failures: 0, staleAddress: true, sinceRefresh: nil), .retry(after: .zero))
        XCTAssertEqual(PlaybackRules.fetchRecovery(status: 403, failures: 3, staleAddress: true, sinceRefresh: nil), .fail)
    }

    func testOtherRepliesFailAtOnce() {
        for status in [206, 404, 416] {
            XCTAssertEqual(PlaybackRules.fetchRecovery(status: status, failures: 0, staleAddress: false, sinceRefresh: nil), .fail, "\(status)")
        }
    }
}
