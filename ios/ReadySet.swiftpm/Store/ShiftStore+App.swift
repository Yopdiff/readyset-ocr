import Foundation
import SwiftData

extension ShiftStore {
    /// 실제 앱용: 기기 저장소를 열고, 실패하면 메모리 저장소로 대신 시작
    static func persistent() -> ShiftStore {
        NotificationDelegate.shared.activate()
        return open(syncer: .live) {
            try ModelContainer(for: WorkplaceRecord.self, ShiftRecord.self)
        }
    }
}

extension AlarmSyncer {
    /// 진짜 알람(AlarmKit)과 알림
    static let live = AlarmSyncer(
        syncAlarms: { shifts, settings in await WakeAlarmSync.sync(shifts: shifts, settings: settings) },
        syncReminders: { shifts, settings in await ReminderScheduler.sync(shifts: shifts, settings: settings) }
    )
}
