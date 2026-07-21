import XCTest
@testable import SafetyCore

final class MediaTimestampFormatterTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
        return calendar
    }

    func testFormatsOrdinaryDateWithCalendarDateAndTime() throws {
        let now = try XCTUnwrap(calendar.date(from: DateComponents(
            year: 2026, month: 7, day: 21, hour: 18
        )))
        let date = try XCTUnwrap(calendar.date(from: DateComponents(
            year: 2026, month: 7, day: 10, hour: 15, minute: 20
        )))

        XCTAssertEqual(
            MediaTimestampFormatter.string(for: date, relativeTo: now, calendar: calendar),
            "2026/07/10 15:20"
        )
    }

    func testUsesYesterdayAndDayBeforeYesterdayLabels() throws {
        let now = try XCTUnwrap(calendar.date(from: DateComponents(
            year: 2026, month: 7, day: 21, hour: 18
        )))
        let yesterday = try XCTUnwrap(calendar.date(from: DateComponents(
            year: 2026, month: 7, day: 20, hour: 9, minute: 8
        )))
        let dayBefore = try XCTUnwrap(calendar.date(from: DateComponents(
            year: 2026, month: 7, day: 19, hour: 23, minute: 59
        )))

        XCTAssertEqual(
            MediaTimestampFormatter.string(for: yesterday, relativeTo: now, calendar: calendar),
            "昨天 09:08"
        )
        XCTAssertEqual(
            MediaTimestampFormatter.string(for: dayBefore, relativeTo: now, calendar: calendar),
            "前天 23:59"
        )
    }
}
