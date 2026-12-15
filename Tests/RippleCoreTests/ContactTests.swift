import XCTest
@testable import RippleCore

final class ContactTests: XCTestCase {
    func testPointCoordinates() {
        XCTAssertEqual(Point(-1, 2).clamped, Point(0, 1))
    }
}
