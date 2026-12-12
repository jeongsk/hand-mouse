import XCTest
@testable import HandMouseCore

extension TestHands {
    /// 검지와 중지만 편 손 (스크롤 손 모양). 약지·새끼·엄지는 접는다.
    static func twoFingers(center c: Vec2, confidence: Double = 0.9) -> HandPose {
        var p = pose(center: c, open: false, confidence: confidence)
        let open = pose(center: c, open: true, confidence: confidence)
        for j in [HandPoseJoint.indexPIP, .indexTip, .middlePIP, .middleTip] {
            p[j] = open[j]
        }
        return p
    }

    /// 검지만 편 손 (평소 커서를 움직이는 손 모양).
    static func pointing(center c: Vec2, confidence: Double = 0.9) -> HandPose {
        var p = pose(center: c, open: false, confidence: confidence)
        let open = pose(center: c, open: true, confidence: confidence)
        for j in [HandPoseJoint.indexPIP, .indexTip] {
            p[j] = open[j]
        }
        return p
    }
}

final class HandShapeTests: XCTestCase {
    private let c = Vec2(0.5, 0.4)

    private func isTwo(_ p: HandPose) -> Bool {
        p.isTwoFingerPose(minConfidence: 0.3, extensionRatio: 1.15, foldRatio: 1.0)
    }

    private func isOpen(_ p: HandPose) -> Bool {
        p.isOpenPalm(minConfidence: 0.3, extensionRatio: 1.15)
    }

    func testTwoFingersIsScrollPoseButNotOpenPalm() {
        XCTAssertTrue(isTwo(TestHands.twoFingers(center: c)))
        XCTAssertFalse(isOpen(TestHands.twoFingers(center: c)))
    }

    func testOtherShapesAreNotScrollPose() {
        XCTAssertFalse(isTwo(TestHands.pose(center: c, open: true)), "편 손바닥")
        XCTAssertFalse(isTwo(TestHands.pose(center: c, open: false)), "주먹")
        XCTAssertFalse(isTwo(TestHands.pointing(center: c)), "검지만 편 손")
    }

    func testThumbDoesNotMatterForScrollPose() {
        var p = TestHands.twoFingers(center: c)
        let open = TestHands.pose(center: c, open: true)
        p[.thumbTip] = open[.thumbTip]
        p[.thumbIP] = open[.thumbIP]
        XCTAssertTrue(isTwo(p))
    }

    func testHalfBentRingFingerIsNotScrollPose() {
        // 약지가 반쯤 펴져 있으면 (비율 1과 1.15 사이) 편 것도 접은 것도 아니다 → 스크롤 손 모양 아님
        var p = TestHands.twoFingers(center: c)
        // 약지 둘째 마디는 (0.51, 0.335), 손목은 (0.5, 0.5). 끝을 둘째 마디보다 조금 더 멀리 둔다.
        p[.ringTip] = PoseJoint(Vec2(0.512, 0.32))
        XCTAssertFalse(isTwo(p))
    }

    func testMissingRaisedFingerIsNotScrollPose() {
        var p = TestHands.twoFingers(center: c)
        p.joints[.middleTip] = nil
        XCTAssertFalse(isTwo(p))
    }

    func testHiddenFoldedFingersStillCountAsFolded() {
        // 접은 약지·새끼는 다른 손가락에 가려 잘 안 보인다. 안 보여도 접은 것으로 본다.
        var p = TestHands.twoFingers(center: c)
        p.joints[.littleTip] = nil
        XCTAssertTrue(isTwo(p))
        for j in [HandPoseJoint.ringPIP, .ringTip, .littlePIP] {
            p[j] = PoseJoint(p[j]?.point ?? c, confidence: 0.1)
        }
        XCTAssertTrue(isTwo(p))
    }
}

final class VerticalSwipeDetectorTests: XCTestCase {
    private let fps = 30.0

    private func feed(_ d: inout SwipeDetector, from start: Vec2, step: Vec2, frames: Int, startTime: Double = 0) -> [SwipePhase] {
        (0..<frames).map { i in
            d.process(palm: start + step * Double(i), time: startTime + Double(i) / fps)
        }
    }

    private func fired(_ phases: [SwipePhase]) -> [SwipeDirection] {
        phases.compactMap { if case .fired(let d) = $0 { return d } else { return nil } }
    }

