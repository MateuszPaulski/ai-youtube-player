import XCTest

final class TimeFormatTests: XCTestCase {
    func testMinutesAndSeconds() {
        XCTAssertEqual(TimeFormat.string(0), "0:00")
        XCTAssertEqual(TimeFormat.string(5), "0:05")
        XCTAssertEqual(TimeFormat.string(59.9), "0:59")
        XCTAssertEqual(TimeFormat.string(61), "1:01")
        XCTAssertEqual(TimeFormat.string(3599), "59:59")
    }

    func testHoursFromOneHour() {
        XCTAssertEqual(TimeFormat.string(3600), "1:00:00")
        XCTAssertEqual(TimeFormat.string(3661), "1:01:01")
        XCTAssertEqual(TimeFormat.string(36000), "10:00:00")
    }

    func testUnknownValues() {
        XCTAssertEqual(TimeFormat.string(.nan), "--:--")
        XCTAssertEqual(TimeFormat.string(.infinity), "--:--")
        XCTAssertEqual(TimeFormat.string(-1), "--:--")
    }
}
