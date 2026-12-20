import SwiftUI

// MARK: - Settings > Manage workplaces > Commute
// 직장마다 준비 시간 + 이동 시간(기상 알람에 쓰여요)과 출퇴근 버스를 정해요.
// 버스를 골라도 알람은 저절로 바뀌지 않아요. 바꿀지 물어보는 버튼만 보여 줘요.

struct WorkplaceCommuteView: View {
    let workplaceID: UUID
    @EnvironmentObject private var store: ShiftStore
    @ObservedObject private var transit = TransitStore.shared
    @ObservedObject private var premium = PremiumAccess.shared
    @State private var picking: TransitDirection?

    /// 항상 저장소의 최신 정보를 써요
    private var workplace: Workplace? {
        store.workplaces.first { $0.id == workplaceID }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let workplace {
                    content(workplace)
                } else {
                    Text("This workplace was removed.")
                        .font(AppFont.montserrat(14, relativeTo: .body))
                        .padding(.top, 24)
                }
            }
            .foregroundStyle(AppColor.primary)
            .padding(.horizontal, 24)
            .padding(.bottom, 24)
        }
        .background(AppColor.background)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .sheet(item: $picking) { direction in
            BusPickerView(direction: direction, suggestedWalks: suggestedWalks(direction)) { trip in
                update { workplace in
                    if direction == .toWork { workplace.commute.toWork = trip } else { workplace.commute.home = trip }
                }
            }
        }
    }

    @ViewBuilder
    private func content(_ workplace: Workplace) -> some View {
        Text("Commute")
            .font(AppFont.montserrat(28, .bold, relativeTo: .largeTitle))
            .padding(.top, 8)
        WorkplaceLabel(workplace: workplace, font: AppFont.montserrat(15, .medium, relativeTo: .body))
            .padding(.top, 4)

        wakeUpSection(workplace)
            .padding(.top, 28)

        sectionTitle("Bus or CTrain")
            .padding(.top, 32)
        if premium.isUnlocked(.transit) {
            busSection(workplace)
        } else {
            PremiumLockedCard(title: "Transit Assistant")
                .padding(.top, 12)
        }
    }

    // MARK: 기상 시간

    @ViewBuilder
    private func wakeUpSection(_ workplace: Workplace) -> some View {
        let defaultMinutes = store.alarmSettings.wakeUpMinutesBefore

        sectionTitle("Wake-up time")
        VStack(alignment: .leading, spacing: 0) {
            Toggle(isOn: Binding(
                get: { workplace.commute.wakeUp != nil },
                // 켤 때는 지금 알람 시각 그대로 시작해요
                set: { isOn in update { $0.commute.wakeUp = isOn ? WakeUpPlan(matching: defaultMinutes) : nil } }
            )) {
                settingLabel("Own time for this workplace", workplace.commute.wakeUp == nil
                             ? "Off. Uses your default: \(TextFormat.longDuration(minutes: defaultMinutes)) before"
                             : "On")
            }
            .padding(16)

            if let plan = workplace.commute.wakeUp {
                Divider().padding(.horizontal, 16)
                Stepper(value: wakeUpBinding(\.getReadyMinutes), in: 5...750, step: 5) {
                    settingLabel("Getting ready", TextFormat.longDuration(minutes: plan.getReadyMinutes))
                }
                .padding(16)
                Divider().padding(.horizontal, 16)
                Stepper(value: wakeUpBinding(\.travelMinutes), in: 0...240, step: 5) {
                    settingLabel("Travel time", plan.travelMinutes == 0
                                 ? "None"
                                 : TextFormat.longDuration(minutes: plan.travelMinutes))
                }
                .padding(16)
            }
        }
        .tint(AppColor.primary)
        .cardStyle()
        .padding(.top, 12)

        if let plan = workplace.commute.wakeUp {
            let example = Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: .now) ?? .now
            let wakeUp = example.addingTimeInterval(-Double(plan.totalMinutes) * 60)
            let leave = example.addingTimeInterval(-Double(plan.travelMinutes) * 60)
            note("For a \(example.shortTimeText) shift: wake up at \(wakeUp.shortTimeText), leave at \(leave.shortTimeText). Changes apply to shifts you've already added.")
        } else {
            note("Turn this on if this workplace is nearer or farther than your others.")
        }
    }

    private func wakeUpBinding(_ keyPath: WritableKeyPath<WakeUpPlan, Int>) -> Binding<Int> {
        Binding(
            get: { workplace?.commute.wakeUp?[keyPath: keyPath] ?? 0 },
            set: { newValue in update { $0.commute.wakeUp?[keyPath: keyPath] = newValue } }
        )
    }

    // MARK: 버스

    @ViewBuilder
    private func busSection(_ workplace: Workplace) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            busRow(.toWork, trip: workplace.commute.toWork)
            Divider().padding(.horizontal, 16)
            busRow(.afterWork, trip: workplace.commute.home)
        }
        .cardStyle()
        .padding(.top, 12)

        if let needed = travelMinutesNeeded(workplace) {
            travelSuggestion(needed, workplace: workplace)
                .padding(.top, 12)
        }

        note("\(TransitStore.cityName) only for now, one route without transfers. Times are scheduled, not live. \(TransitStore.attribution)")
    }

    private func busRow(_ direction: TransitDirection, trip: BusTrip?) -> some View {
        HStack(spacing: 12) {
            Button {
                picking = direction
            } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(direction.title)
                            .font(AppFont.montserrat(14, .semibold, relativeTo: .subheadline))
                        Text(trip.map { "\($0.vehicleName): \($0.fromStopName) → \($0.toStopName)" } ?? "Choose a route and stops")
                            .font(AppFont.montserrat(12, relativeTo: .caption))
                            .foregroundStyle(AppColor.primary.opacity(0.7))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    if trip == nil {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 13, weight: .semibold))
                            .accessibilityHidden(true)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(trip == nil ? "" : "Choose a different route or stops")

            if trip != nil {
                Button {
                    update { workplace in
                        if direction == .toWork { workplace.commute.toWork = nil } else { workplace.commute.home = nil }
                    }
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 15))
                        .frame(minWidth: 44, minHeight: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Remove bus, \(direction.title)")
            }
        }
        .padding(16)
    }

    /// 앞으로의 근무에 이 버스로 가려면 필요한 이동 시간. 지금 설정으로 충분하면 nil
    private func travelMinutesNeeded(_ workplace: Workplace) -> Int? {
        guard let trip = workplace.commute.toWork, let timetable = transit.savedTimetable(for: trip),
              let needed = BusPlanner.travelMinutesNeeded(
                for: store.shifts.filter { $0.workplace.id == workplace.id }, trip: trip, timetable: timetable, now: .now),
              needed <= 240, needed > (workplace.commute.wakeUp?.travelMinutes ?? 0)
        else { return nil }
        return needed
    }

    private func travelSuggestion(_ needed: Int, workplace: Workplace) -> some View {
        // 준비 시간은 그대로 두고 이동 시간만 바꿔요. 처음이면 지금 알람에서 이동 시간을 뺀 나머지가 준비 시간이에요
        let current = workplace.commute.wakeUp ?? WakeUpPlan(matching: store.alarmSettings.wakeUpMinutesBefore)
        let total = current.getReadyMinutes + needed
        return VStack(alignment: .leading, spacing: 10) {
            Text("For your upcoming shifts, this bus means leaving up to \(TextFormat.longDuration(minutes: needed)) before work.")
                .font(AppFont.montserrat(13, .medium, relativeTo: .subheadline))
            Text("With \(TextFormat.longDuration(minutes: current.getReadyMinutes)) to get ready, your alarm would ring \(TextFormat.longDuration(minutes: total)) before each shift here. It rings \(TextFormat.longDuration(minutes: AlarmCalculator.wakeUpMinutes(for: workplace, settings: store.alarmSettings))) before now.")
                .font(AppFont.montserrat(12, relativeTo: .caption))
                .foregroundStyle(AppColor.primary.opacity(0.7))
            PrimaryButton(title: "Update my alarms", minHeight: 44) {
                update { $0.commute.wakeUp = WakeUpPlan(getReadyMinutes: current.getReadyMinutes, travelMinutes: needed) }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(16)
        .background(AppColor.muted.opacity(0.35), in: RoundedRectangle(cornerRadius: 10))
    }

    /// 반대 방향을 이미 정했으면 걷는 시간을 뒤집어서 먼저 채워 줘요
    private func suggestedWalks(_ direction: TransitDirection) -> (before: Int, after: Int) {
        let commute = workplace?.commute ?? Commute()
        let current = direction == .toWork ? commute.toWork : commute.home
        let opposite = direction == .toWork ? commute.home : commute.toWork
        if let current { return (current.walkBeforeMinutes, current.walkAfterMinutes) }
        if let opposite { return (opposite.walkAfterMinutes, opposite.walkBeforeMinutes) }
        return (5, 5)
    }

    // MARK: 작은 조각

    /// 최신 직장 정보를 바꾸고 저장
    private func update(_ change: (inout Workplace) -> Void) {
        guard var latest = workplace else { return }
        change(&latest)
        store.updateWorkplace(latest)
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(AppFont.montserrat(16, .bold, relativeTo: .headline))
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(AppFont.montserrat(11, relativeTo: .caption))
            .foregroundStyle(AppColor.primary.opacity(0.7))
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 8)
    }

    private func settingLabel(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(AppFont.montserrat(14, .semibold, relativeTo: .subheadline))
            Text(value)
                .font(AppFont.montserrat(12, relativeTo: .caption))
                .foregroundStyle(AppColor.primary.opacity(0.7))
        }
    }
}

