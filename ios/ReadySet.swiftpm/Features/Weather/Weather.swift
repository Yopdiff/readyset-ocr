import SwiftUI
import CoreLocation

// 출퇴근 날씨 (Phase 1)
// 데이터: Environment and Climate Change Canada(ECCC) GeoMet OGC API (무료, API 키 없음)
// 주의: async 함수에는 private을 붙이지 않는다 (예전 ThunkCompileFailure 경험)

// MARK: - 도시

/// ECCC 도시 하나 (예: Calgary = "ab-52")
struct WeatherCity: Codable, Hashable, Identifiable {
    let id: String
    let name: String
    let latitude: Double?
    let longitude: Double?

    /// "ab-52" → "AB"
    var provinceCode: String {
        guard let prefix = id.split(separator: "-").first else { return "" }
        return prefix.uppercased()
    }

    /// "Calgary, AB"
    var displayName: String {
        provinceCode.isEmpty ? name : "\(name), \(provinceCode)"
    }

    /// 샘플·미리보기 전용. 실제 사용자에게 미리 골라 두지 않아요.
    static let calgary = WeatherCity(id: "ab-52", name: "Calgary", latitude: 51.05, longitude: -114.06)
}

// MARK: - 예보

/// 시간별 예보 한 칸. 값이 없으면 nil (0°C, 0%로 바꾸지 않음)
struct HourlyForecast: Codable, Hashable {
    let time: Date
    let temperatureC: Double?
    let windChillC: Double?      // ECCC가 줄 때만 있음
    let precipChance: Double?    // lop: 강수 확률 %
    let condition: String?       // 예: "Light snow"
    let iconCode: Int?           // ECCC 아이콘 코드
    var windSpeedKmh: Double? = nil   // 풍속 km/h (예전에 저장된 예보에는 없을 수 있음)
    var windGustKmh: Double? = nil    // 돌풍 km/h (ECCC가 줄 때만 있음)
}

/// 도시 하나의 저장된 예보 (받은 시각 포함)
struct CityForecast: Codable {
    let cityID: String
    let fetchedAt: Date
    let hours: [HourlyForecast]   // 시간순

    /// 예보 간격: 실제 시각 차이로 계산 (보통 1시간). 하나뿐이면 1시간으로 봐요.
    var interval: TimeInterval {
        let gaps = zip(hours, hours.dropFirst())
            .map { $1.time.timeIntervalSince($0.time) }
            .filter { $0 > 0 }
            .sorted()
        guard !gaps.isEmpty else { return 3600 }
        return gaps[gaps.count / 2]
    }

    /// 예보가 덮는 마지막 시각
    var coverageEnd: Date? {
        hours.last.map { $0.time.addingTimeInterval(interval) }
    }
}

// MARK: - ECCC 요청과 파싱

enum ECCCWeatherAPI {
    static let sourceText = "Data Source: Environment and Climate Change Canada"
    static let baseURL = "https://api.weather.gc.ca/collections/citypageweather-realtime/items"

    static func forecastURL(cityID: String) -> URL? {
        URL(string: "\(baseURL)/\(cityID)?f=json&lang=en")
    }

    /// 도시 목록: 이름과 좌표만 (약 110KB)
    static var cityListURL: URL? {
        URL(string: "\(baseURL)?f=json&lang=en&limit=2000&properties=name.en")
    }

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

    // 너그러운 파싱: 모양이 달라도 그 값만 nil로 두고 넘어가요

    static func parseForecast(_ data: Data, cityID: String, fetchedAt: Date) throws -> CityForecast {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let properties = root["properties"] as? [String: Any]
        else { throw URLError(.cannotParseResponse) }

        let group = properties["hourlyForecastGroup"] as? [String: Any]
        let items = group?["hourlyForecasts"] as? [[String: Any]] ?? []
        let hours = items.compactMap { item -> HourlyForecast? in
            guard let stamp = text(item["timestamp"]), let time = date(stamp) else { return nil }
            return HourlyForecast(
                time: time,
                temperatureC: number(field(item, "temperature", "value")),
                windChillC: number(field(item, "windChill", "value")),
                precipChance: number(field(item, "lop", "value")),
                condition: text(item["condition"]),
                iconCode: number(field(item, "iconCode", "value")).map { Int($0) },
                windSpeedKmh: number(windValue(item, "speed")),
                windGustKmh: number(windValue(item, "gust"))
            )
        }
        .sorted { $0.time < $1.time }
        return CityForecast(cityID: cityID, fetchedAt: fetchedAt, hours: hours)
    }

