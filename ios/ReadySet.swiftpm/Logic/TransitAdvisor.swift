import Foundation

// MARK: - Transit Assistant 계산 (순수: SwiftUI·네트워크 없음)
// 시간표는 TransitStore가 넘겨 줘요. 화면은 Features/Dashboard/TransitAssistant.swift

enum TransitDirection: Hashable, CaseIterable {
    case toWork, afterWork
    var title: String { self == .toWork ? "To work" : "After work" }
}

/// 경로의 한 구간 (도보·버스·기차)
struct TransitLeg: Identifiable, Hashable {
    enum Kind: Hashable { case walk, bus, train }

    let kind: Kind
    let minutes: Int
    var line: String? = nil       // 노선 번호 (버스·기차)
    var departs: Date? = nil      // 이 구간 출발 시각
    var from: String? = nil       // 출발 정류장·장소
    var to: String? = nil         // 도착 정류장·장소
    var index = 0                 // 경로 안에서 몇 번째 구간인지 (TransitPlan이 정해요)

    /// 화면을 다시 그려도 바뀌지 않는 id: "walk-0", "bus-1", "walk-2"
    var id: String { "\(kind)-\(index)" }

    var symbol: String {
        switch kind {
        case .walk: "figure.walk"
        case .bus: "bus"
        case .train: "tram"
        }
    }
}

/// 한 방향의 추천 경로
struct TransitPlan: Hashable {
    let workplace: Workplace
    let shiftTimeText: String     // "Shift starts 5:00 PM" / "Shift ends 2:00 PM"
    let bus: BusCommute
    let legs: [TransitLeg]
    let minutesBeforeShift: Int?  // 출근만: 근무 시작 전 여유 시간
    let notes: [String]           // 놓쳤을 때 다음 버스, 막차
    let builtText: String         // 시간표를 만든 날

    var departure: Date { bus.leave }
    var arrival: Date { bus.arrive }

    init(_ direction: TransitDirection, bus: BusCommute, shift: Shift, timetable: BusTimetable) {
        func minutes(_ from: Date, _ to: Date) -> Int { Int(to.timeIntervalSince(from) / 60) }
        let trip = bus.trip
        workplace = shift.workplace
        self.bus = bus
        builtText = timetable.built

        var legs: [TransitLeg] = []
        if trip.walkBeforeMinutes > 0 {
            legs.append(TransitLeg(kind: .walk, minutes: trip.walkBeforeMinutes, departs: bus.leave, to: trip.fromStopName))
        }
        legs.append(TransitLeg(kind: trip.isTrain ? .train : .bus, minutes: minutes(bus.ride.departure, bus.ride.arrival),
                               line: trip.routeName, departs: bus.ride.departure, from: trip.fromStopName, to: trip.toStopName))
        if trip.walkAfterMinutes > 0 {
            legs.append(TransitLeg(kind: .walk, minutes: trip.walkAfterMinutes, departs: bus.ride.arrival))
        }
        for i in legs.indices { legs[i].index = i }
        self.legs = legs

        var notes: [String] = []
        if direction == .toWork {
            shiftTimeText = "Shift starts \(shift.start.shortTimeText)"
            minutesBeforeShift = minutes(bus.arrive, shift.start)
            if let next = bus.following {
                let early = minutes(bus.arrival(of: next), shift.start)
                let result = early > 0 ? "\(early) min early" : early == 0 ? "right at your start time" : "\(-early) min late"
                notes.append("If you miss it: next at \(next.departure.shortTimeText), \(result).")
            } else {
                notes.append("If you miss it, there's no other one close to your shift.")
            }
        } else {
            shiftTimeText = "Shift ends \(shift.end.shortTimeText)"
            minutesBeforeShift = nil
            if bus.isLast {
                notes.append("This is the last one.")
            } else {
                if let next = bus.following { notes.append("If you miss it: next at \(next.departure.shortTimeText).") }
                if let last = bus.last { notes.append("Last one: \(last.departure.shortTimeText).") }
            }
        }
        self.notes = notes
    }

    var totalMinutes: Int { max(0, Int(arrival.timeIntervalSince(departure) / 60)) }
}