    func testFastUpwardMoveFiresUp() {
        var d = SwipeDetector()
        let phases = feed(&d, from: Vec2(0.5, 0.45), step: Vec2(0.001, -0.02), frames: 12)
        XCTAssertEqual(fired(phases), [.up])
        let i = phases.firstIndex(of: .fired(.up))!
        XCTAssertTrue(phases[1..<i].allSatisfy { $0 == .tracking }, "\(phases)")
    }

    func testFastDownwardMoveFiresDown() {
        var d = SwipeDetector()
        let phases = feed(&d, from: Vec2(0.5, 0.2), step: Vec2(-0.002, 0.02), frames: 12)
        XCTAssertEqual(fired(phases), [.down])
    }

    func testDiagonalMoveDoesNotFire() {
        var d = SwipeDetector()
        let phases = feed(&d, from: Vec2(0.3, 0.2), step: Vec2(0.02, 0.02), frames: 12)
        XCTAssertTrue(fired(phases).isEmpty, "\(phases)")
        XCTAssertFalse(phases.contains(.tracking), "대각선은 커서를 멈추지 않는다: \(phases)")
    }

    func testSlowVerticalMoveDoesNotFire() {
        var d = SwipeDetector()
        let phases = feed(&d, from: Vec2(0.5, 0.5), step: Vec2(0, -0.004), frames: 60)
        XCTAssertTrue(phases.allSatisfy { $0 == .idle })
    }

    func testHorizontalOffStillAllowsVertical() {
        var c = SwipeDetector.Config()
        c.horizontalEnabled = false
        var d = SwipeDetector(config: c)
        XCTAssertTrue(fired(feed(&d, from: Vec2(0.3, 0.4), step: Vec2(0.025, 0), frames: 12)).isEmpty)
        XCTAssertEqual(fired(feed(&d, from: Vec2(0.5, 0.45), step: Vec2(0, -0.02), frames: 12, startTime: 2)), [.up])
    }

    func testReturnAfterUpDoesNotFireDown() {
        var d = SwipeDetector()
        XCTAssertEqual(fired(feed(&d, from: Vec2(0.5, 0.45), step: Vec2(0, -0.025), frames: 8)), [.up])
        let back = feed(&d, from: Vec2(0.5, 0.27), step: Vec2(0, 0.03), frames: 8, startTime: 8 / fps)
        XCTAssertTrue(fired(back).isEmpty)
    }
}

final class ScrollTrackerTests: XCTestCase {
    private let fps = 30.0

    /// 필터 지연 없이 규칙만 보는 설정.
    private func config(_ configure: (inout ScrollTracker.Config) -> Void = { _ in }) -> ScrollTracker.Config {
        var c = ScrollTracker.Config()
        c.minCutoff = 10_000
        c.beta = 0
        configure(&c)
        return c
    }

    private func feed(
        _ t: inout ScrollTracker,
        from start: Vec2,
        step: Vec2,
        frames: Int,
        pose: Bool = true,
        startFrame: Int = 0
    ) -> [ScrollStep] {
        (0..<frames).map { i in
            t.process(point: start + step * Double(i), isPose: pose, time: Double(startFrame + i) / fps)
        }
    }

    private func total(_ steps: [ScrollStep]) -> Vec2 {
        steps.reduce(Vec2.zero) { sum, s in
            if case .scrolling(let v) = s { return sum + v } else { return sum }
        }
    }

    func testStartsAfterEnterFrames() {
        var t = ScrollTracker(config: config())
        let steps = feed(&t, from: Vec2(0.5, 0.4), step: Vec2(0, -0.01), frames: 5)
        XCTAssertEqual(Array(steps.prefix(3)), [.inactive, .inactive, .began])
        XCTAssertTrue(t.isScrolling)
    }

    func testHandUpScrollsContentUpProportionally() {
        var t = ScrollTracker(config: config())
        // 3프레임째에 시작, 그 뒤 17프레임 동안 0.01씩 = 0.17 올림 → 내용 -510 포인트
        let steps = feed(&t, from: Vec2(0.5, 0.4), step: Vec2(0, -0.01), frames: 20)
        let sum = total(steps)
        XCTAssertEqual(sum.x, 0)
        XCTAssertEqual(sum.y, -0.17 * 3000, accuracy: 2.0) // 1포인트 미만은 다음 프레임으로 넘기므로 끝에 남을 수 있다
        // 각 프레임의 양은 정수다
        for case .scrolling(let v) in steps {
            XCTAssertEqual(v.y, v.y.rounded())
        }
    }

