import Foundation
import SwiftUI

/// 고른 노선의 시간표를 받아 기기에 저장해요. 저장한 뒤에는 인터넷 없이도 동작해요.
/// 시간표는 tools/transit이 매일 만들어 GitHub의 transit-data 브랜치에 올려요. 보내는 정보는 노선 번호뿐이에요.
@MainActor
final class TransitStore: ObservableObject {
    static let shared = TransitStore()

    /// 지금은 캘거리만 지원해요
    static let cityID = "calgary"
    static let cityName = "Calgary"
    static let attribution = "Contains information licensed under the Open Government Licence – City of Calgary."

    private static let source = URL(string: "https://raw.githubusercontent.com/Yopdiff/readyset-ocr/transit-data/")!
    private static let refreshAfter: TimeInterval = 24 * 3600     // 하루에 한 번
    private static let retryAfter: TimeInterval = 10 * 60         // 실패하면 10분 뒤에 다시

    @Published private(set) var timetables: [String: BusTimetable] = [:]   // "calgary/3" → 시간표
    @Published private(set) var loading: Set<String> = []

    private let folder = URL.applicationSupportDirectory.appending(path: "Transit", directoryHint: .isDirectory)
    private var lastAttempt: [String: Date] = [:]
    private var generation = 0                                    // Erase all data 뒤에 늦게 온 응답은 버려요