    static func parseCities(_ data: Data) throws -> [WeatherCity] {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let features = root["features"] as? [[String: Any]]
        else { throw URLError(.cannotParseResponse) }

        return features.compactMap { feature -> WeatherCity? in
            let properties = feature["properties"] as? [String: Any]
            guard let id = text(feature["id"]) ?? text(properties?["identifier"]),
                  let name = text(properties?["name"]), !name.isEmpty
            else { return nil }
            // GeoJSON 좌표는 [경도, 위도]
            let coordinates = (feature["geometry"] as? [String: Any])?["coordinates"] as? [Any]
            return WeatherCity(
                id: id,
                name: name,
                latitude: coordinates.flatMap { $0.count > 1 ? number($0[1]) : nil },
                longitude: coordinates.flatMap { $0.first.flatMap { number($0) } }
            )
        }
        .sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
    }

    /// item[key][subkey]
    static func field(_ item: [String: Any], _ key: String, _ subkey: String) -> Any? {
        (item[key] as? [String: Any])?[subkey]
    }

    /// item["wind"][key]["value"] (key: "speed" 또는 "gust")
    static func windValue(_ item: [String: Any], _ key: String) -> Any? {
        ((item["wind"] as? [String: Any])?[key] as? [String: Any])?["value"]
    }

    /// {"en": 값, "fr": 값} 이면 en을, 아니면 그대로
    static func english(_ value: Any?) -> Any? {
        if let dict = value as? [String: Any] { return dict["en"] }
        return value
    }

    static func number(_ value: Any?) -> Double? {
        switch english(value) {
        case let n as NSNumber: return n.doubleValue
        case let s as String: return Double(s.trimmingCharacters(in: .whitespaces))
        default: return nil
        }
    }

    static func text(_ value: Any?) -> String? {
        guard let s = english(value) as? String else { return nil }
        let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    static func date(_ string: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        if let d = formatter.date(from: string) { return d }
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: string)
    }
}

// MARK: - 출퇴근 날씨 계산

enum CommuteLeg {
    case toWork, home
}

/// 출근 또는 퇴근 시간대의 예보 상태
enum LegForecast {
    case available(representative: HourlyForecast, hours: [HourlyForecast])
    case notYet          // 그 시간대 예보가 아직 제공되지 않음 (근무가 멂)
    case unavailable     // 요청 실패, 저장된 예보 없음, 데이터 빠짐
}

enum CommuteWeather {
    /// 출근: 시작 2시간 전 ~ 시작, 대표값은 시작 1시간 전에 가장 가까운 예보
    /// 퇴근: 종료 ~ 1시간 뒤, 대표값은 종료 시각에 가장 가까운 예보
    static func window(for leg: CommuteLeg, shift: Shift) -> (start: Date, end: Date, target: Date) {
        switch leg {
        case .toWork:
            return (shift.start.addingTimeInterval(-2 * 3600), shift.start, shift.start.addingTimeInterval(-3600))
        case .home:
            return (shift.end, shift.end.addingTimeInterval(3600), shift.end)
        }
    }

    /// 저장된 예보로 한쪽 시간대를 계산해요. 다른 날짜나 먼 시간의 예보로 대신하지 않아요.
    /// - lastAttemptFailed: 이 도시의 마지막 요청이 실패했는지
    static func leg(_ leg: CommuteLeg, shift: Shift, forecast: CityForecast?, lastAttemptFailed: Bool) -> LegForecast {
        let w = window(for: leg, shift: shift)
        guard let forecast, !forecast.hours.isEmpty else {
            return lastAttemptFailed ? .unavailable : .notYet
        }
        let interval = forecast.interval
        // 예보 한 칸은 [시각, 시각 + 간격)을 덮는다고 봐요
        let covering = forecast.hours.filter { hour in
            hour.time < w.end && hour.time.addingTimeInterval(interval) > w.start
        }
        if covering.isEmpty {
            if let end = forecast.coverageEnd, w.start >= end {
                return .notYet          // 아직 그 시간까지 예보가 없음
            }
            // 근무 직전: 출근 시간대가 예보의 첫 시각(다음 정각)보다 앞이면,
            // 첫 시각이 시간대 끝에서 1시간 안일 때만 그 예보를 써요 (더 먼 시간으로는 대신하지 않음)
            if leg == .toWork, let first = forecast.hours.first,
               w.end <= first.time, first.time.timeIntervalSince(w.end) <= 3600 {
                return .available(representative: first, hours: [first])
            }
            return .unavailable         // 범위 안인데 빠졌거나, 저장된 예보가 이 시간대를 지나침
        }
        let containing = covering.first { hour in
            hour.time <= w.target && w.target < hour.time.addingTimeInterval(interval)
        }
        let closest = covering.min {
            abs($0.time.timeIntervalSince(w.target)) < abs($1.time.timeIntervalSince(w.target))
        }
        guard let representative = containing ?? closest else { return .unavailable }
        return .available(representative: representative, hours: covering)
    }

