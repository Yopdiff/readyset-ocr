import XCTest
@testable import ReadySetCore

/// Commute weather: ECCC parsing, which forecast hours a commute uses, advice thresholds, home/reminder text
final class CommuteWeatherTests: XCTestCase {
    /// "−" in the app's text is U+2212, not a hyphen
    let minus = "\u{2212}"

    /// One forecast hour (time does not matter for the advice rules)
    func hour(_ temp: Double?, chill: Double? = nil, chance: Double? = nil, _ condition: String? = nil,
              wind: Double? = nil, gust: Double? = nil, icon: Int? = nil, time: Date = at(2026, 12, 21, 8)) -> HourlyForecast {
        HourlyForecast(time: time, temperatureC: temp, windChillC: chill, precipChance: chance,
                       condition: condition, iconCode: icon, windSpeedKmh: wind, windGustKmh: gust)
    }

    /// Hourly forecast for Dec 21, from `from` o'clock up to (not including) `to` o'clock, -12° light snow
    func forecast(from: Int, to: Int) -> CityForecast {
        let hours = (from..<to).map { h in
            hour(-12, chance: 70, "Light snow", time: at(2026, 12, 21, h))
        }
        return CityForecast(cityID: "ab-52", fetchedAt: at(2026, 12, 21, 4), hours: hours)
    }

    func advice(_ toWork: [HourlyForecast]?, _ home: [HourlyForecast]?) -> CommuteAdvice? {
        CommuteWeather.advice(toWork: toWork, home: home)
    }

    /// The representative hour of an available leg, or nil
    func representative(_ leg: LegForecast) -> Date? {
        if case .available(let hour, _) = leg { return hour.time }
        return nil
    }

    func isNotYet(_ leg: LegForecast) -> Bool {
        if case .notYet = leg { return true }
        return false
    }

    func isUnavailable(_ leg: LegForecast) -> Bool {
        if case .unavailable = leg { return true }
        return false
    }

    // MARK: ECCC parsing

    func testParseForecastReadsEnglishValuesAndSortsByTime() throws {
        let json = """
        {"properties": {"hourlyForecastGroup": {"hourlyForecasts": [
            {"timestamp": "2026-12-21T15:00:00Z",
             "temperature": {"value": {"en": -12, "fr": -12}},
             "windChill": {"value": {"en": -19}},
             "lop": {"value": {"en": "70"}},
             "condition": {"en": "Light snow", "fr": "Faible neige"},
             "iconCode": {"value": 16},
             "wind": {"speed": {"value": {"en": 30}}, "gust": {"value": {"en": 50}}}},
            {"timestamp": "2026-12-21T14:00:00Z",
             "temperature": {"value": {"en": -11}},
             "condition": {"en": "  "}},
            {"timestamp": "2026-12-21T16:00:00.000Z"},
            {"timestamp": "not a date", "temperature": {"value": {"en": 5}}}
        ]}}}
        """
        let fetched = at(2026, 12, 21, 7)
        let result = try ECCCWeatherAPI.parseForecast(Data(json.utf8), cityID: "ab-52", fetchedAt: fetched)
        XCTAssertEqual(result.cityID, "ab-52")
        XCTAssertEqual(result.fetchedAt, fetched)
        XCTAssertEqual(result.hours.count, 3, "an hour without a readable time is skipped")

        let formatter = ISO8601DateFormatter()
        XCTAssertEqual(result.hours.map(\.time), [
            formatter.date(from: "2026-12-21T14:00:00Z")!,
            formatter.date(from: "2026-12-21T15:00:00Z")!,
            formatter.date(from: "2026-12-21T16:00:00Z")!,
        ], "sorted by time, fractional seconds accepted")

        let first = result.hours[0]
        XCTAssertEqual(first.temperatureC, -11)
        XCTAssertNil(first.windChillC, "missing values stay nil, not 0")
        XCTAssertNil(first.precipChance)
        XCTAssertNil(first.condition, "blank text becomes nil")
        XCTAssertNil(first.iconCode)

        let second = result.hours[1]
        XCTAssertEqual(second.temperatureC, -12)
        XCTAssertEqual(second.windChillC, -19)
        XCTAssertEqual(second.precipChance, 70, "numbers sent as text are read")
        XCTAssertEqual(second.condition, "Light snow")
        XCTAssertEqual(second.iconCode, 16)
        XCTAssertEqual(second.windSpeedKmh, 30)
        XCTAssertEqual(second.windGustKmh, 50)

        XCTAssertNil(result.hours[2].temperatureC)
    }

