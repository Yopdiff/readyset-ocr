import XCTest
@testable import ReadySetCore

final class CommuteWakeUpTests: XCTestCase {
    let settings = AlarmSettings()               // 120 minutes before
    let now = at(2026, 12, 14, 12)
    
    func place(ready: Int, travel: Int) -> Workplace {
        Workplace(name: "Warehouse", commute: Commute(wakeUp: WakeUpPlan(getReadyMinutes: ready, travelMinutes: travel)))
    }
    
    func testEachWorkplaceUsesItsOwnGetReadyAndTravelTime() {
        let near = shift(at(2026, 12, 15, 9), at: place(ready: 60, travel: 20))
        let far = shift(at(2026, 12, 16, 9), at: place(ready: 60, travel: 55))
        let plan = WakeAlarmPlanner.plan(shifts: [near, far], settings: settings, now: now)
        XCTAssertEqual(plan.map(\.fireDate), [at(2026, 12, 15, 7, 40), at(2026, 12, 16, 7, 5)])
    }
    
    func testWorkplacesWithoutOneKeepTheGeneralSetting() {
        let usual = shift(at(2026, 12, 15, 9))
        let onlyABus = shift(at(2026, 12, 15, 9), at: Workplace(name: "B", commute: Commute(toWork: .sample)))
        XCTAssertEqual(AlarmCalculator.wakeUpTime(for: usual, settings: settings), at(2026, 12, 15, 7))
        XCTAssertEqual(AlarmCalculator.wakeUpTime(for: onlyABus, settings: settings), at(2026, 12, 15, 7),
                       "choosing a bus must never move the alarm by itself")
    }
    
    func testTurningItOnStartsFromTheCurrentAlarmTime() {
        for minutes in [1, 20, 60, 120, 725] {
            XCTAssertEqual(WakeUpPlan(matching: minutes).totalMinutes, minutes)
        }
    }
    
    func testAnUnreadableBusDoesNotLoseTheAlarmTime() throws {
        let json = #"{"wakeUp": {"getReadyMinutes": 50, "travelMinutes": 30}, "toWork": {"somethingElse": 1}}"#
        let commute = try JSONDecoder().decode(Commute.self, from: Data(json.utf8))
        XCTAssertEqual(commute.wakeUp?.totalMinutes, 80)
        XCTAssertNil(commute.toWork)
    }
}

extension BusTrip {
    static let sample = BusTrip(cityID: "calgary", routeID: "T1", routeName: "T1", isTrain: false,
                                fromStopID: "100", fromStopName: "Home St",
                                toStopID: "300", toStopName: "Work Av",
                                walkBeforeMinutes: 7, walkAfterMinutes: 5)
}