    // MARK: 아이콘 (iconCode 우선, 없거나 모르는 코드면 condition 문장)

    /// ECCC 공식 예보 아이콘 코드표(forecast_conditions_icon_code_descriptions_e.csv) 기준
    static let iconEmoji: [Int: String] = [
        0: "☀️", 1: "🌤", 2: "⛅️", 3: "🌥", 4: "🌥", 5: "🌤",
        6: "🌦", 7: "🌨", 8: "🌨", 9: "⛈",
        10: "☁️", 12: "🌧", 13: "🌧", 14: "🌧", 15: "🌨", 16: "🌨", 17: "🌨", 18: "🌨", 19: "⛈",
        20: "🌫", 21: "🌫", 22: "⛅️", 23: "🌫", 24: "🌫", 27: "🌨", 28: "🌧",
        30: "🌙", 31: "🌙", 32: "☁️", 33: "☁️", 34: "☁️", 35: "🌙",
        36: "🌧", 37: "🌨", 38: "🌨", 39: "⛈", 40: "🌨", 43: "💨", 44: "🌫"
    ]

    static func icon(for hour: HourlyForecast) -> String {
        if let code = hour.iconCode, let emoji = iconEmoji[code] { return emoji }
        let text = (hour.condition ?? "").lowercased()
        if text.contains("thunder") { return "⛈" }
        if text.contains("snow") || text.contains("flurr") || text.contains("blizzard") || text.contains("ice pellet") { return "🌨" }
        if text.contains("rain") || text.contains("shower") || text.contains("drizzle") { return "🌧" }
        if text.contains("fog") || text.contains("haze") || text.contains("smoke") { return "🌫" }
        if text.contains("cloud") || text.contains("overcast") { return "☁️" }
        if text.contains("sun") { return "☀️" }
        if text.contains("clear") { return "🌙" }
        return "🌡"
    }

    /// −12° (반올림, 유니코드 마이너스). 기온이 없으면 nil
    static func temperatureText(_ hour: HourlyForecast) -> String? {
        guard let t = hour.temperatureC else { return nil }
        let rounded = Int(t.rounded())
        return rounded < 0 ? "−\(-rounded)°" : "\(rounded)°"
    }

    // MARK: 준비 안내

    /// 비·눈·어는 비 (위험한 순서: 어는 비 > 눈 > 비)
    enum Precip: Int, Comparable {
        case rain = 1, snow = 2, freezing = 3
        static func < (a: Precip, b: Precip) -> Bool { a.rawValue < b.rawValue }
    }

    /// 문장이 없을 때 쓸, 의미가 확실한 아이콘 코드만 (섞인 현상 코드 7·15·27·28·37 등은 추정하지 않음)
    static let freezingCodes: Set<Int> = [14]
    static let snowCodes: Set<Int> = [8, 16, 17, 18, 38, 40]
    static let rainCodes: Set<Int> = [6, 9, 12, 19, 36, 39]

    /// 이 시간의 현상. 강수 확률 30% 이상일 때만 (확률이 없으면 확인 안 한 것으로 봄)
    static func precip(_ hour: HourlyForecast) -> Precip? {
        guard let chance = hour.precipChance, chance >= 30 else { return nil }
        if let text = hour.condition?.lowercased() {
            if text.contains("freezing") || text.contains("ice pellet") { return .freezing }
            if text.contains("snow") || text.contains("flurr") || text.contains("blizzard") || text.contains("squall") { return .snow }
            if text.contains("rain") || text.contains("shower") || text.contains("drizzle") || text.contains("thunder") { return .rain }
            return nil
        }
        guard let code = hour.iconCode else { return nil }
        if freezingCodes.contains(code) { return .freezing }
        if snowCodes.contains(code) { return .snow }
        if rainCodes.contains(code) { return .rain }
        return nil
    }

