import XCTest
@testable import ReadySetCore

final class WageInputTests: XCTestCase {
    func testAcceptsPlainAmounts() {
        XCTAssertEqual(Earnings.wageCents(from: "17.50"), 1750)
        XCTAssertEqual(Earnings.wageCents(from: "17.5"), 1750)
        XCTAssertEqual(Earnings.wageCents(from: "17,5"), 1750, "comma decimal separator")
        XCTAssertEqual(Earnings.wageCents(from: " 15 "), 1500)
        XCTAssertEqual(Earnings.wageCents(from: "999.99"), 99999)
        XCTAssertEqual(Earnings.wageCents(from: "0.01"), 1)
        XCTAssertEqual(Earnings.wageCents(from: ".5"), 50)
    }

    func testRejectsAmountsThatWouldBeWrong() {
        XCTAssertNil(Earnings.wageCents(from: ""))
        XCTAssertNil(Earnings.wageCents(from: "0"))
        XCTAssertNil(Earnings.wageCents(from: "0.00"))
        XCTAssertNil(Earnings.wageCents(from: "0.004"), "would round to $0.00")
        XCTAssertNil(Earnings.wageCents(from: "17.505"), "more than 2 decimals")
        XCTAssertNil(Earnings.wageCents(from: "17.5abc"), "stray characters")
        XCTAssertNil(Earnings.wageCents(from: "1.2.3"))
        XCTAssertNil(Earnings.wageCents(from: "-5"))
        XCTAssertNil(Earnings.wageCents(from: "1000"))
        XCTAssertNil(Earnings.wageCents(from: "1e2"))
    }
}
