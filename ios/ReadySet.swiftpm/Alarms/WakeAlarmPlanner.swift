import Foundation

/// 예약할 Wake-up 알람 하나
struct PlannedWakeAlarm: Identifiable, Hashable {
    let shiftID: UUID
    let fireDate: Date          // 알람이 울릴 시각
    let workplaceName: String
    let shiftStart: Date
    var id: UUID { shiftID }
}

/// 근무 목록과 설정으로 Wake-up 알람 계획을 만들어요.
/// (AlarmKit 없이 계산만 해서 Playgrounds에서도 테스트 가능)
/// 화면(Home, Shifts)도 이 규칙을 그대로 써서, 보여주는 알람 = 실제로 예약되는 알람이 되게 해요.
enum WakeAlarmPlanner {
    /// 며칠 앞까지 예약할지
    static let lookAheadDays = 14

    /// 앞 근무가 끝나고 이 시간 안에 울릴 알람은 건너뜀 (방금 퇴근해서 아직 깨어 있음)
    /// 예전 규칙(4시간)은 너무 길었어요: 23시 퇴근 → 새벽 2시 기상이면 그 사이에 잠들 수 있어요.
    static let awakeAfterShift: TimeInterval = 60 * 60

    /// 이 근무의 Wake-up 알람 시각. 알람이 없으면 nil
    /// - 알람 시각이 이미 지남
    /// - 알람 시각에 다른 근무 중이거나, 그 근무가 끝난 지 1시간이 안 됨 (깨어 있음)
    /// "이 근무만 알람 끔"(`wakeUpAlarmOff`)은 여기서 보지 않아요:
    /// 화면은 꺼진 알람도 시각에 줄을 그어 보여줘야 해서, 끄기는 `plan`에서만 걸러요.
    static func wakeUpTime(for shift: Shift, among shifts: [Shift], settings: AlarmSettings, now: Date = .now) -> Date? {
        let wakeTime = AlarmCalculator.wakeUpTime(for: shift, settings: settings)
        guard wakeTime > now else { return nil }

        let isAwake = shifts.contains { other in
            other.id != shift.id
            && other.start < shift.start
            && other.start <= wakeTime
            && wakeTime < other.end.addingTimeInterval(awakeAfterShift)
        }
        return isAwake ? nil : wakeTime
    }

    /// 지금 예약되는 범위 안인지. 이보다 먼 알람은 앱을 열 때 예약돼요 (백그라운드에서 다시 예약하지 않음)
    static func isWithinScheduleWindow(_ fireDate: Date, now: Date = .now) -> Bool {
        fireDate <= now.addingTimeInterval(Double(lookAheadDays) * 24 * 3600)
    }
    
    /// 화면에 붙일 짧은 안내: 14일보다 먼 알람
    static let laterNote = "Set when you open the app closer to the day"
    
    /// 실제로 예약할 알람들 (사용자가 이 근무만 끈 알람은 빼고)
    static func plan(shifts: [Shift], settings: AlarmSettings, now: Date = .now) -> [PlannedWakeAlarm] {
        shifts
            .sorted { $0.start < $1.start }
            .filter { !$0.wakeUpAlarmOff }
            .compactMap { shift in
                guard let fireDate = wakeUpTime(for: shift, among: shifts, settings: settings, now: now),
                      isWithinScheduleWindow(fireDate, now: now)
                else { return nil }
                return PlannedWakeAlarm(
                    shiftID: shift.id,
                    fireDate: fireDate,
                    workplaceName: shift.workplace.name,
                    shiftStart: shift.start)
            }
    }
}
