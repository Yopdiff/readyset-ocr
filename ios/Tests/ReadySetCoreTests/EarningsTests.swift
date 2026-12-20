import XCTest
@testable import ReadySetCore

/// Pay and hours as the Dashboard shows them: unpaid breaks, wage changes, night shifts, week boundaries
final class EarningsTests: XCTestCase {
    func calendar(firstWeekday: Int) -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Edmonton")!
        c.firstWeekday = firstWeekday
        return c
    }
    
    func place(cents: Int?, since: Date = at(2026, 1, 1), breakRule: BreakRule = BreakRule()) -> Workplace {
        Workplace(name: "A", wages: cents.map { [WageRate(cents: $0, startsOn: since)] } ?? [], breakRule: breakRule)
    }
    
    func work(_ place: Workplace, _ start: Date, hours: Int = 8, minutes: Int = 0) -> Shift {
        Shift(workplace: place, start: start, end: start.addingTimeInterval(TimeInterval(hours * 3600 + minutes * 60)))
    }
    
    func testUnpaidBreakIsTakenOffOnlyFromLongEnoughShifts() {
        let rule = BreakRule(minutes: 30, isPaid: false, minShiftMinutes: 300)
        let a = place(cents: 1750, breakRule: rule)
        XCTAssertEqual(Earnings.paidMinutes(for: work(a, at(2026, 12, 21, 9), hours: 8)), 450)
        XCTAssertEqual(Earnings.paidMinutes(for: work(a, at(2026, 12, 21, 9), hours: 5)), 270, "exactly the minimum length counts")
        XCTAssertEqual(Earnings.paidMinutes(for: work(a, at(2026, 12, 21, 9), hours: 4, minutes: 54)), 294, "too short for a break")
    }
    
    func testPaidBreakAndNoBreakKeepEveryMinute() {
        let paid = place(cents: 1500, breakRule: BreakRule(minutes: 30, isPaid: true, minShiftMinutes: 0))
        XCTAssertEqual(Earnings.paidMinutes(for: work(paid, at(2026, 12, 21, 9))), 480)
        XCTAssertEqual(Earnings.paidMinutes(for: work(place(cents: 1500), at(2026, 12, 21, 9))), 480)
    }
    
    func testAnUnpaidBreakLongerThanTheShiftNeverGoesBelowZero() {
        let a = place(cents: 1500, breakRule: BreakRule(minutes: 90, isPaid: false, minShiftMinutes: 0))
        XCTAssertEqual(Earnings.paidMinutes(for: work(a, at(2026, 12, 21, 9), hours: 1)), 0)
        XCTAssertEqual(Earnings.cents(for: work(a, at(2026, 12, 21, 9), hours: 1)), 0)
    }
    
    func testPayIsRoundedToTheNearestCent() {
        // $17.50/h for 20 minutes = 583.33 cents; for 40 minutes = 1166.67 cents
        let a = place(cents: 1750)
        XCTAssertEqual(Earnings.cents(for: work(a, at(2026, 12, 21, 9), hours: 0, minutes: 20)), 583)
        XCTAssertEqual(Earnings.cents(for: work(a, at(2026, 12, 21, 9), hours: 0, minutes: 40)), 1167)
        XCTAssertEqual(Earnings.cents(for: work(a, at(2026, 12, 21, 9), hours: 8)), 14000)
    }
    
    func testNoWageMeansNoAmountButTheHoursStillCount() {
        let a = place(cents: nil)
        XCTAssertNil(Earnings.cents(for: work(a, at(2026, 12, 21, 9))))
        let summary = Earnings.summary(shifts: [work(a, at(2026, 12, 21, 9))], period: .week,
                                       now: at(2026, 12, 22), calendar: calendar(firstWeekday: 1))
        XCTAssertEqual(summary.totalCents, 0)
        XCTAssertEqual(summary.paidMinutes, 480)
        XCTAssertEqual(summary.workplacesWithoutWage.map(\.name), ["A"])
        XCTAssertTrue(summary.byWorkplace.isEmpty)
    }
    
    func testAShiftUsesTheWageThatAppliedOnItsFirstDay() {
        var a = place(cents: 1500, since: at(2026, 1, 1))
        a.wages.append(WageRate(cents: 1800, startsOn: at(2026, 12, 22)))
        XCTAssertEqual(Earnings.cents(for: work(a, at(2026, 12, 21, 22), hours: 1)), 1500, "the day before the raise")
        XCTAssertEqual(Earnings.cents(for: work(a, at(2026, 12, 22, 0, 30), hours: 1)), 1800, "raise starts at midnight")
        // a night shift that starts before the raise and ends after it keeps the old wage
        XCTAssertEqual(Earnings.cents(for: work(a, at(2026, 12, 21, 22), hours: 8)), 12000)
    }
    
    func testANightShiftBelongsToTheDayItStartedOn() {
        let cal = calendar(firstWeekday: 1)
        // Sunday 10 PM to Monday 6 AM, week starts on Sunday: in the week of Dec 20, not Dec 27
        let a = place(cents: 1000)
        let sunday = work(a, at(2026, 12, 27, 22, calendar: cal), hours: 8)
        let thisWeek = Earnings.summary(shifts: [sunday], period: .week, containing: at(2026, 12, 28, calendar: cal),
                                        now: at(2026, 12, 30, calendar: cal), calendar: cal)
        XCTAssertEqual(thisWeek.shiftCount, 1, "Sunday starts the week of Dec 27")
        let before = Earnings.summary(shifts: [sunday], period: .week, containing: at(2026, 12, 23, calendar: cal),
                                      now: at(2026, 12, 30, calendar: cal), calendar: cal)
        XCTAssertEqual(before.shiftCount, 0)
    }
    
    func testTheSameSundayShiftIsInTheWeekBeforeWhenWeeksStartOnMonday() {
        let a = place(cents: 1000)
        let sunday = work(a, at(2026, 12, 27, 9), hours: 8)
        let now = at(2026, 12, 30)
        for (firstWeekday, expectedInWeekOfDec28) in [(1, true), (2, false)] {
            let cal = calendar(firstWeekday: firstWeekday)
            let week = Earnings.summary(shifts: [sunday], period: .week, containing: at(2026, 12, 29, calendar: cal),
                                        now: now, calendar: cal)
            XCTAssertEqual(week.shiftCount, expectedInWeekOfDec28 ? 1 : 0)
            XCTAssertEqual(week.interval.start, firstWeekday == 1 ? at(2026, 12, 27, calendar: cal) : at(2026, 12, 28, calendar: cal))
        }
    }
    
    func testEndedShiftsAreEarnedAndLaterOnesAreScheduled() {
        let cal = calendar(firstWeekday: 1)
        let a = place(cents: 2000)
        let done = work(a, at(2026, 12, 21, 9, calendar: cal), hours: 4)
        let running = work(a, at(2026, 12, 22, 9, calendar: cal), hours: 4)
        let later = work(a, at(2026, 12, 23, 9, calendar: cal), hours: 4)
        let summary = Earnings.summary(shifts: [done, running, later], period: .week,
                                       containing: at(2026, 12, 22, calendar: cal),
                                       now: at(2026, 12, 22, 11, calendar: cal), calendar: cal)
        XCTAssertEqual(summary.earnedCents, 8000)
        XCTAssertEqual(summary.scheduledCents, 16000, "a shift still in progress is not earned yet")
        XCTAssertEqual(summary.totalCents, 24000)
        XCTAssertEqual(summary.paidMinutes, 720)
        XCTAssertEqual(summary.byWorkplace.first?.cents, 24000)
        XCTAssertEqual(summary.bars.count, 7)
    }
    
    func testMonthAndYearBarsFollowTheCalendar() {
        let cal = calendar(firstWeekday: 1)
        let feb = Earnings.summary(shifts: [], period: .month, containing: at(2028, 2, 10, calendar: cal),
                                   now: at(2028, 2, 10, calendar: cal), calendar: cal)
        XCTAssertEqual(feb.bars.count, 29, "2028 is a leap year")
        let year = Earnings.summary(shifts: [], period: .year, containing: at(2026, 6, 1, calendar: cal),
                                    now: at(2026, 6, 1, calendar: cal), calendar: cal)
        XCTAssertEqual(year.bars.count, 12)
    }
}
