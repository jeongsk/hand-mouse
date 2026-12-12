import XCTest
@testable import HandMouseCore

/// 손 모양을 만드는 도우미. 손바닥 중심(손목과 네 뿌리 관절의 평균)이 center가 된다.
/// 단위는 카메라 화면 폭, 왼쪽 위 원점. 손가락은 위(y가 작은 쪽)를 향한다.
enum TestHands {
    static func pose(center c: Vec2, open: Bool, thumbOpen: Bool? = nil, confidence: Double = 0.9) -> HandPose {
        let thumbIsOpen = thumbOpen ?? open
        // 뿌리 관절은 y = c.y - 0.025, 손목은 y = c.y + 0.1 → 평균 y = c.y
        let mcpY = c.y - 0.025
        let xs: [Double] = [-0.03, -0.01, 0.01, 0.03]
        let names: [(HandPoseJoint, HandPoseJoint, HandPoseJoint)] = [
            (.indexMCP, .indexPIP, .indexTip),
            (.middleMCP, .middlePIP, .middleTip),
            (.ringMCP, .ringPIP, .ringTip),
            (.littleMCP, .littlePIP, .littleTip),
        ]
        var p = HandPose()
        p[.wrist] = PoseJoint(Vec2(c.x, c.y + 0.1), confidence: confidence)
        for (i, (mcp, pip, tip)) in names.enumerated() {
            let x = c.x + xs[i]
            p[mcp] = PoseJoint(Vec2(x, mcpY), confidence: confidence)
            p[pip] = PoseJoint(Vec2(x, mcpY - 0.04), confidence: confidence)
            // 편 손가락은 끝이 더 위로, 접은 손가락은 끝이 손바닥 쪽으로 돌아온다.
            p[tip] = PoseJoint(Vec2(x, open ? mcpY - 0.09 : mcpY + 0.01), confidence: confidence)
        }
        if thumbIsOpen {
            p[.thumbIP] = PoseJoint(Vec2(c.x - 0.06, c.y + 0.03), confidence: confidence)
            p[.thumbTip] = PoseJoint(Vec2(c.x - 0.09, c.y + 0.01), confidence: confidence)
        } else {
            p[.thumbIP] = PoseJoint(Vec2(c.x - 0.03, c.y + 0.03), confidence: confidence)
            p[.thumbTip] = PoseJoint(Vec2(c.x, c.y + 0.01), confidence: confidence)
        }
        return p
    }
}

final class OpenPalmTests: XCTestCase {
    private let center = Vec2(0.5, 0.4)

    func testOpenHandIsOpenPalm() {
        XCTAssertTrue(TestHands.pose(center: center, open: true).isOpenPalm(minConfidence: 0.3, extensionRatio: 1.15))
    }

    func testFistIsNotOpenPalm() {
        XCTAssertFalse(TestHands.pose(center: center, open: false).isOpenPalm(minConfidence: 0.3, extensionRatio: 1.15))
    }

    func testTuckedThumbIsNotOpenPalm() {
        let p = TestHands.pose(center: center, open: true, thumbOpen: false)
        XCTAssertFalse(p.isOpenPalm(minConfidence: 0.3, extensionRatio: 1.15))
    }

    func testOneFingerCurledIsNotOpenPalm() {
        var p = TestHands.pose(center: center, open: true)
        p[.ringTip] = PoseJoint(Vec2(0.51, 0.385))
        XCTAssertFalse(p.isOpenPalm(minConfidence: 0.3, extensionRatio: 1.15))
    }

    func testLowConfidenceOrMissingJointIsNotOpenPalm() {
        let blurry = TestHands.pose(center: center, open: true, confidence: 0.1)
        XCTAssertFalse(blurry.isOpenPalm(minConfidence: 0.3, extensionRatio: 1.15))
        var missing = TestHands.pose(center: center, open: true)
        missing.joints[.littleTip] = nil
        XCTAssertFalse(missing.isOpenPalm(minConfidence: 0.3, extensionRatio: 1.15))
    }

    func testPalmCenter() {
        let c = TestHands.pose(center: center, open: true).palmCenter(minConfidence: 0.3)!
        XCTAssertEqual(c.x, center.x, accuracy: 1e-9)
        XCTAssertEqual(c.y, center.y, accuracy: 1e-9)
    }
}