extension TransitDirection: Identifiable {
    var id: Self { self }
}

// MARK: - 직장 줄에 보여 줄 한 줄 요약

extension Workplace {
    /// "Wake up 1 hour 20 minutes before · Bus 3" / "Default wake-up time · No bus"
    var commuteSummaryText: String {
        let wakeUp = commute.wakeUp.map { "Wake up \(TextFormat.longDuration(minutes: $0.totalMinutes)) before" } ?? "Default wake-up time"
        let bus = (commute.toWork ?? commute.home)?.vehicleName ?? "No bus"
        return "\(wakeUp) · \(bus)"
    }
}

// MARK: - 버스 고르기: 노선 → 방향 → 타는 곳 → 내리는 곳 → 걷는 시간

struct BusPickerView: View {
    let direction: TransitDirection
    let onSave: (BusTrip) -> Void

    private enum Step: Int { case route, heading, board, exit, walk }

    @ObservedObject private var transit = TransitStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var step: Step = .route
    @State private var query = ""
    @State private var routes: [BusRouteIndex.Route]?
    @State private var isLoading = true
    @State private var loadFailed = false
    @State private var route: BusRouteIndex.Route?
    @State private var timetable: BusTimetable?
    @State private var heading: BusTimetable.Direction?
    @State private var board: BusStop?
    @State private var exit: BusStop?
    @State private var walkBefore: Int
    @State private var walkAfter: Int

