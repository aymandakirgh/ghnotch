@testable import gh_notch
import XCTest

final class MotionClockTests: XCTestCase {

    func testWithoutTheFlagTimeRunsAtRealSpeed() {
        XCTAssertEqual(MotionClock.scale, 1)
        let real = Date(timeIntervalSinceReferenceDate: 1234)
        XCTAssertEqual(MotionClock.date(real), real)
        XCTAssertEqual(MotionClock.wall(2), 2)
    }

    #if DEBUG
    func testTheFlagIsParsedAndBadValuesFallBackToOne() {
        XCTAssertEqual(MotionClock.parseScale(["app", "--time-scale", "0.25"]), 0.25)
        XCTAssertEqual(MotionClock.parseScale(["app"]), 1)
        XCTAssertEqual(MotionClock.parseScale(["app", "--time-scale"]), 1)
        XCTAssertEqual(MotionClock.parseScale(["app", "--time-scale", "0"]), 1)
        XCTAssertEqual(MotionClock.parseScale(["app", "--time-scale", "2"]), 1)
        XCTAssertEqual(MotionClock.parseScale(["app", "--time-scale", "fast"]), 1)
    }
    #endif
}
