import SwiftUI

enum AppTab: Hashable {
    case home, shifts, settings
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
        .environmentObject(store)
        .environmentObject(tutorial)
        // 앱으로 돌아올 때마다 (권한 창을 닫은 직후 포함) 리마인더 다시 맞추기
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                store.refreshReminders()
            }
        }
        // 이미 근무·직장이 있는 사람(업데이트한 기존 사용자)은 온보딩을 건너뛰어요
        .task {
            if !hasCompletedOnboarding, !store.shifts.isEmpty || !store.workplaces.isEmpty {
                hasCompletedOnboarding = true
            }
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
    
    /// 기존 Home · Shifts · Settings 탭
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
            
            SettingsView()
                .tabItem { Label("Settings", systemImage: "gearshape") }
                .tag(AppTab.settings)
        }
        .tint(AppColor.primary)
    }
}

#Preview {
    ContentView()
}
