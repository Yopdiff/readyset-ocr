import SwiftUI
import CoreLocation

// MARK: - 홈 화면 출퇴근 날씨 (NEXT SHIFT 카드 안, 알람·리마인더 줄과 같은 모양)

struct CommuteWeatherRow: View {
    let shift: Shift?            // 다음 근무 (없으면 nil)
    let now: Date
    var topPadding: CGFloat = 14
    @ObservedObject var weather: WeatherStore = .shared
    @ObservedObject private var premium = PremiumAccess.shared   // 무료 사용자에게는 날씨 줄을 보여 주지 않아요
    @Environment(\.openTab) private var openTab   // 있으면 줄을 눌러 Dashboard로 이동

    /// 특별한 안내가 없을 때 첫째 줄
    private static let defaultTitle = "Commute weather"
    /// 안내 이모지가 없을 때 왼쪽 아이콘
    private static let defaultSymbol = "cloud.sun"

    var body: some View {
        // 저장된 예보만 읽어요. 화면을 다시 그려도 날씨를 요청하지 않아요.
        let display = CommuteWeather.display(
            shift: shift, isEnabled: weather.isEnabled, city: weather.city, forecast: weather.forecast,
            lastAttemptFailed: weather.lastAttemptFailed, isFetching: weather.isFetching, now: now)

        if display != .hidden, premium.isUnlocked(.commuteWeather) {
            content(display)
                .padding(.top, topPadding)
        }
    }

    @ViewBuilder
    private func content(_ display: CommuteDisplay) -> some View {
        switch display {
        case .hidden:
            EmptyView()
        case .chooseCity:
            NavigationLink {
                WeatherCityPickerView(weather: weather)
            } label: {
                row(emoji: nil, title: Self.defaultTitle, detail: "\(Self.noPeriod(CommuteDisplay.chooseCityText)) ›")
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens the city list")
        case .checking:
            row(emoji: nil, title: Self.defaultTitle, detail: CommuteDisplay.checkingText)
        case .later:
            row(emoji: nil, title: Self.defaultTitle, detail: CommuteDisplay.laterText)
        case .unavailable:
            linkedToDashboard(
                row(emoji: nil, title: Self.defaultTitle, detail: CommuteDisplay.unavailableText))
        case .legs(let toWork, let home, let advice):
            linkedToDashboard(
                row(emoji: advice?.emoji,
                    title: advice?.text ?? Self.defaultTitle,
                    detail: CommuteWeather.summaryLine(toWork: toWork, home: home),
                    spokenDetail: "\(CommuteWeather.spokenLine("To work", toWork)). \(CommuteWeather.spokenLine("After work", home))"))
        }
    }

    /// 탭이 있으면(앱 안) 줄 전체를 눌러 Dashboard로 이동, 오른쪽에 chevron.
    /// 탭이 없는 곳(Dev 화면 등)에서는 그냥 줄만 보여요.
    @ViewBuilder
    private func linkedToDashboard(_ row: some View) -> some View {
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
            .accessibilityHint("Opens weather details on Dashboard")
        } else {
            row
        }
    }

    /// 홈 화면 줄에서는 끝의 마침표를 빼요 ("Bring a warm jacket." → "Bring a warm jacket"). 알림 문장은 그대로
    private static func noPeriod(_ text: String) -> String {
        text.hasSuffix(".") ? String(text.dropLast()) : text
    }

    /// AlarmInfoRow와 같은 크기·정렬·글꼴: 왼쪽 아이콘(28pt 칸) + 두 줄
    private func row(emoji: String?, title: String, detail: String, spokenDetail: String? = nil) -> some View {
        HStack(spacing: 14) {
            Group {
                if let emoji {
                    Text(emoji)
                } else {
                    Image(systemName: Self.defaultSymbol)
                }
            }
            .font(.system(size: 20))
            .frame(width: 28)
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(Self.noPeriod(title))
                    .font(AppFont.montserrat(15, .bold, relativeTo: .body))
                Text(Self.noPeriod(detail))
                    .font(AppFont.montserrat(11, relativeTo: .caption))
                    .foregroundStyle(AppColor.primary.opacity(0.7))
            }
            .fixedSize(horizontal: false, vertical: true)   // 작은 화면·큰 글씨에서는 잘리지 않고 줄바꿈

            Spacer(minLength: 8)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title). \(spokenDetail ?? detail)")
    }
}

