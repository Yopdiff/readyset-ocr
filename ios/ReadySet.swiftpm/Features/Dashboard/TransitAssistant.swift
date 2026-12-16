import SwiftUI

// MARK: - Transit Assistant
// 직장마다 고른 버스(Manage workplaces > Commute)의 예정 시각을 근무에 맞춰 보여 줘요.
// 계산은 Logic/BusPlanner, 시간표는 TransitStore. 환승과 실시간 지연은 아직 없어요.
// 상태별 화면은 Settings > Developer > Transit samples (테스트 빌드 전용)에서 샘플 데이터로 확인해요.

/// 버스는 사용자가 고른 정류장으로 계산해서 주소가 필요 없어요.
/// false인 동안에는 집·직장 주소 입력 화면을 숨겨요: 쓰지 않는 주소를 미리 받아 두지 않기 위해서예요.
enum TransitFeature {
    static let needsAddresses = false
}

enum TransitDirection: Hashable, CaseIterable {
    case toWork, afterWork
    var title: String { self == .toWork ? "To work" : "After work" }
}

/// 경로의 한 구간 (도보·버스·기차)
struct TransitLeg: Identifiable, Hashable {
    enum Kind: Hashable { case walk, bus, train }

    var id = UUID()
    let kind: Kind
    let minutes: Int
    var line: String? = nil       // 노선 번호 (버스·기차)
    var departs: Date? = nil      // 이 구간 출발 시각
    var from: String? = nil       // 출발 정류장·장소
    var to: String? = nil         // 도착 정류장·장소

    var symbol: String {
        switch kind {
        case .walk: "figure.walk"
        case .bus: "bus"
        case .train: "tram"
        }
    }
}

/// 한 방향의 추천 경로
struct TransitPlan: Hashable {
    let workplace: Workplace
    let shiftTimeText: String     // "Shift starts 5:00 PM" / "Shift ends 2:00 PM"
    let bus: BusCommute
    let legs: [TransitLeg]
    let minutesBeforeShift: Int?  // 출근만: 근무 시작 전 여유 시간
    let notes: [String]           // 놓쳤을 때 다음 버스, 막차
    let builtText: String         // 시간표를 만든 날

    var departure: Date { bus.leave }
    var arrival: Date { bus.arrive }

    init(_ direction: TransitDirection, bus: BusCommute, shift: Shift, timetable: BusTimetable) {
        func minutes(_ from: Date, _ to: Date) -> Int { Int(to.timeIntervalSince(from) / 60) }
        let trip = bus.trip
        workplace = shift.workplace
        self.bus = bus
        builtText = timetable.built

        var legs: [TransitLeg] = []
        if trip.walkBeforeMinutes > 0 {
            legs.append(TransitLeg(kind: .walk, minutes: trip.walkBeforeMinutes, departs: bus.leave, to: trip.fromStopName))
        }
        legs.append(TransitLeg(kind: trip.isTrain ? .train : .bus, minutes: minutes(bus.ride.departure, bus.ride.arrival),
                               line: trip.routeName, departs: bus.ride.departure, from: trip.fromStopName, to: trip.toStopName))
        if trip.walkAfterMinutes > 0 {
            legs.append(TransitLeg(kind: .walk, minutes: trip.walkAfterMinutes, departs: bus.ride.arrival))
        }
        self.legs = legs

        var notes: [String] = []
        if direction == .toWork {
            shiftTimeText = "Shift starts \(shift.start.shortTimeText)"
            minutesBeforeShift = minutes(bus.arrive, shift.start)
            if let next = bus.following {
                let early = minutes(bus.arrival(of: next), shift.start)
                let result = early > 0 ? "\(early) min early" : early == 0 ? "right at your start time" : "\(-early) min late"
                notes.append("If you miss it: next at \(next.departure.shortTimeText), \(result).")
            } else {
                notes.append("If you miss it, there's no other one close to your shift.")
            }
        } else {
            shiftTimeText = "Shift ends \(shift.end.shortTimeText)"
            minutesBeforeShift = nil
            if bus.isLast {
                notes.append("This is the last one.")
            } else {
                if let next = bus.following { notes.append("If you miss it: next at \(next.departure.shortTimeText).") }
                if let last = bus.last { notes.append("Last one: \(last.departure.shortTimeText).") }
            }
        }
        self.notes = notes
    }