final class SwipeDetectorTests: XCTestCase {
    private let fps = 30.0

    /// 손바닥을 프레임마다 (dx, dy)씩 옮기며 넣고 결과를 모은다.
    private func feed(_ d: inout SwipeDetector, from start: Vec2, step: Vec2, frames: Int, startTime: Double = 0) -> [SwipePhase] {
        (0..<frames).map { i in
            d.process(palm: start + step * Double(i), time: startTime + Double(i) / fps)
        }
    }

    func testFastHorizontalMoveFiresOnceThenCoolsDown() {
        var d = SwipeDetector()
        let phases = feed(&d, from: Vec2(0.3, 0.4), step: Vec2(0.02, 0), frames: 12)
        XCTAssertEqual(phases.first, .idle)
        XCTAssertEqual(phases.filter { $0 == .fired(.right) }.count, 1)
        let fireIndex = phases.firstIndex(of: .fired(.right))!
        XCTAssertTrue(phases[1..<fireIndex].allSatisfy { $0 == .tracking }, "넘기기 전에는 커서를 멈추고 지켜봐야 한다: \(phases)")
        XCTAssertTrue(phases[(fireIndex + 1)...].allSatisfy { $0 == .coolingDown })
    }

    func testLeftwardSwipe() {
        var d = SwipeDetector()
        let phases = feed(&d, from: Vec2(0.7, 0.4), step: Vec2(-0.025, 0.002), frames: 10)
        XCTAssertTrue(phases.contains(.fired(.left)))
    }

    func testReturnMotionDuringCooldownDoesNotFire() {
        var d = SwipeDetector()
        _ = feed(&d, from: Vec2(0.3, 0.4), step: Vec2(0.025, 0), frames: 8)
        // 곧바로 손을 되돌림 (쉬는 시간 0.7초 안)
        let back = feed(&d, from: Vec2(0.5, 0.4), step: Vec2(-0.03, 0), frames: 8, startTime: 8 / fps)
        XCTAssertFalse(back.contains { if case .fired = $0 { return true } else { return false } })
    }

    func testCanSwipeAgainAfterCooldown() {
        var d = SwipeDetector()
        _ = feed(&d, from: Vec2(0.3, 0.4), step: Vec2(0.025, 0), frames: 8)
        let later = feed(&d, from: Vec2(0.5, 0.4), step: Vec2(-0.025, 0), frames: 10, startTime: 2)
        XCTAssertTrue(later.contains(.fired(.left)))
    }

    func testSlowMoveDoesNotFire() {
        var d = SwipeDetector()
        // 초당 0.15 폭: 0.3초 창 안에서 0.045밖에 못 간다
        let phases = feed(&d, from: Vec2(0.3, 0.4), step: Vec2(0.005, 0), frames: 60)
        XCTAssertTrue(phases.allSatisfy { $0 == .idle })
    }

    func testVerticalMoveDoesNotFireWhenVerticalOff() {
        var c = SwipeDetector.Config()
        c.verticalEnabled = false
        var d = SwipeDetector(config: c)
        let phases = feed(&d, from: Vec2(0.5, 0.2), step: Vec2(0.01, 0.03), frames: 12)
        XCTAssertTrue(phases.allSatisfy { $0 == .idle })
    }

    func testClosingHandBreaksTheSwipe() {
        var d = SwipeDetector()
        var phases: [SwipePhase] = []
        for i in 0..<13 {
            // 4~8번 프레임 동안 손을 쥔다 (nil 다섯 장) → 기록이 끊겨 거리가 쌓이지 않는다
            let palm: Vec2? = (4...8).contains(i) ? nil : Vec2(0.3 + 0.02 * Double(i), 0.4)
            phases.append(d.process(palm: palm, time: Double(i) / fps))
        }
        XCTAssertFalse(phases.contains { if case .fired = $0 { return true } else { return false } })
    }

    func testOneBlurryFrameDoesNotBreakTheSwipe() {
        // 빠르게 넘기면 영상이 흐려져 가끔 한 프레임씩 손을 놓친다. 그래도 스와이프로 봐야 한다.
        var d = SwipeDetector()
        var phases: [SwipePhase] = []
        for i in 0..<12 {
            let palm: Vec2? = i % 4 == 3 ? nil : Vec2(0.3 + 0.02 * Double(i), 0.4)
            phases.append(d.process(palm: palm, time: Double(i) / fps))
        }
        XCTAssertTrue(phases.contains(.fired(.right)), "\(phases)")
    }

