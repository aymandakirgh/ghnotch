import XCTest
@testable import gh_notch

@MainActor
final class ClockModelTests: XCTestCase {

    func testNowReflectsInjectedClock() {
        let fixed = Date(timeIntervalSince1970: 0)
        let model = ClockModel(clock: { fixed })
        XCTAssertEqual(model.now, fixed)
    }

    func testTimeAndDateTextAreNonEmpty() {
        let fixed = Date(timeIntervalSince1970: 1_700_000_000)
        let model = ClockModel(clock: { fixed })
        XCTAssertFalse(model.timeText.isEmpty)
        XCTAssertFalse(model.dateText.isEmpty)
    }

    // MARK: - 12 / 24 hour clock

    private func time(_ locale: String) -> String {
        // The model's template, under an explicit locale: 12:59 on a Thursday afternoon (UTC).
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: locale)
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.setLocalizedDateFormatFromTemplate("jmm")
        let midnight = 1_790_000_000 - 1_790_000_000 % 86_400
        let noon = TimeInterval(midnight + 43_200)
        return formatter.string(from: Date(timeIntervalSince1970: noon + 59 * 60))
    }

    func testTimeTemplateFollowsTheTwelveOrTwentyFourHourSetting() {
        XCTAssertTrue(time("en_US@hours=h12").contains("PM"), time("en_US@hours=h12"))
        XCTAssertEqual(time("en_US@hours=h23"), "12:59")
    }

    func testSplitPullsTheDayPeriodOutOfTheDigits() {
        let after = ClockModel.split("7:26\u{202F}PM", periodSymbols: ["AM", "PM"])
        XCTAssertEqual(after, ClockModel.TimeParts(leading: "7:26", period: "PM", trailing: ""))
        XCTAssertFalse(after.periodFirst)

        let before = ClockModel.split("午後7:26", periodSymbols: ["午前", "午後"])
        XCTAssertEqual(before, ClockModel.TimeParts(leading: "", period: "午後", trailing: "7:26"))
        XCTAssertTrue(before.periodFirst)

        let plain = ClockModel.split("19:26", periodSymbols: ["AM", "PM"])
        XCTAssertEqual(plain, ClockModel.TimeParts(leading: "19:26", period: nil, trailing: ""))
    }
}
