import Foundation

// MARK: - 시간표 파일 (tools/transit/build_timetables.py가 만들어요)

/// 노선 하나의 시간표
struct BusTimetable: Decodable {
    struct Direction: Decodable {
        let name: String            // "Westbrook Station"
        let stops: [Int]            // stops의 번호, 운행 순서대로
    }
    struct Pattern: Decodable {
        let stops: [Int]
        let noPickup: [Int]         // 탈 수 없는 자리 (내리기만 하는 정류장)
    }
    /// 같은 길, 같은 소요 시간으로 다니는 버스들
    struct Departures: Decodable {
        let pattern: Int, profile: Int, starts: [Int]
        init(from decoder: Decoder) throws {
            var list = try decoder.unkeyedContainer()
            pattern = try list.decode(Int.self)
            profile = try list.decode(Int.self)
            starts = try list.decode([Int].self)
        }
    }
    
    static let supportedVersion = 1
    
    let version: Int
    let route: String
    let name: String
    let train: Bool
    let timezone: String
    let built: String               // "2026-12-14"
    let stops: [[String]]           // [정류장 번호, 이름]
    let directions: [Direction]
    let patterns: [Pattern]
    let profiles: [[Int]]           // 첫 정류장에서 몇 분 뒤인지
    let days: [[Departures]]
    let dates: [String: Int]        // "20261225" → days의 번호
}

/// 노선 목록
struct BusRouteIndex: Decodable {
    struct Route: Decodable, Identifiable, Hashable {
        let id: String
        let name: String
        let train: Bool
    }
    let version: Int
    let city: String
    let attribution: String
    let routes: [Route]
}

struct BusStop: Identifiable, Hashable {
    let id: String
    let name: String
}

// MARK: - 계산 결과

/// 버스 한 대: 타는 곳 출발 ~ 내리는 곳 도착 (예정 시각)
struct BusRide: Hashable {
    let departure: Date
    let arrival: Date
    let serviceDay: String          // 자정을 넘긴 버스도 전날 저녁 운행에 들어가요
}

/// 근무에 맞춘 버스
struct BusCommute: Hashable {
    let trip: BusTrip
    let ride: BusRide
    var following: BusRide? = nil   // 놓쳤을 때 다음 버스
    var last: BusRide? = nil        // 퇴근만: 그날 막차
    
    var leave: Date { ride.departure.addingTimeInterval(-Double(trip.walkBeforeMinutes) * 60) }
    var arrive: Date { arrival(of: ride) }
    var isLast: Bool { last == ride }
    
    func arrival(of ride: BusRide) -> Date {
        ride.arrival.addingTimeInterval(Double(trip.walkAfterMinutes) * 60)
    }
}

enum BusAnswer: Hashable {
    case ride(BusCommute)
    case noBus(next: BusCommute?)   // 제시간에 맞는 버스가 없음. next: 그나마 가장 빠른 버스
    case notPublished               // 이 날짜의 시간표가 아직 나오지 않음
    case stopsChanged               // 고른 정류장이 시간표에서 사라짐 → 다시 골라야 해요
}

// MARK: - 계산

/// 고른 노선의 시간표에서 근무에 맞는 버스를 찾아요. 예정 시각만 써요 (지연은 알 수 없어요).
enum BusPlanner {
    /// 출근: 근무 시작보다 최소 이만큼 일찍 도착하는 버스만
    static let minutesToSpare = 5
    /// 이보다 오래 기다려야 하면 "맞는 버스 없음"이에요
    static let longestWait: TimeInterval = 2 * 3600
    
