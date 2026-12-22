import XCTest

final class BubbleLayoutTests: XCTestCase {
    let screen = CGRect(x: 0, y: 0, width: 800, height: 600)

    func testSitsAboveTheFingerInTheMiddle() {
        let c = BubbleLayout.centre(tap: CGPoint(x: 400, y: 300), in: screen)
        XCTAssertEqual(c.x, 400)
        XCTAssertLessThan(c.y, 300)
    }

    func testSitsBelowTheFingerNearTheTop() {
        let c = BubbleLayout.centre(tap: CGPoint(x: 400, y: 40), in: screen)
        XCTAssertGreaterThan(c.y, 40)
    }

    func testClampsInsideTheScreen() {
        let c = BubbleLayout.centre(tap: CGPoint(x: 5, y: 595), in: screen)
        XCTAssertEqual(c.x, 12 + BubbleLayout.size.width / 2)
        XCTAssertLessThanOrEqual(c.y + BubbleLayout.size.height / 2, 600 - 12)
    }
}
