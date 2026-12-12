import XCTest
@testable import HandMouseCore

/// 손바닥·두 손가락·주먹 모양일 때는 커서가 움직이지 않고, 검지로 가리킬 때만 움직인다.
final class HoldStillShapeTests: XCTestCase {
    private let fps = 30.0
    private let screenWidth = 1512.0

    private func engine(_ configure: (inout HandMouseSettings) -> Void = { _ in }) -> HandMouseEngine {
        var s = HandMouseSettings()
        s.minCutoff = 10_000
        s.beta = 0
        s.deadzone = 0
        configure(&s)
        let e = HandMouseEngine(settings: s)
        _ = e.handleModifiers(.pressing(.leftOption))
        return e
    }

    /// 손을 천천히(스와이프가 아닌 속도로) 사용자 기준 오른쪽으로 옮긴다.
    private func run(
        _ e: HandMouseEngine,
        fromX x0: Double,
        frames: Int,
        startFrame: Int = 0,
        step: Double = -0.003,
        hand: (Vec2) -> HandPose
    ) -> [MouseAction] {
        var actions: [MouseAction] = []
        for i in 0..<frames {
            let pose = hand(Vec2(x0 + step * Double(i), 0.4))
            let sample = HandSample(point: pose[.indexTip]!.point, confidence: 0.9, pose: pose)
            actions += e.handleHandSample(sample, time: Double(startFrame + i) / fps, screenWidth: screenWidth)
        }
        return actions
    }

    private let palm: (Vec2) -> HandPose = { TestHands.pose(center: $0, open: true) }
    private let fist: (Vec2) -> HandPose = { TestHands.pose(center: $0, open: false) }
    private let two: (Vec2) -> HandPose = { TestHands.twoFingers(center: $0) }
    private let point: (Vec2) -> HandPose = { TestHands.pointing(center: $0) }

    private func moves(_ a: [MouseAction]) -> [Vec2] {
        a.compactMap { if case .move(let v) = $0 { return v } else { return nil } }
    }

    private func total(_ a: [MouseAction]) -> Vec2 {
        moves(a).reduce(Vec2.zero, +)
    }

    func testPointingMovesCursor() {
        let e = engine()
        let a = run(e, fromX: 0.6, frames: 12, hand: point)
        XCTAssertGreaterThan(total(a).x, 0)
        XCTAssertEqual(e.readout.shape, .pointing)
        XCTAssertEqual(e.readout.mode, .pointer)
    }

    func testOpenPalmDoesNotMoveCursor() {
        let e = engine()
        let a = run(e, fromX: 0.6, frames: 12, hand: palm)
        XCTAssertEqual(total(a).length, 0, accuracy: 1e-9, "\(a)")
        XCTAssertEqual(e.readout.shape, .openPalm)
        XCTAssertEqual(e.readout.mode, .holdingStill)
    }

    func testFistDoesNotMoveCursor() {
        let e = engine()
        let a = run(e, fromX: 0.6, frames: 12, hand: fist)
        XCTAssertEqual(total(a).length, 0, accuracy: 1e-9, "\(a)")
        XCTAssertEqual(e.readout.shape, .fist)
        XCTAssertEqual(e.readout.mode, .holdingStill)
    }

    func testTwoFingersDoNotMoveCursorEvenWithScrollOff() {
        let e = engine {
            $0.scrollEnabled = false
            $0.backForwardEnabled = false
        }
        let a = run(e, fromX: 0.6, frames: 12, hand: two)
        XCTAssertEqual(total(a).length, 0, accuracy: 1e-9, "\(a)")
        XCTAssertEqual(e.readout.mode, .holdingStill)
    }

    func testPalmSwipeStillWorks() {
        let e = engine()
        var actions: [MouseAction] = []
        for i in 0..<12 {
            let pose = palm(Vec2(0.6 - 0.02 * Double(i), 0.4))
            let sample = HandSample(point: pose[.indexTip]!.point, confidence: 0.9, pose: pose)
            actions += e.handleHandSample(sample, time: Double(i) / fps, screenWidth: screenWidth)
        }
        XCTAssertTrue(actions.contains(.switchSpace(.left)), "\(actions)")
        XCTAssertEqual(total(actions).length, 0, accuracy: 1e-9)
    }

