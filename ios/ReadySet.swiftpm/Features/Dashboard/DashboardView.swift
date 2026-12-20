import SwiftUI
import Charts

// MARK: - Dashboard 탭
// Shift Weather Assistant (출퇴근 날씨) + Transit Assistant (고른 버스의 예정 시각) + Earnings & Hours (수입·시간).
// 가짜 숫자는 넣지 않아요.

struct DashboardView: View {
    let shifts: [Shift]
    @ObservedObject private var premium = PremiumAccess.shared
    @ObservedObject private var transit = TransitStore.shared
    @EnvironmentObject private var store: ShiftStore
    @State private var commuteWorkplaceID: UUID?   // 열려 있는 Commute 화면

    var body: some View {
        NavigationStack {
            ScrollView {
                // 1분마다 다시 그려요: 다음 근무, 새로고침 가능 여부가 시간에 맞게 바뀌도록
                TimelineView(.everyMinute) { context in
                    content(now: context.date)
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 24)
            }
            .background(AppColor.background)
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(item: $commuteWorkplaceID) { WorkplaceCommuteView(workplaceID: $0) }
        }
    }

    private func content(now: Date) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Dashboard")
                .font(AppFont.montserrat(28, .bold, relativeTo: .largeTitle))
                .padding(.top, 24)
            Text(now.formatted(.dateTime.weekday(.wide).month(.wide).day()))
                .font(AppFont.montserrat(15, relativeTo: .subheadline))
                .padding(.top, 4)

            // 모듈마다 Premium 잠금 확인 (무료 사용자: 제목 + 잠긴 카드)
            Group {
                if premium.isUnlocked(.commuteWeather) {
                    // 일하는 중이거나 방금 끝났으면 그 근무 (퇴근길 날씨), 아니면 아직 시작하지 않은 다음 근무.
                    // 버스 퇴근 탭과 같은 기준이에요.
                    ShiftWeatherSection(
                        shift: BusPlanner.homeShift(in: shifts, now: now),
                        shifts: shifts,
                        now: now
                    )
                } else {
                    LockedModule(title: "Shift Weather Assistant", symbol: "cloud.sun")
                }
            }
            .padding(.top, 24)

            Group {
                if premium.isUnlocked(.transit) {
                    TransitAssistantSection(
                        toWork: transit.state(.toWork, for: ShiftSchedule.futureShifts(in: shifts, after: now).first, now: now),
                        afterWork: transit.state(.afterWork, for: BusPlanner.homeShift(in: shifts, now: now), now: now),
                        editableIDs: Set(store.workplaces.map(\.id)),
                        onOpenCommute: { commuteWorkplaceID = $0 }
                    )
                } else {
                    LockedModule(title: "Transit Assistant", symbol: "bus")
                }
            }
            .padding(.top, 24)

            EarningsSection(shifts: shifts, now: now)
                .padding(.top, 24)
        }
        .foregroundStyle(AppColor.primary)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - 잠긴 모듈 (무료 사용자): 다른 모듈과 같은 제목 + 잠금 카드

struct LockedModule: View {
    let title: String
    let symbol: String

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label {
                Text(title)
                    .font(AppFont.montserrat(18, .bold, relativeTo: .title3))
            } icon: {
                Image(systemName: symbol)
            }
            PremiumLockedCard(title: title)
        }
    }
}

// MARK: - Shift Weather Assistant

struct ShiftWeatherSection: View {
    let shift: Shift?
    let shifts: [Shift]
    let now: Date
    @ObservedObject var weather: WeatherStore = .shared
    @State private var isHourlyExpanded = false
    @State private var refreshNotice: String?   // 새로고침이 막혔을 때만 잠깐 보여 줄 이유

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label {
                Text("Shift Weather Assistant")
                    .font(AppFont.montserrat(18, .bold, relativeTo: .title3))
            } icon: {
                Image(systemName: "cloud.sun")
            }