    var totalMinutes: Int { max(0, Int(arrival.timeIntervalSince(departure) / 60)) }
}

/// 카드에 보여 줄 상태
enum TransitState: Hashable {
    case setup(Workplace)                        // 이 직장에 고른 버스가 없음
    case loading
    case error                                   // 시간표를 아직 받지 못함
    case noShift
    case noBus(Workplace, title: String, detail: String)   // 근무에 맞는 버스가 없음 (또는 이미 떠남)
    case notPublished                            // 이 날짜의 시간표가 아직 없음
    case stopsChanged(Workplace)                 // 고른 정류장이 시간표에서 사라짐
    case ready(TransitPlan)
}

// MARK: - 섹션 (아이콘 + 제목 + 카드 하나)

struct TransitAssistantSection: View {
    let toWork: TransitState
    let afterWork: TransitState
    var editableIDs: Set<UUID> = []               // Commute 화면을 열 수 있는 직장 (지운 직장은 없음)
    var onOpenCommute: (UUID) -> Void = { _ in }
    @State private var direction: TransitDirection = .toWork
    @State private var isDetailsExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label {
                Text("Transit Assistant")
                    .font(AppFont.montserrat(18, .bold, relativeTo: .title3))
            } icon: {
                Image(systemName: "bus")
            }

