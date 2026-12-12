import XCTest
@testable import HandMouseCore

final class ModifierStateTests: XCTestCase {
    func testLeftAndRightOptionAreDistinct() {
        let left = ModifierState.pressing(.leftOption)
        XCTAssertTrue(left.isDown(.leftOption))
        XCTAssertFalse(left.isDown(.rightOption))
        let right = ModifierState.pressing(.rightOption)
        XCTAssertTrue(right.isDown(.rightOption))
        XCTAssertFalse(right.isDown(.leftOption))
    }

    func testRealFlagValues() {
        // 왼쪽 Option을 눌렀을 때 macOS가 보내는 flagsChanged 플래그: maskAlternate | NX_DEVICELALTKEYMASK | 0x100
        let flags = ModifierState(rawFlags: 0x0008_0000 | 0x20 | 0x100)
        XCTAssertTrue(flags.isDown(.leftOption))
        XCTAssertFalse(flags.isDown(.leftCommand))
    }

    func testGenericFlagWithoutDeviceBitsCountsAsLeft() {
        let flags = ModifierState(rawFlags: 0x0010_0000) // maskCommand만
        XCTAssertTrue(flags.isDown(.leftCommand))
        XCTAssertFalse(flags.isDown(.rightCommand))
    }

    func testFunctionKey() {
        XCTAssertTrue(ModifierState(rawFlags: 0x0080_0000).isDown(.function))
        XCTAssertFalse(ModifierState.none.isDown(.function))
    }
}

final class ScreenGeometryTests: XCTestCase {
    let main = Rect(x: 0, y: 0, width: 1512, height: 982)
    let external = Rect(x: 1512, y: -200, width: 2560, height: 1440)

    func testPointInsideIsUnchanged() {
        let p = Vec2(100, 100)
        XCTAssertEqual(ScreenGeometry.clamp(p, previous: p, screens: [main]), p)
    }

    func testClampsToEdgeOfCurrentScreen() {
        let p = ScreenGeometry.clamp(Vec2(-50, 2000), previous: Vec2(10, 900), screens: [main])
        XCTAssertEqual(p, Vec2(0, 981))
    }

    func testCanCrossIntoAdjacentScreen() {
        let p = Vec2(1600, 100)
        XCTAssertEqual(ScreenGeometry.clamp(p, previous: Vec2(1500, 100), screens: [main, external]), p)
    }

    func testGapBetweenScreensClampsToPreviousScreen() {
        // 외부 모니터 위쪽은 비어 있는 영역
        let p = ScreenGeometry.clamp(Vec2(1400, -100), previous: Vec2(1400, 10), screens: [main, external])
        XCTAssertEqual(p, Vec2(1400, 0))
    }
}

final class ClickCounterTests: XCTestCase {
    func testDoubleClickWithinIntervalAndDistance() {
        var c = ClickCounter(doubleClickInterval: 0.5, maxDistance: 5)
        XCTAssertEqual(c.registerDown(.left, time: 0, location: Vec2(10, 10)), 1)
        XCTAssertEqual(c.registerDown(.left, time: 0.3, location: Vec2(12, 10)), 2)
        XCTAssertEqual(c.currentCount, 2)
        XCTAssertEqual(c.registerDown(.left, time: 0.6, location: Vec2(12, 11)), 3)
    }

    func testTooSlowOrTooFarOrOtherButtonStartsOver() {
        var c = ClickCounter(doubleClickInterval: 0.5, maxDistance: 5)
        _ = c.registerDown(.left, time: 0, location: .zero)
        XCTAssertEqual(c.registerDown(.left, time: 0.9, location: .zero), 1)
        XCTAssertEqual(c.registerDown(.left, time: 1.0, location: Vec2(50, 0)), 1)
        XCTAssertEqual(c.registerDown(.right, time: 1.1, location: Vec2(50, 0)), 1)
    }
}

final class SettingsTests: XCTestCase {
    func testRoundTrip() throws {
        var s = HandMouseSettings()
        s.clutchMode = .toggleKey
        s.clutchKey = .function
        s.speed = 1.7
        let data = try JSONEncoder().encode(s)
        XCTAssertEqual(try JSONDecoder().decode(HandMouseSettings.self, from: data), s)
    }

    func testMissingKeysFallBackToDefaults() throws {
        let data = Data(#"{"speed": 2.5}"#.utf8)
        let s = try JSONDecoder().decode(HandMouseSettings.self, from: data)
        XCTAssertEqual(s.speed, 2.5)
        XCTAssertEqual(s.clutchKey, .leftOption)
        XCTAssertEqual(s.leftClickKey, .leftCommand)
    }

    func testUnknownEnumValueFallsBackToDefault() throws {
        let data = Data(#"{"clutchKey": "hyperKey"}"#.utf8)
        let s = try JSONDecoder().decode(HandMouseSettings.self, from: data)
        XCTAssertEqual(s.clutchKey, .leftOption)
    }

    func testDefaultKeysFollowDesignDoc() {
        let s = HandMouseSettings.default
        XCTAssertEqual(s.clutchKey, .leftOption)
        XCTAssertEqual(s.leftClickKey, .leftCommand)
        XCTAssertEqual(s.rightClickKey, .leftControl)
        XCTAssertTrue(s.keyConflicts.isEmpty)
    }

    func testKeyConflictsAreReported() {
        var s = HandMouseSettings()
        s.rightClickKey = .leftCommand
        XCTAssertEqual(s.keyConflicts.count, 1)
    }
}