    func testFasterHandScrollsMore() {
        var slow = ScrollTracker(config: config())
        var fast = ScrollTracker(config: config())
        let a = total(feed(&slow, from: Vec2(0.5, 0.4), step: Vec2(0, 0.004), frames: 20))
        let b = total(feed(&fast, from: Vec2(0.5, 0.4), step: Vec2(0, 0.008), frames: 20))
        XCTAssertGreaterThan(a.y, 0)
        XCTAssertEqual(b.y, 2 * a.y, accuracy: 3)
    }

    func testReverseDirectionSetting() {
        var t = ScrollTracker(config: config { $0.naturalDirection = false })
        XCTAssertGreaterThan(total(feed(&t, from: Vec2(0.5, 0.4), step: Vec2(0, -0.01), frames: 20)).y, 0)
    }

    func testHorizontalScroll() {
        var t = ScrollTracker(config: config())
        let sum = total(feed(&t, from: Vec2(0.3, 0.4), step: Vec2(0.01, 0), frames: 20))
        XCTAssertGreaterThan(sum.x, 0)
        XCTAssertEqual(sum.y, 0)
    }

    func testHorizontalOff() {
        var t = ScrollTracker(config: config { $0.horizontalEnabled = false })
        XCTAssertEqual(total(feed(&t, from: Vec2(0.3, 0.4), step: Vec2(0.01, 0), frames: 20)), .zero)
    }

    func testSmallSidewaysWobbleIsDroppedWhileScrollingVertically() {
        var t = ScrollTracker(config: config())
        let sum = total(feed(&t, from: Vec2(0.5, 0.4), step: Vec2(0.002, -0.01), frames: 20))
        XCTAssertEqual(sum.x, 0)
        XCTAssertLessThan(sum.y, 0)
    }

    func testEndsAfterExitFrames() {
        var t = ScrollTracker(config: config())
        _ = feed(&t, from: Vec2(0.5, 0.4), step: Vec2(0, -0.01), frames: 6)
        let after = feed(&t, from: Vec2(0.5, 0.34), step: .zero, frames: 4, pose: false, startFrame: 6)
        XCTAssertEqual(after, [.holding, .holding, .inactive, .inactive])
        XCTAssertFalse(t.isScrolling)
    }

    func testBriefDropoutKeepsScrollingWithoutJump() {
        var t = ScrollTracker(config: config())
        _ = feed(&t, from: Vec2(0.5, 0.4), step: Vec2(0, -0.01), frames: 6)
        XCTAssertEqual(t.process(point: Vec2(0.5, 0.2), isPose: false, time: 6 / fps), .holding)
        // 손 모양이 돌아오면 그 자리가 새 기준점이다. 빠진 사이에 움직인 거리만큼 튀지 않는다.
        XCTAssertEqual(t.process(point: Vec2(0.5, 0.2), isPose: true, time: 7 / fps), .scrolling(.zero))
        guard case .scrolling(let v) = t.process(point: Vec2(0.5, 0.19), isPose: true, time: 8 / fps) else {
            return XCTFail()
        }
        XCTAssertEqual(v.y, -30, accuracy: 1)
    }

    func testFrameGapDoesNotJump() {
        var t = ScrollTracker(config: config())
        _ = feed(&t, from: Vec2(0.5, 0.4), step: Vec2(0, -0.01), frames: 6)
        // 0.5초 끊겼다가 멀리서 다시 보임
        XCTAssertEqual(t.process(point: Vec2(0.5, 0.1), isPose: true, time: 1.0), .scrolling(.zero))
    }
}

final class EngineGestureTests: XCTestCase {
    private let fps = 30.0
    private let screenWidth = 1512.0

