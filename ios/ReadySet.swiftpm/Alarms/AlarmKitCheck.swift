import Foundation

#if canImport(AlarmKit)
import AlarmKit
#endif

/// AlarmKit을 쓸 수 있는 환경인지 확인. 출시 빌드에도 필요해요: 알람 권한 설명 문구가 없으면 알람을 예약하지 않고 "사용 불가"로 알려요
enum AlarmKitCheck {
    /// Playgrounds가 AlarmKit을 알고 있는지
    static var canImport: Bool {
#if canImport(AlarmKit)
        return true
#else
        return false
#endif
    }
    
    /// 앱 설정에 알람 권한 설명 문구가 있는지
    static var hasUsageDescription: Bool {
        Bundle.main.object(forInfoDictionaryKey: "NSAlarmKitUsageDescription") != nil
    }
}