    func testMakingAFistStopsTheCursorAndUndoesTheChangeOver() {
        let e = engine()
        let pointing = run(e, fromX: 0.6, frames: 6, hand: point)
        let lastPointingMove = moves(pointing).last!
        XCTAssertGreaterThan(lastPointingMove.x, 0)
        let fisted = run(e, fromX: 0.582, frames: 6, startFrame: 6, hand: fist)
        // 첫 프레임은 아직 움직이고, 둘째 프레임에서 모양이 바뀌던 이동을 되돌린 뒤로는 멈춘다.
        XCTAssertLessThanOrEqual(total(fisted).x, 1e-9, "\(fisted)")
        XCTAssertLessThanOrEqual(moves(fisted).count, 2, "\(fisted)")
        let fistedAfterSecondFrame = run(e, fromX: 0.564, frames: 6, startFrame: 12, hand: fist)
        XCTAssertTrue(moves(fistedAfterSecondFrame).isEmpty, "\(fistedAfterSecondFrame)")
    }

    func testCursorResumesWithoutJumpAfterFist() {
        let e = engine()
        let before = run(e, fromX: 0.6, frames: 6, hand: point)
        let stepMove = moves(before).last!.length
        _ = run(e, fromX: 0.582, frames: 20, startFrame: 6, hand: fist)
        // 주먹인 동안 손이 멀리 움직였다가 다시 가리킨다: 커서가 튀지 않는다.
        let after = run(e, fromX: 0.4, frames: 6, startFrame: 26, hand: point)
        XCTAssertFalse(moves(after).isEmpty)
        for m in moves(after) {
            XCTAssertLessThanOrEqual(m.length, stepMove * 1.5, "\(after)")
        }
        XCTAssertEqual(e.readout.mode, .pointer)
    }

    func testOneMisreadFistFrameDoesNotStopTheCursor() {
        let e = engine()
        var actions: [MouseAction] = []
        for i in 0..<12 {
            let c = Vec2(0.6 - 0.003 * Double(i), 0.4)
            let pose = i == 6 ? fist(c) : point(c)
            let sample = HandSample(point: pose[.indexTip]!.point, confidence: 0.9, pose: pose)
            actions += e.handleHandSample(sample, time: Double(i) / fps, screenWidth: screenWidth)
        }
        let m = moves(actions)
        XCTAssertGreaterThanOrEqual(m.count, 10, "\(actions)")
        XCTAssertTrue(m.allSatisfy { $0.x > 0 }, "되돌리는 이동이 없어야 한다: \(actions)")
    }

    func testSettingOffLetsEveryShapeMoveTheCursor() {
        let e = engine { $0.freezeCursorOnGestureShapes = false }
        XCTAssertGreaterThan(total(run(e, fromX: 0.6, frames: 12, hand: fist)).x, 0)
        XCTAssertNotEqual(e.readout.mode, .holdingStill)
    }

    func testDefaultsAndOldSettingsFile() throws {
        XCTAssertTrue(HandMouseSettings.default.freezeCursorOnGestureShapes)
        XCTAssertEqual(HandMouseSettings.default.freezeShapeFrames, 2)
        let old = try JSONDecoder().decode(HandMouseSettings.self, from: Data(#"{"speed": 2.0}"#.utf8))
        XCTAssertTrue(old.freezeCursorOnGestureShapes)
        var changed = HandMouseSettings.default
        changed.freezeCursorOnGestureShapes = false
        changed.freezeShapeFrames = 4
        let data = try JSONEncoder().encode(changed)
        XCTAssertEqual(try JSONDecoder().decode(HandMouseSettings.self, from: data), changed)
    }

    func testOnlyGestureShapesHoldStill() {
        XCTAssertTrue(HandShape.openPalm.holdsCursorStill)
        XCTAssertTrue(HandShape.twoFinger.holdsCursorStill)
        XCTAssertTrue(HandShape.fist.holdsCursorStill)
        XCTAssertFalse(HandShape.pointing.holdsCursorStill)
        XCTAssertFalse(HandShape.zoomStart.holdsCursorStill)
        XCTAssertFalse(HandShape.other.holdsCursorStill)
        XCTAssertFalse(HandShape.none.holdsCursorStill)
    }
}
