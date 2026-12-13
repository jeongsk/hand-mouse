import XCTest
@testable import HandMouseCore

final class QuickSpeedTests: XCTestCase {
    func testSnapsToStep() {
        XCTAssertEqual(QuickSpeed.snapped(1.02), 1.0, accuracy: 1e-9)
        XCTAssertEqual(QuickSpeed.snapped(1.03), 1.05, accuracy: 1e-9)
        XCTAssertEqual(QuickSpeed.snapped(1.234), 1.25, accuracy: 1e-9)
    }

    func testClampsToRange() {
        XCTAssertEqual(QuickSpeed.snapped(0.0), QuickSpeed.range.lowerBound, accuracy: 1e-9)
        XCTAssertEqual(QuickSpeed.snapped(10), QuickSpeed.range.upperBound, accuracy: 1e-9)
        XCTAssertGreaterThanOrEqual(QuickSpeed.snapped(0.31), QuickSpeed.range.lowerBound)
        XCTAssertLessThanOrEqual(QuickSpeed.snapped(2.99), QuickSpeed.range.upperBound)
    }

    func testNonFiniteFallsBackToDefault() {
        XCTAssertEqual(QuickSpeed.snapped(.nan), 1.0)
        XCTAssertEqual(QuickSpeed.snapped(.infinity), 1.0)
    }

    func testDefaultSpeedIsInsideRange() {
        XCTAssertTrue(QuickSpeed.range.contains(HandMouseSettings.default.speed))
        XCTAssertEqual(QuickSpeed.snapped(HandMouseSettings.default.speed), HandMouseSettings.default.speed, accuracy: 1e-9)
    }

    func testDisplayText() {
        XCTAssertEqual(QuickSpeed.displayText(1.0), "1.00배")
        XCTAssertEqual(QuickSpeed.displayText(1.26), "1.25배")
    }
}
