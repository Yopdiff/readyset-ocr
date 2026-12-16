import XCTest
@testable import ReadySetCore

/// Runs the real parser.js inside JavaScriptCore, the way the app does, on the six mock schedules.
final class ParserTests: XCTestCase {
    struct Expected: Decodable {
        struct Format: Decodable {
            struct Item: Decodable { let date: String; let start: String; let end: String }
            let shifts: [Item]
            let week_of: String?
        }
        let formats: [String: Format]
    }
    
    let repo = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    
    func load<T: Decodable>(_ type: T.Type, _ path: String) throws -> T {
        try JSONDecoder().decode(type, from: Data(contentsOf: repo.appendingPathComponent(path)))
    }
    
    func testMockSchedulesGiveTheAnswerKeyShifts() throws {
        XCTAssertTrue(ScheduleParser.shared.isReady)
        let day = DateFormatter()
        day.locale = Locale(identifier: "en_US_POSIX")
        day.dateFormat = "yyyy-MM-dd"
        let key = try load(Expected.self, "mock-schedules/expected.json")
        XCTAssertEqual(key.formats.count, 6)
        
        for (name, format) in key.formats {
            let words = try load([OCRWord].self, "web/test/ocr-cache/\(name).json")
            let output = try XCTUnwrap(ScheduleParser.shared.extract(
                words: words, names: ["Jamie Park", "박제이미"],
                weekOf: format.week_of.flatMap { day.date(from: $0) }, now: at(2026, 10, 20, 12)), name)
            XCTAssertEqual(output.shifts.map { "\($0.date) \($0.start)-\($0.end ?? "?")" },
                           format.shifts.map { "\($0.date) \($0.start)-\($0.end)" }, name)
        }
    }
    