    /// 추위 판단용 온도: windChill이 있으면 그것, 없으면 실제 기온 (체감온도로 저장·표시하지 않음)
    static func coldCheckTemperature(_ hour: HourlyForecast) -> Double? {
        hour.windChillC ?? hour.temperatureC
    }

    /// 한쪽 시간대의 판단 결과
    struct LegFlags {
        var extremeCold = false   // −30°C 이하
        var cold = false          // −15°C 이하
        var strongWind = false    // 풍속 40 km/h 이상 또는 돌풍 60 km/h 이상
        var precip: Precip?
    }

    static let strongWindKmh: Double = 40
    static let strongGustKmh: Double = 60

    static func flags(for hours: [HourlyForecast]) -> LegFlags {
        var result = LegFlags()
        for hour in hours {
            if let t = coldCheckTemperature(hour) {
                if t <= -30 { result.extremeCold = true }
                if t <= -15 { result.cold = true }
            }
            if let speed = hour.windSpeedKmh, speed >= strongWindKmh { result.strongWind = true }
            if let gust = hour.windGustKmh, gust >= strongGustKmh { result.strongWind = true }
            if let p = precip(hour), result.precip.map({ p > $0 }) ?? true {
                result.precip = p
            }
        }
        return result
    }

    /// 준비 안내 (캐나다 영어) + 이모지. 예보 숫자를 넣어 문장을 만들어요. 확보된 시간대만 써요.
    /// 우선순위: 극한 추위 > 어는 비 > 눈 > 비 > 강풍 > 추위 > 평범한 날 (기준 숫자는 flags와 같아요)
    /// 문장 끝에는 마침표를 붙이지 않아요 (알림에서는 CommuteAdvice.line이 붙여요)
    static func advice(toWork: [HourlyForecast]?, home: [HourlyForecast]?) -> CommuteAdvice? {
        let workHours = toWork ?? []
        let homeHours = home ?? []
        let work = toWork.map(flags)
        let back = home.map(flags)

        // 해당 조건이 있는 쪽의 시간들만 모아요
        func hours(work w: Bool, home h: Bool) -> [HourlyForecast] {
            (w ? workHours : []) + (h ? homeHours : [])
        }

        let ecWork = work?.extremeCold ?? false, ecHome = back?.extremeCold ?? false
        let coldWork = work?.cold ?? false, coldHome = back?.cold ?? false
        let cold = coldWork || coldHome
        let coldDetail = coldestText(hours(work: coldWork, home: coldHome))   // "Wind chill −22" 또는 "−18°"

        // 가장 위험한 현상과, 그 현상이 있는 쪽
        let strongest = [work?.precip, back?.precip].compactMap { $0 }.max()
        let onWork = strongest != nil && work?.precip == strongest
        let onHome = strongest != nil && back?.precip == strongest

        // 1. 극한 추위
        if ecWork || ecHome {
            let detail = coldestText(hours(work: ecWork, home: ecHome)) ?? "Extreme cold"
            let when = whenText(work: ecWork, home: ecHome)
            switch strongest {
            case .freezing?, .snow?: return CommuteAdvice("🥶", "\(detail) \(when) — cover exposed skin and allow extra time")
            case .rain?: return CommuteAdvice("🥶", "\(detail) \(when) — cover exposed skin and bring an umbrella")
            case nil: return CommuteAdvice("🥶", "\(detail) \(when) — cover exposed skin")
            }
        }

        // 2~4. 어는 비 > 눈 > 비
        if let strongest {
            let chance = maxChance(hours(work: onWork, home: onHome), strongest)
            let phrase = precipPhrase(strongest, chance: chance, when: whenText(work: onWork, home: onHome))
            let (emoji, action): (String, String) = {
                switch strongest {
                case .freezing: return ("🧊", "allow extra time")
                case .snow: return ("❄️", "leave a little earlier")
                case .rain: return ("☔", "bring an umbrella")
                }
            }()
            if cold, let coldDetail {
                return CommuteAdvice(emoji, "\(phrase), \(coldDetail.lowercasedFirst) — dress warmly and \(action)")
            }
            return CommuteAdvice(emoji, "\(phrase) — \(action)")
        }

        // 5. 강풍
        let windWork = work?.strongWind ?? false, windHome = back?.strongWind ?? false
        if windWork || windHome, let wind = windText(hours(work: windWork, home: windHome)) {
            let when = whenText(work: windWork, home: windHome)
            if cold, let coldDetail {
                return CommuteAdvice("💨", "\(wind) \(when), \(coldDetail.lowercasedFirst) — dress warmly")
            }
            return CommuteAdvice("💨", "\(wind) \(when) — dress for the wind")
        }

        // 6. 추위
        if cold {
            let detail = coldDetail ?? "Cold"
            return CommuteAdvice("🧣", "\(detail) \(whenText(work: coldWork, home: coldHome)) — wear a hat and gloves")
        }
        return everydayAdvice(toWork: toWork, home: home)
    }

