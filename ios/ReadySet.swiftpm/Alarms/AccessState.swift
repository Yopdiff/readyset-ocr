import Foundation

/// 알람·알림 권한 상태 (화면에서 "꺼져 있어요" 안내에 써요)
enum AccessState: Equatable {
    case unknown        // 아직 모름 (확인 전, 또는 아직 물어보지 않음)
    case allowed        // 허용됨
    case denied         // 사용자가 거절함 → 설정 앱에서 켜야 해요
    case unavailable    // 이 빌드에서는 쓸 수 없음 (예: Playgrounds에서는 AlarmKit 권한 문구를 넣을 수 없음)
}
