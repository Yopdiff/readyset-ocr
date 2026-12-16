import Foundation

/// 근무 목록에 대한 계산
enum ShiftSchedule {
    /// 아직 시작하지 않은 근무들을 빠른 순으로 정렬
    static func futureShifts(in shifts: [Shift], after now: Date) -> [Shift] {
        shifts
            .filter { $0.start > now }
            .sorted { $0.start < $1.start }
    }
    
    /// 특정 날짜에 시작하는 근무가 있는지
    static func hasShift(in shifts: [Shift], on date: Date, calendar: Calendar = .current) -> Bool {
        shifts.contains { calendar.isDate($0.start, inSameDayAs: date) }
    }
}

/// 알람 및 리마인더 시간 계산 (앱 전체 설정 기준)
enum AlarmCalculator {
    /// 기상 알람 시간 = 근무 시작 − 기상 준비 시간
    static func wakeUpTime(for shift: Shift, settings: AlarmSettings) -> Date {
        shift.start.addingTimeInterval(-Double(wakeUpMinutes(for: shift.workplace, settings: settings)) * 60)
    }
    
    /// 근무 몇 분 전에 깨울지: 직장에 따로 정한 시간이 있으면 그 시간, 없으면 기본 기상 알람
    static func wakeUpMinutes(for workplace: Workplace, settings: AlarmSettings) -> Int {
        workplace.commute.wakeUp?.totalMinutes ?? settings.wakeUpMinutesBefore
    }
    
    /// 모든 리마인더 시간 (빠른 순). 리마인더가 꺼져 있으면 빈 목록
    static func reminderTimes(for shift: Shift, settings: AlarmSettings) -> [Date] {
        guard settings.remindersEnabled else { return [] }
        return settings.reminderMinutesBefore
            .map { shift.start.addingTimeInterval(-Double($0) * 60) }
            .sorted()
    }
    
    /// 아직 지나지 않은 가장 가까운 리마인더 (없으면 nil)
    static func nextReminder(for shift: Shift, settings: AlarmSettings, after now: Date) -> Date? {
        reminderTimes(for: shift, settings: settings).first { $0 > now }
    }
}

/// 하루치 근무 묶음 (List 화면에서 날짜별로 묶을 때 사용)
struct DayShifts: Identifiable {
    let date: Date          // 그날 0시
    let shifts: [Shift]
    var id: Date { date }
}

extension ShiftSchedule {
    /// 특정 날짜에 시작하는 근무들 (시간순)
    static func shifts(in shifts: [Shift], on date: Date, calendar: Calendar = .current) -> [Shift] {
        shifts
            .filter { calendar.isDate($0.start, inSameDayAs: date) }
            .sorted { $0.start < $1.start }
    }
    
    /// 특정 기간 안에 시작하는 근무들 (시간순)
    static func shifts(in shifts: [Shift], during interval: DateInterval) -> [Shift] {
        shifts
            .filter { $0.start >= interval.start && $0.start < interval.end }
            .sorted { $0.start < $1.start }
    }
    
    /// 근무들을 날짜별로 묶기
    static func groupedByDay(_ shifts: [Shift], calendar: Calendar = .current) -> [DayShifts] {
        let groups = Dictionary(grouping: shifts) { calendar.startOfDay(for: $0.start) }
        return groups.keys.sorted().map { day in
            DayShifts(date: day, shifts: (groups[day] ?? []).sorted { $0.start < $1.start })
        }
    }
}

extension ShiftSchedule {
    /// 특정 날짜에 근무하는 직장들 (중복 없이, 근무 시간순)
    static func workplaces(in shifts: [Shift], on date: Date, calendar: Calendar = .current) -> [Workplace] {
        var seenIDs = Set<UUID>()
        return self.shifts(in: shifts, on: date, calendar: calendar)
            .map { $0.workplace }
            .filter { seenIDs.insert($0.id).inserted }
    }
}

