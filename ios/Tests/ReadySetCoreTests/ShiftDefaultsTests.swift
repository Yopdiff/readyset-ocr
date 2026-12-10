import XCTest
@testable import ReadySetCore

final class ShiftDefaultsTests: XCTestCase {
    let now = at(2026, 12, 10, 13, 45)          // Thursday 1:45 PM
    
    func testTodayStartsAtTheNextWholeHour() {
        XCTAssertEqual(ShiftDefaults.start(on: now, now: now), at(2026, 12, 10, 14))
        XCTAssertEqual(ShiftDefaults.start(on: at(2026, 12, 10, 8), now: at(2026, 12, 10, 13)),
                       at(2026, 12, 10, 14), "on the hour still moves to the next hour")
    }
    
    func testLateEveningRollsOverToTomorrow() {
        XCTAssertEqual(ShiftDefaults.start(on: at(2026, 12, 10, 23, 30), now: at(2026, 12, 10, 23, 30)), at(2026, 12, 11, 0))
    }
    
    func testAnotherDayStartsAtNine() {
        XCTAssertEqual(ShiftDefaults.start(on: at(2026, 12, 15, 0), now: now), at(2026, 12, 15, 9))
        XCTAssertEqual(ShiftDefaults.start(on: at(2026, 12, 1, 18), now: now), at(2026, 12, 1, 9), "past days too")
    }
    
    func testDefaultLengthIsThreeHours() {
        XCTAssertEqual(ShiftDefaults.length, 3 * 3600)
    }
}
