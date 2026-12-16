import SwiftUI

/// Settings 탭에서 이동할 수 있는 화면들
enum SettingsRoute: Hashable {
    case wakeUpAlarm, alarmSound, shiftReminders, workplaces, weather, homeLocation, about
    case privacyPolicy, termsOfService, contactSupport
}

struct SettingsView: View {
    @EnvironmentObject private var store: ShiftStore
    @EnvironmentObject private var tutorial: TutorialController
    @ObservedObject private var weather = WeatherStore.shared
    @ObservedObject private var premium = PremiumAccess.shared
    @ObservedObject private var home = HomeLocationStore.shared
    @State private var isConfirmingErase = false
    
    var body: some View {
        let settings = store.alarmSettings
        
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Settings")
                        .font(AppFont.montserrat(28, .bold, relativeTo: .largeTitle))
                        .padding(.top, 24)
                    Text("Manage your alarms and workplaces.")
                        .font(AppFont.montserrat(12, relativeTo: .footnote))
                        .foregroundStyle(AppColor.primary.opacity(0.7))
                        .padding(.top, 4)
                    
                    SettingsSection(title: "Alarm Settings") {
                        SettingsRow(
                            title: "Default wake-up alarm",
                            subtitle: "\(TextFormat.longDuration(minutes: settings.wakeUpMinutesBefore)) before each shift",
                            route: .wakeUpAlarm
                        )
                        .tutorialTarget(.wakeUpAlarmRow)
                        // "Alarm sound" 줄은 숨겨 둠: 고른 소리가 아직 알람에 쓰이지 않고 소리 파일도 없어요.
                        // 소리 파일을 넣고 WakeAlarmScheduler에 연결하면 다시 보여주세요 (AlarmSoundSettingsView는 그대로 있음).
                    }
                    
                    SettingsSection(title: "Notifications") {
                        SettingsRow(
                            title: "Shift reminders",
                            subtitle: "Reminder times and notification permissions",
                            route: .shiftReminders
                        )
                        .tutorialTarget(.remindersRow)
                    }
                    
                    SettingsSection(title: "Workplaces") {
                        SettingsRow(
                            title: "Manage workplaces",
                            subtitle: "Names, pay, commute and bus times",
                            route: .workplaces
                        )
                    }
                    
                    SettingsSection(title: "Weather") {
                        SettingsRow(
                            title: "Commute weather",
                            subtitle: weather.isEnabled ? (weather.city?.displayName ?? "On · Choose a city") : "Off",
                            route: .weather,
                            isLocked: !premium.isUnlocked(.commuteWeather)   // 무료: 🔒 Locked
                        )
                    }
                    
                    // 교통 준비: 집 위치 (직장 위치는 Manage workplaces에서). 주소가 필요할 때만 보여요
                    if TransitFeature.needsAddresses {
                        SettingsSection(title: "Commute") {
                            SettingsRow(
                                title: "Home location",
                                subtitle: home.location?.summaryText ?? "Not set",
                                route: .homeLocation,
                                isLocked: !premium.isUnlocked(.transit)
                            )
                        }
                    }
                    
                    SettingsSection(title: "About") {
                        SettingsRow(
                            title: "App information",
                            subtitle: "Version, privacy & support",
                            route: .about
                        )
                    }
                    
                    // 개발·테스트용: 디버그 빌드에서만 보여요 (출시용 Release 빌드에는 안 들어감)
                    #if DEBUG
                    SettingsSection(title: "Developer") {
                        DeveloperRow(
                            title: "Load sample data",
                            subtitle: "Adds Café A, Restaurant B and a few shifts. Only works when the app is empty.",
                            isEnabled: store.workplaces.isEmpty && store.shifts.isEmpty
                        ) {
                            store.loadSampleData()
                        }
                        Divider().padding(.horizontal, 16)
                        DeveloperRow(
                            title: "Erase all data",
                            subtitle: "Deletes every workplace, shift and setting on this device.",
                            isDestructive: true
                        ) {
                            isConfirmingErase = true
                        }
                        Divider().padding(.horizontal, 16)
                        DeveloperRow(
                            title: "Restart tutorial",
                            subtitle: "Current step: \(tutorial.step?.rawValue ?? "none") · pending: \(UserDefaults.standard.bool(forKey: AppStorageKey.tutorialPending))"
                        ) {
                            tutorial.restart()
                        }
                        Divider().padding(.horizontal, 16)
                        // 무료 사용자 화면 미리 보기 (Premium 잠금 확인용)
                        Toggle(isOn: $premium.simulateFreeUser) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Simulate free user")
                                    .font(AppFont.montserrat(14, .semibold, relativeTo: .subheadline))
                                Text("Shows Premium features as locked.")
                                    .font(AppFont.montserrat(11, relativeTo: .caption))
                                    .foregroundStyle(AppColor.primary.opacity(0.7))
                            }
                        }
                        .tint(AppColor.primary)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 14)
                        Divider().padding(.horizontal, 16)
                        // Transit Assistant 상태별 화면 (샘플 데이터)
                        NavigationLink {
                            TransitSamplesView()
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Transit samples")
                                        .font(AppFont.montserrat(14, .semibold, relativeTo: .subheadline))
                                    Text("See every Transit Assistant state with sample data.")
                                        .font(AppFont.montserrat(11, relativeTo: .caption))
                                        .foregroundStyle(AppColor.primary.opacity(0.7))
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 14, weight: .semibold))
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 14)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        Divider().padding(.horizontal, 16)
                        OCRTestLinkRow()
                        ReminderTestLinkRow()
                        MascotTestLinkRow()
                        MascotAnimationTestLinkRow()
                        OnboardingResetRow()
                    }
                    #endif
                }
                .foregroundStyle(AppColor.primary)
                .padding(.horizontal, 24)
                .padding(.bottom, 24)
            }
            .background(AppColor.background)
            .toolbar(.hidden, for: .navigationBar)
            // 튜토리얼 말풍선
            .tutorialOverlay(tutorial, showing: [.wakeUpAlarm, .reminders, .finished]) { step in
                switch step {
                case .wakeUpAlarm:
                    tutorial.advance(from: .wakeUpAlarm, to: .reminders)
                case .reminders:
                    Task {
                        await NotificationPermission.request()
                        store.refreshReminders()
                        tutorial.advance(from: .reminders, to: .finished)
                    }
                case .finished:
                    tutorial.end()
                default:
                    break
                }
            }
            .navigationDestination(for: SettingsRoute.self) { route in
                switch route {
                case .about:
                    AboutView()
                case .wakeUpAlarm:
                    WakeUpAlarmSettingsView(initialMinutes: store.alarmSettings.wakeUpMinutesBefore)
                case .alarmSound:
                    AlarmSoundSettingsView(initialSound: store.alarmSettings.sound)
                case .shiftReminders:
                    ShiftRemindersSettingsView(initialSettings: store.alarmSettings)
                case .workplaces:
                    ManageWorkplacesView()
                case .weather:
                    WeatherSettingsView()
                case .homeLocation:
                    HomeLocationView()
                case .privacyPolicy:
                    SettingsDetailPlaceholder(title: "Privacy Policy")          // TODO: 출시 준비
                case .termsOfService:
                    SettingsDetailPlaceholder(title: "Terms of Service")        // TODO: 출시 준비
                case .contactSupport:
                    SettingsDetailPlaceholder(title: "Contact Support")         // TODO: 출시 준비
                }
            }
            .alert("Erase all data?", isPresented: $isConfirmingErase) {
                Button("Cancel", role: .cancel) { }
                Button("Erase", role: .destructive) {
                    store.eraseAllData()
                    home.location = nil      // 집 위치도 같이 지워요
                    weather.eraseAll()       // 날씨 설정·도시·저장된 예보도
                    TransitStore.shared.eraseAll()   // 받아 둔 버스 시간표도
                }
            } message: {
                Text("This deletes every workplace, shift and setting on this device. This can't be undone.")
            }
        }
    }
}