            VStack(alignment: .leading, spacing: 0) {
                cardContent
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardStyle()
        }
        .onChange(of: direction) { _, _ in isDetailsExpanded = false }
    }

    @ViewBuilder
    private var cardContent: some View {
        // 출근·퇴근 중 하나만 보여 줘요 (둘을 길게 나열하지 않음)
        DashboardSegmented(options: TransitDirection.allCases, selection: $direction) { $0.title }
            .padding(.bottom, 14)
        stateView(direction == .toWork ? toWork : afterWork)
    }

    @ViewBuilder
    private func stateView(_ state: TransitState) -> some View {
        switch state {
        case .setup(let workplace):
            commuteLink(workplace, symbol: "bus", title: direction == .toWork ? "Add your bus to work" : "Add your bus home",
                        detail: "Choose the bus or CTrain you take for \(workplace.name). \(TransitStore.cityName) only for now.")
        case .loading:
            HStack(spacing: 10) {
                ProgressView()
                Text("Getting the timetable…")
                    .font(AppFont.montserrat(14, relativeTo: .body))
            }
        case .error:
            message(symbol: "exclamationmark.triangle", title: "Timetable not downloaded yet",
                    detail: "Check your connection, then open the app again in a few minutes.")
        case .noShift:
            message(symbol: "calendar", title: "No upcoming commute",
                    detail: "Add a shift to see when to leave.")
        case .noBus(let workplace, let title, let detail):
            commuteLink(workplace, symbol: "bus", title: title, detail: detail)
        case .notPublished:
            message(symbol: "calendar.badge.clock", title: "No timetable for this date yet",
                    detail: "It appears here once the city publishes it.")
        case .stopsChanged(let workplace):
            commuteLink(workplace, symbol: "exclamationmark.triangle", title: "Choose your bus again",
                        detail: "Your stops are no longer in the timetable for this route.")
        case .ready(let plan):
            planView(plan)
        }
    }

    // MARK: 추천 경로

    @ViewBuilder
    private func planView(_ plan: TransitPlan) -> some View {
        // 직장 + 근무 시각
        HStack(spacing: 8) {
            Circle()
                .fill(plan.workplace.color.color)
                .frame(width: 10, height: 10)
                .accessibilityHidden(true)
            Text(plan.workplace.name)
                .font(AppFont.montserrat(14, .semibold, relativeTo: .body))
            Spacer(minLength: 8)
            caption(plan.shiftTimeText)
        }

        // 추천 출발 시각 (가장 크게) + 총 소요 시간
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 2) {
                caption("Leave by")
                Text(timeText(plan.departure))
                    .font(AppFont.montserrat(30, .semibold, relativeTo: .title))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            Spacer(minLength: 12)
            VStack(alignment: .trailing, spacing: 2) {
                Text("\(plan.totalMinutes) min")
                    .font(AppFont.montserrat(18, .semibold, relativeTo: .title3))
                caption("Total travel time")
            }
        }
        .padding(.top, 12)

        legsRow(plan.legs)
            .padding(.top, 12)

        // 도착 시각 + 여유 시간 (날씨 안내와 같은 연한 회색 영역)
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "clock")
                .font(.system(size: 16))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(direction == .toWork ? "Arrive at \(timeText(plan.arrival))"
                                          : "Arrive home at \(timeText(plan.arrival))")
                    .font(AppFont.montserrat(14, .semibold, relativeTo: .body))
                if let buffer = plan.minutesBeforeShift {
                    caption("\(buffer) minutes before your shift.")
                }
                ForEach(plan.notes, id: \.self) { caption($0) }
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(AppColor.muted.opacity(0.35), in: RoundedRectangle(cornerRadius: 10))
        .accessibilityElement(children: .combine)
        .padding(.top, 14)

        Divider().padding(.vertical, 14)
        tripDetails(plan)
    }

    /// 🚶 5m › 🚌 3 › 🚶 7m (좁으면 세로 목록)
    private func legsRow(_ legs: [TransitLeg]) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                ForEach(Array(legs.enumerated()), id: \.element.id) { index, leg in
                    if index > 0 {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(AppColor.primary.opacity(0.5))
                            .accessibilityHidden(true)
                    }
                    legChip(leg)
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                ForEach(legs) { legChip($0) }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(legs.map(spokenLeg).joined(separator: ", then "))
    }

    private func legChip(_ leg: TransitLeg) -> some View {
        HStack(spacing: 4) {
            Image(systemName: leg.symbol)
                .font(.system(size: 13, weight: .semibold))
            Text(leg.kind == .walk ? "\(leg.minutes)m" : (leg.line ?? "\(leg.minutes)m"))
                .font(AppFont.montserrat(13, leg.kind == .walk ? .regular : .semibold, relativeTo: .subheadline))
        }
        .padding(.horizontal, leg.kind == .walk ? 0 : 8)
        .padding(.vertical, 4)
        .background(leg.kind == .walk ? .clear : AppColor.muted.opacity(0.5), in: RoundedRectangle(cornerRadius: 6))
    }

    private func spokenLeg(_ leg: TransitLeg) -> String {
        switch leg.kind {
        case .walk: "walk \(leg.minutes) minutes"
        case .bus: "bus \(leg.line ?? ""), \(leg.minutes) minutes"
        case .train: "train \(leg.line ?? ""), \(leg.minutes) minutes"
        }
    }

    // MARK: Trip details (기본 접힘, 카드 안에서 펼침)

    @ViewBuilder
    private func tripDetails(_ plan: TransitPlan) -> some View {
        Button {
            withAnimation(.easeInOut(duration: 0.2)) { isDetailsExpanded.toggle() }
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Trip details")
                        .font(AppFont.montserrat(14, .semibold, relativeTo: .body))
                    caption("Scheduled times, not live")
                }
                Spacer()
                Image(systemName: isDetailsExpanded ? "chevron.up" : "chevron.down")
                    .font(.system(size: 13, weight: .semibold))
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(isDetailsExpanded ? "Expanded" : "Collapsed")

        if isDetailsExpanded {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(plan.legs) { leg in
                    HStack(alignment: .top, spacing: 10) {
                        Text(leg.departs.map(timeText) ?? "")
                            .font(AppFont.montserrat(12, relativeTo: .caption))
                            .frame(width: 64, alignment: .leading)
                        Image(systemName: leg.symbol)
                            .font(.system(size: 13))
                            .frame(width: 18)
                            .accessibilityHidden(true)
                        Text(detailText(leg))
                            .font(AppFont.montserrat(12, relativeTo: .caption))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                HStack(spacing: 10) {
                    Text(timeText(plan.arrival))
                        .font(AppFont.montserrat(12, .semibold, relativeTo: .caption))
                        .frame(width: 64, alignment: .leading)
                    Image(systemName: "flag")
                        .font(.system(size: 13))
                        .frame(width: 18)
                        .accessibilityHidden(true)
                    Text(direction == .toWork ? "Arrive at \(plan.workplace.name)" : "Arrive home")
                        .font(AppFont.montserrat(12, .semibold, relativeTo: .caption))
                }
                caption("Timetable from \(plan.builtText). Buses can be early or late. \(TransitStore.attribution)")
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 4)
            }
            .padding(.top, 12)
        }
    }

    /// "Walk 5 min to Stop A" / "Bus 3 · Stop A → Stop B · 12 min"
    private func detailText(_ leg: TransitLeg) -> String {
        switch leg.kind {
        case .walk:
            return ["Walk \(leg.minutes) min", leg.to.map { "to \($0)" }].compactMap { $0 }.joined(separator: " ")
        case .bus, .train:
            let name = "\(leg.kind == .bus ? "Bus" : "Train") \(leg.line ?? "")"
            let stops = [leg.from, leg.to].compactMap { $0 }.joined(separator: " → ")
            return [name, stops.isEmpty ? nil : stops, "\(leg.minutes) min"].compactMap { $0 }.joined(separator: " · ")
        }
    }

    // MARK: 작은 조각

    private func message(symbol: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 18))
                .frame(width: 24)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(AppFont.montserrat(14, .semibold, relativeTo: .body))
                caption(detail)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    /// 누르면 그 직장의 Commute 화면으로
    @ViewBuilder
    private func commuteLink(_ workplace: Workplace, symbol: String, title: String, detail: String) -> some View {
        if editableIDs.contains(workplace.id) {
            Button {
                onOpenCommute(workplace.id)
            } label: {
                HStack(spacing: 8) {
                    message(symbol: symbol, title: title, detail: detail)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .semibold))
                        .accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        } else {
            message(symbol: symbol, title: title, detail: detail)
        }
    }

    private func caption(_ text: String) -> some View {
        Text(text)
            .font(AppFont.montserrat(12, relativeTo: .caption))
            .foregroundStyle(AppColor.primary.opacity(0.7))
    }

    private func timeText(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
    }
}