    func testOvernightAndOpenEndedShiftsConvertToDates() throws {
        let json = #"""
        {"layout":"grid","issues":[{"date":"2026-11-02","raw":"??"}],"ambiguous":true,"candidates":[],"needsName":false,
         "datesAssumed":false,"match":{"label":"J. Park","score":0.97},"shifts":[
         {"date":"2026-10-30","start":"18:00","end":"00:00","assumed":true,"raw":"6-12"},
         {"date":"2026-10-31","start":"16:00","end":null,"raw":"4-CL"}]}
        """#
        let result = try JSONDecoder().decode(ParserOutput.self, from: Data(json.utf8)).toExtractionResult()
        XCTAssertEqual(result.shifts[0].end, at(2026, 10, 31))
        XCTAssertTrue(result.shifts[0].isOvernight && result.shifts[0].isTimeAssumed)
        XCTAssertNil(result.shifts[1].end)
        XCTAssertTrue(result.isNameAmbiguous)
        XCTAssertEqual(result.unreadableCells.count, 1)
        XCTAssertNil(result.coveredDays)
    }
    
    /// One table row: a name, then one cell per day, 90 px apart
    private func row(_ y: Double, _ label: String, _ cells: [String]) -> [OCRWord] {
        ([(label, 0.0)] + cells.enumerated().map { ($1, 100 + Double($0) * 90) }).flatMap { text, x in
            text.split(separator: " ").enumerated().map { i, word in
                OCRWord(text: String(word), confidence: 95, x0: x + Double(i) * 34, y0: y, x1: x + Double(i) * 34 + 30, y1: y + 12)
            }
        }
    }
    
    /// A Monday to Sunday schedule on a phone whose weeks start on Sunday must not touch the weeks around it
    @MainActor
    func testReplacingAMondayToSundayScheduleLeavesTheNextWeekAlone() throws {
        let dates = (23...29).map { "11/\($0)/2026" }
        let words = row(0, "Name", dates) + row(30, "Jamie Park", ["9-5", "OFF", "OFF", "OFF", "OFF", "OFF", "10-6"])
        let result = try XCTUnwrap(ScheduleParser.shared.extract(words: words, names: ["Jamie Park"], now: at(2026, 11, 18, 12)))
            .toExtractionResult()
        XCTAssertEqual(result.shifts.map(\.start), [at(2026, 11, 23, 9), at(2026, 11, 29, 10)])
        let days = try XCTUnwrap(result.days())
        XCTAssertEqual(days, DateInterval(start: at(2026, 11, 23), end: at(2026, 11, 30)))
        
        let place = Workplace(name: "A")
        func saved(_ start: Date) -> Shift { Shift(workplace: place, start: start, end: start.addingTimeInterval(3600)) }
        let sundayBefore = saved(at(2026, 11, 22, 9)), old = saved(at(2026, 11, 24, 9)), mondayAfter = saved(at(2026, 11, 30, 9))
        let store = ShiftStore(shifts: [sundayBefore, old, mondayAfter], workplaces: [place])
        XCTAssertEqual(store.savedShifts(of: place.id, startingIn: days).map(\.id), [old.id])
    }
    
    func testMovingTheWeekMovesEverythingInWholeWeeks() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        calendar.firstWeekday = 1
        let sundayShift = ExtractedShift(start: at(2026, 11, 29, 22), end: at(2026, 11, 30, 6))
        func schedule() -> ExtractionResult {
            var result = ExtractionResult.empty
            result.shifts = [sundayShift]
            result.unreadableCells = [UnreadableCell(date: at(2026, 11, 24), rawText: "?")]
            result.coveredDays = DateInterval(start: at(2026, 11, 23), end: at(2026, 11, 30))
            return result
        }
        var same = schedule()
        for day in [23, 26, 29] { XCTAssertFalse(same.move(toWeekContaining: at(2026, 11, day, 15), calendar: calendar)) }
        // Monday and Sunday of the week after are both that week
        for day in [at(2026, 11, 30), at(2026, 12, 6)] {
            var moved = schedule()
            XCTAssertTrue(moved.move(toWeekContaining: day, calendar: calendar))
            XCTAssertEqual(moved.shifts[0].start, at(2026, 12, 6, 22))
            XCTAssertEqual(moved.shifts[0].end, at(2026, 12, 7, 6))
            XCTAssertEqual(moved.unreadableCells[0].date, at(2026, 12, 1))
            XCTAssertEqual(moved.days(), DateInterval(start: at(2026, 11, 30), end: at(2026, 12, 7)))
        }
        var back = schedule()
        XCTAssertTrue(back.move(toWeekContaining: at(2026, 11, 22), calendar: calendar))
        XCTAssertEqual(back.shifts[0].start, at(2026, 11, 22, 22))
    }
    
    func testAShortScheduleMovesByCalendarWeeks() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        calendar.firstWeekday = 1
        // Wed to Fri; picking the Monday of the next week means the next week
        var result = ExtractionResult.empty
        result.shifts = [ExtractedShift(start: at(2026, 11, 25, 9), end: at(2026, 11, 25, 17))]
        XCTAssertTrue(result.move(toWeekContaining: at(2026, 11, 30), calendar: calendar))
        XCTAssertEqual(result.shifts[0].start, at(2026, 12, 2, 9))
    }
    
    /// Picking "Jamie Park" when "Jamie Parks" is on the schedule too must settle it (Save was blocked forever)
    func testPickingANameNextToALookAlikeIsFinal() throws {
        let words = row(0, "Name", ["11/23", "11/24", "11/25"]) + row(30, "Jamie Parks", ["9-5", "9-5", "OFF"])
            + row(60, "Jamie Park", ["10-6", "OFF", "OFF"])
        let result = RecognizedSchedule.fromOCR(words: words).extract(["Jamie Park"])
        XCTAssertEqual(result.matchedName, "Jamie Park")
        XCTAssertFalse(result.isNameAmbiguous)
        XCTAssertEqual(result.shifts.count, 1)
    }
}
