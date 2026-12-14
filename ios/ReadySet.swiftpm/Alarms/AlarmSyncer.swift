import Foundation

/// Wake-up 알람을 맞춘 결과
struct WakeAlarmOutcome: Equatable {
    var access: AccessState
    var failedShiftIDs: Set<UUID> = []      // 권한은 있는데 예약에 실패한 근무 → 화면에 "Not set"
    var hasLeftoverAlarm = false            // 지웠어야 할 알람을 못 지움 → 엉뚱한 때 울릴 수 있음
}

/// 리마인더를 맞춘 결과
struct ReminderOutcome: Equatable {
    var access: AccessState
    var failedCount = 0
}

/// ShiftStore가 알람·리마인더를 맞출 때 부르는 곳.
/// 앱은 `.live`(AlarmKit + 알림), 테스트는 가짜를 넣어요.
struct AlarmSyncer {
    var syncAlarms: @MainActor ([Shift], AlarmSettings) async -> WakeAlarmOutcome
    var syncReminders: @MainActor ([Shift], AlarmSettings) async -> ReminderOutcome
}