// MARK: - 홈 NEXT SHIFT 카드의 교통 한 줄 (알람·날씨 줄과 같은 모양, 누르면 Dashboard)

struct HomeTransitRow: View {
    let state: TransitState
    @Environment(\.openTab) private var openTab

    var body: some View {
        if let openTab {
            Button {
                openTab(.dashboard)
            } label: {
                HStack(spacing: 8) {
                    row
                    Image(systemName: "chevron.right")
                        .font(.system(size: 14, weight: .semibold))
                        .accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens Transit Assistant on Dashboard")
        } else {
            row
        }
    }

    /// AlarmInfoRow·날씨 줄과 같은 크기: 왼쪽 아이콘(28pt 칸) + 두 줄
    private var row: some View {
        let text = Self.text(for: state)
        return HStack(spacing: 14) {
            Image(systemName: "bus")
                .font(.system(size: 20))
                .frame(width: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(text.title)
                    .font(AppFont.montserrat(15, .bold, relativeTo: .body))
                Text(text.detail)
                    .font(AppFont.montserrat(11, relativeTo: .caption))
                    .foregroundStyle(AppColor.primary.opacity(0.7))
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(text.title). \(text.detail)")
    }

    /// "Leave by 4:15 PM" / "Bus 3 at 4:22 PM · Arrive 4:47 PM" (마침표 없음, 홈 줄 규칙)
    static func text(for state: TransitState) -> (title: String, detail: String) {
        switch state {
        case .ready(let plan):
            return ("Leave by \(plan.departure.shortTimeText)",
                    "\(plan.bus.trip.vehicleName) at \(plan.bus.ride.departure.shortTimeText) · Arrive \(plan.arrival.shortTimeText)")
        case .setup(let workplace): return ("Add your bus to work", workplace.name)
        case .loading: return ("Getting the timetable…", "Transit Assistant")
        case .error: return ("Timetable not downloaded yet", "Check your connection")
        case .noShift: return ("No upcoming commute", "Transit Assistant")
        case .noBus(_, let title, _): return (title, "See Dashboard for the next one")
        case .notPublished: return ("No timetable for this date yet", "Transit Assistant")
        case .stopsChanged: return ("Choose your bus again", "Your stops are no longer in the timetable")
        }
    }
}

/// 무료 사용자: 자물쇠 + 영역 이름만 한 줄 (홈 카드 안, 알람 줄과 같은 정렬)
struct LockedHomeRow: View {
    let title: String

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "lock.fill")
                .font(.system(size: 16))
                .frame(width: 28)
                .accessibilityHidden(true)
            Text(title)
                .font(AppFont.montserrat(13, relativeTo: .subheadline))
                .foregroundStyle(AppColor.primary.opacity(0.7))
            Spacer(minLength: 8)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title), locked")
    }
}

// MARK: - 개발용 샘플 (테스트 빌드 전용, 실제 교통 정보 아님)

#if DEBUG
/// Settings > Developer > Transit samples: 상태별 카드를 샘플 데이터로 보여 줘요
struct TransitSamplesView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                Text("Transit samples")
                    .font(AppFont.montserrat(28, .bold, relativeTo: .largeTitle))
                    .padding(.top, 8)
                Text("Sample data for design checks. These are not real transit times.")
                    .font(AppFont.montserrat(12, relativeTo: .footnote))
                    .foregroundStyle(AppColor.primary.opacity(0.7))

