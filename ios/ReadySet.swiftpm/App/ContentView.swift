import SwiftUI

enum AppTab: Hashable {
    case home, shifts, dashboard, settings
}

/// 어느 화면에서든 탭을 바꾸는 동작 ("인터폰"). ContentView가 한 번만 넣어 줘요.
/// 쓰는 법: @Environment(\.openTab) private var openTab  →  openTab?(.dashboard)
/// 탭이 없는 곳(미리보기, Dev 화면)에서는 nil이라 아무 일도 하지 않아요.
struct OpenTabAction {
    let action: (AppTab) -> Void
    func callAsFunction(_ tab: AppTab) { action(tab) }
}

extension EnvironmentValues {
    @Entry var openTab: OpenTabAction? = nil
}

enum ShiftsMode: Hashable {
    case calendar, list
}

struct ContentView: View {
    @State private var selectedTab: AppTab = .home
    @State private var shiftsMode: ShiftsMode = .calendar
    @State private var shiftsFocusDate: Date = .now
    @State private var hasSeenSaveWarning = false
    
    @StateObject private var store = ShiftStore.persistent()   // 기기에 저장된 데이터
    @StateObject private var tutorial = TutorialController()   // 튜토리얼 진행 상태
    @Environment(\.scenePhase) private var scenePhase          // 앱이 화면에 있는지
    @AppStorage(AppStorageKey.hasCompletedOnboarding) private var hasCompletedOnboarding = false
    @State private var hasSeenStorageWarning = false
    @ObservedObject private var weather = WeatherStore.shared  // 출퇴근 날씨 (조건이 맞을 때만 요청)
    @ObservedObject private var premium = PremiumAccess.shared  // Premium 잠금 상태
    