            card
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .cardStyle()
        }
    }

    // MARK: 카드 내용 (상태별)

    @ViewBuilder
    private var card: some View {
        if !weather.isEnabled {
            VStack(alignment: .leading, spacing: 8) {
                Text("Commute weather is off.")
                    .font(AppFont.montserrat(14, relativeTo: .body))
                NavigationLink {
                    WeatherSettingsView(weather: weather)
                } label: {
                    linkText("Turn it on in Settings")
                }
                .buttonStyle(.plain)
            }
        } else if weather.city == nil {
            NavigationLink {
                WeatherCityPickerView(weather: weather)
            } label: {
                linkText(CommuteDisplay.chooseCityText)
            }
            .buttonStyle(.plain)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                forecastPart
                footerRow
                    .padding(.top, 14)
                if let refreshNotice {
                    statusText(refreshNotice)
                        .padding(.top, 4)
                }
                hourlyList
            }
        }
    }

    /// 출근·퇴근 두 칸 + 준비 안내 (근무가 없거나 멀면 안내 한 줄)
    @ViewBuilder
    private var forecastPart: some View {
        if let shift, WeatherStore.needsForecast(shifts: [shift], now: now) {
            let work = CommuteWeather.leg(.toWork, shift: shift, forecast: weather.forecast,
                                          lastAttemptFailed: weather.lastAttemptFailed)
            let home = CommuteWeather.leg(.home, shift: shift, forecast: weather.forecast,
                                          lastAttemptFailed: weather.lastAttemptFailed)

            HStack(alignment: .top, spacing: 16) {
                legColumn("To work", work)
                legColumn("After work", home)
            }

            if let advice = CommuteWeather.advice(toWork: hours(of: work), home: hours(of: home)) {
                adviceBox(advice)
                    .padding(.top, 14)
            }
        } else {
            Text(shift == nil ? "No upcoming shift." : CommuteDisplay.laterText)
                .font(AppFont.montserrat(14, relativeTo: .body))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func hours(of leg: LegForecast) -> [HourlyForecast]? {
        if case .available(_, let hours) = leg { return hours }
        return nil
    }

    /// 한쪽 칸: "To work · 5 PM" / 이모지 + 기온 / 날씨 문장 / Wind chill (있을 때만)
    private func legColumn(_ title: String, _ leg: LegForecast) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            switch leg {
            case .available(let hour, _):
                statusText("\(title) · \(hour.time.formatted(.dateTime.hour()))")
                HStack(spacing: 8) {
                    Text(CommuteWeather.icon(for: hour))
                        .font(AppFont.montserrat(26))
                        .accessibilityHidden(true)
                    if let t = hour.temperatureC {
                        Text("\(CommuteWeather.degrees(t))°C")
                            .font(AppFont.montserrat(28, .semibold, relativeTo: .title))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                }
                if let condition = hour.condition {
                    Text(condition)
                        .font(AppFont.montserrat(13, relativeTo: .footnote))
                        .foregroundStyle(AppColor.primary.opacity(0.7))
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let chill = hour.windChillC {
                    statusText("Wind chill \(CommuteWeather.degrees(chill))")
                }
            case .notYet:
                statusText(title)
                Text("No forecast yet")
                    .font(AppFont.montserrat(14, relativeTo: .body))
            case .unavailable:
                statusText(title)
                Text(weather.isFetching && weather.forecast == nil
                     ? CommuteDisplay.checkingText : "Unavailable")
                    .font(AppFont.montserrat(14, relativeTo: .body))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    /// 준비 안내: 연한 회색 영역 하나. "… — leave a little earlier"는 굵은 행동 + 작은 이유로 나눠요
    private func adviceBox(_ advice: CommuteAdvice) -> some View {
        let parts = advice.text.components(separatedBy: " — ")
        let title = parts.count > 1 ? Self.capitalizedFirst(parts[1]) : advice.text
        let detail: String? = parts.count > 1 ? parts[0] + "." : nil

        return HStack(alignment: .top, spacing: 10) {
            Text(advice.emoji)
                .font(AppFont.montserrat(18))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(AppFont.montserrat(14, .semibold, relativeTo: .body))
                if let detail {
                    Text(detail)
                        .font(AppFont.montserrat(12, relativeTo: .caption))
                        .foregroundStyle(AppColor.primary.opacity(0.7))
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(AppColor.muted.opacity(0.35), in: RoundedRectangle(cornerRadius: 10))
        .accessibilityElement(children: .combine)
    }

    private static func capitalizedFirst(_ text: String) -> String {
        text.prefix(1).uppercased() + text.dropFirst()
    }

    // MARK: Updated · 새로고침 · Hourly forecast (한 줄, 좁으면 두 줄)

    private var footerRow: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                updatedAndRefresh
                Spacer(minLength: 12)
                hourlyToggle
            }
            VStack(alignment: .leading, spacing: 8) {
                updatedAndRefresh
                hourlyToggle
            }
        }
    }

    private var updatedAndRefresh: some View {
        HStack(spacing: 6) {
            statusText(updatedText)
            Button(action: refreshTapped) {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 13, weight: .semibold))
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(weather.isFetching)
            .opacity(weather.isFetching ? 0.35 : 1)
            .accessibilityLabel("Refresh forecast")
        }
        // 안내 문구는 몇 초 뒤 사라져요
        .task(id: refreshNotice) {
            guard refreshNotice != nil else { return }
            try? await Task.sleep(for: .seconds(4))
            refreshNotice = nil
        }
    }

    /// 새로고침: 요청 규칙(10분·36시간)은 WeatherStore 그대로. 막혔을 때만 이유를 보여 줘요
    private func refreshTapped() {
        if !WeatherStore.needsForecast(shifts: shifts, now: now) {
            refreshNotice = "Forecasts load when a shift is within 36 hours."
        } else if let next = weather.nextRefreshDate(now: .now) {
            refreshNotice = "You can refresh again at \(next.formatted(date: .omitted, time: .shortened))."
        } else {
            refreshNotice = nil
            weather.refreshIfNeeded(shifts: shifts)
        }
    }

    private var updatedText: String {
        if weather.isFetching { return "Updating forecast…" }
        var parts: [String] = []
        if let forecast = weather.forecast {
            parts.append(CommuteWeather.updatedText(forecast.fetchedAt, now: now))
        }
        if weather.lastAttemptFailed {
            parts.append("Couldn't update the forecast")
        }
        return parts.isEmpty ? "No forecast yet" : parts.joined(separator: " · ")
    }

    // MARK: 시간별 예보 (저장된 예보에서 지금부터 24시간, 기본 접힘)

    @ViewBuilder
    private var hourlyToggle: some View {
        if !upcomingHours.isEmpty {
            // 접혀 있으면 ⌄, 펼쳐져 있으면 ⌃
            Button {
                withAnimation(.easeInOut(duration: 0.2)) { isHourlyExpanded.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Text("Hourly forecast")
                        .font(AppFont.montserrat(13, .semibold, relativeTo: .subheadline))
                    Image(systemName: isHourlyExpanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 12, weight: .semibold))
                        .accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(isHourlyExpanded ? "Expanded" : "Collapsed")
        }
    }

    @ViewBuilder
    private var hourlyList: some View {
        let upcoming = upcomingHours
        if isHourlyExpanded && !upcoming.isEmpty {
            Divider().padding(.vertical, 12)
            VStack(alignment: .leading, spacing: 12) {
                ForEach(upcoming, id: \.time) { hour in
                    hourRow(hour)
                }
            }
        }
    }

    private var upcomingHours: [HourlyForecast] {
        guard let forecast = weather.forecast else { return [] }
        let interval = forecast.interval
        return Array(forecast.hours
            .filter { $0.time.addingTimeInterval(interval) > now }
            .prefix(24))
    }

    /// "4 PM  🌨  −3°  Light snow" / "Wind chill −9 · 💧 40% · Wind 20 km/h · Gusts 50 km/h"
    private func hourRow(_ hour: HourlyForecast) -> some View {
        let details: [String] = [
            hour.windChillC.map { "Wind chill \(CommuteWeather.degrees($0))" },
            hour.precipChance.map { "💧 \(Int($0.rounded()))%" },
            hour.windSpeedKmh.map { "Wind \(Int($0.rounded())) km/h" },
            hour.windGustKmh.map { "Gusts \(Int($0.rounded())) km/h" }
        ].compactMap { $0 }

        return HStack(alignment: .top, spacing: 10) {
            Text(hour.time.formatted(.dateTime.hour()))
                .font(AppFont.montserrat(12, relativeTo: .caption))
                .frame(width: 52, alignment: .leading)
            Text(CommuteWeather.icon(for: hour))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    if let temp = CommuteWeather.temperatureText(hour) {
                        Text(temp)
                            .font(AppFont.montserrat(14, .bold, relativeTo: .body))
                    }
                    if let condition = hour.condition {
                        Text(condition)
                            .font(AppFont.montserrat(12, relativeTo: .caption))
                    }
                }
                if !details.isEmpty {
                    Text(details.joined(separator: " · "))
                        .font(AppFont.montserrat(11, relativeTo: .caption))
                        .foregroundStyle(AppColor.primary.opacity(0.7))
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: 작은 조각

    private func statusText(_ text: String) -> some View {
        Text(text)
            .font(AppFont.montserrat(11, relativeTo: .caption))
            .foregroundStyle(AppColor.primary.opacity(0.7))
            .fixedSize(horizontal: false, vertical: true)
    }

    private func linkText(_ text: String) -> some View {
        HStack {
            Text(text.hasSuffix(".") ? String(text.dropLast()) : text)
                .font(AppFont.montserrat(14, .semibold, relativeTo: .body))
            Spacer()
            Image(systemName: "chevron.right")
                .font(.system(size: 14, weight: .semibold))
        }
        .contentShape(Rectangle())
    }
}

// MARK: - Earnings & Hours
// 계산은 Earnings.summary (Logic/ScheduleLogic.swift). 잠금은 PremiumAccess (Premium/Premium.swift).

struct EarningsSection: View {
    let shifts: [Shift]
    let now: Date
    @ObservedObject private var premium = PremiumAccess.shared
    @State private var period: EarningsPeriod = .week
    @State private var offset = 0                  // 0 = 이번 기간, -1 = 지난 기간, 1 = 다음 기간
    @State private var metric: ChartMetric = .earnings
    @State private var selectedBar: String?        // 그래프에서 누른 막대 (번호)
    @AppStorage("dashboard.earningsHidden") private var isHidden = false   // 블러 상태 기억

    /// 그래프에 보여 줄 값. 금액을 숨기면 Hours만 써요
    enum ChartMetric: Hashable, CaseIterable {
        case earnings, hours
        var title: String { self == .earnings ? "Earnings" : "Hours" }
    }
    private var shownMetric: ChartMetric { isHidden ? .hours : metric }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label {
                    Text("Earnings & Hours")
                        .font(AppFont.montserrat(18, .bold, relativeTo: .title3))
                } icon: {
                    Image(systemName: "wallet.bifold")
                }
                Spacer()
                if premium.isUnlocked(.earnings) {
                    Button {
                        isHidden.toggle()
                    } label: {
                        Image(systemName: isHidden ? "eye.slash" : "eye")
                            .font(.system(size: 16, weight: .semibold))
                            .frame(minWidth: 44, minHeight: 44)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(isHidden ? "Show amounts" : "Hide amounts")
                }
            }

            if premium.isUnlocked(.earnings) {
                card(Earnings.summary(shifts: shifts, period: period,
                                      containing: period.date(now, movedBy: offset), now: now))
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .cardStyle()
                    .onChange(of: period) { _, _ in
                        offset = 0            // Week·Month·Year를 바꾸면 이번 기간으로
                        selectedBar = nil
                    }
                    .onChange(of: offset) { _, _ in selectedBar = nil }
                    .onChange(of: shownMetric) { _, _ in selectedBar = nil }
            } else {
                PremiumLockedCard(title: "Earnings & Hours")
            }
        }
    }

    /// 카드 내용 전체를 VStack 하나로 감싸요. (감싸지 않으면 padding·cardStyle이 줄마다 따로 붙어 카드가 여러 개로 보여요)
    private func card(_ summary: EarningsSummary) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            cardContent(summary)
        }
    }

    @ViewBuilder
    private func cardContent(_ summary: EarningsSummary) -> some View {
        DashboardSegmented(options: EarningsPeriod.allCases, selection: $period) { $0.title }

        periodRow(summary.interval)
            .padding(.top, 10)

        if offset != 0 {
            // 이번 기간이 아닐 때만: 바로 돌아오기
            Button(period.currentTitle) { offset = 0 }
                .font(AppFont.montserrat(12, .semibold, relativeTo: .caption))
                .buttonStyle(.plain)
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(Capsule().stroke(AppColor.primary.opacity(0.3)))
                .frame(maxWidth: .infinity)
                .padding(.top, 2)
        }

        if summary.shiftCount == 0 {
            Text(offset == 0 ? "No shifts this \(period.title.lowercased())." : "No shifts in this period.")
                .font(AppFont.montserrat(14, relativeTo: .body))
                .foregroundStyle(AppColor.primary.opacity(0.7))
                .frame(maxWidth: .infinity)
                .padding(.top, 12)
        } else {
            totals(summary)
            Divider().padding(.vertical, 14)
            chart(summary)
            Divider().padding(.vertical, 14)
            workplaces(summary)
        }
    }

    /// ‹  기간  ›  (지난 기간 / 다음 기간)
    private func periodRow(_ interval: DateInterval) -> some View {
        HStack {
            periodArrow("chevron.left", label: "Previous \(period.title.lowercased())", step: -1)
            Spacer(minLength: 8)
            Text(periodText(interval))
                .font(AppFont.montserrat(14, .semibold, relativeTo: .subheadline))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Spacer(minLength: 8)
            periodArrow("chevron.right", label: "Next \(period.title.lowercased())", step: 1)
        }
    }

    private func periodArrow(_ symbol: String, label: String, step: Int) -> some View {
        Button {
            offset += step
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .semibold))
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    /// Week "Dec 6 – Dec 12, 2026" / Month "December 2026" / Year "2026"
    private func periodText(_ interval: DateInterval) -> String {
        switch period {
        case .week: TextFormat.weekRange(interval)
        case .month: interval.start.formatted(.dateTime.month(.wide).year())
        case .year: interval.start.formatted(.dateTime.year())
        }
    }

    // MARK: 합계

    @ViewBuilder
    private func totals(_ summary: EarningsSummary) -> some View {
        // 예상 수입: 카드에서 가장 큰 숫자
        VStack(alignment: .leading, spacing: 2) {
            caption("Estimated gross earnings")
            hideable(
                Text(Earnings.money(summary.totalCents))
                    .font(AppFont.montserrat(34, .bold, relativeTo: .largeTitle))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            )
        }
        .padding(.top, 14)

        HStack(alignment: .top, spacing: 16) {
            stat("Earned", Earnings.money(summary.earnedCents), isMoney: true)
            stat("Scheduled", Earnings.money(summary.scheduledCents), isMoney: true)
        }
        .padding(.top, 12)

        Divider().padding(.vertical, 14)

        HStack(alignment: .top, spacing: 16) {
            stat("Working hours", Earnings.hoursText(minutes: summary.paidMinutes), isMoney: false)
            stat("Total shifts", "\(summary.shiftCount)", isMoney: false)
        }
    }

    private func stat(_ title: String, _ value: String, isMoney: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            caption(title)
            let text = Text(value)
                .font(AppFont.montserrat(18, .semibold, relativeTo: .title3))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            if isMoney {
                hideable(text)
            } else {
                text
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func caption(_ text: String) -> some View {
        Text(text)
            .font(AppFont.montserrat(12, relativeTo: .caption))
            .foregroundStyle(AppColor.primary.opacity(0.7))
    }

    // MARK: 직장별 색 누적 막대 그래프 (완료: 직장 색, 예정: 연한 직장 색)

    @ViewBuilder
    private func chart(_ summary: EarningsSummary) -> some View {
        let bars = summary.bars
        let shown = shownMetric
        let workplaces = chartWorkplaces(bars)

        // Earnings / Hours 전환 (금액을 숨기면 Hours만)
        DashboardSegmented(options: isHidden ? [.hours] : ChartMetric.allCases,
                           selection: Binding(get: { shownMetric }, set: { metric = $0 })) { $0.title }

        if let selectedBar, let index = Int(selectedBar), bars.indices.contains(index) {
            barDetail(bars[index], metric: shown)
                .padding(.top, 12)
        }

        Chart {
            ForEach(Array(bars.enumerated()), id: \.offset) { index, bar in
                barMarks(bar, index: index, shown: shown)
            }
        }
        .chartXScale(domain: bars.indices.map(String.init))   // 근무 없는 날도 자리 유지
        .chartXAxis {
            AxisMarks(values: axisLabelIndices(bars).map(String.init)) { value in
                AxisValueLabel {
                    if let text = value.as(String.self), let index = Int(text), bars.indices.contains(index) {
                        Text(axisLabel(bars[index]))
                            .font(AppFont.montserrat(10, relativeTo: .caption2))
                    }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
                    .foregroundStyle(AppColor.muted)
                AxisValueLabel {
                    if let number = value.as(Double.self) {
                        Text(axisText(number, metric: shown))
                            .font(AppFont.montserrat(10, relativeTo: .caption2))
                    }
                }
            }
        }
        .chartOverlay { proxy in
            // 막대를 누르면 상세, 같은 막대를 다시 누르면 닫기
            GeometryReader { geo in
                Rectangle().fill(.clear).contentShape(Rectangle())
                    .onTapGesture { location in
                        guard let plotFrame = proxy.plotFrame else { return }
                        let x = location.x - geo[plotFrame].origin.x
                        guard let label: String = proxy.value(atX: x) else { return }
                        selectedBar = (selectedBar == label) ? nil : label
                    }
            }
        }
        .frame(height: 130)
        .padding(.top, 12)

        // 범례: 직장 색 + 완료/예정 (색만이 아니라 글자로도 구분)
        VStack(alignment: .leading, spacing: 6) {
            if !workplaces.isEmpty {
                HStack(spacing: 14) {
                    ForEach(workplaces) { workplace in
                        legend(workplace.name, workplace.color.color)
                    }
                }
            }
            HStack(spacing: 14) {
                legend("Earned", AppColor.primary)
                legend("Scheduled", AppColor.primary.mix(with: .white, by: 0.65))
            }
        }
        .padding(.top, 8)
    }

    /// 막대 하나: 위 조각부터 0에서 각자의 꼭대기까지 그리고, 아래 조각이 그 위를 덮어요
    /// → 맨 위 조각의 윗부분만 둥글고, 조각 사이 경계는 매끄럽게 이어져요
    @ChartContentBuilder
    private func barMarks(_ bar: EarningsBar, index: Int, shown: ChartMetric) -> some ChartContent {
        let tops = segmentTops(bar.segments, metric: shown)
        let isDimmed = selectedBar != nil && selectedBar != String(index)
        ForEach(Array(bar.segments.enumerated().reversed()), id: \.offset) { position, segment in
            let color = segmentColor(segment, isDimmed: isDimmed)
            let isTop = position == bar.segments.count - 1
            BarMark(
                x: .value("Period", String(index)),
                yStart: .value("Start", 0.0),
                yEnd: .value(shown.title, tops[position]),
                width: .ratio(0.6)
            )
            .foregroundStyle(color)
            .cornerRadius(isTop ? 4 : 0)
            .accessibilityLabel(bar.label)
            .accessibilityValue("\(segment.workplace.name), \(segment.isCompleted ? "earned" : "scheduled"), \(valueText(segment, metric: shown))")

            if isTop {
                // 아래 절반을 같은 색 네모로 덮어서 바닥 모서리는 각지게 (위쪽만 둥글게)
                BarMark(
                    x: .value("Period", String(index)),
                    yStart: .value("Start", 0.0),
                    yEnd: .value(shown.title, tops[position] / 2),
                    width: .ratio(0.6)
                )
                .foregroundStyle(color)
                .accessibilityHidden(true)
            }
        }
    }

    /// 아래에서부터 쌓은 각 조각의 꼭대기 값
    private func segmentTops(_ segments: [EarningsSegment], metric: ChartMetric) -> [Double] {
        var running = 0.0
        return segments.map { segment in
            running += value(segment, metric: metric)
            return running
        }
    }

    private func value(_ segment: EarningsSegment, metric: ChartMetric) -> Double {
        metric == .earnings ? Double(segment.cents) / 100 : Double(segment.minutes) / 60
    }

    /// 완료는 직장 색 그대로, 예정은 같은 색을 흰색과 섞어 약 35% 진하기 (불투명이라 겹쳐도 색이 섞이지 않아요)
    /// 다른 막대를 눌렀을 때는 흰색을 더 섞어 연하게 (반투명이 아니라서 겹친 곳이 진해지지 않아요)
    private func segmentColor(_ segment: EarningsSegment, isDimmed: Bool = false) -> Color {
        let color = segment.workplace.color.color
        let base = segment.isCompleted ? color : color.mix(with: .white, by: 0.65)
        return isDimmed ? base.mix(with: .white, by: 0.6) : base
    }

    /// 범례에 넣을 직장 (그래프에 나온 직장만, 이름순)
    private func chartWorkplaces(_ bars: [EarningsBar]) -> [Workplace] {
        var seen = Set<UUID>()
        return bars.flatMap(\.segments).map(\.workplace)
            .filter { seen.insert($0.id).inserted }
            .sorted { $0.name < $1.name }
    }

    /// X축 글자: Year는 한 글자 (J F M …), 나머지는 막대 이름 그대로 (상세에는 전체 이름)
    private func axisLabel(_ bar: EarningsBar) -> String {
        period == .year ? bar.interval.start.formatted(.dateTime.month(.narrow)) : bar.label
    }

    /// X축 글자: Month는 7일 간격(1, 8, 15, 22, 29)만, 나머지는 모두
    private func axisLabelIndices(_ bars: [EarningsBar]) -> [Int] {
        period == .month ? bars.indices.filter { $0 % 7 == 0 } : Array(bars.indices)
    }

    private func axisText(_ number: Double, metric: ChartMetric) -> String {
        metric == .earnings ? Earnings.wholeMoney(Int((number * 100).rounded())) : "\(Int(number.rounded()))h"
    }

    private func valueText(_ segment: EarningsSegment, metric: ChartMetric) -> String {
        metric == .earnings ? Earnings.money(segment.cents) : Earnings.hoursText(minutes: segment.minutes)
    }

    /// 누른 막대의 상세: 날짜(또는 달), 합계, 직장별 값과 완료/예정
    private func barDetail(_ bar: EarningsBar, metric: ChartMetric) -> some View {
        let title = period == .year
            ? bar.interval.start.formatted(.dateTime.month(.wide).year())
            : bar.interval.start.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        let total = metric == .earnings ? Earnings.money(bar.totalCents) : Earnings.hoursText(minutes: bar.totalMinutes)

        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                    .font(AppFont.montserrat(13, .semibold, relativeTo: .subheadline))
                Spacer()
                Text(bar.segments.isEmpty ? "No shifts" : total)
                    .font(AppFont.montserrat(13, .semibold, relativeTo: .subheadline))
            }
            ForEach(bar.segments) { segment in
                HStack(spacing: 8) {
                    colorDot(segment.workplace)
                    Text("\(segment.workplace.name) · \(segment.isCompleted ? "Earned" : "Scheduled")")
                        .font(AppFont.montserrat(12, relativeTo: .caption))
                    Spacer()
                    Text(valueText(segment, metric: metric))
                        .font(AppFont.montserrat(12, relativeTo: .caption))
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func legend(_ title: String, _ color: Color) -> some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(title)
                .font(AppFont.montserrat(11, relativeTo: .caption))
                .foregroundStyle(AppColor.primary.opacity(0.7))
        }
    }

    // MARK: 직장별 (색 점, 이름, 금액, 비중 막대, 근무 시간)

    @ViewBuilder
    private func workplaces(_ summary: EarningsSummary) -> some View {
        let paidIDs = Set(summary.byWorkplace.map(\.id))
        // 시급이 전혀 없는 직장 (일부 근무만 시급이 있는 직장은 위 목록에 이미 있어요)
        let notSet = summary.workplacesWithoutWage.filter { !paidIDs.contains($0.id) }

        Text("By workplace")
            .font(AppFont.montserrat(14, .semibold, relativeTo: .subheadline))

        VStack(alignment: .leading, spacing: 14) {
            ForEach(summary.byWorkplace) { item in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 10) {
                        colorDot(item.workplace)
                        Text(item.workplace.name)
                            .font(AppFont.montserrat(14, relativeTo: .body))
                        Spacer()
                        hideable(
                            Text(Earnings.money(item.cents))
                                .font(AppFont.montserrat(14, .semibold, relativeTo: .body))
                        )
                    }
                    shareBar(item.workplace.color.color,
                             share: summary.totalCents > 0 ? Double(item.cents) / Double(summary.totalCents) : 0)
                    caption(Earnings.hoursText(minutes: item.paidMinutes))
                }
            }

            // 시급 미설정: $0으로 보이지 않게, 시간만 보여 주고 시급 화면으로 연결
            ForEach(notSet) { workplace in
                NavigationLink {
                    WorkplacePayView(workplaceID: workplace.id)
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 10) {
                            colorDot(workplace)
                            Text(workplace.name)
                                .font(AppFont.montserrat(14, relativeTo: .body))
                            Spacer()
                            Text("Hourly wage not set")
                                .font(AppFont.montserrat(12, .semibold, relativeTo: .caption))
                            Image(systemName: "chevron.right")
                                .font(.system(size: 12, weight: .semibold))
                                .accessibilityHidden(true)
                        }
                        caption(Earnings.hoursText(minutes: minutes(of: workplace, in: summary.interval)))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Opens pay settings for \(workplace.name)")
            }
        }
        .padding(.top, 10)

        if !summary.workplacesWithoutWage.isEmpty {
            caption("Estimate excludes workplaces without an hourly wage.")
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 12)
        }
    }

    private func colorDot(_ workplace: Workplace) -> some View {
        Circle()
            .fill(workplace.color.color)
            .frame(width: 10, height: 10)
            .accessibilityHidden(true)
    }

    /// 전체 수입 중 이 직장의 비중 (4pt 막대). 숨김 상태에서는 빈 막대만
    private func shareBar(_ color: Color, share: Double) -> some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(AppColor.muted.opacity(0.5))
                if !isHidden {
                    Capsule().fill(color)
                        .frame(width: geo.size.width * min(max(share, 0), 1))
                }
            }
        }
        .frame(height: 4)
        .accessibilityHidden(true)
    }

    /// 시급이 없는 직장의 이 기간 근무 시간 (무급 휴게 뺀 시간)
    private func minutes(of workplace: Workplace, in interval: DateInterval) -> Int {
        ShiftSchedule.shifts(in: shifts, during: interval)
            .filter { $0.workplace.id == workplace.id }
            .reduce(0) { $0 + Earnings.paidMinutes(for: $1) }
    }

    // MARK: 블러

    /// 눈 버튼으로 숨기면 금액을 흐리게 (VoiceOver도 읽지 않음)
    @ViewBuilder
    private func hideable(_ text: some View) -> some View {
        if isHidden {
            text
                .blur(radius: 8)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Hidden amount")
        } else {
            text
        }
    }
}

// MARK: - Dashboard 공통: 앱 스타일 선택 버튼 (Week/Month/Year 등)
// iOS 기본 회색 Picker 대신: 고른 것만 연한 회색 배경 + 굵은 글씨

struct DashboardSegmented<Option: Hashable>: View {
    let options: [Option]
    @Binding var selection: Option
    let title: (Option) -> String

    var body: some View {
        HStack(spacing: 4) {
            ForEach(options, id: \.self) { option in
                let isSelected = option == selection
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) { selection = option }
                } label: {
                    Text(title(option))
                        .font(AppFont.montserrat(14, isSelected ? .semibold : .regular, relativeTo: .subheadline))
                        .foregroundStyle(AppColor.primary.opacity(isSelected ? 1 : 0.6))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(isSelected ? AppColor.muted.opacity(0.5) : .clear, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
    }
}
