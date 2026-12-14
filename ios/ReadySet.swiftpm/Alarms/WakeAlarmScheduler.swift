import SwiftUI

#if canImport(AlarmKit)
import AlarmKit
#endif

/// Wake-up 알람을 근무·설정에 맞게 다시 예약해요.
/// 알람 설명 문구(Info.plist)가 없으면(= Playgrounds) 아무것도 하지 않고 `.unavailable`을 돌려줘요.
enum WakeAlarmSync {
    /// 알람을 다시 예약하고, 권한 상태와 실패한 근무를 돌려줘요 (화면에서 "Not set" 안내용)
    static func sync(shifts: [Shift], settings: AlarmSettings) async -> WakeAlarmOutcome {
        guard AlarmKitCheck.hasUsageDescription else { return WakeAlarmOutcome(access: .unavailable) }
#if canImport(AlarmKit)
        if #available(iOS 26.0, *) {
            let plan = WakeAlarmPlanner.plan(shifts: shifts, settings: settings)
            return await WakeAlarmScheduler.apply(plan)
        }
#endif
        return WakeAlarmOutcome(access: .unavailable)
    }
}

#if canImport(AlarmKit)
/// 알람에 붙일 추가 정보 (지금은 비어 있음)
@available(iOS 26.0, *)
struct ShiftAlarmMetadata: AlarmMetadata {}

@available(iOS 26.0, *)
enum WakeAlarmScheduler {
    /// 권한을 확인하고, 바뀐 알람만 취소·예약해요 (비교는 WakeAlarmUpdater)
    static func apply(_ plan: [PlannedWakeAlarm]) async -> WakeAlarmOutcome {
        let manager = AlarmManager.shared
        
        // 권한: 예약할 알람이 생겼을 때 처음 물어봐요 (앱을 켜자마자 묻지 않게)
        if manager.authorizationState == .notDetermined {
            guard !plan.isEmpty else { return WakeAlarmOutcome(access: .unknown) }
            _ = try? await manager.requestAuthorization()
        }
        switch manager.authorizationState {
        case .authorized: break
        case .denied: return WakeAlarmOutcome(access: .denied)
        default: return WakeAlarmOutcome(access: .unknown)
        }
        
        let result = await WakeAlarmUpdater.update(
            plan: plan, log: ScheduledAlarmLog.load(), backend: AlarmKitBackend())
        ScheduledAlarmLog.save(result.log)
        return WakeAlarmOutcome(access: .allowed, failedShiftIDs: result.failed,
                                hasLeftoverAlarm: !result.leftover.isEmpty)
    }
    
    static func configuration(for item: PlannedWakeAlarm) -> AlarmManager.AlarmConfiguration<ShiftAlarmMetadata> {
        let time = item.shiftStart.formatted(date: .omitted, time: .shortened)
        let alert = AlarmPresentation.Alert(
            title: "\(item.workplaceName) shift at \(time)",
            stopButton: AlarmButton(text: "Stop", textColor: .white, systemImageName: "stop.circle"),
            secondaryButton: nil,
            secondaryButtonBehavior: nil)

        let attributes = AlarmAttributes(
            presentation: AlarmPresentation(alert: alert),
            metadata: ShiftAlarmMetadata(),
            tintColor: AppColor.primary)

        return .alarm(schedule: .fixed(item.fireDate), attributes: attributes)
    }
}

/// AlarmKit에 실제로 예약·취소하는 부분
@available(iOS 26.0, *)
struct AlarmKitBackend: WakeAlarmBackend {
    func alarms() throws -> [(id: UUID, isRinging: Bool)] {
        try AlarmManager.shared.alarms.map { (id: $0.id, isRinging: $0.state == .alerting) }
    }
    
    func cancel(_ id: UUID) throws {
        try AlarmManager.shared.cancel(id: id)
    }
    
    func schedule(_ alarm: PlannedWakeAlarm) async throws {
        _ = try await AlarmManager.shared.schedule(
            id: alarm.shiftID, configuration: WakeAlarmScheduler.configuration(for: alarm))
    }
}
#endif
