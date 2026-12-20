import SwiftUI

// 출퇴근 날씨 저장소와 ECCC 요청. 계산·파싱은 Logic/CommuteWeather.swift
// 주의: async 함수에는 private을 붙이지 않는다 (예전 ThunkCompileFailure 경험)

// MARK: - 날씨 저장소 (설정 + 도시별 캐시 + 요청 규칙)

@MainActor
final class WeatherStore: ObservableObject {
    static let shared = WeatherStore()

    /// 근무가 시작되기 이 시간 전부터 자동으로 받아요
    nonisolated static let lookAhead: TimeInterval = CommuteWeather.forecastLookAhead
    /// 마지막 요청 뒤 이 시간 안에는 다시 요청하지 않아요 (수동 새로고침, 실패 후 재시도 포함)
    nonisolated static let minInterval: TimeInterval = 10 * 60

    @Published private(set) var isEnabled: Bool
    @Published private(set) var city: WeatherCity?
    @Published private(set) var forecast: CityForecast?       // 고른 도시의 저장된 예보
    @Published private(set) var lastAttemptFailed = false      // 고른 도시의 마지막 요청 실패 여부
    @Published private(set) var isFetching = false

    /// 도시 목록 (도시 선택 화면을 열 때만 받아요)
    @Published private(set) var cities: [WeatherCity] = []
    @Published private(set) var isLoadingCities = false
    @Published private(set) var citiesFailed = false

    private let defaults: UserDefaults?        // nil이면 저장 안 함 (미리보기)
    private var fetchTask: Task<Void, Never>?  // 동시에 여러 번 불려도 요청은 하나만

    private enum Key {
        static let enabled = "weather.enabled"
        static let city = "weather.city"
        static func forecast(_ id: String) -> String { "weather.forecast.\(id)" }
        static func lastAttempt(_ id: String) -> String { "weather.lastAttempt.\(id)" }
        static func lastFailed(_ id: String) -> String { "weather.lastFailed.\(id)" }
    }

    init(defaults: UserDefaults? = .standard) {
        self.defaults = defaults
        // 기본값은 켜짐. 도시는 미리 고르지 않아요.
        isEnabled = defaults?.object(forKey: Key.enabled) as? Bool ?? true
        if let data = defaults?.data(forKey: Key.city) {
            city = try? JSONDecoder().decode(WeatherCity.self, from: data)
        }
        loadCache()
    }

    // MARK: 설정

    func setEnabled(_ enabled: Bool, shifts: [Shift]) {
        isEnabled = enabled
        defaults?.set(enabled, forKey: Key.enabled)
        if enabled { refreshIfNeeded(shifts: shifts) }
    }

    func setCity(_ newCity: WeatherCity, shifts: [Shift]) {
        guard newCity != city else { return }
        city = newCity
        if let data = try? JSONEncoder().encode(newCity) {
            defaults?.set(data, forKey: Key.city)
        }
        // 이전 도시의 요청 결과는 무시하고, 새 도시의 저장된 예보만 보여 줘요
        fetchTask?.cancel()
        fetchTask = nil
        isFetching = false
        loadCache()
        refreshIfNeeded(shifts: shifts)
    }

    /// 날씨 설정·도시·저장된 예보를 모두 지워요 (Settings > Developer > Erase all data)
    func eraseAll() {
        fetchTask?.cancel()
        fetchTask = nil
        isFetching = false
        if let defaults {
            for key in defaults.dictionaryRepresentation().keys where key.hasPrefix("weather.") {
                defaults.removeObject(forKey: key)
            }
        }
        isEnabled = true
        city = nil
        loadCache()
    }

    // MARK: 요청 규칙

    /// 지금 근무 중이거나 36시간 안에 시작하는 근무가 있는지 (규칙은 CommuteWeather.needsForecast)
    nonisolated static func needsForecast(shifts: [Shift], now: Date = .now) -> Bool {
        CommuteWeather.needsForecast(shifts: shifts, now: now)
    }

    /// 앱 시작·복귀, 근무 변경, 도시 변경, 날씨 켜기, 수동 새로고침에서 불러요.
    /// 조건이 맞지 않으면 아무 요청도 하지 않아요.
    func refreshIfNeeded(shifts: [Shift], now: Date = .now) {
        guard defaults != nil,                       // 미리보기는 요청 안 함
              PremiumAccess.shared.isUnlocked(.commuteWeather),   // 무료 사용자는 날씨를 요청하지 않아요
              isEnabled,
              let city,
              Self.needsForecast(shifts: shifts, now: now),
              fetchTask == nil
        else { return }
        if let last = defaults?.object(forKey: Key.lastAttempt(city.id)) as? Date,
           now.timeIntervalSince(last) < Self.minInterval {
            return
        }
        defaults?.set(now, forKey: Key.lastAttempt(city.id))
        isFetching = true
        let cityID = city.id
        fetchTask = Task { [weak self] in
            await self?.fetch(cityID: cityID)
        }
    }