// MARK: - 수입 계산 (Phase 3)
// 규칙: 근무를 "시작한 날"에 넣어요 (야간 근무 포함). 시급은 그 근무를 시작한 날에 적용되던 금액.
// 무급 휴게는 근무 시간·수입에서 빼요. 금액은 센트 정수로 계산해요.
// 기간(주·월·년)은 폰의 달력 설정(Calendar.current)을 따라가요 → 한 주의 시작 요일도 폰 설정대로.

extension Workplace {
    /// 이 날짜에 적용되는 시급: 적용 시작일이 그날이거나 그 전인 것 중 가장 최근. 없으면 nil
    func wage(on date: Date, calendar: Calendar = .current) -> WageRate? {
        let day = calendar.startOfDay(for: date)
        return wages
            .filter { calendar.startOfDay(for: $0.startsOn) <= day }
            .max { $0.startsOn < $1.startsOn }
    }

    /// 새 직장의 첫 시급 (직장 추가 창에서). 시작일 0시부터 적용, 날짜는 Pay & breaks에서 바꿀 수 있어요
    mutating func setFirstWage(cents: Int, startsOn date: Date, calendar: Calendar = .current) {
        wages = [WageRate(cents: cents, startsOn: calendar.startOfDay(for: date))]
    }
}

/// Dashboard Earnings & Hours의 기간 선택
enum EarningsPeriod: String, CaseIterable, Identifiable {
    case week, month, year
    var id: String { rawValue }

    var title: String {
        switch self {
        case .week: "Week"
        case .month: "Month"
        case .year: "Year"
        }
    }

    private var component: Calendar.Component {
        switch self {
        case .week: .weekOfYear
        case .month: .month
        case .year: .year
        }
    }

    /// 날짜가 들어 있는 주 / 달 / 해
    func interval(containing date: Date, calendar: Calendar = .current) -> DateInterval {
        calendar.dateInterval(of: component, for: date) ?? DateInterval(start: date, duration: 0)
    }

    /// 몇 기간 앞·뒤의 날짜: -1 = 지난주(지난달, 작년), 1 = 다음 기간
    func date(_ date: Date, movedBy offset: Int, calendar: Calendar = .current) -> Date {
        calendar.date(byAdding: component, value: offset, to: date) ?? date
    }

    /// "This week" / "This month" / "This year"
    var currentTitle: String { "This \(title.lowercased())" }
}

/// 막대 안의 한 조각: 한 직장 × (끝난 근무 / 예정된 근무)
struct EarningsSegment: Identifiable {
    let workplace: Workplace
    let isCompleted: Bool      // 근무 종료 시각이 지났으면 완료 (출근 기록 데이터는 없어요)
    let cents: Int             // 시급이 없는 근무는 0 (Earnings 그래프에서 빠짐)
    let minutes: Int           // 무급 휴게를 뺀 근무 시간 (시급과 상관없이 포함)
    var id: String { "\(workplace.id.uuidString)-\(isCompleted)" }
}

/// 그래프 막대 하나 (Week: 하루, Month: 하루, Year: 한 달)
struct EarningsBar: Identifiable {
    let interval: DateInterval
    let label: String                  // "Sun" / "8" / "Jan"
    let segments: [EarningsSegment]    // 직장 이름순, 같은 직장은 완료 → 예정 순 (아래부터 쌓임)
    var id: Date { interval.start }

    var earnedCents: Int { segments.filter(\.isCompleted).reduce(0) { $0 + $1.cents } }
    var scheduledCents: Int { segments.filter { !$0.isCompleted }.reduce(0) { $0 + $1.cents } }
    var totalCents: Int { earnedCents + scheduledCents }
    var totalMinutes: Int { segments.reduce(0) { $0 + $1.minutes } }
}

/// 직장별 합계
struct WorkplaceEarnings: Identifiable {
    let workplace: Workplace
    let cents: Int
    let paidMinutes: Int
    var id: UUID { workplace.id }
}