    /// 출근: 늦지 않는 버스 중 가장 늦게 떠나는 것
    static func toWork(shiftStart: Date, trip: BusTrip, timetable: BusTimetable, now: Date) -> BusAnswer {
        guard timetable.serves(trip) else { return .stopsChanged }
        guard timetable.isPublished(shiftStart) else { return .notPublished }
        
        let rides = timetable.rides(for: trip, from: max(now, shiftStart.addingTimeInterval(-6 * 3600)),
                                    to: shiftStart.addingTimeInterval(longestWait))
        let latestArrival = shiftStart.addingTimeInterval(-Double(minutesToSpare) * 60)
        func arrival(_ ride: BusRide) -> Date { BusCommute(trip: trip, ride: ride).arrive }
        
        if let best = rides.last(where: {
            arrival($0) <= latestArrival && arrival($0) >= shiftStart.addingTimeInterval(-longestWait)
        }) {
            return .ride(BusCommute(trip: trip, ride: best, following: rides.first { $0.departure > best.departure }))
        }
        let late = rides.first { arrival($0) > latestArrival }
        return .noBus(next: late.map { BusCommute(trip: trip, ride: $0) })
    }
    
    /// 퇴근: 끝나고 걸어가서 탈 수 있는 첫 버스 + 그날 막차
    static func home(shiftEnd: Date, trip: BusTrip, timetable: BusTimetable, now: Date) -> BusAnswer {
        guard timetable.serves(trip) else { return .stopsChanged }
        guard timetable.isPublished(shiftEnd) else { return .notPublished }
        
        let atStop = shiftEnd.addingTimeInterval(Double(trip.walkBeforeMinutes) * 60)
        let rides = timetable.rides(for: trip, from: max(now, atStop), to: shiftEnd.addingTimeInterval(24 * 3600))
        guard let first = rides.first else { return .noBus(next: nil) }
        guard first.departure <= atStop.addingTimeInterval(longestWait) else {
            return .noBus(next: BusCommute(trip: trip, ride: first))
        }
        return .ride(BusCommute(
            trip: trip, ride: first,
            following: rides.first { $0.departure > first.departure },
            last: rides.last { $0.serviceDay == first.serviceDay }))
    }
    
    /// 앞으로의 근무에 버스로 늦지 않으려면 몇 분 전에 집에서 나서야 하는지 (가장 일찍 나서는 날 기준, 5분 단위로 올림)
    static func travelMinutesNeeded(for shifts: [Shift], trip: BusTrip, timetable: BusTimetable, now: Date) -> Int? {
        let minutes = shifts.filter { $0.start > now }.compactMap { shift -> Int? in
            guard case .ride(let bus) = toWork(shiftStart: shift.start, trip: trip, timetable: timetable, now: now) else { return nil }
            return Int((shift.start.timeIntervalSince(bus.leave) / 300).rounded(.up)) * 5
        }
        return minutes.max()
    }

    /// 퇴근 버스를 보여 줄 근무: 지금 일하는 중이면 그 근무, 방금 끝났으면 그 근무, 아니면 다음 근무
    static func homeShift(in shifts: [Shift], now: Date) -> Shift? {
        if let current = shifts.filter({ $0.start <= now && now < $0.end }).max(by: { $0.end < $1.end }) { return current }
        // 퇴근 직후가 버스 시간이 가장 필요할 때예요
        let justEnded = shifts.filter { $0.end <= now && now < $0.end.addingTimeInterval(longestWait) }
        return justEnded.max { $0.end < $1.end } ?? shifts.filter { $0.start > now }.min { $0.start < $1.start }
    }
}