    /// 10분 규칙 때문에 아직 다시 요청할 수 없으면, 다시 요청할 수 있는 시각. 지금 가능하면 nil
    /// (Dashboard 새로고침 버튼용. 요청 규칙은 refreshIfNeeded 그대로예요)
    func nextRefreshDate(now: Date = .now) -> Date? {
        guard let city,
              let last = defaults?.object(forKey: Key.lastAttempt(city.id)) as? Date
        else { return nil }
        let next = last.addingTimeInterval(Self.minInterval)
        return next > now ? next : nil
    }

    func fetch(cityID: String) async {
        do {
            let result = try await ECCCWeatherAPI.fetchForecast(cityID: cityID)
            guard !Task.isCancelled, city?.id == cityID else { return }
            forecast = result
            lastAttemptFailed = false
            if let data = try? JSONEncoder().encode(result) {
                defaults?.set(data, forKey: Key.forecast(cityID))
            }
            defaults?.set(false, forKey: Key.lastFailed(cityID))
            // 새 예보가 오면 ContentView가 아직 울리지 않은 리마인더를 다시 예약해요
        } catch {
            guard !Task.isCancelled, city?.id == cityID else { return }
            // 실패해도 저장된 예보는 그대로 둬요
            lastAttemptFailed = true
            defaults?.set(true, forKey: Key.lastFailed(cityID))
        }
        isFetching = false
        fetchTask = nil
    }

    /// 고른 도시의 저장된 예보 불러오기 (다른 도시 예보는 절대 섞지 않음)
    private func loadCache() {
        guard let city else {
            forecast = nil
            lastAttemptFailed = false
            return
        }
        if let data = defaults?.data(forKey: Key.forecast(city.id)),
           let saved = try? JSONDecoder().decode(CityForecast.self, from: data),
           saved.cityID == city.id {
            forecast = saved
        } else {
            forecast = nil
        }
        lastAttemptFailed = defaults?.bool(forKey: Key.lastFailed(city.id)) ?? false
    }

    // MARK: 리마인더 알림용

    /// 근무 리마인더 알림에 붙일 날씨 줄. 저장된 예보만 쓰고 요청은 하지 않아요.
    /// 날씨 꺼짐·도시 미선택·받는 중·근무가 멀거나 예보를 못 받았으면 nil (날씨 줄을 넣지 않음)
    func reminderText(for shift: Shift, now: Date = .now) -> String? {
        // 무료 사용자: 날씨 줄 없이 근무 알림만 (main과 같은 알림)
        guard PremiumAccess.shared.isUnlocked(.commuteWeather) else { return nil }
        let display = CommuteWeather.display(
            shift: shift, isEnabled: isEnabled, city: city, forecast: forecast,
            lastAttemptFailed: lastAttemptFailed, isFetching: isFetching, now: now)
        return CommuteWeather.reminderText(for: display)
    }

    // MARK: 도시 목록

    func loadCitiesIfNeeded() async {
        guard cities.isEmpty, !isLoadingCities else { return }
        isLoadingCities = true
        citiesFailed = false
        do {
            cities = try await ECCCWeatherAPI.fetchCities()
        } catch {
            citiesFailed = true
        }
        isLoadingCities = false
    }
}

// MARK: - ECCC 요청 (파싱은 Logic/CommuteWeather.swift)

extension ECCCWeatherAPI {
    static func fetchForecast(cityID: String) async throws -> CityForecast {
        guard let url = forecastURL(cityID: cityID) else { throw URLError(.badURL) }
        let data = try await download(url)
        return try parseForecast(data, cityID: cityID, fetchedAt: .now)
    }

    static func fetchCities() async throws -> [WeatherCity] {
        guard let url = cityListURL else { throw URLError(.badURL) }
        let data = try await download(url)
        return try parseCities(data)
    }

    static func download(_ url: URL) async throws -> Data {
        let (data, response) = try await URLSession.shared.data(from: url)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw URLError(.badServerResponse)
        }
        return data
    }
}