/// 카드에 보여 줄 상태
enum TransitState: Hashable {
    case setup(Workplace)                        // 이 직장에 고른 버스가 없음
    case loading
    case error                                   // 시간표를 아직 받지 못함
    case noShift
    case noBus(Workplace, title: String, detail: String)   // 근무에 맞는 버스가 없음 (또는 이미 떠남)
    case notPublished                            // 이 날짜의 시간표가 아직 없음
    case stopsChanged(Workplace)                 // 고른 정류장이 시간표에서 사라짐
    case ready(TransitPlan)
}

// MARK: - 상태·알림 문장 (시간표는 넘겨받아요)

enum TransitAdvisor {
    /// 한 방향의 카드 상태
    /// - timetable: 그 버스의 저장된 시간표 (없으면 nil)
    /// - isLoading: 그 버스의 시간표를 지금 받는 중인지
    static func state(_ direction: TransitDirection, for shift: Shift?, now: Date,
                      timetable savedTimetable: (BusTrip) -> BusTimetable?,
                      isLoading: (BusTrip) -> Bool) -> TransitState {
        guard let shift else { return .noShift }
        let workplace = shift.workplace
        guard let trip = direction == .toWork ? workplace.commute.toWork : workplace.commute.home else {
            return .setup(workplace)
        }
        guard let timetable = savedTimetable(trip) else {
            return isLoading(trip) ? .loading : .error
        }
        let answer = direction == .toWork
            ? BusPlanner.toWork(shiftStart: shift.start, trip: trip, timetable: timetable, now: now)
            : BusPlanner.home(shiftEnd: shift.end, trip: trip, timetable: timetable, now: now)
        switch answer {
        case .ride(let bus): return .ready(TransitPlan(direction, bus: bus, shift: shift, timetable: timetable))
        case .noBus(let next):
            // 맞는 버스가 방금 떠난 경우: 이미 그 버스를 탄 사람일 수도 있어요
            if direction == .toWork, now > .distantPast,
               case .ride(let left) = BusPlanner.toWork(shiftStart: shift.start, trip: trip, timetable: timetable, now: .distantPast) {
                let late = next.map { " The next one gets you there at \($0.arrive.shortTimeText)." } ?? ""
                return .noBus(workplace, title: "Your bus left at \(left.ride.departure.shortTimeText)",
                              detail: "It arrives at \(left.arrive.shortTimeText).\(late)")
            }
            return .noBus(workplace, title: "No bus fits this shift",
                          detail: noBusText(direction, trip: trip, shift: shift, next: next))
        case .notPublished: return .notPublished
        case .stopsChanged: return .stopsChanged(workplace)
        }
    }

    static func noBusText(_ direction: TransitDirection, trip: BusTrip, shift: Shift, next: BusCommute?) -> String {
        let when = direction == .toWork
            ? "in time for your \(shift.start.shortTimeText) shift"
            : "soon after your shift ends at \(shift.end.shortTimeText)"
        let none = "No \(trip.vehicleName) \(when)."
        guard let next else { return none }
        return direction == .toWork
            ? "\(none) The next one gets you there at \(next.arrive.shortTimeText)."
            : "\(none) The next one leaves at \(next.ride.departure.shortTimeText)."
    }

    /// 리마인더 알림의 버스 줄. 정해 둔 버스가 없거나 시간표를 모르면 nil
    /// - toWork, afterWork: 알림이 울리는 시각과 상관없이 계산한 상태 (now: .distantPast)
    /// - firesAt: 알림이 울리는 시각. 그때 이미 나갔어야 하는 버스는 적지 않아요
    static func reminderText(toWork: TransitState, afterWork: TransitState, firesAt: Date) -> String? {
        var lines: [String] = []
        switch toWork {
        case .ready(let plan) where plan.departure < firesAt: break
        case .ready(let plan):
            lines.append("\(plan.bus.trip.vehicleName) at \(plan.bus.ride.departure.shortTimeText). Leave by \(plan.departure.shortTimeText).")
        case .noBus(_, _, let text):
            lines.append(text)
        default: break
        }
        // 퇴근 버스는 조심해야 할 때만: 막차이거나 아예 없을 때
        switch afterWork {
        case .ready(let plan) where plan.bus.isLast:
            lines.append("Only one bus home after your shift: \(plan.bus.ride.departure.shortTimeText).")
        case .noBus(_, _, let text):
            lines.append(text)
        default: break
        }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }
}