    private init() {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: folder.appending(path: Self.cityID), includingPropertiesForKeys: nil)) ?? []
        for file in files where file.pathExtension == "json" {
            guard let data = try? Data(contentsOf: file), let timetable = Self.decode(data) else { continue }
            timetables["\(Self.cityID)/\(file.deletingPathExtension().lastPathComponent)"] = timetable
        }
    }

    // MARK: 받기

    /// 직장에 정해 둔 버스의 시간표를 하루에 한 번 새로 받아요. 고른 버스가 없으면 아무 요청도 안 해요.
    /// - shifts: 목록에서 지운 직장이라도 남겨 둔 근무가 있으면 그 버스도 새로 받아요
    func refreshIfNeeded(workplaces: [Workplace], shifts: [Shift], now: Date = .now) {
        guard PremiumAccess.shared.isUnlocked(.transit) else { return }
        let commutes = Set((workplaces + shifts.filter { $0.end > now }.map(\.workplace)).map(\.commute))
        let trips = commutes.flatMap { [$0.toWork, $0.home] }.compactMap { $0 }
        for key in Set(trips.map(Self.key)) where needsRefresh(key, now: now) {
            // 바로 표시해 둬요: 앱을 켤 때 여러 번 불려도 한 번만 받고, "받는 중"으로 보이게
            loading.insert(key)
            lastAttempt[key] = now
            Task { await download(key) }
        }
    }

    /// 노선을 고를 때: 저장된 것이 새것이면 그대로, 아니면 받아요. 실패하면 저장된 것이라도 써요
    func timetable(routeID: String) async -> BusTimetable? {
        let key = "\(Self.cityID)/\(routeID)"
        if isFresh(key, now: .now), let saved = timetables[key] { return saved }
        return await download(key) ?? timetables[key]
    }

    /// 노선 목록 (고르는 화면을 열 때마다)
    func routes() async -> [BusRouteIndex.Route]? {
        guard let data = await Self.fetch("\(Self.cityID)/index"),
              let index = try? JSONDecoder().decode(BusRouteIndex.self, from: data),
              index.version == BusTimetable.supportedVersion
        else { return nil }
        return index.routes
    }

    func eraseAll() {
        generation += 1
        timetables = [:]
        lastAttempt = [:]
        try? FileManager.default.removeItem(at: folder)
    }

    private func isFresh(_ key: String, now: Date) -> Bool {
        let attributes = try? FileManager.default.attributesOfItem(atPath: file(key).path)
        guard let saved = attributes?[.modificationDate] as? Date else { return false }
        return abs(now.timeIntervalSince(saved)) < Self.refreshAfter
    }

    private func needsRefresh(_ key: String, now: Date) -> Bool {
        guard !loading.contains(key), timetables[key] == nil || !isFresh(key, now: now) else { return false }
        return lastAttempt[key].map { now.timeIntervalSince($0) >= Self.retryAfter } ?? true
    }

    @discardableResult
    private func download(_ key: String) async -> BusTimetable? {
        lastAttempt[key] = .now
        loading.insert(key)
        defer { loading.remove(key) }
        let started = generation
        // 읽을 수 없는 파일이면 저장된 시간표를 그대로 둬요
        guard let data = await Self.fetch(key), let timetable = Self.decode(data), started == generation else { return nil }
        let target = file(key)
        try? FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: target, options: .atomic)
        timetables[key] = timetable
        return timetable
    }

    private func file(_ key: String) -> URL { folder.appending(path: "\(key).json") }

    private static func key(_ trip: BusTrip) -> String { "\(trip.cityID)/\(trip.routeID)" }

    private static func decode(_ data: Data) -> BusTimetable? {
        guard let timetable = try? JSONDecoder().decode(BusTimetable.self, from: data),
              timetable.version == BusTimetable.supportedVersion else { return nil }
        return timetable
    }

    private static func fetch(_ path: String) async -> Data? {
        // 파일 이름에 쓸 수 있는 글자만 (목록도 인터넷에서 받으니까요)
        guard path.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "/") }) else { return nil }
        var request = URLRequest(url: source.appending(path: "\(path).json"))
        request.timeoutInterval = 20
        request.cachePolicy = .reloadIgnoringLocalCacheData
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return data
    }

    // MARK: 화면·알림에 보여 줄 내용

    /// 시간표가 새로 왔는지 알아보는 용도
    var builtDates: [String: String] { timetables.mapValues(\.built) }
    
    func savedTimetable(for trip: BusTrip) -> BusTimetable? { timetables[Self.key(trip)] }

    func state(_ direction: TransitDirection, for shift: Shift?, now: Date) -> TransitState {
        guard let shift else { return .noShift }
        let workplace = shift.workplace
        guard let trip = direction == .toWork ? workplace.commute.toWork : workplace.commute.home else {
            return .setup(workplace)
        }
        guard let timetable = savedTimetable(for: trip) else {
            return loading.contains(Self.key(trip)) ? .loading : .error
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
                          detail: Self.noBusText(direction, trip: trip, shift: shift, next: next))
        case .notPublished: return .notPublished
        case .stopsChanged: return .stopsChanged(workplace)
        }
    }

    private static func noBusText(_ direction: TransitDirection, trip: BusTrip, shift: Shift, next: BusCommute?) -> String {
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
    /// - firesAt: 알림이 울리는 시각. 그때 이미 나갔어야 하는 버스는 적지 않아요
    func reminderText(for shift: Shift, firesAt: Date) -> String? {
        guard PremiumAccess.shared.isUnlocked(.transit) else { return nil }
        var lines: [String] = []
        switch state(.toWork, for: shift, now: .distantPast) {
        case .ready(let plan) where plan.departure < firesAt: break
        case .ready(let plan):
            lines.append("\(plan.bus.trip.vehicleName) at \(plan.bus.ride.departure.shortTimeText). Leave by \(plan.departure.shortTimeText).")
        case .noBus(_, _, let text):
            lines.append(text)
        default: break
        }
        // 퇴근 버스는 조심해야 할 때만: 막차이거나 아예 없을 때
        switch state(.afterWork, for: shift, now: .distantPast) {
        case .ready(let plan) where plan.bus.isLast:
            lines.append("Only one bus home after your shift: \(plan.bus.ride.departure.shortTimeText).")
        case .noBus(_, _, let text):
            lines.append(text)
        default: break
        }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }
}
