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
    }
}