/// 한 기간의 수입 요약
struct EarningsSummary {
    let interval: DateInterval
    let earnedCents: Int                 // 이미 끝난 근무의 수입
    let scheduledCents: Int              // 아직 끝나지 않은 근무의 예상 수입
    let paidMinutes: Int                 // 무급 휴게를 뺀 근무 시간 (시급이 없는 근무도 포함)
    let shiftCount: Int
    let bars: [EarningsBar]
    let byWorkplace: [WorkplaceEarnings] // 시급이 있는 직장만, 금액 큰 순
    let workplacesWithoutWage: [Workplace] // 이 기간에 근무가 있는데 시급이 없는 직장

    var totalCents: Int { earnedCents + scheduledCents }
}

enum Earnings {
    /// 무급 휴게를 뺀 근무 시간(분). 휴게 규칙: 휴게가 있고, 무급이고, 근무가 최소 길이 이상일 때만 빼요
    static func paidMinutes(for shift: Shift) -> Int {
        let total = max(0, Int(shift.end.timeIntervalSince(shift.start) / 60))
        let rule = shift.workplace.breakRule
        guard rule.minutes > 0, !rule.isPaid, total >= rule.minShiftMinutes else { return total }
        return max(0, total - rule.minutes)
    }

    /// 근무 한 번의 수입(센트, 반올림). 그날 시급이 없으면 nil
    static func cents(for shift: Shift, calendar: Calendar = .current) -> Int? {
        guard let wage = shift.workplace.wage(on: shift.start, calendar: calendar) else { return nil }
        return (wage.cents * paidMinutes(for: shift) + 30) / 60
    }

    /// 기간 요약: date가 들어 있는 주 / 달 / 해 (없으면 지금). 끝난 근무·예정 근무는 항상 now 기준
    static func summary(shifts: [Shift], period: EarningsPeriod, containing date: Date? = nil,
                        now: Date = .now, calendar: Calendar = .current) -> EarningsSummary {
        let interval = period.interval(containing: date ?? now, calendar: calendar)
        let inPeriod = ShiftSchedule.shifts(in: shifts, during: interval)

        var earned = 0, scheduled = 0, minutes = 0
        var perWorkplace: [UUID: (workplace: Workplace, cents: Int, minutes: Int)] = [:]
        var withoutWage: [UUID: Workplace] = [:]

        for shift in inPeriod {
            let paid = paidMinutes(for: shift)
            minutes += paid
            guard let amount = Self.cents(for: shift, calendar: calendar) else {
                withoutWage[shift.workplace.id] = shift.workplace
                continue
            }
            if shift.end <= now { earned += amount } else { scheduled += amount }
            let old = perWorkplace[shift.workplace.id]
            perWorkplace[shift.workplace.id] = (shift.workplace, (old?.cents ?? 0) + amount, (old?.minutes ?? 0) + paid)
        }

        let bars = barIntervals(for: period, in: interval, calendar: calendar).map { bar -> EarningsBar in
            let inBar = inPeriod.filter { $0.start >= bar.start && $0.start < bar.end }
            return EarningsBar(interval: bar, label: barLabel(bar.start, period: period),
                               segments: segments(of: inBar, now: now, calendar: calendar))
        }

        return EarningsSummary(
            interval: interval,
            earnedCents: earned,
            scheduledCents: scheduled,
            paidMinutes: minutes,
            shiftCount: inPeriod.count,
            bars: bars,
            byWorkplace: perWorkplace.values
                .map { WorkplaceEarnings(workplace: $0.workplace, cents: $0.cents, paidMinutes: $0.minutes) }
                .sorted { $0.cents > $1.cents },
            workplacesWithoutWage: withoutWage.values.sorted { $0.name < $1.name }
        )
    }

