import SwiftUI

// MARK: - Premium 잠금 (한곳에 모아 둠)
// 화면은 "이 기능이 열려 있나요?"만 물어봐요: premium.isUnlocked(.earnings)
// Phase 6에서는 이 파일 안만 StoreKit 2 구매 확인으로 바꾸면 돼요. (가격은 코드에 넣지 않아요)
// 계산(수입 등)은 잠금과 상관없이 하고, 잠금은 화면에서만 걸어요.

/// Premium 기능. 지금은 셋 다 Premium이에요. 하나를 무료로 풀려면 isUnlocked만 고치면 돼요.
enum PremiumFeature: String, CaseIterable {
    case commuteWeather   // 출퇴근 날씨: 홈 날씨 줄, 리마인더 알림의 날씨 줄, Dashboard 날씨, Settings > Weather, 날씨 요청
    case transit          // Dashboard > Transit Assistant
    case earnings         // Dashboard > Earnings & Hours
}

@MainActor
final class PremiumAccess: ObservableObject {
    static let shared = PremiumAccess()

    #if DEBUG
    /// 테스트 빌드에서만: 무료 사용자처럼 보기 (Settings > Developer). 배포 빌드에는 없어요.
    static let simulateFreeUserKey = "dev.simulateFreeUser"
    @Published var simulateFreeUser = UserDefaults.standard.bool(forKey: PremiumAccess.simulateFreeUserKey) {
        didSet { UserDefaults.standard.set(simulateFreeUser, forKey: Self.simulateFreeUserKey) }
    }
    #endif

    func isUnlocked(_ feature: PremiumFeature) -> Bool {
        #if DEBUG
        if simulateFreeUser { return false }
        #endif
        return true   // Phase 6 전까지는 모두 열려 있어요
    }
}

/// 잠긴 기능 자리에 보여 줄 카드 (구매 버튼은 Phase 6에서)
struct PremiumLockedCard: View {
    let title: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label {
                Text("\(title) is a Premium feature")
                    .font(AppFont.montserrat(14, .semibold, relativeTo: .body))
            } icon: {
                Image(systemName: "lock.fill")
            }
            Text("Premium is coming soon.")
                .font(AppFont.montserrat(12, relativeTo: .caption))
                .foregroundStyle(AppColor.primary.opacity(0.7))
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle()
    }
}
