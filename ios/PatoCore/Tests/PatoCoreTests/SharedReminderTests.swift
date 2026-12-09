import Foundation
import XCTest
@testable import PatoCore

final class SharedReminderTests: XCTestCase {
    func testCompletedOneTimePlanDoesNotScheduleAnyAlert() throws {
        let now = try date("2026-12-09T12:00:00Z")
        let plan = try date("2026-12-10T20:00:00Z")
        var reminder = SharedReminder(title: "Cita", date: plan)
        XCTAssertEqual(reminder.alertDate(for: .hourBefore, asOf: now), plan.addingTimeInterval(-3600))
        reminder.completedOccurrence = plan
        XCTAssertNil(reminder.occurrence(asOf: now))
        XCTAssertNil(reminder.alertDate(for: .hourBefore, asOf: now))
    }

    func testAnnualPlanKeepsTheTimeAndSchedulesAcrossTheYearBoundary() throws {
        let base = try date("2026-01-01T23:00:00Z")
        let now = try date("2026-12-30T00:00:00Z")
        var reminder = SharedReminder(title: "Aniversario", date: base, repeatsYearly: true,
                                      timeZoneID: "America/Santo_Domingo")
        XCTAssertEqual(reminder.occurrence(asOf: now), try date("2027-01-01T23:00:00Z"))
        XCTAssertEqual(reminder.alertDate(for: .dayBefore, asOf: now), try date("2026-12-31T23:00:00Z"))
        reminder.completedOccurrence = try date("2027-01-01T23:00:00Z")
        XCTAssertEqual(reminder.occurrence(asOf: now), try date("2028-01-01T23:00:00Z"))
    }

    func testDayBeforeUsesThePlansLocalTimeAcrossDaylightSaving() throws {
        let event = try date("2026-03-08T14:00:00Z")
        let reminder = SharedReminder(title: "Brunch", date: event, timeZoneID: "America/New_York")
        let now = try date("2026-03-07T00:00:00Z")
        XCTAssertEqual(reminder.alertDate(for: .dayBefore, asOf: now), try date("2026-03-07T15:00:00Z"))
        XCTAssertNil(reminder.alertDate(for: .off, asOf: now))
    }

    private func date(_ value: String) throws -> Date {
        try XCTUnwrap(ISO8601DateFormatter().date(from: value))
    }
}