    func testLongFrameGapStartsOver() {
        var d = SwipeDetector()
        _ = d.process(palm: Vec2(0.3, 0.4), time: 0)
        // 0.5초 끊겼다가 멀리서 다시 보임: 순간 이동을 스와이프로 보지 않는다
        XCTAssertEqual(d.process(palm: Vec2(0.6, 0.4), time: 0.5), .idle)
    }
}

final class EngineSwipeTests: XCTestCase {
    private let fps = 30.0
    private let screenWidth = 1512.0

    private func engine(_ configure: (inout HandMouseSettings) -> Void = { _ in }) -> HandMouseEngine {
        var s = HandMouseSettings()
        s.minCutoff = 10_000 // 필터 지연 없이 규칙만 본다
        s.beta = 0
        s.deadzone = 0
        // 이 테스트들은 제스처 판단만 본다. 모양에 따라 커서를 멈추는 규칙은 HoldStillShapeTests에서 본다.
        s.freezeCursorOnGestureShapes = false
        configure(&s)
        let e = HandMouseEngine(settings: s)
        _ = e.handleModifiers(.pressing(.leftOption))
        return e
    }

    /// 손바닥 중심을 카메라 영상 기준 x로 frames 동안 step씩 옮긴다.
    /// 커서 기준점(검지 끝)도 같이 움직인다. 기본 설정은 거울상 보정이 켜져 있어 영상 x가 줄면 사용자 기준 오른쪽이다.
    private func run(
        _ e: HandMouseEngine,
        fromX x0: Double,
        step: Double,
        frames: Int,
        open: Bool = true,
        startFrame: Int = 0
    ) -> [MouseAction] {
        var actions: [MouseAction] = []
        for i in 0..<frames {
            let c = Vec2(x0 + step * Double(i), 0.4)
            let pose = TestHands.pose(center: c, open: open)
            let sample = HandSample(point: pose[.indexTip]!.point, confidence: 0.9, pose: pose)
            actions += e.handleHandSample(sample, time: Double(startFrame + i) / fps, screenWidth: screenWidth)
        }
        return actions
    }

    private func moves(_ actions: [MouseAction]) -> [Vec2] {
        actions.compactMap { if case .move(let v) = $0 { return v } else { return nil } }
    }

    private func switches(_ actions: [MouseAction]) -> [SpaceDirection] {
        actions.compactMap { if case .switchSpace(let d) = $0 { return d } else { return nil } }
    }

    func testOpenPalmSwipeSwitchesSpaceWithoutMovingCursor() {
        let e = engine()
        // 영상 x가 줄어듦 = 사용자 기준 오른쪽으로 휙. 트랙패드 방향이면 왼쪽 데스크탑.
        let actions = run(e, fromX: 0.6, step: -0.02, frames: 12)
        XCTAssertEqual(switches(actions), [.left])
        XCTAssertTrue(moves(actions).isEmpty, "스와이프 동안 커서는 움직이지 않아야 한다: \(actions)")
    }

    func testDirectionSettingFlipsSpace() {
        let e = engine { $0.swipeNaturalDirection = false }
        let actions = run(e, fromX: 0.6, step: -0.02, frames: 12)
        XCTAssertEqual(switches(actions), [.right])
    }

    func testLeftwardHandGoesToRightSpace() {
        let e = engine()
        let actions = run(e, fromX: 0.3, step: 0.02, frames: 12)
        XCTAssertEqual(switches(actions), [.right])
    }

    func testFistDoesNotSwitchAndMovesCursorAsBefore() {
        let e = engine()
        let actions = run(e, fromX: 0.6, step: -0.02, frames: 12, open: false)
        XCTAssertTrue(switches(actions).isEmpty)
        XCTAssertEqual(moves(actions).count, 11)
    }

    func testSwipeDisabled() {
        let e = engine { $0.swipeEnabled = false }
        let actions = run(e, fromX: 0.6, step: -0.02, frames: 12)
        XCTAssertTrue(switches(actions).isEmpty)
        XCTAssertEqual(moves(actions).count, 11)
    }

