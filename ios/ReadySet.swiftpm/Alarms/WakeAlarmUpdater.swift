import Foundation

/// 지금 예약돼 있는 알람의 내용 (알람 ID = 근무 ID → 내용 요약)
/// 바뀐 알람만 다시 예약하려고 기기에 기억해 둬요.
enum ScheduledAlarmLog {
    private static let key = "scheduledWakeAlarms"
    
    static func load() -> [UUID: String] {
        let raw = UserDefaults.standard.dictionary(forKey: key) as? [String: String] ?? [:]
        return Dictionary(uniqueKeysWithValues: raw.compactMap { id, value in
            UUID(uuidString: id).map { ($0, value) }
        })
    }
    
    static func save(_ log: [UUID: String]) {
        let raw = Dictionary(uniqueKeysWithValues: log.map { ($0.key.uuidString, $0.value) })
        UserDefaults.standard.set(raw, forKey: key)
    }
    
    /// 이 값이 같으면 알람을 다시 예약할 필요가 없어요 (시각, 직장 이름, 근무 시작이 같음)
    static func fingerprint(_ alarm: PlannedWakeAlarm) -> String {
        "\(alarm.fireDate.timeIntervalSince1970)|\(alarm.workplaceName)|\(alarm.shiftStart.timeIntervalSince1970)"
    }
}

/// 실제로 알람을 거는 곳 (앱은 AlarmKit, 테스트는 가짜)
protocol WakeAlarmBackend {
    /// 이 앱이 예약한 알람들. 지금 울리는 중인지도 함께
    func alarms() throws -> [(id: UUID, isRinging: Bool)]
    func cancel(_ id: UUID) throws
    func schedule(_ alarm: PlannedWakeAlarm) async throws
}

/// 계획과 지금 예약된 알람을 비교해서, 바뀐 것만 취소·예약해요.
enum WakeAlarmUpdater {
    struct Result {
        var log: [UUID: String]             // 다음에 비교할 때 쓸 기록
        var failed: Set<UUID> = []          // 원하는 시각에 걸리지 않은 근무
        var leftover: Set<UUID> = []        // 지우지 못해 남아 있는 알람
    }
    
    static func update(plan: [PlannedWakeAlarm], log savedLog: [UUID: String],
                       backend: some WakeAlarmBackend) async -> Result {
        let wanted = Dictionary(plan.map { ($0.shiftID, $0) }, uniquingKeysWith: { first, _ in first })
        var result = Result(log: savedLog)
        let existing: Set<UUID>
        var ringing: Set<UUID> = []
        
        if let alarms = try? backend.alarms() {
            existing = Set(alarms.map(\.id))
            ringing = Set(alarms.filter(\.isRinging).map(\.id))
            result.log = savedLog.filter { existing.contains($0.key) }   // 이미 울렸거나 사라진 알람은 잊기
        } else {
            existing = Set(savedLog.keys)   // 목록을 못 읽으면 마지막 기록을 믿어요 ("알람 없음"으로 보지 않기)
        }
        
        // 1. 더 이상 필요 없거나 내용이 바뀐 알람 취소
        for id in existing {
            if let alarm = wanted[id] {
                if result.log[id] == ScheduledAlarmLog.fingerprint(alarm) { continue }
            } else if ringing.contains(id) {
                continue    // 지금 울리는 알람은 앱을 열었다고 끄지 않아요. 사용자가 직접 꺼요
            }
            do {
                try backend.cancel(id)
                result.log[id] = nil
            } catch {
                result.leftover.insert(id)
            }
        }
        
        // 2. 아직 원하는 대로 걸리지 않은 알람 예약 (알람 ID = 근무 ID)
        for alarm in plan where wanted[alarm.shiftID] == alarm {
            let fingerprint = ScheduledAlarmLog.fingerprint(alarm)
            if result.log[alarm.shiftID] == fingerprint { continue }
            guard !result.leftover.contains(alarm.shiftID) else {
                result.failed.insert(alarm.shiftID)     // 옛 알람이 남아 있어서 새 시각으로 못 바꿈
                continue
            }
            do {
                try await backend.schedule(alarm)
                result.log[alarm.shiftID] = fingerprint
            } catch {
                print("⚠️ Could not schedule wake-up alarm: \(error)")
                result.failed.insert(alarm.shiftID)
            }
        }
        return result
    }
}