    /// 평범한 날 안내 (위 규칙에 해당하지 않을 때만). 온도 정보가 없으면 nil
    static func everydayAdvice(toWork: [HourlyForecast]?, home: [HourlyForecast]?) -> CommuteAdvice? {
        let all = (toWork ?? []) + (home ?? [])
        guard let coldest = all.compactMap(coldCheckTemperature).min() else { return nil }
        let hottest = all.compactMap { $0.temperatureC }.max()

        // 퇴근길이 출근길보다 10° 이상 추움 (치누크 등)
        if let work = toWork?.compactMap(coldCheckTemperature).min(),
           let back = home?.compactMap(coldCheckTemperature).min(),
           work - back >= 10 {
            if let low = home?.compactMap({ $0.temperatureC }).min() {
                return CommuteAdvice("🧥", "Dropping to \(degrees(low))° by the trip home — bring an extra layer")
            }
            return CommuteAdvice("🧥", "It'll be colder on the trip home — bring an extra layer")
        }
        if coldest <= -5 { return CommuteAdvice("🧥", "Wear a warm coat and gloves") }
        if coldest <= 5 { return CommuteAdvice("🧥", "Bring a warm jacket") }
        if coldest <= 15 { return CommuteAdvice("🧥", "Bring a light jacket") }
        if let hottest, hottest >= 28 { return CommuteAdvice("💧", "It's hot out — bring water") }
        return CommuteAdvice("🙂", "Comfortable weather for your commute")
    }

    // MARK: 문장 조각 (예보에 있는 값만 써요. 값이 없으면 nil)

    /// "on your way in" / "after work" / "both ways"
    static func whenText(work: Bool, home: Bool) -> String {
        if work && home { return "both ways" }
        return work ? "on your way in" : "after work"
    }

    /// −12.4 → "−12" (유니코드 마이너스)
    static func degrees(_ value: Double) -> String {
        let rounded = Int(value.rounded())
        return rounded < 0 ? "−\(-rounded)" : "\(rounded)"
    }

    /// 가장 추운 값: windChill이 있으면 "Wind chill −22", 없으면 실제 기온 "−18°"
    static func coldestText(_ hours: [HourlyForecast]) -> String? {
        if let chill = hours.compactMap({ $0.windChillC }).min() {
            return "Wind chill \(degrees(chill))"
        }
        if let temp = hours.compactMap({ $0.temperatureC }).min() {
            return "\(degrees(temp))°"
        }
        return nil
    }

    /// 그 현상이 예보된 시간들 중 가장 높은 강수 확률
    static func maxChance(_ hours: [HourlyForecast], _ kind: Precip) -> Double? {
        hours.filter { precip($0) == kind }.compactMap { $0.precipChance }.max()
    }

    /// "Snow likely on your way in (80%)" / "Chance of rain after work (40%)"
    static func precipPhrase(_ kind: Precip, chance: Double?, when: String) -> String {
        let name: String
        switch kind {
        case .freezing: name = "freezing rain"
        case .snow: name = "snow"
        case .rain: name = "rain"
        }
        guard let chance else { return "\(name.capitalizedFirst) expected \(when)" }
        let percent = "(\(Int(chance.rounded()))%)"
        return chance >= 70
            ? "\(name.capitalizedFirst) likely \(when) \(percent)"
            : "Chance of \(name) \(when) \(percent)"
    }