    func testParseForecastWithoutPropertiesThrows() {
        XCTAssertThrowsError(try ECCCWeatherAPI.parseForecast(Data("{}".utf8), cityID: "ab-52", fetchedAt: .now))
        XCTAssertThrowsError(try ECCCWeatherAPI.parseForecast(Data("[]".utf8), cityID: "ab-52", fetchedAt: .now))
    }

    func testParseForecastWithoutHourlyGroupGivesNoHours() throws {
        let result = try ECCCWeatherAPI.parseForecast(Data(#"{"properties": {}}"#.utf8), cityID: "ab-52", fetchedAt: .now)
        XCTAssertTrue(result.hours.isEmpty)
    }

    func testParseCitiesSkipsNamelessCitiesAndSortsByDisplayName() throws {
        let json = """
        {"features": [
            {"id": "ab-52", "properties": {"name": {"en": "Calgary", "fr": "Calgary"}},
             "geometry": {"coordinates": [-114.06, 51.05]}},
            {"properties": {"identifier": "ab-50", "name": {"en": "Banff"}}},
            {"id": "ab-99", "properties": {"name": {"en": ""}}},
            {"properties": {"name": {"en": "No ID"}}}
        ]}
        """
        let cities = try ECCCWeatherAPI.parseCities(Data(json.utf8))
        XCTAssertEqual(cities.map(\.id), ["ab-50", "ab-52"])
        XCTAssertEqual(cities.map(\.displayName), ["Banff, AB", "Calgary, AB"])
        XCTAssertNil(cities[0].latitude)
        XCTAssertNil(cities[0].longitude)
        XCTAssertEqual(cities[1].latitude ?? 0, 51.05, accuracy: 0.000001, "GeoJSON is [longitude, latitude]")
        XCTAssertEqual(cities[1].longitude ?? 0, -114.06, accuracy: 0.000001)
    }

    func testParseCitiesWithoutFeaturesThrows() {
        XCTAssertThrowsError(try ECCCWeatherAPI.parseCities(Data(#"{"type": "x"}"#.utf8)))
    }

    func testCityDisplayName() {
        XCTAssertEqual(WeatherCity(id: "ab-52", name: "Calgary", latitude: nil, longitude: nil).displayName, "Calgary, AB")
        XCTAssertEqual(WeatherCity(id: "", name: "Nowhere", latitude: nil, longitude: nil).displayName, "Nowhere")
    }

    // MARK: Forecast coverage

    func testForecastIntervalAndCoverageEnd() {
        let f = forecast(from: 5, to: 8)
        XCTAssertEqual(f.interval, 3600)
        XCTAssertEqual(f.coverageEnd, at(2026, 12, 21, 8))

        let single = forecast(from: 5, to: 6)
        XCTAssertEqual(single.interval, 3600, "one hour alone counts as one hour")
        XCTAssertEqual(single.coverageEnd, at(2026, 12, 21, 6))

        XCTAssertNil(CityForecast(cityID: "x", fetchedAt: .now, hours: []).coverageEnd)
    }

    // MARK: Which hours a commute uses

    func testLegsUseTheHoursAroundTheShift() {
        let work = shift(at(2026, 12, 21, 9))   // 9:00 – 17:00
        let f = forecast(from: 5, to: 21)

        let toWork = CommuteWeather.leg(.toWork, shift: work, forecast: f, lastAttemptFailed: false)
        XCTAssertEqual(representative(toWork), at(2026, 12, 21, 8), "one hour before the start")
        if case .available(_, let hours) = toWork {
            XCTAssertEqual(hours.map(\.time), [at(2026, 12, 21, 7), at(2026, 12, 21, 8)], "two hours before the start")
        }

        let home = CommuteWeather.leg(.home, shift: work, forecast: f, lastAttemptFailed: false)
        XCTAssertEqual(representative(home), at(2026, 12, 21, 17), "the end of the shift")
        if case .available(_, let hours) = home {
            XCTAssertEqual(hours.map(\.time), [at(2026, 12, 21, 17)])
        }
    }

    func testLegWithoutForecastDependsOnLastAttempt() {
        let work = shift(at(2026, 12, 21, 9))
        XCTAssertTrue(isNotYet(CommuteWeather.leg(.toWork, shift: work, forecast: nil, lastAttemptFailed: false)))
        XCTAssertTrue(isUnavailable(CommuteWeather.leg(.toWork, shift: work, forecast: nil, lastAttemptFailed: true)))
        let empty = CityForecast(cityID: "ab-52", fetchedAt: .now, hours: [])
        XCTAssertTrue(isNotYet(CommuteWeather.leg(.home, shift: work, forecast: empty, lastAttemptFailed: false)))
    }

    func testLegAfterTheForecastEndsIsNotYet() {
        let work = shift(at(2026, 12, 21, 9))
        let f = forecast(from: 0, to: 6)   // covers up to 6:00, the trip in starts at 7:00
        XCTAssertTrue(isNotYet(CommuteWeather.leg(.toWork, shift: work, forecast: f, lastAttemptFailed: true)),
                      "a past failure does not matter when the forecast simply does not reach that far")
    }

    func testTripInJustBeforeTheFirstForecastHourUsesItOnlyWithinAnHour() {
        let work = shift(at(2026, 12, 21, 9))   // trip in window ends 9:00
        let at9 = CommuteWeather.leg(.toWork, shift: work, forecast: forecast(from: 9, to: 20), lastAttemptFailed: false)
        XCTAssertEqual(representative(at9), at(2026, 12, 21, 9))
        let at10 = CommuteWeather.leg(.toWork, shift: work, forecast: forecast(from: 10, to: 20), lastAttemptFailed: false)
        XCTAssertEqual(representative(at10), at(2026, 12, 21, 10), "exactly one hour later is still used")

        let late = (0..<5).map { hour(-12, time: at(2026, 12, 21, 10, 1).addingTimeInterval(Double($0) * 3600)) }
        let lateForecast = CityForecast(cityID: "ab-52", fetchedAt: .now, hours: late)
        XCTAssertTrue(isUnavailable(CommuteWeather.leg(.toWork, shift: work, forecast: lateForecast, lastAttemptFailed: false)),
                      "more than an hour later is not used")
    }

    func testTripHomeBeforeTheFirstForecastHourIsUnavailable() {
        let work = shift(at(2026, 12, 21, 9))   // trip home 17:00 – 18:00
        XCTAssertTrue(isUnavailable(CommuteWeather.leg(.home, shift: work, forecast: forecast(from: 19, to: 23),
                                                       lastAttemptFailed: false)))
    }

    // MARK: Request window

    func testNeedsForecastWithin36Hours() {
        let now = at(2026, 12, 21, 0)
        XCTAssertTrue(CommuteWeather.needsForecast(shifts: [shift(now.addingTimeInterval(36 * 3600))], now: now))
        XCTAssertFalse(CommuteWeather.needsForecast(shifts: [shift(now.addingTimeInterval(36 * 3600 + 60))], now: now))
        XCTAssertTrue(CommuteWeather.needsForecast(shifts: [shift(now.addingTimeInterval(-3600))], now: now), "working now")
        XCTAssertTrue(CommuteWeather.needsForecast(shifts: [shift(now)], now: now), "starting right now")
        XCTAssertFalse(CommuteWeather.needsForecast(shifts: [shift(now.addingTimeInterval(-9 * 3600))], now: now), "already ended")
        XCTAssertFalse(CommuteWeather.needsForecast(shifts: [], now: now))
        XCTAssertEqual(CommuteWeather.forecastLookAhead, 36 * 3600)
    }

    // MARK: Flags (thresholds)

    func testColdThresholds() {
        XCTAssertTrue(CommuteWeather.flags(for: [hour(-15)]).cold)
        XCTAssertFalse(CommuteWeather.flags(for: [hour(-14.9)]).cold)
        XCTAssertTrue(CommuteWeather.flags(for: [hour(-30)]).extremeCold)
        XCTAssertFalse(CommuteWeather.flags(for: [hour(-29.9)]).extremeCold)
        XCTAssertTrue(CommuteWeather.flags(for: [hour(-29.9)]).cold)
    }

    func testWindChillIsUsedForColdWhenGiven() {
        XCTAssertTrue(CommuteWeather.flags(for: [hour(-10, chill: -16)]).cold)
        XCTAssertFalse(CommuteWeather.flags(for: [hour(-20, chill: -10)]).cold, "wind chill wins over temperature")
        XCTAssertTrue(CommuteWeather.flags(for: [hour(-20, chill: -31)]).extremeCold)
    }

    func testWindThresholds() {
        XCTAssertTrue(CommuteWeather.flags(for: [hour(5, wind: 40)]).strongWind)
        XCTAssertFalse(CommuteWeather.flags(for: [hour(5, wind: 39.9)]).strongWind)
        XCTAssertTrue(CommuteWeather.flags(for: [hour(5, gust: 60)]).strongWind)
        XCTAssertFalse(CommuteWeather.flags(for: [hour(5, wind: 39, gust: 59.9)]).strongWind)
    }

    func testPrecipNeedsAtLeast30Percent() {
        XCTAssertEqual(CommuteWeather.precip(hour(-5, chance: 30, "Snow")), .snow)
        XCTAssertNil(CommuteWeather.precip(hour(-5, chance: 29, "Snow")))
        XCTAssertNil(CommuteWeather.precip(hour(-5, chance: nil, "Snow")), "no chance means not checked")
    }

    func testPrecipKindFromTextThenIcon() {
        XCTAssertEqual(CommuteWeather.precip(hour(-1, chance: 70, "Freezing rain")), .freezing)
        XCTAssertEqual(CommuteWeather.precip(hour(-1, chance: 70, "Ice pellets")), .freezing)
        XCTAssertEqual(CommuteWeather.precip(hour(-1, chance: 70, "Flurries")), .snow)
        XCTAssertEqual(CommuteWeather.precip(hour(5, chance: 70, "Showers")), .rain)
        XCTAssertEqual(CommuteWeather.precip(hour(5, chance: 70, "Thunderstorms")), .rain)
        XCTAssertNil(CommuteWeather.precip(hour(5, chance: 70, "Cloudy", icon: 12)), "text wins: the icon is not used")
        XCTAssertEqual(CommuteWeather.precip(hour(-1, chance: 70, icon: 14)), .freezing)
        XCTAssertEqual(CommuteWeather.precip(hour(-1, chance: 70, icon: 16)), .snow)
        XCTAssertEqual(CommuteWeather.precip(hour(5, chance: 70, icon: 12)), .rain)
        XCTAssertNil(CommuteWeather.precip(hour(0, chance: 70, icon: 7)), "mixed icons are not guessed")
    }

    func testFlagsKeepTheMostDangerousPrecip() {
        let flags = CommuteWeather.flags(for: [hour(2, chance: 50, "Rain"), hour(-1, chance: 50, "Snow"), hour(3, chance: 40, "Rain")])
        XCTAssertEqual(flags.precip, .snow)
    }

    // MARK: Advice

    func testNoTemperatureMeansNoAdvice() {
        XCTAssertNil(advice(nil, nil))
        XCTAssertNil(advice([hour(nil)], nil))
    }

    func testExtremeCold() {
        let result = advice([hour(-28, chill: -34)], [hour(-20)])
        XCTAssertEqual(result?.emoji, "\u{1F976}")
        XCTAssertEqual(result?.text, "Wind chill \(minus)34 on your way in — cover exposed skin")
    }

    func testExtremeColdWithSnowAddsExtraTime() {
        let result = advice([hour(-31)], [hour(-31, chance: 60, "Snow")])
        XCTAssertEqual(result?.text, "\(minus)31° both ways — cover exposed skin and allow extra time")
    }

    func testSnowLikelyAt70Percent() {
        let result = advice([hour(-6, chance: 80, "Snow")], [hour(-3)])
        XCTAssertEqual(result?.emoji, "\u{2744}\u{FE0F}")
        XCTAssertEqual(result?.text, "Snow likely on your way in (80%) — leave a little earlier")
    }

    func testSnowWithColdMentionsTheCold() {
        let result = advice([hour(-12, chill: -19, chance: 70, "Light snow")], [hour(-8)])
        XCTAssertEqual(result?.text, "Snow likely on your way in (70%), wind chill \(minus)19 — dress warmly and leave a little earlier")
    }

    func testFreezingRainAfterWork() {
        let result = advice([hour(-2)], [hour(-1, chance: 70, "Freezing rain")])
        XCTAssertEqual(result?.emoji, "\u{1F9CA}")
        XCTAssertEqual(result?.text, "Freezing rain likely after work (70%) — allow extra time")
    }

    func testRainBothWays() {
        let result = advice([hour(9, chance: 40, "Rain")], [hour(8, chance: 60, "Showers")])
        XCTAssertEqual(result?.emoji, "\u{2614}")
        XCTAssertEqual(result?.text, "Chance of rain both ways (60%) — bring an umbrella")
    }

    func testPrecipPhrase() {
        XCTAssertEqual(CommuteWeather.precipPhrase(.rain, chance: 69, when: "after work"), "Chance of rain after work (69%)")
        XCTAssertEqual(CommuteWeather.precipPhrase(.rain, chance: 70, when: "after work"), "Rain likely after work (70%)")
        XCTAssertEqual(CommuteWeather.precipPhrase(.snow, chance: nil, when: "both ways"), "Snow expected both ways")
        XCTAssertEqual(CommuteWeather.precipPhrase(.freezing, chance: 89.6, when: "on your way in"),
                       "Freezing rain likely on your way in (90%)")
    }

    func testStrongGustsAfterWork() {
        let result = advice([hour(5, wind: 30)], [hour(4, wind: 40, gust: 70)])
        XCTAssertEqual(result?.emoji, "\u{1F4A8}")
        XCTAssertEqual(result?.text, "Gusts up to 70 km/h after work — dress for the wind")
    }

    func testStrongWindWithoutGusts() {
        let result = advice([hour(5, wind: 45)], [hour(4)])
        XCTAssertEqual(result?.text, "Winds up to 45 km/h on your way in — dress for the wind")
    }

    func testWindWithCold() {
        let result = advice([hour(-16, wind: 50)], nil)
        XCTAssertEqual(result?.text, "Winds up to 50 km/h on your way in, \(minus)16° — dress warmly")
    }

    func testCold() {
        let result = advice([hour(-16, chill: -22)], [hour(-10)])
        XCTAssertEqual(result?.emoji, "\u{1F9E3}")
        XCTAssertEqual(result?.text, "Wind chill \(minus)22 on your way in — wear a hat and gloves")
    }

    func testColdBothWaysUsesTheColdestTemperature() {
        let result = advice([hour(-16)], [hour(-18)])
        XCTAssertEqual(result?.text, "\(minus)18° both ways — wear a hat and gloves")
    }

    func testColderTripHomeAt10Degrees() {
        let drop = advice([hour(8)], [hour(-2)])
        XCTAssertEqual(drop?.emoji, "\u{1F9E5}")
        XCTAssertEqual(drop?.text, "Dropping to \(minus)2° by the trip home — bring an extra layer")
        XCTAssertEqual(advice([hour(8)], [hour(-1)])?.text, "Bring a warm jacket", "9° colder is not enough")
    }

    func testEverydayTemperatureBoundaries() {
        XCTAssertEqual(advice([hour(-5)], nil)?.text, "Wear a warm coat and gloves")
        XCTAssertEqual(advice([hour(-4)], nil)?.text, "Bring a warm jacket")
        XCTAssertEqual(advice([hour(5)], nil)?.text, "Bring a warm jacket")
        XCTAssertEqual(advice([hour(6)], nil)?.text, "Bring a light jacket")
        XCTAssertEqual(advice([hour(15)], nil)?.text, "Bring a light jacket")
        XCTAssertEqual(advice([hour(16)], nil)?.text, "Comfortable weather for your commute")
        XCTAssertEqual(advice([hour(27)], nil)?.text, "Comfortable weather for your commute")
        XCTAssertEqual(advice([hour(28)], nil)?.text, "It's hot out — bring water")
        XCTAssertEqual(advice([hour(28)], nil)?.emoji, "\u{1F4A7}")
        XCTAssertEqual(advice([hour(20)], nil)?.emoji, "\u{1F642}")
    }

    func testAdviceLineEndsWithAPeriod() {
        XCTAssertEqual(CommuteAdvice("\u{1F9E5}", "Bring a warm jacket").line, "\u{1F9E5} Bring a warm jacket.")
    }

    // MARK: Text pieces

    func testTemperatureTextRoundsAndUsesUnicodeMinus() {
        XCTAssertEqual(CommuteWeather.temperatureText(hour(-12.4)), "\(minus)12°")
        XCTAssertEqual(CommuteWeather.temperatureText(hour(-12.5)), "\(minus)13°")
        XCTAssertEqual(CommuteWeather.temperatureText(hour(-0.4)), "0°")
        XCTAssertEqual(CommuteWeather.temperatureText(hour(3.5)), "4°")
        XCTAssertNil(CommuteWeather.temperatureText(hour(nil)))
    }

    func testIconFromCodeThenText() {
        XCTAssertEqual(CommuteWeather.icon(for: hour(-5, icon: 16)), "\u{1F328}")
        XCTAssertEqual(CommuteWeather.icon(for: hour(5, "Rain", icon: 99)), "\u{1F327}", "unknown code falls back to the text")
        XCTAssertEqual(CommuteWeather.icon(for: hour(5)), "\u{1F321}")
    }

    func testLegLines() {
        let forecast = CommuteLegText.forecast(icon: "X", temperature: "\(minus)12°", condition: "Light snow")
        XCTAssertEqual(CommuteWeather.legLine("To work", forecast), "To work X \(minus)12°")
        XCTAssertEqual(CommuteWeather.legLine("To work", .forecast(icon: "X", temperature: nil, condition: nil)), "To work X")
        XCTAssertEqual(CommuteWeather.legLine("After work", .noForecastYet), "After work: No forecast yet")
        XCTAssertEqual(CommuteWeather.legLine("After work", .unavailable), "After work: Unavailable")
        XCTAssertEqual(CommuteWeather.summaryLine(toWork: forecast, home: .unavailable),
                       "To work X \(minus)12° · After work: Unavailable")
        XCTAssertEqual(CommuteWeather.spokenLine("To work", forecast), "To work, Light snow, minus 12 degrees")
        XCTAssertEqual(CommuteWeather.spokenLine("After work", .noForecastYet), "After work, no forecast yet")
    }

    // MARK: Display state

    let city = WeatherCity(id: "ab-52", name: "Calgary", latitude: nil, longitude: nil)

    func display(shift: Shift?, isEnabled: Bool = true, hasCity: Bool = true, forecast: CityForecast?,
                 failed: Bool = false, fetching: Bool = false, now: Date) -> CommuteDisplay {
        CommuteWeather.display(shift: shift, isEnabled: isEnabled, city: hasCity ? city : nil, forecast: forecast,
                               lastAttemptFailed: failed, isFetching: fetching, now: now)
    }

    func testDisplayHiddenChooseCityAndNoShift() {
        let now = at(2026, 12, 21, 4)
        let work = shift(at(2026, 12, 21, 9))
        XCTAssertEqual(display(shift: work, isEnabled: false, forecast: nil, now: now), .hidden)
        XCTAssertEqual(display(shift: work, hasCity: false, forecast: nil, now: now), .chooseCity)
        XCTAssertEqual(display(shift: nil, forecast: forecast(from: 5, to: 21), now: now), .later)
    }

    func testDisplayWithoutForecast() {
        let now = at(2026, 12, 21, 4)
        let work = shift(at(2026, 12, 21, 9))
        XCTAssertEqual(display(shift: work, forecast: nil, fetching: true, now: now), .checking)
        XCTAssertEqual(display(shift: work, forecast: nil, now: now), .later)
        XCTAssertEqual(display(shift: work, forecast: nil, failed: true, now: now), .unavailable)
    }

    func testDisplayForAShiftBeyond36HoursIsLaterEvenAfterAFailure() {
        let now = at(2026, 12, 21, 4)
        let far = shift(at(2026, 12, 24, 9))
        XCTAssertEqual(display(shift: far, forecast: nil, failed: true, fetching: true, now: now), .later)
    }

    func testDisplayLegsWithAdvice() {
        let now = at(2026, 12, 21, 4)
        let f = forecast(from: 5, to: 21)
        let result = display(shift: shift(at(2026, 12, 21, 9)), forecast: f, now: now)
        let icon = CommuteWeather.icon(for: f.hours[0])
        let leg = CommuteLegText.forecast(icon: icon, temperature: "\(minus)12°", condition: "Light snow")
        let expectedAdvice = advice([f.hours[2], f.hours[3]], [f.hours[12]])
        XCTAssertNotNil(expectedAdvice)
        XCTAssertEqual(result, .legs(toWork: leg, home: leg, advice: expectedAdvice))
    }

    func testDisplayWithOnlyTheTripInAvailable() {
        let now = at(2026, 12, 21, 4)
        let f = forecast(from: 5, to: 13)   // ends before the trip home at 17:00
        guard case .legs(let toWork, let home, let advice) = display(shift: shift(at(2026, 12, 21, 9)), forecast: f, now: now) else {
            return XCTFail("expected legs")
        }
        XCTAssertEqual(toWork, .forecast(icon: CommuteWeather.icon(for: f.hours[0]), temperature: "\(minus)12°", condition: "Light snow"))
        XCTAssertEqual(home, .noForecastYet)
        XCTAssertEqual(advice?.text, "Snow likely on your way in (70%) — leave a little earlier")
    }

    // MARK: Reminder text

    func testReminderTextIsNilWithoutAUsefulForecast() {
        for state in [CommuteDisplay.hidden, .chooseCity, .checking, .later, .unavailable] {
            XCTAssertNil(CommuteWeather.reminderText(for: state), "\(state)")
        }
    }

    func testReminderTextHasSummaryThenAdvice() {
        let toWork = CommuteLegText.forecast(icon: "X", temperature: "\(minus)12°", condition: "Snow")
        let withAdvice = CommuteDisplay.legs(toWork: toWork, home: .noForecastYet,
                                             advice: CommuteAdvice("\u{1F9E5}", "Bring a warm jacket"))
        XCTAssertEqual(CommuteWeather.reminderText(for: withAdvice),
                       "To work X \(minus)12° · After work: No forecast yet\n\u{1F9E5} Bring a warm jacket.")

        let noAdvice = CommuteDisplay.legs(toWork: toWork, home: .unavailable, advice: nil)
        XCTAssertEqual(CommuteWeather.reminderText(for: noAdvice), "To work X \(minus)12° · After work: Unavailable")
    }

    // MARK: Developer samples

    func testEverySampleProducesAdvice() {
        for sample in CommuteWeather.adviceSamples {
            XCTAssertNotEqual(sample.line, "No advice", sample.id)
        }
    }
}
