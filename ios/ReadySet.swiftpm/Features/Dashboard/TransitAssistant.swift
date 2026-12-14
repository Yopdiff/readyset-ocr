import SwiftUI

// MARK: - Transit Assistant (UI만)
// 실제 교통 데이터 연동, 경로 검색, 위치는 Phase 4에서 해요.
// 지금 실제 앱에서는 항상 "Coming soon"만 보여요. 가짜 버스 정보는 실제 화면에 나오지 않아요.
// 상태별 화면은 Settings > Developer > Transit samples (테스트 빌드 전용)에서 샘플 데이터로 확인해요.

/// 교통 기능이 실제로 동작하는지 (Phase 4에서 true로).
/// false인 동안에는 집·직장 주소 입력 화면을 숨겨요: 쓰지 않는 주소를 미리 받아 두지 않기 위해서예요.
enum TransitFeature {
    static let isLive = false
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
    let shiftTimeText: String     // "Shift starts 5 PM" / "Shift ends 2 PM"
    let departure: Date
    let arrival: Date
    let legs: [TransitLeg]
    var minutesBeforeShift: Int? = nil   // 출근만: 근무 시작 전 여유 시간
    var delayMinutes: Int? = nil         // 지연이 있으면

    var totalMinutes: Int { max(0, Int(arrival.timeIntervalSince(departure) / 60)) }
}

/// 카드에 보여 줄 상태
enum TransitState: Hashable {
    case comingSoon                              // 기능 준비 전 (지금 실제 앱)
    case setup                                   // 처음: 집·직장 위치 없음
    case missingWorkplaceLocation(Workplace)
    case missingHomeLocation
    case loading
    case error
    case noShift
    case noRoute
    case ready(TransitPlan)
}

// MARK: - 섹션 (아이콘 + 제목 + 카드 하나)