    /// "Gusts up to 70 km/h" (기준 이상 돌풍이 있으면) / "Winds up to 45 km/h"
    static func windText(_ hours: [HourlyForecast]) -> String? {
        if let gust = hours.compactMap({ $0.windGustKmh }).max(), gust >= strongGustKmh {
            return "Gusts up to \(Int(gust.rounded())) km/h"
        }
        if let speed = hours.compactMap({ $0.windSpeedKmh }).max() {
            return "Winds up to \(Int(speed.rounded())) km/h"
        }
        return nil
    }
}

private extension String {
    /// "snow" → "Snow"
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
    /// "Wind chill −19" → "wind chill −19"
    var lowercasedFirst: String { prefix(1).lowercased() + dropFirst() }
}

/// 준비 안내: 왼쪽 이모지 + 문장
struct CommuteAdvice: Equatable {
    let emoji: String
    let text: String

    init(_ emoji: String, _ text: String) {
        self.emoji = emoji
        self.text = text
    }

    /// 알림용 한 줄: "🧥 Bring a warm jacket." (알림은 문장이라 마침표를 붙여요)
    var line: String { "\(emoji) \(text)." }
}

// MARK: - 홈·알림에 보여 줄 상태 (같은 기준을 홈과 리마인더에서 함께 써요)

/// 한쪽(출근/퇴근) 표시
enum CommuteLegText: Equatable {
    case forecast(icon: String, temperature: String?, condition: String?)
    case noForecastYet      // 앞으로의 예보가 아직 제공되지 않음
    case unavailable        // 실패·누락
}

enum CommuteDisplay: Equatable {
    case hidden             // 날씨 기능 꺼짐
    case chooseCity         // 켜져 있지만 도시 미선택
    case checking           // 저장된 예보가 없고 지금 받는 중
    case later              // 근무가 멀거나 예정된 근무 없음
    case unavailable        // 양쪽 모두 표시할 수 없음
    case legs(toWork: CommuteLegText, home: CommuteLegText, advice: CommuteAdvice?)

    static let laterText = "Commute weather will appear closer to your next shift."
    static let chooseCityText = "Choose a city for commute weather."
    static let unavailableText = "Weather temporarily unavailable."
    static let checkingText = "Checking commute weather…"
}

extension CommuteWeather {
    /// 다음 근무(shift)와 저장된 예보로 표시 상태를 정해요. 저장값만 쓰고 요청은 하지 않아요.
    static func display(shift: Shift?, isEnabled: Bool, city: WeatherCity?, forecast: CityForecast?,
                        lastAttemptFailed: Bool, isFetching: Bool, now: Date = .now) -> CommuteDisplay {
        guard isEnabled else { return .hidden }
        guard city != nil else { return .chooseCity }
        guard let shift else { return .later }

        let work = leg(.toWork, shift: shift, forecast: forecast, lastAttemptFailed: lastAttemptFailed)
        let home = leg(.home, shift: shift, forecast: forecast, lastAttemptFailed: lastAttemptFailed)

        var workHours: [HourlyForecast]?
        var homeHours: [HourlyForecast]?
        if case .available(_, let hours) = work { workHours = hours }
        if case .available(_, let hours) = home { homeHours = hours }
        let hasAny = workHours != nil || homeHours != nil

        if !hasAny {
            // 아직 자동 요청 범위(36시간) 밖인 근무: 실패 기록이 있어도 "나중에"로
            if !WeatherStore.needsForecast(shifts: [shift], now: now) { return .later }
            if forecast == nil && isFetching { return .checking }
            switch (work, home) {
            case (.notYet, .notYet): return .later
            case (.unavailable, .unavailable): return .unavailable
            default: break
            }
        }
        return .legs(toWork: text(for: work), home: text(for: home),
                     advice: advice(toWork: workHours, home: homeHours))
    }

    static func text(for leg: LegForecast) -> CommuteLegText {
        switch leg {
        case .available(let hour, _):
            return .forecast(icon: icon(for: hour), temperature: temperatureText(hour), condition: hour.condition)
        case .notYet: return .noForecastYet
        case .unavailable: return .unavailable
        }
    }

    /// "To work 🌨 −12°" / "After work: No forecast yet"
    static func legLine(_ label: String, _ leg: CommuteLegText) -> String {
        switch leg {
        case .forecast(let icon, let temperature, _):
            return [label, icon, temperature].compactMap { $0 }.joined(separator: " ")
        case .noForecastYet: return "\(label): No forecast yet"
        case .unavailable: return "\(label): Unavailable"
        }
    }