    /// 막대 구간: Week → 하루씩, Month → 하루씩(그달 날짜 수만큼), Year → 한 달씩
    static func barIntervals(for period: EarningsPeriod, in interval: DateInterval,
                             calendar: Calendar = .current) -> [DateInterval] {
        var result: [DateInterval] = []
        var cursor = interval.start
        while cursor < interval.end {
            let next: Date?
            switch period {
            case .week, .month: next = calendar.date(byAdding: .day, value: 1, to: cursor)
            case .year: next = calendar.date(byAdding: .month, value: 1, to: cursor)
            }
            let end = min(next ?? interval.end, interval.end)
            guard end > cursor else { break }   // 혹시 모를 무한 반복 방지
            result.append(DateInterval(start: cursor, end: end))
            cursor = end
        }
        return result
    }

    /// 막대 아래 글자: Week "Sun", Month "8"(날짜), Year "Jan"
    static func barLabel(_ date: Date, period: EarningsPeriod) -> String {
        switch period {
        case .week: date.formatted(.dateTime.weekday(.abbreviated))
        case .month: date.formatted(.dateTime.day())
        case .year: date.formatted(.dateTime.month(.abbreviated))
        }
    }

    /// 막대 하나의 조각들: 직장 × 완료/예정. 직장 이름순, 완료가 아래
    static func segments(of shifts: [Shift], now: Date, calendar: Calendar = .current) -> [EarningsSegment] {
        struct Key: Hashable { let id: UUID; let done: Bool }
        var totals: [Key: (workplace: Workplace, cents: Int, minutes: Int)] = [:]
        for shift in shifts {
            let key = Key(id: shift.workplace.id, done: shift.end <= now)
            let old = totals[key]
            totals[key] = (shift.workplace,
                           (old?.cents ?? 0) + (Self.cents(for: shift, calendar: calendar) ?? 0),
                           (old?.minutes ?? 0) + paidMinutes(for: shift))
        }
        return totals
            .map { EarningsSegment(workplace: $0.value.workplace, isCompleted: $0.key.done,
                                   cents: $0.value.cents, minutes: $0.value.minutes) }
            .sorted {
                if $0.workplace.name != $1.workplace.name { return $0.workplace.name < $1.workplace.name }
                return $0.isCompleted && !$1.isCompleted
            }
    }

    /// 시급 입력 → 센트: "17.5" / "17,50" / ".5" → 1750 / 50.
    /// 숫자와 소수점(점이나 쉼표) 하나, 소수 두 자리까지만 받아요. $0.01 이상 $999.99 이하.
    /// ("17.5abc", "0.004"처럼 잘리거나 $0.00이 되는 값은 받지 않아요)
    static func wageCents(from text: String) -> Int? {
        let cleaned = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        guard cleaned.range(of: #"^[0-9]{0,3}(\.[0-9]{0,2})?$"#, options: .regularExpression) != nil,
              cleaned.contains(where: \.isNumber)
        else { return nil }
        let parts = cleaned.split(separator: ".", omittingEmptySubsequences: false)
        let dollars = Int(parts[0].isEmpty ? "0" : parts[0]) ?? 0
        let fraction = parts.count > 1 ? String(parts[1]) : ""
        let cents = dollars * 100 + (Int(fraction.padding(toLength: 2, withPad: "0", startingAt: 0)) ?? 0)
        return cents > 0 ? cents : nil
    }

    // MARK: 글자로 바꾸기

    /// 1750 → "$17.50" (캐나다 달러)
    static func money(_ cents: Int) -> String {
        (Decimal(cents) / 100).formatted(.currency(code: "CAD"))
    }

    /// 41400 → "$414" (작은 자리: 그래프·직장별)
    static func wholeMoney(_ cents: Int) -> String {
        (Decimal(cents) / 100).formatted(.currency(code: "CAD").precision(.fractionLength(0)))
    }

    /// 1860 → "31 hrs", 450 → "7.5 hrs", 60 → "1 hr"
    static func hoursText(minutes: Int) -> String {
        let hours = Double(minutes) / 60
        let rounded = (hours * 10).rounded() / 10
        let number = rounded == rounded.rounded() ? "\(Int(rounded))" : String(format: "%.1f", rounded)
        return rounded == 1 ? "1 hr" : "\(number) hrs"
    }
}