    func testNoSwitchWhileClutchOff() {
        let e = engine()
        _ = e.handleModifiers(.none)
        XCTAssertTrue(run(e, fromX: 0.6, step: -0.02, frames: 12).isEmpty)
    }

    func testNoSwitchWhileDragging() {
        let e = engine()
        _ = e.handleModifiers(.pressing(.leftOption, .leftCommand))
        let actions = run(e, fromX: 0.6, step: -0.02, frames: 12)
        XCTAssertTrue(switches(actions).isEmpty)
        XCTAssertFalse(moves(actions).isEmpty)
    }

    func testCursorFrozenDuringCooldownThenResumes() {
        let e = engine()
        let swipe = run(e, fromX: 0.6, step: -0.02, frames: 12)
        XCTAssertEqual(switches(swipe), [.left])
        // 쉬는 시간 안에 손을 천천히 되돌림: 커서도 데스크탑도 그대로
        let back = run(e, fromX: 0.4, step: 0.005, frames: 6, startFrame: 12)
        XCTAssertTrue(back.isEmpty, "\(back)")
        // 쉬는 시간이 지나면 평소처럼 움직인다
        let later = run(e, fromX: 0.43, step: 0.005, frames: 10, startFrame: 60)
        XCTAssertTrue(switches(later).isEmpty)
        XCTAssertFalse(moves(later).isEmpty)
    }

    func testFastOpenPalmMoveThatIsNotASwipeStillMovesCursor() {
        // 편 손바닥으로 빠르게 조금만 움직였다 멈춤: 잠시 멈춘 이동이 결국 커서에 다 반영된다
        func total(_ enabled: Bool) -> (Vec2, [SpaceDirection]) {
            let e = engine { $0.swipeEnabled = enabled }
            var actions = run(e, fromX: 0.6, step: -0.02, frames: 4)
            actions += run(e, fromX: 0.54, step: 0, frames: 15, startFrame: 4)
            return (moves(actions).reduce(Vec2.zero, +), switches(actions))
        }
        let (withSwipe, switched) = total(true)
        let (without, _) = total(false)
        XCTAssertTrue(switched.isEmpty)
        XCTAssertGreaterThan(withSwipe.x, 0)
        XCTAssertEqual(withSwipe.x, without.x, accuracy: 1e-6)
        XCTAssertEqual(withSwipe.y, without.y, accuracy: 1e-6)
    }

    func testCursorMovedJustBeforeSwipeIsRolledBack() {
        let e = engine { $0.releaseRollbackFrames = 2 }
        // 천천히 움직여 커서를 옮기다가 그대로 빨라지며 휙: 빨라지는 초반에는 아직 커서가 움직인다
        var actions = run(e, fromX: 0.6, step: -0.004, frames: 6)
        actions += run(e, fromX: 0.576, step: -0.025, frames: 10, startFrame: 6)
        XCTAssertEqual(switches(actions), [.left])
        let switchIndex = actions.firstIndex(of: .switchSpace(.left))!
        guard switchIndex >= 3, case .move(let rollback) = actions[switchIndex - 1] else {
            return XCTFail("넘기기 직전에 되돌리기 이동이 있어야 한다: \(actions)")
        }
        // 되돌리기 이동은 그 앞 두 이동의 합을 거꾸로 한 것이다
        let forward = moves(Array(actions[..<(switchIndex - 1)]))
        let lastTwo = forward.suffix(2).reduce(Vec2.zero, +)
        XCTAssertGreaterThan(lastTwo.x, 0)
        XCTAssertEqual(rollback.x, -lastTwo.x, accuracy: 1e-9)
        XCTAssertEqual(rollback.y, -lastTwo.y, accuracy: 1e-9)
    }

    func testOldSettingsGetSwipeDefaults() throws {
        let s = try JSONDecoder().decode(HandMouseSettings.self, from: Data(#"{"speed": 2.0}"#.utf8))
        XCTAssertTrue(s.swipeEnabled)
        XCTAssertTrue(s.swipeNaturalDirection)
        XCTAssertEqual(s.swipeCooldown, 0.7)
        var changed = s
        changed.swipeEnabled = false
        changed.swipeMinDistance = 0.2
        let data = try JSONEncoder().encode(changed)
        XCTAssertEqual(try JSONDecoder().decode(HandMouseSettings.self, from: data), changed)
    }
}