    init(direction: TransitDirection, suggestedWalks: (before: Int, after: Int), onSave: @escaping (BusTrip) -> Void) {
        self.direction = direction
        self.onSave = onSave
        _walkBefore = State(initialValue: suggestedWalks.before)
        _walkAfter = State(initialValue: suggestedWalks.after)
    }

    var body: some View {
        NavigationStack {
            Group {
                if isLoading {
                    ProgressView("Loading…")
                        .font(AppFont.montserrat(13, relativeTo: .subheadline))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if loadFailed {
                    failedView
                } else {
                    stepView
                }
            }
            .foregroundStyle(AppColor.primary)
            .background(AppColor.background)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if step == .route {
                        Button("Cancel") { dismiss() }
                    } else {
                        Button("Back") { goBack() }
                    }
                }
            }
        }
        .task { await loadRoutes() }
    }

    private var title: String {
        switch step {
        case .route: direction == .toWork ? "Route to work" : "Route home"
        case .heading: "Which direction?"
        case .board: "Where do you get on?"
        case .exit: "Where do you get off?"
        case .walk: "Walking time"
        }
    }

    @ViewBuilder
    private var stepView: some View {
        switch step {
        case .route:
            searchList(prompt: "Route number or name", items: (routes ?? []).filter { matches($0.id, $0.name) }) { item in
                row(item.id, item.name, symbol: item.train ? "tram" : "bus") { Task { await choose(item) } }
            }
        case .heading:
            List(Array((timetable?.directions ?? []).enumerated()), id: \.offset) { _, item in
                row("Toward \(item.name)", headingDetail(item)) {
                    heading = item
                    go(to: .board)
                }
            }
            .listStyle(.plain)
        case .board:
            searchList(prompt: "Stop name or number", items: boardingStops) { stop in
                row(stop.name, "Stop \(stop.id)") {
                    board = stop
                    go(to: .exit)
                }
            }
        case .exit:
            searchList(prompt: "Stop name or number", items: exitStops) { stop in
                row(stop.name, "Stop \(stop.id)") {
                    exit = stop
                    go(to: .walk)
                }
            }
        case .walk:
            walkView
        }
    }

    private var boardingStops: [BusStop] {
        guard let timetable, let heading else { return [] }
        return timetable.boardingStops(in: heading).filter { matches($0.id, $0.name) }
    }

    private var exitStops: [BusStop] {
        guard let timetable, let heading, let board else { return [] }
        return timetable.exitStops(in: heading, after: board.id).filter { matches($0.id, $0.name) }
    }

    private func headingDetail(_ item: BusTimetable.Direction) -> String {
        let stops = timetable?.boardingStops(in: item) ?? []
        return stops.first.map { "From \($0.name)" } ?? ""
    }

    // MARK: 걷는 시간 + 저장

    private var walkView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let route, let board, let exit {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(route.train ? "CTrain" : "Bus") \(route.id)")
                            .font(AppFont.montserrat(20, .bold, relativeTo: .title3))
                        Text("\(board.name) → \(exit.name)")
                            .font(AppFont.montserrat(13, relativeTo: .subheadline))
                    }
                }
                VStack(alignment: .leading, spacing: 0) {
                    walkStepper(direction == .toWork ? "Home to your stop" : "Work to your stop", $walkBefore)
                    Divider().padding(.horizontal, 16)
                    walkStepper(direction == .toWork ? "Stop to work" : "Stop to home", $walkAfter)
                }
                .tint(AppColor.primary)
                .cardStyle()
                Text("Add a few minutes if you like to be early at the stop.")
                    .font(AppFont.montserrat(12, relativeTo: .caption))
                    .foregroundStyle(AppColor.primary.opacity(0.7))
                PrimaryButton(title: "Save", minHeight: 52) { save() }
            }
            .padding(24)
        }
    }

    private func walkStepper(_ title: String, _ value: Binding<Int>) -> some View {
        Stepper(value: value, in: 0...60) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(AppFont.montserrat(14, .semibold, relativeTo: .subheadline))
                Text("\(value.wrappedValue) min")
                    .font(AppFont.montserrat(12, relativeTo: .caption))
                    .foregroundStyle(AppColor.primary.opacity(0.7))
            }
        }
        .padding(16)
    }

    private func save() {
        guard let route, let board, let exit else { return }
        onSave(BusTrip(cityID: TransitStore.cityID, routeID: route.id, routeName: route.id, isTrain: route.train,
                       fromStopID: board.id, fromStopName: board.name, toStopID: exit.id, toStopName: exit.name,
                       walkBeforeMinutes: walkBefore, walkAfterMinutes: walkAfter))
        dismiss()
    }

    // MARK: 불러오기·이동

    private var failedView: some View {
        VStack(spacing: 12) {
            Text("Couldn't load the timetable. Check your connection and try again.")
                .font(AppFont.montserrat(13, relativeTo: .subheadline))
                .multilineTextAlignment(.center)
            Button("Try again") {
                Task {
                    if let route { await choose(route) } else { await loadRoutes() }
                }
            }
            .font(AppFont.montserrat(13, .semibold, relativeTo: .subheadline))
            if route != nil {
                Button("Choose another route") {
                    route = nil
                    loadFailed = false
                }
                .font(AppFont.montserrat(13, .semibold, relativeTo: .subheadline))
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func loadRoutes() async {
        guard routes == nil else { return }
        isLoading = true
        loadFailed = false
        routes = await transit.routes()
        loadFailed = routes == nil
        isLoading = false
    }

    private func choose(_ item: BusRouteIndex.Route) async {
        route = item
        isLoading = true
        loadFailed = false
        timetable = await transit.timetable(routeID: item.id)
        loadFailed = timetable == nil
        isLoading = false
        guard let timetable else { return }
        // 한 방향으로만 다니는 노선은 방향을 물을 필요가 없어요
        heading = timetable.directions.count == 1 ? timetable.directions[0] : nil
        go(to: heading == nil ? .heading : .board)
    }

    private func go(to next: Step) {
        query = ""
        step = next
    }

    private func goBack() {
        loadFailed = false
        let previous = Step(rawValue: step.rawValue - 1) ?? .route
        go(to: previous == .heading && timetable?.directions.count == 1 ? .route : previous)
        if step == .route { route = nil }
    }

    // MARK: 목록 조각

    private func matches(_ id: String, _ name: String) -> Bool {
        let words = query.split(separator: " ")
        return words.allSatisfy { id.localizedCaseInsensitiveContains($0) || name.localizedCaseInsensitiveContains($0) }
    }

    private func searchList<Item: Identifiable, Row: View>(
        prompt: String, items: [Item], @ViewBuilder row: @escaping (Item) -> Row
    ) -> some View {
        List {
            ForEach(items) { row($0) }
            if items.isEmpty {
                Text("Nothing found.")
                    .font(AppFont.montserrat(13, relativeTo: .subheadline))
            }
        }
        .listStyle(.plain)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: prompt)
        .autocorrectionDisabled()
        .id(step)     // 단계가 바뀌면 목록을 맨 위부터
    }

    private func row(_ title: String, _ detail: String, symbol: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                if let symbol {
                    Image(systemName: symbol)
                        .font(.system(size: 15))
                        .frame(width: 22)
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(AppFont.montserrat(14, .semibold, relativeTo: .body))
                    Text(detail)
                        .font(AppFont.montserrat(12, relativeTo: .caption))
                        .foregroundStyle(AppColor.primary.opacity(0.7))
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
