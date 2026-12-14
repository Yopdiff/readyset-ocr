import Foundation

/// 기기에 저장하는 값의 이름 (오타 방지용으로 한곳에 모음)
enum AppStorageKey {
    static let userName = "userName"
    static let hasCompletedOnboarding = "hasCompletedOnboarding"
    static let tutorialPending = "tutorialPending"      // Show me how를 눌렀는지 (튜토리얼에서 사용)
}
