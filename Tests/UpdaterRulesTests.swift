import XCTest

final class UpdaterRulesTests: XCTestCase {
    private let feed = "https://github.com/MateuszPaulski/ai-youtube-player/releases/latest/download/appcast.xml"

    func testDecideStartsOnlyWithAFeedOutsideSmokeRuns() {
        XCTAssertEqual(UpdaterRules.decide(smokeTest: false, feedURL: feed), .start)
        XCTAssertEqual(UpdaterRules.decide(smokeTest: true, feedURL: feed), .skip(reason: "smoke"))
        XCTAssertEqual(UpdaterRules.decide(smokeTest: true, feedURL: nil), .skip(reason: "smoke"))
        for blank: Any? in [nil, "", "  \n", 42] { XCTAssertEqual(UpdaterRules.decide(smokeTest: false, feedURL: blank), .skip(reason: "nofeed")) }
        XCTAssertEqual(UpdaterRules.skipLine("nofeed"), "updater skipped reason=nofeed")
    }

    func testCycleLineNamesNoUpdateCancelAndFailures() {
        XCTAssertEqual(UpdaterRules.cycleLine(nil), "update check done")
        XCTAssertEqual(UpdaterRules.cycleLine(NSError(domain: "SUSparkleErrorDomain", code: 1001)), "update none")
        XCTAssertEqual(UpdaterRules.cycleLine(NSError(domain: "SUSparkleErrorDomain", code: 4007)), "update cancelled")
        XCTAssertEqual(UpdaterRules.cycleLine(NSError(domain: "SUSparkleErrorDomain", code: 1000)), "update failed error=SUSparkleErrorDomain:1000")
        XCTAssertEqual(UpdaterRules.cycleLine(NSError(domain: NSURLErrorDomain, code: 1001)), "update failed error=NSURLErrorDomain:1001")
        let offline = NSError(domain: NSURLErrorDomain, code: -1009)
        XCTAssertEqual(UpdaterRules.cycleLine(NSError(domain: "SUSparkleErrorDomain", code: 2001, userInfo: [NSUnderlyingErrorKey: offline])),
                       "update failed error=SUSparkleErrorDomain:2001 underlying=NSURLErrorDomain:-1009")
    }

    func testCycleLineNamesTheDeepestUnderlyingError() {
        let offline = NSError(domain: NSURLErrorDomain, code: -1009)
        let inner = NSError(domain: "SUSparkleErrorDomain", code: 2001, userInfo: [NSUnderlyingErrorKey: offline])
        let outer = NSError(domain: "SUSparkleErrorDomain", code: 2001, userInfo: [NSUnderlyingErrorKey: inner])
        XCTAssertEqual(UpdaterRules.cycleLine(outer), "update failed error=SUSparkleErrorDomain:2001 underlying=NSURLErrorDomain:-1009")
    }

    func testCycleLineStopsAtTheDepthCapInLevels() {
        var error = NSError(domain: "End", code: 0)
        for level in 1...20 { error = NSError(domain: "Level", code: level, userInfo: [NSUnderlyingErrorKey: error]) }
        XCTAssertEqual(UpdaterRules.cycleLine(error), "update failed error=Level:20 underlying=Level:12")
    }

    func testStartFailedLineCarriesTheReason() {
        let error = NSError(domain: "SUSparkleErrorDomain", code: 5, userInfo: [NSLocalizedDescriptionKey: "bad key"])
        XCTAssertEqual(UpdaterRules.startFailedLine(error), "updater start failed error=SUSparkleErrorDomain:5 bad key")
    }

    func testWindowFloatsOnlyWhileNoSparkleWindowShows() {
        XCTAssertTrue(UpdaterRules.windowFloats(alwaysOnTop: true, sparkleWindowShown: false))
        XCTAssertFalse(UpdaterRules.windowFloats(alwaysOnTop: true, sparkleWindowShown: true))
        XCTAssertFalse(UpdaterRules.windowFloats(alwaysOnTop: false, sparkleWindowShown: false))
    }
}