    var body: some View {
        ZStack {
            if hasCompletedOnboarding {
                mainTabs
                    .transition(.opacity)
            } else {
                OnboardingView()
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.35), value: hasCompletedOnboarding)
        .preferredColorScheme(.light)
        .modifier(TransitUpdates(store: store))
        .environmentObject(store)
        .environmentObject(tutorial)
        // 앱으로 돌아올 때마다 (권한 창을 닫은 직후 포함) 리마인더 다시 맞추기
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                store.refreshReminders()
                weather.refreshIfNeeded(shifts: store.shifts)
            }
        }
        // 근무 추가·삭제·시간 변경 → 날씨가 필요한지 다시 확인 (필요 없거나 10분 안이면 요청 안 함)
        .onChange(of: store.shifts) { _, shifts in
            weather.refreshIfNeeded(shifts: shifts)
        }
        // 새 예보·요청 실패·날씨 켜기/끄기·도시 변경 → 아직 울리지 않은 리마인더의 날씨 줄 다시 맞추기
        // (저장된 예보만 써요. 날씨를 다시 요청하지 않아요)
        .onChange(of: weather.forecast?.fetchedAt) { _, _ in store.refreshReminders() }
        .onChange(of: weather.lastAttemptFailed) { _, _ in store.refreshReminders() }
        .onChange(of: weather.isEnabled) { _, _ in store.refreshReminders() }
        .onChange(of: weather.city) { _, _ in store.refreshReminders() }
        // Premium이 바뀌면 (구매, 테스트용 Simulate free user) 알림의 날씨 줄을 다시 맞추고, 날씨가 필요한지 확인
        .onChange(of: premium.isUnlocked(.commuteWeather)) { _, _ in
            store.refreshReminders()
            weather.refreshIfNeeded(shifts: store.shifts)
        }
        // 이미 근무·직장이 있는 사람(업데이트한 기존 사용자)은 온보딩을 건너뛰어요
        .task {
            if !hasCompletedOnboarding, !store.shifts.isEmpty || !store.workplaces.isEmpty {
                hasCompletedOnboarding = true
            }
            // 앱을 처음 켤 때(cold launch)는 scenePhase 변화가 안 올 수 있어서 여기서도 확인
            weather.refreshIfNeeded(shifts: store.shifts)
        }
        // 온보딩 끝 → (Show me how를 눌렀다면) 튜토리얼 시작
        .onChange(of: hasCompletedOnboarding) { _, completed in
            if completed {
                selectedTab = .home
                tutorial.startIfPending()
            }
        }
        // 튜토리얼이 탭 이동을 요청하면 이동
        .onChange(of: tutorial.requestedTab) { _, tab in
            if let tab {
                selectedTab = tab
                tutorial.requestedTab = nil
            }
        }
        // 저장소를 못 열었으면 알려 주기 (조용히 넘어가면 알람이 안 울리는 걸 사용자가 몰라요)
        .alert(
            "Couldn't open your saved shifts",
            isPresented: Binding(
                get: { store.isUsingTemporaryStorage && !hasSeenStorageWarning },
                set: { if !$0 { hasSeenStorageWarning = true } }
            )
        ) {
            Button("OK", role: .cancel) { }
        } message: {
            Text("Shifts you add now won't be saved, and wake-up alarms won't be set. Please close and reopen the app.")
        }
        // 마지막 변경을 저장하지 못했으면 알려 주기 (저장되면 다음 실패 때 다시 알릴 수 있게 되돌림)
        .alert(
            "Your latest change isn't saved yet",
            isPresented: Binding(
                get: { store.hasUnsavedChanges && !hasSeenSaveWarning },
                set: { if !$0 { hasSeenSaveWarning = true } }
            )
        ) {
            Button("OK", role: .cancel) { }
        } message: {
            Text("It may be lost if you close the app. ReadySet will try again when you come back to it. If this keeps happening, check your iPhone's free storage.")
        }
        .onChange(of: store.hasUnsavedChanges) { _, isUnsaved in
            if !isUnsaved { hasSeenSaveWarning = false }
        }
    }
    
    /// Home · Shifts · Dashboard · Settings 탭
    private var mainTabs: some View {
        TabView(selection: $selectedTab) {
            HomeView(
                shifts: store.shifts,
                onOpenCalendar: { date in
                    shiftsFocusDate = date
                    shiftsMode = .calendar
                    selectedTab = .shifts
                },
                onOpenList: {
                    shiftsFocusDate = .now
                    shiftsMode = .list
                    selectedTab = .shifts
                }
            )
            .tabItem { Label("Home", systemImage: "house") }
            .tag(AppTab.home)
            
            ShiftsView(shifts: store.shifts, mode: $shiftsMode, selectedDate: $shiftsFocusDate)
                .tabItem { Label("Shifts", systemImage: "calendar") }
                .tag(AppTab.shifts)
            
            DashboardView(shifts: store.shifts)
                .tabItem { Label("Dashboard", systemImage: "square.grid.2x2") }
                .tag(AppTab.dashboard)
            
            SettingsView()
                .tabItem { Label("Settings", systemImage: "gearshape") }
                .tag(AppTab.settings)
        }
        .tint(AppColor.primary)
        .environment(\.openTab, OpenTabAction { selectedTab = $0 })   // 홈 날씨 줄 › → Dashboard 등
    }
}

#Preview {
    ContentView()
}

/// 버스 시간표를 제때 받고 (고른 노선만, 하루에 한 번), 바뀌면 리마인더의 버스 줄을 다시 맞춰요.
/// 기상 알람 시각은 절대 바꾸지 않아요.
private struct TransitUpdates: ViewModifier {
    @ObservedObject var store: ShiftStore
    @ObservedObject private var transit = TransitStore.shared
    @ObservedObject private var premium = PremiumAccess.shared
    @Environment(\.scenePhase) private var scenePhase

    init(store: ShiftStore) { self.store = store }

    func body(content: Content) -> some View {
        content
            .task { refresh() }
            .onChange(of: scenePhase) { _, phase in if phase == .active { refresh() } }
            .onChange(of: store.workplaces) { _, _ in refresh() }
            .onChange(of: premium.isUnlocked(.transit)) { _, _ in
                refresh()
                store.refreshReminders()
            }
            .onChange(of: transit.builtDates) { _, _ in store.refreshReminders() }
    }

    private func refresh() {
        transit.refreshIfNeeded(workplaces: store.workplaces, shifts: store.shifts)
    }
}
