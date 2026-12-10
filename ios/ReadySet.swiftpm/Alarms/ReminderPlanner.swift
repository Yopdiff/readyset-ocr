import Foundation

/// 보낼 리마인더 하나
struct PlannedReminder: Equatable {
    let shift: Shift
    let minutes: Int        // 근무 몇 분 전
    let fireDate: Date
    
    var id: String { "\(ReminderPlanner.prefix)\(shift.id)-\(minutes)" }
}

/// 리마인더 계획 (알림 기능 없이 계산만 해서 테스트할 수 있어요)
enum ReminderPlanner {
    /// 우리 앱 리마인더 알림만 구분하기 위한 이름 앞부분
    static let prefix = "shift-reminder-"
    /// 앱을 열어 달라는 알림. 같은 앞부분을 써서 다시 맞출 때 함께 관리돼요
    static let keepAliveID = prefix + "keep-alarms-coming"
    /// iPhone 한도(64개)보다 조금 적게. 한 자리는 keepAlive 알림 몫
    static let maxPending = 60
    
    /// 앞으로 울릴 리마인더 (가까운 순서, 한도까지). 리마인더가 꺼져 있으면 없음
    static func plan(shifts: [Shift], settings: AlarmSettings, now: Date = .now) -> [PlannedReminder] {
        guard settings.remindersEnabled else { return [] }
        let all = shifts.filter { !$0.remindersOff }.flatMap { shift in
            Set(settings.reminderMinutesBefore).map { minutes in
                PlannedReminder(shift: shift, minutes: minutes,
                                fireDate: shift.start.addingTimeInterval(-Double(minutes) * 60))
            }
        }
        return Array(all.filter { $0.fireDate > now }
            .sorted { $0.fireDate < $1.fireDate }
            .prefix(maxPending - 1))
    }
    
    /// 앱을 오래 안 열면 14일 너머 근무엔 알람이 안 걸려요 → 그 전에 앱을 열라고 알리는 시각.
    /// 14일 너머에 알람이 필요한 근무가 있을 때만, 12일 뒤 저녁 7시. 앱을 열 때마다 다시 뒤로 밀려요.
    static func keepAliveFireDate(shifts: [Shift], settings: AlarmSettings, now: Date = .now,
                                  calendar: Calendar = .current) -> Date? {
        let needsLater = shifts.contains { shift in
            !shift.wakeUpAlarmOff
            && !WakeAlarmPlanner.isWithinScheduleWindow(AlarmCalculator.wakeUpTime(for: shift, settings: settings), now: now)
        }
        guard needsLater,
              let day = calendar.date(byAdding: .day, value: WakeAlarmPlanner.lookAheadDays - 2, to: now)
        else { return nil }
        return calendar.date(bySettingHour: 19, minute: 0, second: 0, of: day)
    }
}