    private func engine(_ configure: (inout HandMouseSettings) -> Void = { _ in }) -> HandMouseEngine {
        var s = HandMouseSettings()
        s.minCutoff = 10_000
        s.beta = 0
        s.deadzone = 0
        // 이 테스트들은 제스처 판단만 본다. 모양에 따라 커서를 멈추는 규칙은 HoldStillShapeTests에서 본다.
        s.freezeCursorOnGestureShapes = false
        configure(&s)
        let e = HandMouseEngine(settings: s)
        _ = e.handleModifiers(.pressing(.leftOption))
        return e
    }

    private func run(
        _ e: HandMouseEngine,
        from start: Vec2,
        step: Vec2,
        frames: Int,
        startFrame: Int = 0,
        hand: (Vec2) -> HandPose
    ) -> [MouseAction] {
        var actions: [MouseAction] = []
        for i in 0..<frames {
            let pose = hand(start + step * Double(i))
            let sample = HandSample(point: pose[.indexTip]!.point, confidence: 0.9, pose: pose)
            actions += e.handleHandSample(sample, time: Double(startFrame + i) / fps, screenWidth: screenWidth)
        }
        return actions
    }

    private let palm: (Vec2) -> HandPose = { TestHands.pose(center: $0, open: true) }
    private let two: (Vec2) -> HandPose = { TestHands.twoFingers(center: $0) }
    private let point: (Vec2) -> HandPose = { TestHands.pointing(center: $0) }

    private func moves(_ a: [MouseAction]) -> [Vec2] {
        a.compactMap { if case .move(let v) = $0 { return v } else { return nil } }
    }

    private func scrolls(_ a: [MouseAction]) -> [Vec2] {
        a.compactMap { if case .scroll(let v) = $0 { return v } else { return nil } }
    }

    private func gestures(_ a: [MouseAction]) -> [MouseAction] {
        a.filter {
            switch $0 {
            case .missionControl, .appWindows, .switchSpace: return true
            default: return false
            }
        }
    }

    // MARK: 위아래 스와이프

    func testPalmUpOpensMissionControlWithoutMovingCursor() {
        let e = engine()
        let a = run(e, from: Vec2(0.5, 0.45), step: Vec2(0, -0.02), frames: 12, hand: palm)
        XCTAssertEqual(gestures(a), [.missionControl])
        XCTAssertTrue(moves(a).isEmpty, "\(a)")
    }

    func testPalmDownShowsAppWindows() {
        let e = engine()
        let a = run(e, from: Vec2(0.5, 0.2), step: Vec2(0, 0.02), frames: 12, hand: palm)
        XCTAssertEqual(gestures(a), [.appWindows])
        XCTAssertTrue(moves(a).isEmpty, "\(a)")
    }

    func testVerticalSwipeDoesNotDependOnInvertY() {
        let e = engine { $0.invertY = true }
        XCTAssertEqual(gestures(run(e, from: Vec2(0.5, 0.45), step: Vec2(0, -0.02), frames: 12, hand: palm)), [.missionControl])
    }

    func testVerticalSwipeOff() {
        let e = engine { $0.verticalSwipeEnabled = false }
        let a = run(e, from: Vec2(0.5, 0.45), step: Vec2(0, -0.02), frames: 12, hand: palm)
        XCTAssertTrue(gestures(a).isEmpty)
        XCTAssertEqual(moves(a).count, 11)
    }

    func testHorizontalOffKeepsVertical() {
        let e = engine { $0.swipeEnabled = false }
        XCTAssertTrue(gestures(run(e, from: Vec2(0.6, 0.4), step: Vec2(-0.02, 0), frames: 12, hand: palm)).isEmpty)
        XCTAssertEqual(gestures(run(e, from: Vec2(0.5, 0.45), step: Vec2(0, -0.02), frames: 12, startFrame: 60, hand: palm)), [.missionControl])
    }

    func testPointingHandMovingUpFastMovesCursor() {
        let e = engine()
        let a = run(e, from: Vec2(0.5, 0.45), step: Vec2(0, -0.02), frames: 12, hand: point)
        XCTAssertTrue(gestures(a).isEmpty)
        XCTAssertTrue(scrolls(a).isEmpty)
        XCTAssertEqual(moves(a).count, 11)
        XCTAssertLessThan(moves(a).reduce(Vec2.zero, +).y, 0)
    }

