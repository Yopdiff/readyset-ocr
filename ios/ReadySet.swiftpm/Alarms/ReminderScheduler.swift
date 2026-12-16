import Foundation
import UserNotifications

/// 근무 목록과 설정을 보고 Shift reminder 알림을 다시 예약해요.
enum ReminderScheduler {
    
    /// 리마인더를 다시 맞추고, 알림 권한 상태와 실패한 개수를 돌려줘요.
    /// 보낼 리마인더가 처음 생겼을 때 알림 권한을 물어봐요 (튜토리얼을 건너뛰어도 리마인더가 오게).
    @discardableResult
    static func sync(shifts: [Shift], settings: AlarmSettings, now: Date = .now) async -> ReminderOutcome {
        let center = UNUserNotificationCenter.current()
        
        // 1. 무엇을 보낼지 (계산은 ReminderPlanner)
        let plans = ReminderPlanner.plan(shifts: shifts, settings: settings, now: now)
        // "앱을 열어 알람을 이어가세요" 알림은 리마인더 설정과 상관없이: 알람을 지키는 용도
        let keepAliveDate = ReminderPlanner.keepAliveFireDate(shifts: shifts, settings: settings, now: now)
        
        // 2. 권한: 보낼 알림이 있을 때 처음 물어보기
        var status = await center.notificationSettings().authorizationStatus
        if status == .notDetermined, !plans.isEmpty || keepAliveDate != nil {
            _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
            status = await center.notificationSettings().authorizationStatus
        }
        
        // 3. 더 이상 필요 없는 것만 지우기. 필요한 리마인더는 같은 이름으로 덮어써요
        //    (전부 지우고 다시 넣으면, 중간에 실패했을 때 있던 리마인더까지 사라져요)
        var wantedIDs = Set(plans.map(\.id))
        if keepAliveDate != nil { wantedIDs.insert(ReminderPlanner.keepAliveID) }
        let staleIDs = await center.pendingNotificationRequests().map(\.identifier)
            .filter { $0.hasPrefix(ReminderPlanner.prefix) && !wantedIDs.contains($0) }
        center.removePendingNotificationRequests(withIdentifiers: staleIDs)
        
        guard status == .authorized || status == .provisional else { return ReminderOutcome(access: access(status)) }
        
        // 권한 창에서 기다린 시간만큼 늦게 울리지 않게, 예약 직전 시각으로 다시 계산
        let sendTime = Date.now
        var failedCount = 0
        
        // 4. 앱을 열어 달라는 알림 (14일 너머 근무가 있을 때만)
        if let keepAliveDate, keepAliveDate > sendTime {
            let content = UNMutableNotificationContent()
            content.title = "Keep your wake-up alarms coming"
            content.body = "Open ReadySet. Alarms are set up to 2 weeks ahead, and your later shifts don't have alarms yet."
            content.sound = .default
            let trigger = UNTimeIntervalNotificationTrigger(
                timeInterval: keepAliveDate.timeIntervalSince(sendTime), repeats: false)
            do {
                try await center.add(UNNotificationRequest(
                    identifier: ReminderPlanner.keepAliveID, content: content, trigger: trigger))
            } catch {
                failedCount += 1
            }
        }
        
        // 5. 리마인더
        for plan in plans where plan.fireDate > sendTime {
            let content = UNMutableNotificationContent()
            content.title = "Upcoming shift"
            // 출퇴근 날씨 줄 (저장된 예보만 사용. 날씨가 꺼져 있으면 없음)
            let weatherLine = await MainActor.run {
                WeatherStore.shared.reminderText(for: plan.shift, now: sendTime)
            }
            // 버스 줄 (저장된 시간표만 사용. 정해 둔 버스가 없으면 없음)
            let busLine = await MainActor.run {
                TransitStore.shared.reminderText(for: plan.shift, firesAt: plan.fireDate)
            }
            content.body = [message(for: plan.shift, minutes: plan.minutes), busLine, weatherLine]
                .compactMap { $0 }
                .joined(separator: "\n")
            content.sound = .default
            
            // "지금부터 몇 초 뒤"로 예약: 시간대를 바꿔도 근무 시작 기준으로 정확히 울려요
            // (날짜·시각으로 예약하면 시간대가 바뀌었을 때 엉뚱한 시각에 울려요)
            let trigger = UNTimeIntervalNotificationTrigger(
                timeInterval: max(1, plan.fireDate.timeIntervalSince(sendTime)), repeats: false)
            
            let request = UNNotificationRequest(
                identifier: plan.id,
                content: content,
                trigger: trigger)
            do {
                try await center.add(request)
            } catch {
                print("⚠️ Could not schedule reminder: \(error)")
                failedCount += 1
            }
        }
        return ReminderOutcome(access: .allowed, failedCount: failedCount)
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