// MARK: - 제목 + 카드로 묶인 구역
struct SettingsSection<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content
    
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(AppFont.montserrat(17, .semibold, relativeTo: .headline))
            VStack(spacing: 0) {
                content
            }
            .cardStyle()
        }
        .padding(.top, 28)
    }
}

// MARK: - 누르면 다음 화면으로 가는 한 줄
struct SettingsRow: View {
    let title: String
    var subtitle: String? = nil
    let route: SettingsRoute
    var isLocked = false              // 잠긴 기능: 설명 대신 🔒 Locked (누르면 잠금 카드 화면)
    
    var body: some View {
        NavigationLink(value: route) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(AppFont.montserrat(14, .semibold, relativeTo: .subheadline))
                    if isLocked {
                        Label("Locked", systemImage: "lock.fill")
                            .font(AppFont.montserrat(11, relativeTo: .caption))
                            .foregroundStyle(AppColor.primary.opacity(0.7))
                    } else if let subtitle {
                        Text(subtitle)
                            .font(AppFont.montserrat(11, relativeTo: .caption))
                            .foregroundStyle(AppColor.primary.opacity(0.7))
                    }
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 14, weight: .semibold))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 개발용 버튼 줄 (TODO: 출시 전 삭제)
struct DeveloperRow: View {
    let title: String
    let subtitle: String
    var isEnabled = true
    var isDestructive = false
    let action: () -> Void
    
    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(AppFont.montserrat(14, .semibold, relativeTo: .subheadline))
                    .foregroundStyle(isDestructive ? Color.red : AppColor.primary)
                Text(subtitle)
                    .font(AppFont.montserrat(11, relativeTo: .caption))
                    .foregroundStyle(AppColor.primary.opacity(0.7))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.4)
    }
}

#Preview {
    SettingsView()
        .environmentObject(ShiftStore.sample)
        .environmentObject(TutorialController())
}