private func previewShift(startIn hours: Double, length: Double = 8) -> Shift {
    let start = Date.now.addingTimeInterval(hours * 3600)
    return Shift(workplace: SampleData.cafe, start: start, end: start.addingTimeInterval(length * 3600))
}

// MARK: - Settings > Weather 화면

struct WeatherSettingsView: View {
    @ObservedObject var weather: WeatherStore = .shared
    @ObservedObject private var premium = PremiumAccess.shared
    @EnvironmentObject private var store: ShiftStore

    /// 저장된 예보 상태 (기기 시간대): "Updated 3:40 PM"
    private var statusText: String? {
        guard weather.city != nil else { return nil }
        if weather.isFetching { return "Updating forecast…" }
        var parts: [String] = []
        if let forecast = weather.forecast {
            parts.append("Updated \(forecast.fetchedAt.formatted(date: .abbreviated, time: .shortened))")
        }
        if weather.lastAttemptFailed {
            parts.append("Couldn't update the forecast")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("Weather")
                    .font(AppFont.montserrat(28, .bold, relativeTo: .largeTitle))
                    .padding(.top, 8)

                if !premium.isUnlocked(.commuteWeather) {
                    // 무료 사용자: 잠금 안내만 (날씨 설정·요청 없음)
                    PremiumLockedCard(title: "Commute weather")
                        .padding(.top, 24)
                } else {
                    Toggle(isOn: Binding(
                        get: { weather.isEnabled },
                        set: { weather.setEnabled($0, shifts: store.shifts) }
                    )) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Commute weather")
                                .font(AppFont.montserrat(16, .semibold, relativeTo: .headline))
                            Text("See the forecast for your trip to work and home.")
                                .font(AppFont.montserrat(12, relativeTo: .footnote))
                                .foregroundStyle(AppColor.primary.opacity(0.7))
                        }
                    }
                    .tint(AppColor.primary)
                    .padding(16)
                    .background(AppColor.muted.opacity(0.35), in: RoundedRectangle(cornerRadius: 10))
                    .padding(.top, 24)

                    if weather.isEnabled {
                        NavigationLink {
                            WeatherCityPickerView(weather: weather)
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("City")
                                        .font(AppFont.montserrat(14, .semibold, relativeTo: .subheadline))
                                    Text(weather.city?.displayName ?? "Choose a city")
                                        .font(AppFont.montserrat(11, relativeTo: .caption))
                                        .foregroundStyle(AppColor.primary.opacity(0.7))
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 14, weight: .semibold))
                            }
                            .padding(16)
                            .contentShape(Rectangle())
                            .cardStyle()
                        }
                        .buttonStyle(.plain)
                        .padding(.top, 20)

                        if let status = statusText {
                            Text(status)
                                .font(AppFont.montserrat(11, relativeTo: .caption))
                                .foregroundStyle(AppColor.primary.opacity(0.7))
                                .padding(.top, 8)
                        }
                    }

                    SettingsNote(text: "Forecasts are checked only when you have a shift within the next 36 hours.")
                        .padding(.top, 12)
                }

                Text(ECCCWeatherAPI.sourceText)
                    .font(AppFont.montserrat(11, relativeTo: .caption))
                    .foregroundStyle(AppColor.primary.opacity(0.6))
                    .padding(.top, 24)
            }
            .foregroundStyle(AppColor.primary)
            .padding(.horizontal, 24)
            .padding(.bottom, 24)
        }
        .background(AppColor.background)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
    }
}

// MARK: - 도시 선택 (검색 가능)

struct WeatherCityPickerView: View {
    @ObservedObject var weather: WeatherStore
    @EnvironmentObject private var store: ShiftStore
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var location = OneTimeLocation()
    @State private var isLocating = false
    @State private var locationMessage: String?

    /// 이 거리 안에 ECCC 도시가 없으면 직접 고르게 안내해요
    static let nearestCityLimitKm: Double = 150

