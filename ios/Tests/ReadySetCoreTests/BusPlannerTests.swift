import XCTest
@testable import ReadySetCore

/// The timetable (TestTimetable.swift): to work 7:40, 8:00, 8:20, 8:40, 25 min ride. Home 5 PM, 11:30 PM, 12:30 AM.
final class BusPlannerTests: XCTestCase {
    let calgary: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Edmonton")!
        return calendar
    }()
    let toWork = BusTrip.sample                  // 100 → 300, walk 7 + 5 min
    var home: BusTrip {
        var trip = BusTrip.sample
        (trip.fromStopID, trip.toStopID, trip.walkBeforeMinutes, trip.walkAfterMinutes) = ("301", "101", 5, 7)
        return trip
    }
    
    func table(_ json: String = testTimetableJSON) throws -> BusTimetable {
        try JSONDecoder().decode(BusTimetable.self, from: Data(json.utf8))
    }
    func on(_ month: Int, _ day: Int, _ hour: Int, _ minute: Int = 0, year: Int = 2026) -> Date {
        at(year, month, day, hour, minute, calendar: calgary)
    }
    func going(_ start: Date, now: Date? = nil) throws -> BusAnswer {
        BusPlanner.toWork(shiftStart: start, trip: toWork, timetable: try table(), now: now ?? on(12, 13, 12))
    }
    func leaving(_ end: Date) throws -> BusAnswer {
        BusPlanner.home(shiftEnd: end, trip: home, timetable: try table(), now: on(12, 13, 12))
    }
    
    func testPicksTheLatestBusThatIsStillOnTime() throws {
        guard case .ride(let bus) = try going(on(12, 14, 9)) else { return XCTFail("no bus") }
        XCTAssertEqual(bus.ride.departure, on(12, 14, 8, 20))
        XCTAssertEqual(bus.leave, on(12, 14, 8, 13))
        XCTAssertEqual(bus.arrive, on(12, 14, 8, 50))          // 8:45 at the stop + 5 min walk
        XCTAssertEqual(bus.following?.departure, on(12, 14, 8, 40))
    }
    
    func testNeedsFiveMinutesToSpare() throws {
        guard case .ride(let exact) = try going(on(12, 14, 8, 55)),
              case .ride(let tooTight) = try going(on(12, 14, 8, 54)) else { return XCTFail("no bus") }
        XCTAssertEqual(exact.ride.departure, on(12, 14, 8, 20))
        XCTAssertEqual(tooTight.ride.departure, on(12, 14, 8))
    }
    
    func testEarlyShiftSaysNoBusInsteadOfALateOne() throws {
        // the 6:00 bus ends before the stop at work
        guard case .noBus(let next) = try going(on(12, 14, 7, 30)) else { return XCTFail("should have no bus") }
        XCTAssertEqual(next?.ride.departure, on(12, 14, 7, 40))
    }
    
    func testABusThatAlreadyLeftIsNotSuggested() throws {
        guard case .noBus(let next) = try going(on(12, 14, 9), now: on(12, 14, 8, 21)) else { return XCTFail("missed it") }
        XCTAssertEqual(next?.ride.departure, on(12, 14, 8, 40))
    }
    
    func testHolidaysAndDaysWithoutBuses() throws {
        guard case .ride(let christmas) = try going(on(12, 25, 11)) else { return XCTFail("10:00 bus runs") }
        XCTAssertEqual(christmas.ride.departure, on(12, 25, 10))
        XCTAssertEqual(try going(on(12, 19, 9)), .noBus(next: nil))                        // Saturday
        XCTAssertEqual(try going(on(1, 20, 9, year: 2027)), .notPublished)
    }
    
    func testNewTimetablePeriodIsUsedFromItsFirstDay() throws {
        guard case .ride(let bus) = try going(on(1, 4, 9, year: 2027)) else { return XCTFail("no bus") }
        XCTAssertEqual(bus.ride.departure, on(1, 4, 8, 5, year: 2027))
    }
    
    func testClosingShiftShowsTheFirstAndTheLastBus() throws {
        guard case .ride(let bus) = try leaving(on(12, 18, 23)) else { return XCTFail("no bus") }
        XCTAssertEqual(bus.ride.departure, on(12, 18, 23, 30))
        XCTAssertEqual(bus.last?.departure, on(12, 19, 0, 30))
        XCTAssertFalse(bus.isLast)
    }
    
    func testLastBusAfterMidnightIsFoundEvenIfTheNewDayHasNone() throws {
        guard case .ride(let bus) = try leaving(on(12, 19, 0, 10)) else { return XCTFail("12:30 AM still runs") }
        XCTAssertEqual(bus.ride.departure, on(12, 19, 0, 30))
        XCTAssertTrue(bus.isLast)
        XCTAssertEqual(try leaving(on(12, 19, 0, 40)), .noBus(next: nil))
    }
    
    func testAStopThatDisappearedAsksToChooseAgain() throws {
        var gone = toWork
        gone.toStopID = "999"
        XCTAssertEqual(BusPlanner.toWork(shiftStart: on(12, 14, 9), trip: gone, timetable: try table(), now: on(12, 13, 12)), .stopsChanged)
        var backwards = toWork
        (backwards.fromStopID, backwards.toStopID) = (toWork.toStopID, toWork.fromStopID)
        XCTAssertFalse(try table().serves(backwards))
    }
    
    func testStopChoicesOnlyOfferWhatTheBusReaches() throws {
        let table = try table()
        let direction = table.directions[0]
        XCTAssertEqual(table.boardingStops(in: direction).map(\.id), ["100", "200"])
        XCTAssertEqual(table.exitStops(in: direction, after: "200").map(\.id), ["300"])
    }
    
    func testExitsStayInTheChosenDirectionWhenBothWaysShareStops() {
        let loop = BusTimetable(
            version: 1, route: "L", name: "Loop", train: false, timezone: "America/Edmonton", built: "2026-12-14",
            stops: [["1", "A"], ["2", "B"], ["3", "C"], ["4", "Downtown"]],
            directions: [.init(name: "Downtown", stops: [0, 1, 2, 3]), .init(name: "Suburb", stops: [2, 1, 0])],
            patterns: [.init(stops: [0, 1, 2, 3], noPickup: []), .init(stops: [2, 1, 0], noPickup: [])],
            profiles: [], days: [], dates: [:])
        XCTAssertEqual(loop.exitStops(in: loop.directions[0], after: "2").map(\.id), ["3", "4"])
        XCTAssertEqual(loop.exitStops(in: loop.directions[1], after: "2").map(\.id), ["1"])
    }

    func testClockChangeDoesNotMoveTheBus() throws {
        XCTAssertEqual(try table().time(8 * 60, on: on(3, 14, 5, year: 2027)), on(3, 14, 8, year: 2027))
    }
    
    func testADamagedFileDoesNotCrash() throws {
        let broken = testTimetableJSON.replacingOccurrences(of: "[0,0,[460", with: "[99,42,[460")
        let answer = BusPlanner.toWork(shiftStart: on(12, 14, 9), trip: toWork, timetable: try table(broken), now: on(12, 13, 12))
        XCTAssertEqual(answer, .noBus(next: nil))
    }
    
    func testTravelTimeCoversTheEarliestDeparture() throws {
        // leave 8:13 for 9:00 (47 min), leave 7:53 for 8:54 (61 min); Saturday has no bus
        let shifts = [on(12, 14, 9), on(12, 15, 8, 54), on(12, 19, 9)].map { shift($0) }
        func needed(_ shifts: [Shift]) throws -> Int? {
            BusPlanner.travelMinutesNeeded(for: shifts, trip: toWork, timetable: try table(), now: on(12, 13, 12))
        }
        XCTAssertEqual(try needed(Array(shifts.prefix(1))), 50)
        XCTAssertEqual(try needed(shifts), 65)
        XCTAssertNil(try needed(Array(shifts.suffix(1))))
    }

    func testHomeBusFollowsTheShiftInProgress() {
        let current = shift(at(2026, 12, 14, 9)), later = shift(at(2026, 12, 15, 9))
        XCTAssertEqual(BusPlanner.homeShift(in: [later, current], now: at(2026, 12, 14, 12))?.id, current.id)
        XCTAssertEqual(BusPlanner.homeShift(in: [later, current], now: at(2026, 12, 14, 17, 1))?.id, current.id,
                       "right after work is when the bus home matters most")
        XCTAssertEqual(BusPlanner.homeShift(in: [later, current], now: at(2026, 12, 14, 19))?.id, later.id)
        XCTAssertNil(BusPlanner.homeShift(in: [current], now: at(2026, 12, 14, 19)))
    }
}
