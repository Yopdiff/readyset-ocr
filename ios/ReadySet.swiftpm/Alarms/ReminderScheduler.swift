import Foundation
import UserNotifications

/// 근무 목록과 설정을 보고 Shift reminder 알림을 다시 예약해요.
enum ReminderScheduler {
    
    /// 우리 앱 리마인더 알림만 구분하기 위한 이름 앞부분
    private static let prefix = "shift-reminder-"
    
    /// iPhone 한도(64개)보다 조금 적게
    private static let maxPending = 60
    
    /// 리마인더를 다시 예약하고, 알림 권한 상태를 돌려줘요.
    /// 보낼 리마인더가 처음 생겼을 때 알림 권한을 물어봐요 (튜토리얼을 건너뛰어도 리마인더가 오게).
    @discardableResult
    static func sync(shifts: [Shift], settings: AlarmSettings, now: Date = .now) async -> AccessState {
        let center = UNUserNotificationCenter.current()
        
        // 1. 예전에 예약한 리마인더 전부 지우기
        let pending = await center.pendingNotificationRequests()
        let oldIDs = pending.map(\.identifier).filter { $0.hasPrefix(prefix) }
        center.removePendingNotificationRequests(withIdentifiers: oldIDs)
        
        var status = await center.notificationSettings().authorizationStatus
        
        // 2. "앱을 열어 알람을 이어가세요" 알림이 필요한지 (리마인더 설정과 상관없이: 알람을 지키는 용도)
        let keepAliveDate = keepAliveFireDate(shifts: shifts, settings: settings, now: now)
        
        // 3. 앞으로 울릴 리마인더 목록 만들기 (가까운 순서). 리마인더가 꺼져 있으면 없음
        var plans: [(shift: Shift, minutes: Int, fireDate: Date)] = []
        for shift in shifts where settings.remindersEnabled && !shift.remindersOff {
            for minutes in settings.reminderMinutesBefore {
                let fireDate = shift.start.addingTimeInterval(-Double(minutes) * 60)
                if fireDate > now {
                    plans.append((shift, minutes, fireDate))
                }
            }
        }
        plans.sort { $0.fireDate < $1.fireDate }
        
        // 4. 권한: 보낼 리마인더가 있을 때 처음 물어보기. 허용되지 않았으면 여기서 끝
        if status == .notDetermined, !plans.isEmpty || keepAliveDate != nil {
            _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
            status = await center.notificationSettings().authorizationStatus
        }
        guard status == .authorized || status == .provisional else { return access(status) }
        
        // 권한 창에서 기다린 시간만큼 늦게 울리지 않게, 예약 직전 시각으로 다시 계산
        let sendTime = Date.now
        
        // 5. 앱을 열어 달라는 알림 (14일 너머 근무가 있을 때만)
        if let keepAliveDate, keepAliveDate > sendTime {
            let content = UNMutableNotificationContent()
            content.title = "Keep your wake-up alarms coming"
            content.body = "Open ReadySet. Alarms are set up to 2 weeks ahead, and your later shifts don't have alarms yet."
            content.sound = .default
            let trigger = UNTimeIntervalNotificationTrigger(
                timeInterval: keepAliveDate.timeIntervalSince(sendTime), repeats: false)
            try? await center.add(UNNotificationRequest(identifier: keepAliveID, content: content, trigger: trigger))
        }
        
        // 6. 리마인더는 나머지 자리만큼 (iPhone 한도 안에서)
        for plan in plans.filter({ $0.fireDate > sendTime }).prefix(maxPending - 1) {
            let content = UNMutableNotificationContent()
            content.title = "Upcoming shift"
            // 출퇴근 날씨 줄 (저장된 예보만 사용. 날씨가 꺼져 있으면 없음)
            let weatherLine = await MainActor.run {
                WeatherStore.shared.reminderText(for: plan.shift, now: sendTime)
            }
            content.body = [message(for: plan.shift, minutes: plan.minutes), weatherLine]
                .compactMap { $0 }
                .joined(separator: "\n")
            content.sound = .default
            
            // "지금부터 몇 초 뒤"로 예약: 시간대를 바꿔도 근무 시작 기준으로 정확히 울려요
            // (날짜·시각으로 예약하면 시간대가 바뀌었을 때 엉뚱한 시각에 울려요)
            let trigger = UNTimeIntervalNotificationTrigger(
                timeInterval: max(1, plan.fireDate.timeIntervalSince(sendTime)), repeats: false)
            
            let request = UNNotificationRequest(
                identifier: "\(prefix)\(plan.shift.id)-\(plan.minutes)",
                content: content,
                trigger: trigger)
            try? await center.add(request)
        }
        return .allowed
    }
    
    /// 이 앱이 예약한 알림인 걸 알도록 같은 앞부분을 써요 (다시 맞출 때 함께 지워짐)
    private static let keepAliveID = prefix + "keep-alarms-coming"
    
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
    
    private static func access(_ status: UNAuthorizationStatus) -> AccessState {
        switch status {
        case .authorized, .provisional: .allowed
        case .denied: .denied
        default: .unknown
        }
    }
    
    /// 예: "Café A · Thu, Nov 26 at 6:00 PM (in 12 hours)"
    private static func message(for shift: Shift, minutes: Int) -> String {
        let day = shift.start.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        let time = shift.start.formatted(date: .omitted, time: .shortened)
        return "\(shift.workplace.name) · \(day) at \(time) (in \(leadText(minutes)))"
    }
    
    /// 30 → "30 minutes", 60 → "1 hour", 720 → "12 hours"
    private static func leadText(_ minutes: Int) -> String {
        if minutes < 60 { return "\(minutes) minutes" }
        let hours = minutes / 60
        return hours == 1 ? "1 hour" : "\(hours) hours"
    }
}