    /// 알림용 첫째 줄: "To work 🌨 −12° · After work 🌤 −4°"
    static func summaryLine(toWork: CommuteLegText, home: CommuteLegText) -> String {
        "\(legLine("To work", toWork)) · \(legLine("After work", home))"
    }

    /// VoiceOver용: "To work, Light snow, minus 12 degrees"
    static func spokenLine(_ label: String, _ leg: CommuteLegText) -> String {
        switch leg {
        case .forecast(_, let temperature, let condition):
            let spoken = temperature.map {
                $0.replacingOccurrences(of: "−", with: "minus ").replacingOccurrences(of: "°", with: " degrees")
            }
            return [label, condition, spoken].compactMap { $0 }.joined(separator: ", ")
        case .noForecastYet: return "\(label), no forecast yet"
        case .unavailable: return "\(label), unavailable"
        }
    }

    /// "Updated 3:40 PM" (오늘이 아니면 날짜도). 기기 시간대
    static func updatedText(_ date: Date, now: Date = .now) -> String {
        Calendar.current.isDate(date, inSameDayAs: now)
            ? "Updated \(date.formatted(date: .omitted, time: .shortened))"
            : "Updated \(date.formatted(date: .abbreviated, time: .shortened))"
    }
}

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

// MARK: - 미리보기용 Calgary 예보 (실제 데이터 아님)

extension CityForecast {
    /// 지금부터 24시간, 1시간 간격. hourly(시간 오프셋) → (기온, windChill, 강수확률, 문장, 아이콘)
    static func sample(now: Date = .now, fetchedMinutesAgo: Double = 20,
                       hour: (Int) -> (Double?, Double?, Double?, String?, Int?)) -> CityForecast {
        let start = Calendar.current.dateInterval(of: .hour, for: now)?.end ?? now
        let hours = (0..<24).map { i -> HourlyForecast in
            let v = hour(i)
            return HourlyForecast(time: start.addingTimeInterval(Double(i) * 3600),
                                  temperatureC: v.0, windChillC: v.1, precipChance: v.2,
                                  condition: v.3, iconCode: v.4)
        }
        return CityForecast(cityID: WeatherCity.calgary.id,
                            fetchedAt: now.addingTimeInterval(-fetchedMinutesAgo * 60), hours: hours)
    }

    /// 처음 8시간은 눈·추위, 그 뒤는 맑음
    static var sampleSnowThenClear: CityForecast {
        sample { i -> (Double?, Double?, Double?, String?, Int?) in
            if i < 8 {
                return (-12, -19, 70, "Light snow", 16)
            }
            return (-4, nil, 10, "Mainly sunny", 1)
        }
    }
}

private func previewShift(startIn hours: Double, length: Double = 8) -> Shift {
    let start = Date.now.addingTimeInterval(hours * 3600)
    return Shift(workplace: SampleData.cafe, start: start, end: start.addingTimeInterval(length * 3600))
}

// MARK: - 개발용: 가짜 예보로 만든 안내 문장 예시 (Settings > Developer > Reminder test)

struct CommuteAdviceSample: Identifiable {
    let id: String       // 상황 이름
    let line: String     // 만들어진 안내
}

extension CommuteWeather {
    /// 실제 데이터가 아니에요. 문장 규칙을 눈으로 확인하는 용도예요.
    static var adviceSamples: [CommuteAdviceSample] {
        let now = Date.now
        /// 한 시간짜리 가짜 예보
        func h(_ temp: Double?, chill: Double? = nil, chance: Double? = nil, _ condition: String? = nil,
               wind: Double? = nil, gust: Double? = nil) -> [HourlyForecast] {
            [HourlyForecast(time: now, temperatureC: temp, windChillC: chill, precipChance: chance,
                            condition: condition, iconCode: nil, windSpeedKmh: wind, windGustKmh: gust)]
        }
        let cases: [(String, [HourlyForecast], [HourlyForecast])] = [
            ("Extreme cold", h(-28, chill: -34), h(-20)),
            ("Freezing rain after work", h(-2), h(-1, chance: 70, "Freezing rain")),
            ("Snow on the way in", h(-6, chance: 80, "Snow"), h(-3)),
            ("Chance of snow both ways", h(-4, chance: 40, "Flurries"), h(-5, chance: 40, "Flurries")),
            ("Snow and cold", h(-12, chill: -19, chance: 70, "Light snow"), h(-8)),
            ("Rain after work", h(9), h(8, chance: 70, "Rain")),
            ("Strong gusts after work", h(5, wind: 30), h(4, wind: 40, gust: 70)),
            ("Cold", h(-16, chill: -22), h(-10)),
            ("Colder trip home", h(8), h(-4)),
            ("Warm jacket", h(2), h(4)),
            ("Hot", h(24), h(30)),
            ("Comfortable", h(18), h(20)),
        ]
        return cases.map { name, work, home in
            CommuteAdviceSample(id: name, line: advice(toWork: work, home: home)?.line ?? "No advice")
        }
    }
}

