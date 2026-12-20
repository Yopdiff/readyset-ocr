import SwiftData
import XCTest
@testable import ReadySetCore

@MainActor
final class ShiftStoreTests: XCTestCase {
    struct Broken: Error {}
    
    /// Records what the store asked to be scheduled
    final class SyncLog {
        var alarmCalls: [[Shift]] = []
        var outcome = WakeAlarmOutcome(access: .allowed)
    }
    
    var folder: URL!
    var defaults: UserDefaults!
    var suite = ""
    var log = SyncLog()
    
    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        suite = "ReadySetTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
        log = SyncLog()
    }
    
    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: folder)
    }
    
    var syncer: AlarmSyncer {
        let log = self.log
        return AlarmSyncer(
            syncAlarms: { shifts, _ in log.alarmCalls.append(shifts); return log.outcome },
            syncReminders: { _, _ in ReminderOutcome(access: .allowed) })
    }
    
    func container() throws -> ModelContainer {
        try ModelContainer(for: WorkplaceRecord.self, ShiftRecord.self,
                           configurations: ModelConfiguration(url: folder.appendingPathComponent("test.store")))
    }
    
    func openStore() throws -> ShiftStore {
        try ShiftStore(container: container(), syncer: syncer, defaults: defaults)
    }
    
    func testEverythingIsStillThereAfterReopening() async throws {
        let first = try openStore()
        let place = first.addWorkplace(name: "Café A", nameOnSchedule: "Jamie")
        first.addAlias("J. Park", to: place.id)
        var latest = first.workplaces[0]
        latest.commute = Commute(wakeUp: WakeUpPlan(getReadyMinutes: 50, travelMinutes: 25), toWork: .sample)
        first.updateWorkplace(latest)
        var saved = shift(at(2027, 3, 1, 22), at: latest)
        saved.wakeUpAlarmOff = true
        first.addShifts([saved])
        first.alarmSettings.wakeUpMinutesBefore = 45
        await first.waitForSync()
        
        let second = try openStore()
        XCTAssertEqual(second.shifts.map(\.id), [saved.id])
        XCTAssertEqual(second.shifts.first?.start, saved.start)
        XCTAssertEqual(second.shifts.first?.wakeUpAlarmOff, true)
        XCTAssertEqual(second.workplaces.first?.aliases, ["J. Park"])
        XCTAssertEqual(second.workplaces.first?.commute, latest.commute)
        XCTAssertEqual(second.shifts.first?.workplace.commute, latest.commute)
        XCTAssertEqual(second.alarmSettings.wakeUpMinutesBefore, 45)
        await second.waitForSync()
    }
    
    func testUnreadableStorageNeverTouchesTheAlarmsAlreadySet() async {
        let store = ShiftStore.open(syncer: syncer, defaults: defaults) { throw Broken() }
        store.addShifts([shift(at(2027, 3, 1, 9))])
        store.refreshReminders()
        await store.waitForSync()
        XCTAssertTrue(store.isUsingTemporaryStorage)
        XCTAssertNotNil(store.alarmNotSetReason(for: nil))
        XCTAssertTrue(log.alarmCalls.isEmpty, "an empty list here would cancel every alarm")
    }
    
    func testManyQuickChangesSetTheAlarmsOnceWithTheLastValue() async throws {
        let store = try openStore()
        var place = store.addWorkplace(name: "Café A", nameOnSchedule: "")
        store.addShifts([shift(at(2027, 3, 1, 9), at: place)])
        await store.waitForSync()
        let before = log.alarmCalls.count
        for minutes in stride(from: 5, through: 100, by: 5) {
            place.commute.wakeUp = WakeUpPlan(getReadyMinutes: 60, travelMinutes: minutes)
            store.updateWorkplace(place)
        }
        await store.waitForSync()
        XCTAssertEqual(log.alarmCalls.count, before + 1)
        XCTAssertEqual(log.alarmCalls.last?.first?.workplace.commute.wakeUp?.travelMinutes, 100)
    }

    func testFailedSaveWarnsThenRetriesWhenTheAppComesBack() async throws {
        var isDiskFull = true
        let store = try ShiftStore(container: container(), syncer: syncer, defaults: defaults) { context in
            if isDiskFull { throw Broken() }
            try context.save()
        }
        let place = store.addWorkplace(name: "Café A", nameOnSchedule: "")
        store.addShifts([shift(at(2027, 3, 1, 9), at: place)])
        XCTAssertTrue(store.hasUnsavedChanges)
        await store.waitForSync()
        XCTAssertEqual(log.alarmCalls.last?.count, 1, "the alarm still follows what the screen shows")
        
        isDiskFull = false
        store.refreshReminders()
        XCTAssertFalse(store.hasUnsavedChanges)
        await store.waitForSync()
        XCTAssertEqual(try openStore().shifts.count, 1)
    }
    
    func testAFailedAlarmIsShownAsNotSetForThatShiftOnly() async throws {
        let store = try openStore()
        let place = store.addWorkplace(name: "Café A", nameOnSchedule: "")
        let bad = shift(at(2027, 3, 1, 9), at: place), good = shift(at(2027, 3, 2, 9), at: place)
        log.outcome.failedShiftIDs = [bad.id]
        store.addShifts([bad, good])
        await store.waitForSync()
        XCTAssertNotNil(store.alarmNotSetReason(for: bad.id))
        XCTAssertNil(store.alarmNotSetReason(for: good.id))
    }
    
    func testAShiftThatLostItsWorkplaceIsKept() async throws {
        let box = try container()
        box.mainContext.insert(ShiftRecord(from: shift(at(2027, 3, 1, 9)), workplace: nil))
        try box.mainContext.save()
        let store = try ShiftStore(container: box, syncer: syncer, defaults: defaults)
        await store.waitForSync()
        XCTAssertEqual(store.shifts.map(\.workplace.name), ["Unknown workplace"])
    }
    
    func testReplacingAWeekKeepsOtherShiftsAndTheTurnedOffAlarm() async throws {
        let store = try openStore()
        let a = store.addWorkplace(name: "A", nameOnSchedule: ""), b = store.addWorkplace(name: "B", nameOnSchedule: "")
        let monday = shift(at(2027, 3, 1, 9), at: a, alarmOff: true), dropped = shift(at(2027, 3, 2, 9), at: a)
        let nextWeek = shift(at(2027, 3, 8, 9), at: a), other = shift(at(2027, 3, 3, 9), at: b)
        store.addShifts([monday, dropped, nextWeek, other])
        
        let movedMonday = shift(at(2027, 3, 1, 9, 30), at: a)
        store.replaceShifts(of: a.id, in: DateInterval(start: at(2027, 2, 28), end: at(2027, 3, 7)), with: [movedMonday])
        XCTAssertEqual(store.shifts.map(\.id), [movedMonday.id, other.id, nextWeek.id])
        XCTAssertEqual(store.shifts.first?.wakeUpAlarmOff, true)
        await store.waitForSync()
    }
    
    func testReplacingKeepsTheTurnedOffAlarmOfTheSameShiftNotOfTheSameDay() async throws {
        let store = try openStore()
        let a = store.addWorkplace(name: "A", nameOnSchedule: "")
        let morning = shift(at(2027, 3, 1, 6), hours: 4, at: a, alarmOff: true, remindersOff: true)
        let evening = shift(at(2027, 3, 1, 16), hours: 4, at: a)
        store.addShifts([morning, evening])
        
        // the same week uploaded again: morning (alarm off) and evening (alarm on) must keep their own settings
        let range = DateInterval(start: at(2027, 3, 1), end: at(2027, 3, 2))
        store.replaceShifts(of: a.id, in: range, with: [shift(at(2027, 3, 1, 6), hours: 4, at: a), shift(at(2027, 3, 1, 16), hours: 4, at: a)])
        let byStart = Dictionary(uniqueKeysWithValues: store.shifts.map { ($0.start, $0) })
        XCTAssertEqual(byStart[at(2027, 3, 1, 6)]?.wakeUpAlarmOff, true)
        XCTAssertEqual(byStart[at(2027, 3, 1, 6)]?.remindersOff, true)
        XCTAssertEqual(byStart[at(2027, 3, 1, 16)]?.wakeUpAlarmOff, false, "the evening alarm must still ring")
        XCTAssertEqual(byStart[at(2027, 3, 1, 16)]?.remindersOff, false)
        await store.waitForSync()
    }
    
    func testAShiftThatMovedKeepsItsSettingOnlyWhenItIsTheOnlyOneThatDay() async throws {
        let store = try openStore()
        let a = store.addWorkplace(name: "A", nameOnSchedule: "")
        let range = DateInterval(start: at(2027, 3, 1), end: at(2027, 3, 3))
        // Monday: one shift, alarm off; Tuesday: two shifts, the first one has the alarm off
        store.addShifts([shift(at(2027, 3, 1, 9), at: a, alarmOff: true),
                         shift(at(2027, 3, 2, 6), hours: 4, at: a, alarmOff: true), shift(at(2027, 3, 2, 16), hours: 4, at: a)])
        store.replaceShifts(of: a.id, in: range, with: [
            shift(at(2027, 3, 1, 9, 30), at: a),
            shift(at(2027, 3, 2, 7), hours: 4, at: a), shift(at(2027, 3, 2, 17), hours: 4, at: a)])
        let byStart = Dictionary(uniqueKeysWithValues: store.shifts.map { ($0.start, $0) })
        XCTAssertEqual(byStart[at(2027, 3, 1, 9, 30)]?.wakeUpAlarmOff, true, "one shift before, one after: same shift, moved 30 minutes")
        XCTAssertEqual(byStart[at(2027, 3, 2, 7)]?.wakeUpAlarmOff, false, "two shifts that day: no guessing, the alarm stays on")
        XCTAssertEqual(byStart[at(2027, 3, 2, 17)]?.wakeUpAlarmOff, false)
        await store.waitForSync()
    }
    
    func testTheSameShiftTwiceInOneBatchIsSavedOnce() async throws {
        let store = try openStore()
        let a = store.addWorkplace(name: "A", nameOnSchedule: "")
        XCTAssertEqual(store.addShifts([shift(at(2027, 3, 1, 9), at: a), shift(at(2027, 3, 1, 9), at: a), shift(at(2027, 3, 1, 17), at: a)]), 2)
        XCTAssertEqual(store.shifts.count, 2)
        XCTAssertEqual(store.addShifts([shift(at(2027, 3, 1, 9), at: a)]), 0, "and not again later")
        await store.waitForSync()
    }
    
    func testShiftsWithoutAWorkplaceShareOneWorkplace() async throws {
        let box = try container()
        box.mainContext.insert(ShiftRecord(from: shift(at(2027, 3, 1, 9)), workplace: nil))
        box.mainContext.insert(ShiftRecord(from: shift(at(2027, 3, 2, 9)), workplace: nil))
        try box.mainContext.save()
        let store = try ShiftStore(container: box, syncer: syncer, defaults: defaults)
        XCTAssertEqual(Set(store.shifts.map(\.workplace.id)).count, 1)
        XCTAssertEqual(store.shifts.first?.workplace.id, ShiftStore.unknownWorkplace.id)
        await store.waitForSync()
    }
    
    func testDeletingAWorkplaceCanKeepOrDeleteItsFutureShifts() async throws {
        let store = try openStore()
        let now = at(2027, 3, 2)
        for deletesShifts in [false, true] {
            let place = store.addWorkplace(name: "A", nameOnSchedule: "")
            let past = shift(at(2027, 3, 1, 9), at: place), future = shift(at(2027, 3, 5, 9), at: place)
            store.addShifts([past, future])
            store.deleteWorkplace(place.id, deleteFutureShifts: deletesShifts, now: now)
            XCTAssertFalse(store.workplaces.contains { $0.id == place.id })
            XCTAssertEqual(store.shifts.filter { $0.workplace.id == place.id }.map(\.id),
                           deletesShifts ? [past.id] : [past.id, future.id])
        }
        await store.waitForSync()
    }
}
