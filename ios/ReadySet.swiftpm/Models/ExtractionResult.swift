import Foundation

/// 근무표에서 찾아낸 근무 1건 (아직 저장 전)
struct ExtractedShift: Identifiable, Hashable {
    let id: UUID
    var start: Date
    var end: Date?             // nil = 근무표에 "마감(CL)"으로만 적힘   ← parser: toClose
    var isTimeAssumed: Bool    // AM/PM이 없어서 추정함                ← parser: assumed
    var rawText: String        // 근무표 원문 (예: "6-1:30")            ← parser: raw
    
    init(id: UUID = UUID(), start: Date, end: Date?, isTimeAssumed: Bool = false, rawText: String = "") {
        self.id = id
        self.start = start
        self.end = end
        self.isTimeAssumed = isTimeAssumed
        self.rawText = rawText
    }
    
    /// 다음 날 끝나는 근무인지
    var isOvernight: Bool {
        guard let end else { return false }
        return !Calendar.current.isDate(end, inSameDayAs: start)
    }
    
    /// 사용자가 확인해야 하는 근무인지
    var needsReview: Bool {
        isTimeAssumed || end == nil
    }
}

/// 근무표에서 찾은 이름 후보
struct NameCandidate: Hashable {
    var label: String          // 근무표에 적힌 이름 (예: "Park, J.")
    var score: Double          // 0~1, 사용자 이름과 비슷한 정도
}

/// 읽었지만 해석하지 못한 칸
struct UnreadableCell: Hashable {
    var date: Date
    var rawText: String
}

/// 근무표 인식 결과 전체 (Review 화면이 받는 데이터)
struct ExtractionResult {
    var shifts: [ExtractedShift]           // ← parser: shifts
    var matchedName: String?               // ← parser: match.label
    var nameCandidates: [NameCandidate]    // ← parser: candidates
    var isNameAmbiguous: Bool              // ← parser: ambiguous
    var needsName: Bool                    // ← parser: needsName
    var datesAssumed: Bool                 // 요일만 있어서 날짜를 추정함  ← parser: datesAssumed
    var weekStart: Date?                   // ← parser: weekStart
    var unreadableCells: [UnreadableCell]  // ← parser: issues
    var coveredDays: DateInterval? = nil   // 근무표에 있는 첫날 0시 ~ 마지막 날의 다음 날 0시 (쉬는 날 포함) ← parser: firstDate, lastDate
}

extension ExtractionResult {
    /// 이 근무표가 다루는 날들. 저장된 근무를 바꿀 때 이 날들만 건드려요.
    /// 폰 달력의 주로 넓히면 안 돼요: 월~일 근무표는 일요일에 시작하는 폰에서 두 주에 걸쳐서,
    /// 옆 주의 근무와 알람까지 지워져요.
    func days(calendar: Calendar = .current) -> DateInterval? {
        if let coveredDays { return coveredDays }
        let starts = shifts.map(\.start)
        guard let first = starts.min() ?? weekStart else { return nil }
        return CalendarMath.days(from: first, through: starts.max() ?? first, calendar: calendar)
    }
    
    /// 사용자가 고른 날이 이 근무표의 첫 주가 되게 근무와 날짜를 주 단위로 옮겨요. 옮겼으면 true
    mutating func move(toWeekContaining date: Date, calendar: Calendar = .current) -> Bool {
        guard let days = days(calendar: calendar) else { return false }
        let offset = CalendarMath.weekOffset(from: days, toWeekContaining: date, calendar: calendar)
        guard offset != 0 else { return false }
        func moved(_ date: Date) -> Date { calendar.date(byAdding: .day, value: offset, to: date) ?? date }
        
        for index in shifts.indices {
            shifts[index].start = moved(shifts[index].start)
            shifts[index].end = shifts[index].end.map(moved)
        }
        unreadableCells = unreadableCells.map { UnreadableCell(date: moved($0.date), rawText: $0.rawText) }
        weekStart = weekStart.map(moved)
        coveredDays = coveredDays.map { DateInterval(start: moved($0.start), end: moved($0.end)) }
        return true
    }
}
