import XCTest

final class PlaybackRulesTests: XCTestCase {
    func testEndedWhenPausedWithinAThirdOfASecondOfTheEnd() {
        XCTAssertTrue(PlaybackRules.hasEnded(currentTime: 99.8, duration: 100, isPlaying: false))
        XCTAssertTrue(PlaybackRules.hasEnded(currentTime: 100, duration: 100, isPlaying: false))
    }

    func testNotEndedWhilePlayingOrFarFromTheEndOrWithoutDuration() {
        XCTAssertFalse(PlaybackRules.hasEnded(currentTime: 99.9, duration: 100, isPlaying: true))
        XCTAssertFalse(PlaybackRules.hasEnded(currentTime: 99.0, duration: 100, isPlaying: false))
        XCTAssertFalse(PlaybackRules.hasEnded(currentTime: 0, duration: 0, isPlaying: false))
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
}