                ForEach(Self.samples, id: \.title) { sample in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(sample.title)
                            .font(AppFont.montserrat(12, .semibold, relativeTo: .caption))
                            .foregroundStyle(AppColor.primary.opacity(0.6))
                        TransitAssistantSection(toWork: sample.toWork, afterWork: sample.afterWork)
                        // 홈 NEXT SHIFT 카드에 들어가는 한 줄 (To work 기준)
                        HomeTransitRow(state: sample.toWork)
                            .padding(16)
                            .cardStyle()
                    }
                }
            }
            .foregroundStyle(AppColor.primary)
            .padding(.horizontal, 24)
            .padding(.bottom, 24)
        }
        .background(AppColor.background)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
    }

    struct Sample {
        let title: String
        let toWork: TransitState
        let afterWork: TransitState
    }

    static var samples: [Sample] {
        let workplace = Workplace(name: "Sample Restaurant", color: .blue)
        let start = Calendar.current.date(bySettingHour: 17, minute: 0, second: 0, of: .now) ?? .now
        let shift = Shift(workplace: workplace, start: start, end: start.addingTimeInterval(6 * 3600))
        let timetable = BusTimetable(version: 1, route: "3", name: "Sample", train: false, timezone: "America/Edmonton",
                                     built: "2026-12-14", stops: [], directions: [], patterns: [], profiles: [], days: [], dates: [:])
        let trip = BusTrip(cityID: "sample", routeID: "3", routeName: "3", isTrain: false,
                           fromStopID: "1", fromStopName: "Stop A", toStopID: "2", toStopName: "Stop B",
                           walkBeforeMinutes: 5, walkAfterMinutes: 7)

        func ride(_ date: Date, _ minutes: Double) -> BusRide {
            BusRide(departure: date.addingTimeInterval(minutes * 60),
                    arrival: date.addingTimeInterval((minutes + 20) * 60), serviceDay: "")
        }
        func ready(_ direction: TransitDirection, _ bus: BusCommute) -> TransitState {
            .ready(TransitPlan(direction, bus: bus, shift: shift, timetable: timetable))
        }
        let toWork = ready(.toWork, BusCommute(trip: trip, ride: ride(start, -40), following: ride(start, -25)))
        let home = ready(.afterWork, BusCommute(trip: trip, ride: ride(shift.end, 10),
                                                following: ride(shift.end, 40), last: ride(shift.end, 70)))
        let lastBus = ready(.afterWork, BusCommute(trip: trip, ride: ride(shift.end, 10), last: ride(shift.end, 10)))

        return [
            Sample(title: "Normal", toWork: toWork, afterWork: home),
            Sample(title: "Last bus home", toWork: toWork, afterWork: lastBus),
            Sample(title: "No bus in time",
                   toWork: .noBus(workplace, title: "No bus fits this shift", detail: "No Bus 3 in time for your 5:00 AM shift. The next one gets you there at 5:40 AM."),
                   afterWork: .noBus(workplace, title: "No bus fits this shift", detail: "No Bus 3 soon after your shift ends at 2:00 AM.")),
            Sample(title: "Initial setup", toWork: .setup(workplace), afterWork: .setup(workplace)),
            Sample(title: "Loading", toWork: .loading, afterWork: .loading),
            Sample(title: "Not downloaded", toWork: .error, afterWork: .error),
            Sample(title: "Date not published", toWork: .notPublished, afterWork: .notPublished),
            Sample(title: "Stops changed", toWork: .stopsChanged(workplace), afterWork: .stopsChanged(workplace)),
            Sample(title: "No eligible shift", toWork: .noShift, afterWork: .noShift)
        ]
    }
}
#endif