struct TransitAssistantSection: View {
    let toWork: TransitState
    let afterWork: TransitState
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
        if toWork == .comingSoon && afterWork == .comingSoon {
            message(symbol: "clock", title: "Transit Assistant · Coming soon",
                    detail: "Departure times for your shifts are on the way.")
        } else {
            // 출근·퇴근 중 하나만 보여 줘요 (둘을 길게 나열하지 않음)
            DashboardSegmented(options: TransitDirection.allCases, selection: $direction) { $0.title }
                .padding(.bottom, 14)
            stateView(direction == .toWork ? toWork : afterWork)
        }
    }

    @ViewBuilder
    private func stateView(_ state: TransitState) -> some View {
        switch state {
        case .comingSoon:
            message(symbol: "clock", title: "Transit Assistant · Coming soon",
                    detail: "Departure times for your shifts are on the way.")
        case .setup:
            message(symbol: "map", title: "Plan your commute",
                    detail: "Add your home and workplace locations to see when to leave.")
        case .missingWorkplaceLocation(let workplace):
            message(symbol: "mappin.slash", title: "Set your workplace location",
                    detail: "Add a location for \(workplace.name) to plan this trip.")
        case .missingHomeLocation:
            message(symbol: "house", title: "Set your home location",
                    detail: "Add your home location to plan your trips.")
        case .loading:
            HStack(spacing: 10) {
                ProgressView()
                Text("Finding your commute…")
                    .font(AppFont.montserrat(14, relativeTo: .body))
            }
        case .error:
            message(symbol: "exclamationmark.triangle", title: "Transit information unavailable",
                    detail: "Please try again later.")
        case .noShift:
            message(symbol: "calendar", title: "No upcoming commute",
                    detail: "Add a shift to see when to leave.")
        case .noRoute:
            message(symbol: "bus", title: "No transit available",
                    detail: "We couldn't find a transit route for this trip.")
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
                caption(plan.delayMinutes == nil ? "Recommended departure" : "Leave earlier")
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

        if let delay = plan.delayMinutes {
            caption("Delayed by \(delay) min")
                .padding(.top, 4)
        }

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
                    caption("Scheduled transit times")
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

    /// "Leave at 4:15 PM" / "Bus 3 · 32 min · Arrive 4:47 PM" (마침표 없음, 홈 줄 규칙)
    static func text(for state: TransitState) -> (title: String, detail: String) {
        switch state {
        case .ready(let plan):
            let time = { (date: Date) in date.formatted(date: .omitted, time: .shortened) }
            let firstRide = plan.legs.first { $0.kind != .walk }
            let ride = firstRide.map { "\($0.kind == .bus ? "Bus" : "Train") \($0.line ?? "")" }
            let detail = [ride, "\(plan.totalMinutes) min", "Arrive \(time(plan.arrival))"]
                .compactMap { $0 }.joined(separator: " · ")
            return (plan.delayMinutes == nil ? "Leave at \(time(plan.departure))"
                                             : "Leave earlier · \(time(plan.departure))", detail)
        case .comingSoon: return ("Transit Assistant", "Coming soon")
        case .setup: return ("Plan your commute", "Add your home and workplace locations")
        case .missingWorkplaceLocation(let workplace): return ("Set your workplace location", workplace.name)
        case .missingHomeLocation: return ("Set your home location", "Needed to plan your trips")
        case .loading: return ("Finding your commute…", "Transit Assistant")
        case .error: return ("Transit information unavailable", "Please try again later")
        case .noShift: return ("No upcoming commute", "Transit Assistant")
        case .noRoute: return ("No transit available", "No route found for this trip")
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
        let end = Calendar.current.date(bySettingHour: 23, minute: 0, second: 0, of: .now) ?? .now

        func plan(depart: Date, legs: [(TransitLeg.Kind, Int, String?)], shiftText: String,
                  buffer: Int?, delay: Int? = nil) -> TransitPlan {
            var cursor = depart
            var built: [TransitLeg] = []
            for (kind, minutes, line) in legs {
                built.append(TransitLeg(kind: kind, minutes: minutes, line: line, departs: cursor,
                                        from: kind == .walk ? nil : "Stop A",
                                        to: kind == .walk ? (built.isEmpty ? "Stop A" : "destination") : "Stop B"))
                cursor = cursor.addingTimeInterval(Double(minutes) * 60)
            }
            return TransitPlan(workplace: workplace, shiftTimeText: shiftText, departure: depart, arrival: cursor,
                               legs: built, minutesBeforeShift: buffer, delayMinutes: delay)
        }

        let toWork = plan(depart: start.addingTimeInterval(-45 * 60),
                          legs: [(.walk, 5, nil), (.bus, 20, "3"), (.walk, 7, nil)],
                          shiftText: "Shift starts \(start.formatted(date: .omitted, time: .shortened))", buffer: 13)
        let home = plan(depart: end.addingTimeInterval(10 * 60),
                        legs: [(.walk, 4, nil), (.train, 15, "Red Line"), (.bus, 9, "72"), (.walk, 6, nil)],
                        shiftText: "Shift ends \(end.formatted(date: .omitted, time: .shortened))", buffer: nil)
        let delayed = plan(depart: start.addingTimeInterval(-52 * 60),
                           legs: [(.walk, 5, nil), (.bus, 27, "3"), (.walk, 7, nil)],
                           shiftText: "Shift starts \(start.formatted(date: .omitted, time: .shortened))",
                           buffer: 13, delay: 7)

        return [
            Sample(title: "Normal", toWork: .ready(toWork), afterWork: .ready(home)),
            Sample(title: "Delayed", toWork: .ready(delayed), afterWork: .ready(home)),
            Sample(title: "No available route", toWork: .noRoute, afterWork: .noRoute),
            Sample(title: "Missing workplace address", toWork: .missingWorkplaceLocation(workplace), afterWork: .missingWorkplaceLocation(workplace)),
            Sample(title: "Missing home address", toWork: .missingHomeLocation, afterWork: .missingHomeLocation),
            Sample(title: "Initial setup", toWork: .setup, afterWork: .setup),
            Sample(title: "Loading", toWork: .loading, afterWork: .loading),
            Sample(title: "Error", toWork: .error, afterWork: .error),
            Sample(title: "No eligible shift", toWork: .noShift, afterWork: .noShift),
            Sample(title: "Not implemented (real app)", toWork: .comingSoon, afterWork: .comingSoon)
        ]
    }
}
#endif
