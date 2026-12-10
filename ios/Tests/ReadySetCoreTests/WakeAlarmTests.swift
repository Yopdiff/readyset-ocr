import XCTest
@testable import ReadySetCore

final class WakeAlarmPlannerTests: XCTestCase {
    let settings = AlarmSettings()               // 120 minutes before
    let now = at(2026, 10, 20, 12)
    
    func wake(_ s: Shift, among others: [Shift]) -> Date? {
        WakeAlarmPlanner.wakeUpTime(for: s, among: others, settings: settings, now: now)
    }
    
    func testAlarmRingsTheChosenTimeBeforeTheShift() {
        let s = shift(at(2026, 10, 21, 6))
        XCTAssertEqual(wake(s, among: [s]), at(2026, 10, 21, 4))
    }
    
    func testShortSleepBetweenShiftsStillGetsAnAlarm() {
        let late = shift(at(2026, 10, 20, 15), hours: 8)      // ends 23:00
        let early = shift(at(2026, 10, 21, 4))                // wake 02:00
        XCTAssertEqual(wake(early, among: [late, early]), at(2026, 10, 21, 2))
    }
    
    func testSkippedOnlyWhileAtWorkOrWithinAnHourAfter() {
        let first = shift(at(2026, 10, 21, 6), hours: 6)      // ends 12:00
        func second(_ hour: Int, _ minute: Int) -> Shift { shift(at(2026, 10, 21, hour, minute)) }
        let during = second(13, 0), justBefore = second(14, 59), exactlyOneHour = second(15, 0)
        XCTAssertNil(wake(during, among: [first, during]))                 // wake 11:00, still at work
        XCTAssertNil(wake(justBefore, among: [first, justBefore]))         // wake 12:59
        XCTAssertNotNil(wake(exactlyOneHour, among: [first, exactlyOneHour]))   // wake 13:00
    }
    
    func testPlanLeavesOutPassedTurnedOffAndFarAwayAlarms() {
        let passed = shift(at(2026, 10, 20, 13))              // wake 11:00, now 12:00
        let off = shift(at(2026, 10, 22, 9), alarmOff: true)
        let good = shift(at(2026, 10, 23, 9))
        let far = shift(at(2026, 11, 20, 9))
        let plan = WakeAlarmPlanner.plan(shifts: [far, good, off, passed], settings: settings, now: now)
        XCTAssertEqual(plan.map(\.shiftID), [good.id])
    }
}

/// Stands in for AlarmKit
final class FakeAlarms: WakeAlarmBackend {
    struct Broken: Error {}
    var set: [UUID: Date] = [:]
    var ringing: Set<UUID> = []
    var listFails = false, cancelFails = false
    var scheduleFails: Set<UUID> = []
    var calls: [String] = []
    
    func alarms() throws -> [(id: UUID, isRinging: Bool)] {
        if listFails { throw Broken() }
        return set.keys.map { (id: $0, isRinging: ringing.contains($0)) }
    }
    func cancel(_ id: UUID) throws {
        calls.append("cancel")
        if cancelFails { throw Broken() }
        set[id] = nil
    }
    func schedule(_ alarm: PlannedWakeAlarm) async throws {
        calls.append("schedule")
        if scheduleFails.contains(alarm.shiftID) { throw Broken() }
        set[alarm.shiftID] = alarm.fireDate
    }
}

final class WakeAlarmUpdaterTests: XCTestCase {
    let a = PlannedWakeAlarm(shiftID: UUID(), fireDate: at(2026, 10, 21, 4), workplaceName: "Café A", shiftStart: at(2026, 10, 21, 6))
    let b = PlannedWakeAlarm(shiftID: UUID(), fireDate: at(2026, 10, 22, 4), workplaceName: "Café A", shiftStart: at(2026, 10, 22, 6))
    
    func moved(_ alarm: PlannedWakeAlarm) -> PlannedWakeAlarm {
        PlannedWakeAlarm(shiftID: alarm.shiftID, fireDate: alarm.fireDate.addingTimeInterval(1800),
                         workplaceName: alarm.workplaceName, shiftStart: alarm.shiftStart.addingTimeInterval(1800))
    }
    
    func testUnchangedAlarmsAreLeftAlone() async {
        let alarms = FakeAlarms()
        let first = await WakeAlarmUpdater.update(plan: [a, b], log: [:], backend: alarms)
        alarms.calls = []
        _ = await WakeAlarmUpdater.update(plan: [a, b], log: first.log, backend: alarms)
        XCTAssertEqual(alarms.calls, [])
    }
    
    func testChangedAlarmIsMovedAndRemovedOneIsCancelled() async {
        let alarms = FakeAlarms()
        let first = await WakeAlarmUpdater.update(plan: [a, b], log: [:], backend: alarms)
        let later = moved(a)
        let second = await WakeAlarmUpdater.update(plan: [later], log: first.log, backend: alarms)
        XCTAssertEqual(alarms.set, [a.shiftID: later.fireDate])
        XCTAssertTrue(second.failed.isEmpty && second.leftover.isEmpty)
    }
    
    func testFailedScheduleIsReportedAndRetriedNextTime() async {
        let alarms = FakeAlarms()
        alarms.scheduleFails = [a.shiftID]
        let first = await WakeAlarmUpdater.update(plan: [a, b], log: [:], backend: alarms)
        XCTAssertEqual(first.failed, [a.shiftID])
        XCTAssertNotNil(alarms.set[b.shiftID], "one failure must not stop the others")
        alarms.scheduleFails = []
        let second = await WakeAlarmUpdater.update(plan: [a, b], log: first.log, backend: alarms)
        XCTAssertTrue(second.failed.isEmpty)
        XCTAssertNotNil(alarms.set[a.shiftID])
    }
    
    func testFailedCancelIsReported() async {
        let alarms = FakeAlarms()
        let first = await WakeAlarmUpdater.update(plan: [a, b], log: [:], backend: alarms)
        alarms.cancelFails = true
        let second = await WakeAlarmUpdater.update(plan: [moved(a)], log: first.log, backend: alarms)
        XCTAssertEqual(second.leftover, [a.shiftID, b.shiftID])
        XCTAssertEqual(second.failed, [a.shiftID], "a still rings at the old time, so the new time isn't set")
        alarms.cancelFails = false
        let third = await WakeAlarmUpdater.update(plan: [moved(a)], log: second.log, backend: alarms)
        XCTAssertEqual(alarms.set, [a.shiftID: moved(a).fireDate])
        XCTAssertTrue(third.failed.isEmpty && third.leftover.isEmpty)
    }
    
    func testOpeningTheAppDoesNotSilenceARingingAlarm() async {
        let alarms = FakeAlarms()
        let first = await WakeAlarmUpdater.update(plan: [a], log: [:], backend: alarms)
        alarms.ringing = [a.shiftID]
        _ = await WakeAlarmUpdater.update(plan: [], log: first.log, backend: alarms)   // its time has passed: not in the plan
        XCTAssertNotNil(alarms.set[a.shiftID])
    }
    
    func testUnreadableAlarmListKeepsWhatWasSet() async {
        let alarms = FakeAlarms()
        let first = await WakeAlarmUpdater.update(plan: [a], log: [:], backend: alarms)
        alarms.listFails = true
        alarms.calls = []
        let second = await WakeAlarmUpdater.update(plan: [a], log: first.log, backend: alarms)
        XCTAssertEqual(alarms.calls, [])
        XCTAssertEqual(second.log, first.log)
    }
}
