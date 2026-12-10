import XCTest
@testable import ReadySetCore

final class ReminderPlannerTests: XCTestCase {
    let now = at(2026, 10, 20, 12)
    
    func testSoonestFirstWithoutPassedOrTurnedOffOnes() {
        var settings = AlarmSettings()
        settings.reminderMinutesBefore = [60, 720]
        let soon = shift(at(2026, 10, 20, 18))                // 12 h before has passed, 1 h before hasn't
        let tomorrow = shift(at(2026, 10, 21, 18))
        let off = shift(at(2026, 10, 21, 9), remindersOff: true)
        let plan = ReminderPlanner.plan(shifts: [tomorrow, off, soon], settings: settings, now: now)
        XCTAssertEqual(plan.map(\.fireDate), [at(2026, 10, 20, 17), at(2026, 10, 21, 6), at(2026, 10, 21, 17)])
        settings.remindersEnabled = false
        XCTAssertTrue(ReminderPlanner.plan(shifts: [tomorrow], settings: settings, now: now).isEmpty)
    }
    
    func testStaysUnderTheSystemLimitWithUniqueIDs() {
        var settings = AlarmSettings()
        settings.reminderMinutesBefore = [60, 60, 120, 720]   // a repeated time must not be sent twice
        let many = (1...40).map { shift(now.addingTimeInterval(Double($0) * 86_400)) }
        let plan = ReminderPlanner.plan(shifts: many, settings: settings, now: now)
        XCTAssertEqual(plan.count, ReminderPlanner.maxPending - 1)
        XCTAssertEqual(Set(plan.map(\.id)).count, plan.count)
    }
    
    func testOpenTheAppNoticeOnlyWhenAlarmsAreNeededBeyondTwoWeeks() {
        let near = shift(at(2026, 10, 25, 9)), far = shift(at(2026, 11, 10, 9))
        let farOff = shift(at(2026, 11, 10, 9), alarmOff: true)
        XCTAssertNil(ReminderPlanner.keepAliveFireDate(shifts: [near, farOff], settings: AlarmSettings(), now: now))
        XCTAssertEqual(ReminderPlanner.keepAliveFireDate(shifts: [near, far], settings: AlarmSettings(), now: now),
                       at(2026, 11, 1, 19))
    }
}

final class CalendarMathTests: XCTestCase {
    var calgary: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Edmonton")!
        c.firstWeekday = 1
        return c
    }()
    
    func testEndAtOrBeforeStartIsTheNextDay() {
        let start = at(2026, 10, 30, 18, calendar: calgary)
        func end(_ h: Int) -> Date { CalendarMath.shiftEnd(start: start, endTime: at(2026, 1, 1, h, calendar: calgary), calendar: calgary) }
        XCTAssertEqual(end(22), at(2026, 10, 30, 22, calendar: calgary))
        XCTAssertEqual(end(0), at(2026, 10, 31, 0, calendar: calgary))
        XCTAssertEqual(end(18), at(2026, 10, 31, 18, calendar: calgary))
    }
    
    func testOvernightShiftAcrossTheClockChangeEndsAtTheWrittenTime() {
        // Clocks go back at 2 AM on Nov 1, 2026: 22:00 to 06:00 lasts 9 hours
        let start = at(2026, 10, 31, 22, calendar: calgary)
        let end = CalendarMath.shiftEnd(start: start, endTime: at(2026, 1, 1, 6, calendar: calgary), calendar: calgary)
        XCTAssertEqual(end, at(2026, 11, 1, 6, calendar: calgary))
        XCTAssertEqual(end.timeIntervalSince(start), 9 * 3600)
    }
    
    func testMonthGridStartsOnTheRightWeekday() {
        let grid = CalendarMath.monthGrid(for: at(2026, 10, 15, calendar: calgary), calendar: calgary)
        XCTAssertEqual(grid.prefix { $0.date == nil }.count, 4)       // Oct 1, 2026 is a Thursday
        XCTAssertEqual(grid.compactMap(\.date).count, 31)
    }
    
    func testSameClockTimeIgnoresTheDate() {
        XCTAssertTrue(CalendarMath.isSameClockTime(at(2026, 1, 1, 9), at(2026, 5, 5, 9)))
        XCTAssertFalse(CalendarMath.isSameClockTime(at(2026, 1, 1, 9), at(2026, 1, 1, 9, 1)))
    }
}

final class NameMatchingTests: XCTestCase {
    func testPicksTheUserNotTheLookAlike() {
        func score(_ label: String) -> Double { NameMatching.score(label: label, against: ["Jamie Park"]) }
        XCTAssertEqual(score("Jamie Park"), 1)
        XCTAssertGreaterThan(score("J. Park"), score("J. Parks"))
        XCTAssertGreaterThanOrEqual(score("Park, J."), NameMatching.threshold)
        XCTAssertLessThan(score("Jamie Lee"), NameMatching.threshold)
    }
}

final class AlarmSettingsTests: XCTestCase {
    func testOlderOrUnknownSavedSettingsKeepTheAlarmTime() throws {
        let json = #"{"wakeUpMinutesBefore": 45, "sound": "a sound that was removed"}"#
        let settings = try JSONDecoder().decode(AlarmSettings.self, from: Data(json.utf8))
        XCTAssertEqual(settings.wakeUpMinutesBefore, 45)
        XCTAssertEqual(settings.sound, .standard)
        XCTAssertEqual(settings.reminderMinutesBefore, [720])
    }
    
    func testRoundTrip() throws {
        var settings = AlarmSettings()
        settings.wakeUpMinutesBefore = 75
        settings.remindersEnabled = false
        settings.reminderMinutesBefore = [30, 60]
        XCTAssertEqual(try JSONDecoder().decode(AlarmSettings.self, from: JSONEncoder().encode(settings)), settings)
    }
}
