import XCTest
@testable import SkillDeck

class RunnerTests: XCTestCase {
  func testStoreLinkArrivingBeforeDartIsDeliveredOnce() {
    var buffer = StoreLinkBuffer()
    XCTAssertNil(buffer.receive("skilldeck://store/older"))
    XCTAssertNil(buffer.receive("skilldeck://store/expenses"))
    XCTAssertEqual(buffer.listen(), "skilldeck://store/expenses")
    XCTAssertNil(buffer.listen())
    XCTAssertEqual(buffer.receive("skilldeck://store/decks"), "skilldeck://store/decks")
  }
}