    func testHandComingBackDownAfterMissionControlDoesNothing() {
        let e = engine()
        _ = run(e, from: Vec2(0.5, 0.45), step: Vec2(0, -0.025), frames: 8, hand: palm)
        let back = run(e, from: Vec2(0.5, 0.27), step: Vec2(0, 0.03), frames: 8, startFrame: 8, hand: palm)
        XCTAssertTrue(back.isEmpty, "\(back)")
    }

    // MARK: 두 손가락 스크롤

    func testTwoFingersScrollWithCursorFrozen() {
        let e = engine()
        let a = run(e, from: Vec2(0.5, 0.45), step: Vec2(0, -0.01), frames: 20, hand: two)
        XCTAssertTrue(gestures(a).isEmpty)
        // 들어오기 전 움직인 커서는 되돌려서 제자리다
        let m = moves(a).reduce(Vec2.zero, +)
        XCTAssertEqual(m.x, 0, accuracy: 1e-9)
        XCTAssertEqual(m.y, 0, accuracy: 1e-9)
        let s = scrolls(a).reduce(Vec2.zero, +)
        XCTAssertLessThan(s.y, -100, "손을 올리면 내용이 올라간다: \(a)")
        XCTAssertTrue(e.isScrolling)
    }

    func testTwoFingersFastUpIsScrollNotMissionControl() {
        let e = engine()
        let a = run(e, from: Vec2(0.5, 0.45), step: Vec2(0, -0.025), frames: 10, hand: two)
        XCTAssertTrue(gestures(a).isEmpty)
        XCTAssertFalse(scrolls(a).isEmpty)
    }

    func testScrollOffMovesCursor() {
        let e = engine { $0.scrollEnabled = false }
        let a = run(e, from: Vec2(0.5, 0.45), step: Vec2(0, -0.01), frames: 20, hand: two)
        XCTAssertTrue(scrolls(a).isEmpty)
        XCTAssertEqual(moves(a).count, 19)
    }

    func testNoScrollWhileClutchOff() {
        let e = engine()
        _ = e.handleModifiers(.none)
        XCTAssertTrue(run(e, from: Vec2(0.5, 0.45), step: Vec2(0, -0.01), frames: 20, hand: two).isEmpty)
    }

    func testNoScrollWhileDragging() {
        let e = engine()
        _ = e.handleModifiers(.pressing(.leftOption, .leftCommand))
        let a = run(e, from: Vec2(0.5, 0.45), step: Vec2(0, -0.01), frames: 20, hand: two)
        XCTAssertTrue(scrolls(a).isEmpty)
        XCTAssertFalse(moves(a).isEmpty)
    }

    func testCursorResumesWithoutJumpAfterScroll() {
        let e = engine()
        _ = run(e, from: Vec2(0.5, 0.45), step: Vec2(0, -0.01), frames: 10, hand: two)
        // 검지만 편 손으로 바꿈: 두 프레임은 멈춰 기다리고, 세 번째 프레임에 스크롤이 끝나며 기준점만 잡는다.
        // 영상 x가 줄어듦 = 사용자 기준 오른쪽 (거울상 보정)
        let a = run(e, from: Vec2(0.5, 0.35), step: Vec2(-0.005, 0), frames: 8, startFrame: 10, hand: point)
        XCTAssertTrue(scrolls(a).isEmpty)
        XCTAssertFalse(e.isScrolling)
        XCTAssertEqual(moves(a).count, 5, "\(a)")
        for m in moves(a) {
            XCTAssertEqual(m.y, 0, accuracy: 1e-9)
            XCTAssertGreaterThan(m.x, 0)
        }
    }

    func testOldSettingsGetGestureDefaults() throws {
        let s = try JSONDecoder().decode(HandMouseSettings.self, from: Data(#"{"swipeEnabled": false}"#.utf8))
        XCTAssertFalse(s.swipeEnabled)
        XCTAssertTrue(s.verticalSwipeEnabled)
        XCTAssertTrue(s.scrollEnabled)
        XCTAssertTrue(s.scrollNaturalDirection)
        XCTAssertEqual(s.scrollEnterFrames, 3)
        var changed = s
        changed.scrollSpeed = 1234
        changed.scrollHorizontalEnabled = false
        changed.verticalSwipeMinDistance = 0.2
        let data = try JSONEncoder().encode(changed)
        XCTAssertEqual(try JSONDecoder().decode(HandMouseSettings.self, from: data), changed)
    }
}