// MARK: - 날씨 저장소 (설정 + 도시별 캐시 + 요청 규칙)

@MainActor
final class WeatherStore: ObservableObject {
    static let shared = WeatherStore()

    /// 근무가 시작되기 이 시간 전부터 자동으로 받아요
    nonisolated static let lookAhead: TimeInterval = 36 * 3600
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

    /// 지금 근무 중이거나 36시간 안에 시작하는 근무가 있는지
    nonisolated static func needsForecast(shifts: [Shift], now: Date = .now) -> Bool {
        shifts.contains { shift in
            (shift.start <= now && now < shift.end)
            || (shift.start > now && shift.start <= now.addingTimeInterval(lookAhead))
        }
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
    /// 날씨 꺼짐·도시 미선택·처음 받는 중이면 nil (날씨 줄을 넣지 않음)
    func reminderText(for shift: Shift, now: Date = .now) -> String? {
        // 무료 사용자: 날씨 줄 없이 근무 알림만 (main과 같은 알림)
        guard PremiumAccess.shared.isUnlocked(.commuteWeather) else { return nil }
        let display = CommuteWeather.display(
            shift: shift, isEnabled: isEnabled, city: city, forecast: forecast,
            lastAttemptFailed: lastAttemptFailed, isFetching: isFetching, now: now)
        switch display {
        case .hidden, .chooseCity, .checking:
            return nil
        case .later:
            return CommuteDisplay.laterText
        case .unavailable:
            return CommuteDisplay.unavailableText
        case .legs(let toWork, let home, let advice):
            return [CommuteWeather.summaryLine(toWork: toWork, home: home), advice?.line]
                .compactMap { $0 }
                .joined(separator: "\n")
        }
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

// MARK: - 현재 위치 한 번 받기 (추적하지 않음)

/// 버튼을 눌렀을 때만 위치를 한 번 받아요. 계속 추적하거나 백그라운드에서 받지 않아요.
final class OneTimeLocation: NSObject, CLLocationManagerDelegate, @unchecked Sendable {
    enum Failure: Error {
        case denied          // 위치 권한 거절·제한
        case notConfigured   // 앱에 위치 권한 설명 문구가 없음 (Playgrounds 기능에 추가 필요)
        case unavailable     // 위치를 받지 못함
    }

    private let manager = CLLocationManager()
    private var continuation: CheckedContinuation<CLLocation, Error>?

    @MainActor
    func request() async throws -> CLLocation {
        // 설명 문구가 없으면 iOS가 권한 창을 띄우지 않아 기다리기만 하게 돼요
        guard Bundle.main.object(forInfoDictionaryKey: "NSLocationWhenInUseUsageDescription") != nil else {
            throw Failure.notConfigured
        }
        switch manager.authorizationStatus {
        case .denied, .restricted:
            throw Failure.denied
        default:
            break
        }
        continuation?.resume(throwing: Failure.unavailable)   // 이전 요청이 남아 있으면 정리
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer   // 도시를 고르는 데는 대략적인 위치면 충분해요
        return try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            if manager.authorizationStatus == .notDetermined {
                manager.requestWhenInUseAuthorization()   // 대답은 locationManagerDidChangeAuthorization으로 와요
            } else {
                manager.requestLocation()
            }
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard continuation != nil else { return }
        switch manager.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways:
            manager.requestLocation()
        case .denied, .restricted:
            finish(.failure(Failure.denied))
        default:
            break   // 아직 대답하지 않음
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }
        finish(.success(location))
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        finish(.failure(Failure.unavailable))
    }

    private func finish(_ result: Result<CLLocation, Error>) {
        continuation?.resume(with: result)
        continuation = nil
    }
}
