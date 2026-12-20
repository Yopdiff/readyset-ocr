import XCTest
@testable import ReadySetCore

/// Transit Assistant states and reminder lines (timetable lookups are passed in)
final class TransitAdvisorTests: XCTestCase {
    let trip = BusTrip(cityID: "sample", routeID: "3", routeName: "3", isTrain: false,
                       fromStopID: "1", fromStopName: "Stop A", toStopID: "2", toStopName: "Stop B",
                       walkBeforeMinutes: 5, walkAfterMinutes: 7)
    let timetable = BusTimetable(version: 1, route: "3", name: "Sample", train: false, timezone: "America/Edmonton",
                                 built: "2026-12-14", stops: [], directions: [], patterns: [], profiles: [], days: [], dates: [:])

    func ride(_ date: Date, _ minutes: Double) -> BusRide {
        BusRide(departure: date.addingTimeInterval(minutes * 60),
                arrival: date.addingTimeInterval((minutes + 20) * 60), serviceDay: "")
    }

    func workplace(withBus: Bool) -> Workplace {
        Workplace(name: "Sample Restaurant", commute: withBus ? Commute(toWork: trip, home: trip) : Commute())
    }

    func testLegIDsAreStableAndUnique() {
        let work = shift(at(2026, 12, 21, 17), hours: 6)
        let bus = BusCommute(trip: trip, ride: ride(work.start, -40), following: ride(work.start, -25))
        let plan = TransitPlan(.toWork, bus: bus, shift: work, timetable: timetable)
        XCTAssertEqual(plan.legs.map(\.id), ["walk-0", "bus-1", "walk-2"])
        XCTAssertEqual(plan, TransitPlan(.toWork, bus: bus, shift: work, timetable: timetable),
                       "the same plan built twice is equal (ids do not change between renders)")
    }

    func testStateWithoutShiftBusOrTimetable() {
        let now = at(2026, 12, 21, 8)
        XCTAssertEqual(TransitAdvisor.state(.toWork, for: nil, now: now, timetable: { _ in nil }, isLoading: { _ in false }),
                       .noShift)

        let noBus = workplace(withBus: false)
        XCTAssertEqual(TransitAdvisor.state(.toWork, for: shift(at(2026, 12, 21, 17), at: noBus), now: now,
                                            timetable: { _ in nil }, isLoading: { _ in false }),
                       .setup(noBus))

        let work = shift(at(2026, 12, 21, 17), at: workplace(withBus: true))
        XCTAssertEqual(TransitAdvisor.state(.afterWork, for: work, now: now, timetable: { _ in nil }, isLoading: { _ in true }),
                       .loading)
        XCTAssertEqual(TransitAdvisor.state(.afterWork, for: work, now: now, timetable: { _ in nil }, isLoading: { _ in false }),
                       .error)
    }

    func testNoBusText() {
        let work = shift(at(2026, 12, 21, 5))
        XCTAssertEqual(TransitAdvisor.noBusText(.toWork, trip: trip, shift: work, next: nil),
                       "No Bus 3 in time for your \(work.start.shortTimeText) shift.")
        XCTAssertEqual(TransitAdvisor.noBusText(.afterWork, trip: trip, shift: work, next: nil),
                       "No Bus 3 soon after your shift ends at \(work.end.shortTimeText).")
        let next = BusCommute(trip: trip, ride: ride(work.start, 10))
        XCTAssertEqual(TransitAdvisor.noBusText(.toWork, trip: trip, shift: work, next: next),
                       "No Bus 3 in time for your \(work.start.shortTimeText) shift. The next one gets you there at \(next.arrive.shortTimeText).")
    }

    func testReminderTextOnlyForUsefulStates() {
        let place = workplace(withBus: true)
        XCTAssertNil(TransitAdvisor.reminderText(toWork: .setup(place), afterWork: .error, firesAt: .now))
        XCTAssertNil(TransitAdvisor.reminderText(toWork: .loading, afterWork: .notPublished, firesAt: .now))
        XCTAssertEqual(TransitAdvisor.reminderText(toWork: .noBus(place, title: "T", detail: "No bus in."),
                                                   afterWork: .noBus(place, title: "T", detail: "No bus home."),
                                                   firesAt: .now),
                       "No bus in.\nNo bus home.")
    }

    func testReminderTextForBuses() {
        let work = shift(at(2026, 12, 21, 17), hours: 6, at: workplace(withBus: true))
        let bus = BusCommute(trip: trip, ride: ride(work.start, -40))
        let toWork = TransitState.ready(TransitPlan(.toWork, bus: bus, shift: work, timetable: timetable))
        let line = "Bus 3 at \(bus.ride.departure.shortTimeText). Leave by \(bus.leave.shortTimeText)."
        XCTAssertEqual(TransitAdvisor.reminderText(toWork: toWork, afterWork: .noShift, firesAt: bus.leave), line,
                       "a reminder at the leave time still shows the bus")
        XCTAssertNil(TransitAdvisor.reminderText(toWork: toWork, afterWork: .noShift, firesAt: bus.leave.addingTimeInterval(60)),
                     "a bus the user should already be on is left out")

        let last = ride(work.end, 10)
        let lastBus = TransitState.ready(TransitPlan(.afterWork, bus: BusCommute(trip: trip, ride: last, last: last),
                                                     shift: work, timetable: timetable))
        let notLast = TransitState.ready(TransitPlan(.afterWork, bus: BusCommute(trip: trip, ride: last, last: ride(work.end, 70)),
                                                     shift: work, timetable: timetable))
        XCTAssertEqual(TransitAdvisor.reminderText(toWork: .noShift, afterWork: lastBus, firesAt: .now),
                       "Only one bus home after your shift: \(last.departure.shortTimeText).")
        XCTAssertNil(TransitAdvisor.reminderText(toWork: .noShift, afterWork: notLast, firesAt: .now))
    }
}