extension BusTimetable {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: timezone) ?? .current
        return calendar
    }
    
    /// 도시 시간으로 "20261225"
    private func key(_ date: Date) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d%02d%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
    
    func isPublished(_ date: Date) -> Bool { dates[key(date)] != nil }
    
    /// 이 노선이 타는 곳 → 내리는 곳 순서로 가는 길이 있는지
    func serves(_ trip: BusTrip) -> Bool {
        patterns.contains { positions(in: $0, from: trip.fromStopID, to: trip.toStopID) != nil }
    }
    
    /// 기간 안에 타는 곳을 떠나는 버스들 (출발 순)
    func rides(for trip: BusTrip, from start: Date, to end: Date) -> [BusRide] {
        guard start <= end else { return [] }
        var found = Set<BusRide>()
        // 하루 전부터: 자정을 넘겨 다니는 버스는 전날 시간표에 있어요
        var date = calendar.date(byAdding: .day, value: -1, to: start) ?? start
        let lastDate = calendar.startOfDay(for: end)
        while calendar.startOfDay(for: date) <= lastDate {
            let day = key(date)
            if let index = dates[day], days.indices.contains(index) {
                for group in days[index] {
                    guard patterns.indices.contains(group.pattern), profiles.indices.contains(group.profile),
                          let (on, off) = positions(in: patterns[group.pattern], from: trip.fromStopID, to: trip.toStopID),
                          profiles[group.profile].count > off
                    else { continue }
                    let offsets = profiles[group.profile]
                    for first in group.starts {
                        let departure = time(first + offsets[on], on: date)
                        guard departure >= start, departure <= end else { continue }
                        found.insert(BusRide(departure: departure, arrival: time(first + offsets[off], on: date), serviceDay: day))
                    }
                }
            }
            guard let next = calendar.date(byAdding: .day, value: 1, to: date) else { break }
            date = next
        }
        return found.sorted { ($0.departure, $1.arrival) < ($1.departure, $0.arrival) }
    }
    
    /// 시간표의 "자정부터 몇 분"은 정오에서 12시간을 뺀 시각부터 세요 (시계가 바뀌는 날에도 맞도록)
    func time(_ minutes: Int, on date: Date) -> Date {
        let noon = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: date) ?? date
        return noon.addingTimeInterval(Double(minutes - 12 * 60) * 60)
    }
    
    /// 타는 자리와 내리는 자리. 같은 정류장을 두 번 지나면 가장 짧은 쪽
    private func positions(in pattern: Pattern, from: String, to: String) -> (Int, Int)? {
        var best: (Int, Int)?
        var boarding: Int?
        for (position, stop) in pattern.stops.enumerated() where stops.indices.contains(stop) {
            let id = stops[stop].first
            if id == to, let on = boarding, best.map({ position - on < $0.1 - $0.0 }) ?? true {
                best = (on, position)
            }
            if id == from, !pattern.noPickup.contains(position) { boarding = position }
        }
        return best
    }
    
    // MARK: 정류장 고르기
    
    private func stop(_ index: Int) -> BusStop? {
        guard stops.indices.contains(index), stops[index].count == 2 else { return nil }
        return BusStop(id: stops[index][0], name: stops[index][1])
    }
    
    /// 탈 수 있는 정류장 (내릴 곳이 하나라도 있는 곳만)
    func boardingStops(in direction: Direction) -> [BusStop] {
        direction.stops.compactMap(stop).filter { !exitStops(in: direction, after: $0.id).isEmpty }
    }
    
    /// 이 방향의 정류장을 이 방향 순서대로 도는 버스인지 (순환 노선은 처음으로 돌아오는 구간이 있어서, 앞으로 가는 구간이 더 많으면 돼요)
    private func runs(_ pattern: Pattern, in direction: Direction) -> Bool {
        let order = Dictionary(direction.stops.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        let places = pattern.stops.compactMap { order[$0] }
        guard places.count == pattern.stops.count else { return false }
        let forward = zip(places, places.dropFirst()).filter { $0 < $1 }.count
        return forward * 2 > places.count - 1
    }
    
    /// 여기서 타면 내릴 수 있는 정류장. 순환 노선은 두 방향이 같은 정류장을 써서, 이 방향으로 다니는 버스만 봐요
    func exitStops(in direction: Direction, after stopID: String) -> [BusStop] {
        var reachable = Set<String>()
        for pattern in patterns where runs(pattern, in: direction) {
            let ids = pattern.stops.map { stops.indices.contains($0) ? stops[$0].first : nil }
            guard let on = ids.indices.first(where: { ids[$0] == stopID && !pattern.noPickup.contains($0) }) else { continue }
            reachable.formUnion(ids[(on + 1)...].compactMap { $0 })
        }
        return direction.stops.compactMap(stop).filter { $0.id != stopID && reachable.contains($0.id) }
    }
}