    private var results: [WeatherCity] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return weather.cities }
        return weather.cities.filter {
            $0.name.localizedCaseInsensitiveContains(q) || $0.displayName.localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        Group {
            if weather.isLoadingCities && weather.cities.isEmpty {
                ProgressView("Loading cities…")
                    .font(AppFont.montserrat(13, relativeTo: .subheadline))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if weather.citiesFailed && weather.cities.isEmpty {
                VStack(spacing: 12) {
                    Text("Couldn't load the city list. Check your connection and try again.")
                        .font(AppFont.montserrat(13, relativeTo: .subheadline))
                        .multilineTextAlignment(.center)
                    Button("Try again") {
                        Task { await weather.loadCitiesIfNeeded() }
                    }
                    .font(AppFont.montserrat(13, .semibold, relativeTo: .subheadline))
                }
                .padding(24)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    // 지금 위치로 고르기 (버튼을 누를 때만 위치 권한을 물어요)
                    Section {
                        Button {
                            Task { await useCurrentLocation() }
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "location.fill")
                                    .font(.system(size: 14, weight: .semibold))
                                Text(isLocating ? "Finding your location…" : "Use my current location")
                                    .font(AppFont.montserrat(14, .semibold, relativeTo: .body))
                                Spacer()
                                if isLocating {
                                    ProgressView()
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(isLocating)

                        if let locationMessage {
                            Text(locationMessage)
                                .font(AppFont.montserrat(12, relativeTo: .footnote))
                                .foregroundStyle(AppColor.primary.opacity(0.7))
                        }
                    }

                    Section {
                        ForEach(results) { city in
                            Button {
                                weather.setCity(city, shifts: store.shifts)
                                dismiss()
                            } label: {
                                HStack {
                                    Text(city.displayName)
                                        .font(AppFont.montserrat(14, relativeTo: .body))
                                    Spacer()
                                    if city.id == weather.city?.id {
                                        Image(systemName: "checkmark")
                                            .font(.system(size: 14, weight: .semibold))
                                    }
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .listStyle(.plain)
                .searchable(text: $query, prompt: "Search cities")
            }
        }
        .foregroundStyle(AppColor.primary)
        .navigationTitle("Choose a city")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .safeAreaInset(edge: .bottom) {
            Text(ECCCWeatherAPI.sourceText)
                .font(AppFont.montserrat(10, relativeTo: .caption2))
                .foregroundStyle(AppColor.primary.opacity(0.6))
                .padding(8)
                .frame(maxWidth: .infinity)
                .background(AppColor.background)
        }
        .task { await weather.loadCitiesIfNeeded() }
    }

    /// 위치를 한 번 받아 가장 가까운 ECCC 도시를 골라요. 위치는 저장하지도, 서버로 보내지도 않아요.
    @MainActor
    func useCurrentLocation() async {
        isLocating = true
        locationMessage = nil
        do {
            let here = try await location.request()
            if let city = Self.nearestCity(to: here, in: weather.cities, withinKm: Self.nearestCityLimitKm) {
                isLocating = false
                weather.setCity(city, shifts: store.shifts)
                dismiss()
                return
            }
            locationMessage = "No forecast city found near you. Choose one from the list."
        } catch OneTimeLocation.Failure.denied {
            locationMessage = "Location access is off. Choose a city from the list, or turn on location in Settings."
        } catch {
            locationMessage = "Couldn't get your location. Choose a city from the list."
        }
        isLocating = false
    }

    /// 좌표가 있는 도시 중 가장 가까운 곳 (limit km 안에서만)
    static func nearestCity(to location: CLLocation, in cities: [WeatherCity], withinKm limit: Double) -> WeatherCity? {
        let nearest = cities
            .compactMap { city -> (city: WeatherCity, meters: CLLocationDistance)? in
                guard let lat = city.latitude, let lon = city.longitude else { return nil }
                return (city, location.distance(from: CLLocation(latitude: lat, longitude: lon)))
            }
            .min { $0.meters < $1.meters }
        guard let nearest, nearest.meters <= limit * 1000 else { return nil }
        return nearest.city
    }
}
