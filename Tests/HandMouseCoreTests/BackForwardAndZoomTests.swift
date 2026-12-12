import XCTest
@testable import HandMouseCore

extension TestHands {
    /// 확대·축소 손 모양: 중지·약지·새끼는 펴고, 검지는 굽혀 엄지 쪽으로 모은 손.
    /// gap은 엄지 끝과 검지 끝 사이 거리를 손바닥 폭(0.06)으로 나눈 값이다.
    static func zoomHand(center c: Vec2, gap: Double, confidence: Double = 0.9) -> HandPose {
        var p = pose(center: c, open: true, confidence: confidence)
        let mcpY = c.y - 0.025
        // 검지 끝을 손바닥 쪽으로 굽힌다 (손목~끝 / 손목~둘째 마디 비율 약 0.8).
        let indexTip = Vec2(c.x - 0.03, mcpY - 0.005)
        p[.indexTip] = PoseJoint(indexTip, confidence: confidence)
        p[.thumbTip] = PoseJoint(Vec2(indexTip.x - gap * 0.06, indexTip.y), confidence: confidence)
        return p
    }
}

final class ZoomHandShapeTests: XCTestCase {
    private let c = Vec2(0.5, 0.4)

    private func isStart(_ p: HandPose) -> Bool {
        p.isZoomStartPose(minConfidence: 0.3, extensionRatio: 1.15)
    }

    func testZoomHandIsStartPoseAndNothingElse() {
        let p = TestHands.zoomHand(center: c, gap: 0.2)
        XCTAssertTrue(isStart(p))
        XCTAssertTrue(p.hasThreeFingersUp(minConfidence: 0.3, extensionRatio: 1.15))
        XCTAssertFalse(p.isOpenPalm(minConfidence: 0.3, extensionRatio: 1.15))
        XCTAssertFalse(p.isTwoFingerPose(minConfidence: 0.3, extensionRatio: 1.15, foldRatio: 1.0))
    }

    func testOtherShapesAreNotZoomStart() {
        XCTAssertFalse(isStart(TestHands.pose(center: c, open: true)), "편 손바닥 (검지를 폈다)")
        XCTAssertFalse(isStart(TestHands.pose(center: c, open: false)), "주먹")
        XCTAssertFalse(isStart(TestHands.pointing(center: c)), "검지만 편 손")
        XCTAssertFalse(isStart(TestHands.twoFingers(center: c)), "검지·중지만 편 손")
    }

    func testPinchRatioIsGapOverPalmWidth() {
        let r = TestHands.zoomHand(center: c, gap: 0.8).pinchRatio(minConfidence: 0.3)
        XCTAssertEqual(r ?? -1, 0.8, accuracy: 1e-9)
    }

    func testMissingThumbIsNotZoomStart() {
        var p = TestHands.zoomHand(center: c, gap: 0.2)
        p.joints[.thumbTip] = nil
        XCTAssertNil(p.pinchRatio(minConfidence: 0.3))
        XCTAssertFalse(isStart(p))
    }
}

final class PinchZoomTrackerTests: XCTestCase {
    private let fps = 30.0

    /// 필터 지연 없이 규칙만 보는 설정.
    private func tracker(_ configure: (inout PinchZoomTracker.Config) -> Void = { _ in }) -> PinchZoomTracker {
        var c = PinchZoomTracker.Config()
        c.minCutoff = 10_000
        c.beta = 0
        configure(&c)
        return PinchZoomTracker(config: c)
    }

    /// 확대·축소 모드에 들어가 있는 판단기 (기준 간격 0.3, 시각 0~3프레임).
    private func entered(_ configure: (inout PinchZoomTracker.Config) -> Void = { _ in }) -> PinchZoomTracker {
        var t = tracker(configure)
        for i in 0..<t.config.enterFrames {
            _ = t.process(ratio: 0.3, isStartPose: true, isHoldPose: true, time: Double(i) / fps)
        }
        XCTAssertTrue(t.isActive)
        return t
    }

    private func feed(_ t: inout PinchZoomTracker, ratios: [Double], startFrame: Int, hold: Bool = true) -> [ZoomStep] {
        ratios.enumerated().map { i, r in
            t.process(ratio: r, isStartPose: false, isHoldPose: hold, time: Double(startFrame + i) / fps)
        }
    }

    private func directions(_ steps: [ZoomStep]) -> [ZoomDirection] {
        steps.compactMap { if case .zooming(let d) = $0 { return d } else { return nil } }
    }

    func testEntersAfterEnterFrames() {
        var t = tracker()
        let steps = (0..<5).map { i in
            t.process(ratio: 0.3, isStartPose: true, isHoldPose: true, time: Double(i) / fps)
        }
        XCTAssertEqual(steps, [.inactive, .inactive, .inactive, .began, .zooming(nil)])
    }

    func testBrokenStartPoseRestartsCount() {
        var t = tracker()
        _ = t.process(ratio: 0.3, isStartPose: true, isHoldPose: true, time: 0)
        _ = t.process(ratio: 0.3, isStartPose: true, isHoldPose: true, time: 1 / fps)
        _ = t.process(ratio: 0.3, isStartPose: false, isHoldPose: true, time: 2 / fps)
        _ = t.process(ratio: 0.3, isStartPose: true, isHoldPose: true, time: 3 / fps)
        XCTAssertFalse(t.isActive)
    }

    func testSpreadZoomsInOneStepAtATime() {
        var t = entered()
        // 0.3 → 1.1 로 천천히 벌린 뒤 멈춤: 0.8 / 0.35 = 두 칸
        let ratios = (1...16).map { 0.3 + 0.05 * Double($0) } + Array(repeating: 1.1, count: 10)
        let d = directions(feed(&t, ratios: ratios, startFrame: 4))
        XCTAssertEqual(d, [.zoomIn, .zoomIn])
    }

    func testPinchZoomsOut() {
        var t = entered()
        // 크게 벌렸다가 처음보다 조금 더 오므리면: 들어간 만큼 나온다
        let spread = (1...16).map { 0.3 + 0.05 * Double($0) } + Array(repeating: 1.1, count: 4)
        let pinch = (1...18).map { 1.1 - 0.05 * Double($0) } + Array(repeating: 0.2, count: 10)
        let dIn = directions(feed(&t, ratios: spread, startFrame: 4))
        let dOut = directions(feed(&t, ratios: pinch, startFrame: 24))
        XCTAssertEqual(dIn, [.zoomIn, .zoomIn])
        XCTAssertEqual(dOut, [.zoomOut, .zoomOut])
        XCTAssertTrue(t.isActive)
    }

    func testJitterDoesNothing() {
        var t = entered()
        let ratios = (0..<40).map { 0.3 + ($0 % 2 == 0 ? 0.15 : -0.15) }
        XCTAssertTrue(directions(feed(&t, ratios: ratios, startFrame: 4)).isEmpty)
    }

    func testWobbleAtStepBoundaryDoesNotFlipFlop() {
        var t = entered()
        // 한 칸 넘긴 뒤 경계(0.65) 근처에서 흔들려도 축소가 나가지 않는다 (반대로 가려면 한 칸을 다시 움직여야 한다).
        let ratios = [0.66] + (0..<30).map { 0.65 + ($0 % 2 == 0 ? 0.04 : -0.04) }
        XCTAssertEqual(directions(feed(&t, ratios: ratios, startFrame: 4)), [.zoomIn])
    }

    func testMinIntervalLimitsRate() {
        var t = entered()
        // 한 번에 크게 벌려도 쉬는 시간(0.15초 = 4.5프레임)마다 한 칸씩만 보낸다.
        let steps = feed(&t, ratios: Array(repeating: 2.0, count: 12), startFrame: 4)
        let fired = steps.enumerated().compactMap { i, s -> Int? in
            if case .zooming(.some) = s { return i } else { return nil }
        }
        XCTAssertEqual(fired.count, 3, "\(steps)")
        for (a, b) in zip(fired, fired.dropFirst()) {
            XCTAssertGreaterThanOrEqual(Double(b - a) / fps, 0.15 - 1e-9)
        }
    }

    func testEndsAfterExitFrames() {
        var t = entered()
        let steps = feed(&t, ratios: [0.3, 0.3, 0.3], startFrame: 4, hold: false)
        XCTAssertEqual(steps, [.holding, .holding, .inactive])
        XCTAssertFalse(t.isActive)
    }

    func testBriefDropoutKeepsReference() {
        var t = entered()
        _ = feed(&t, ratios: [0.3], startFrame: 4, hold: false)
        let d = directions(feed(&t, ratios: [0.5, 0.5, 0.5], startFrame: 5))
        XCTAssertTrue(d.isEmpty)
        XCTAssertTrue(t.isActive)
    }

    func testFrameGapRebasesWithoutJump() {
        var t = entered()
        // 0.5초 동안 손을 놓쳤다가 크게 벌린 채 다시 찾으면 그 간격이 새 기준이 된다.
        let d = directions(feed(&t, ratios: [1.5, 1.5, 1.5], startFrame: 20))
        XCTAssertTrue(d.isEmpty)
    }
}

final class BackForwardAndZoomEngineTests: XCTestCase {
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

    private func run(_ e: HandMouseEngine, poses: [HandPose], startFrame: Int = 0) -> [MouseAction] {
        var actions: [MouseAction] = []
        for (i, pose) in poses.enumerated() {
            let sample = HandSample(point: pose[.indexTip]!.point, confidence: 0.9, pose: pose)
            actions += e.handleHandSample(sample, time: Double(startFrame + i) / fps, screenWidth: screenWidth)
        }
        return actions
    }

    private func path(from start: Vec2, step: Vec2, frames: Int, hand: (Vec2) -> HandPose) -> [HandPose] {
        (0..<frames).map { hand(start + step * Double($0)) }
    }

    private let two: (Vec2) -> HandPose = { TestHands.twoFingers(center: $0) }
    private let palm: (Vec2) -> HandPose = { TestHands.pose(center: $0, open: true) }
    private let point: (Vec2) -> HandPose = { TestHands.pointing(center: $0) }

    private func moves(_ a: [MouseAction]) -> [Vec2] {
        a.compactMap { if case .move(let v) = $0 { return v } else { return nil } }
    }

    private func scrolls(_ a: [MouseAction]) -> [Vec2] {
        a.compactMap { if case .scroll(let v) = $0 { return v } else { return nil } }
    }

    private func navigations(_ a: [MouseAction]) -> [NavigationDirection] {
        a.compactMap { if case .navigate(let d) = $0 { return d } else { return nil } }
    }

    private func zooms(_ a: [MouseAction]) -> [ZoomDirection] {
        a.compactMap { if case .zoom(let d) = $0 { return d } else { return nil } }
    }

    // MARK: 뒤로/앞으로

    // 영상 x가 줄어듦 = 사용자 기준 오른쪽 (거울상 보정)

    func testTwoFingerFlickRightGoesBackWithoutScrollOrCursor() {
        let e = engine()
        let a = run(e, poses: path(from: Vec2(0.6, 0.4), step: Vec2(-0.03, 0), frames: 12, hand: two))
        XCTAssertEqual(navigations(a), [.back], "\(a)")
        XCTAssertTrue(scrolls(a).isEmpty, "넘기는 동안 쌓아 둔 가로 스크롤은 버린다: \(a)")
        let m = moves(a).reduce(Vec2.zero, +)
        XCTAssertEqual(m.x, 0, accuracy: 1e-9)
        XCTAssertEqual(m.y, 0, accuracy: 1e-9)
    }

    func testTwoFingerFlickLeftGoesForward() {
        let e = engine()
        let a = run(e, poses: path(from: Vec2(0.3, 0.4), step: Vec2(0.03, 0), frames: 12, hand: two))
        XCTAssertEqual(navigations(a), [.forward])
    }

    func testReverseDirectionSetting() {
        let e = engine { $0.backForwardNaturalDirection = false }
        let a = run(e, poses: path(from: Vec2(0.6, 0.4), step: Vec2(-0.03, 0), frames: 12, hand: two))
        XCTAssertEqual(navigations(a), [.forward])
    }

    func testHandComingBackAfterFlickDoesNothing() {
        let e = engine()
        _ = run(e, poses: path(from: Vec2(0.6, 0.4), step: Vec2(-0.03, 0), frames: 8, hand: two))
        let back = run(e, poses: path(from: Vec2(0.39, 0.4), step: Vec2(0.03, 0), frames: 8, hand: two), startFrame: 8)
        XCTAssertTrue(back.isEmpty, "\(back)")
    }

    func testSlowSidewaysIsHorizontalScroll() {
        let e = engine()
        let a = run(e, poses: path(from: Vec2(0.6, 0.4), step: Vec2(-0.005, 0), frames: 30, hand: two))
        XCTAssertTrue(navigations(a).isEmpty)
        XCTAssertNotEqual(scrolls(a).reduce(Vec2.zero, +).x, 0, "\(a)")
    }

    func testFastVerticalScrollIsNotBackForward() {
        let e = engine()
        let a = run(e, poses: path(from: Vec2(0.5, 0.45), step: Vec2(0.006, -0.025), frames: 12, hand: two))
        XCTAssertTrue(navigations(a).isEmpty)
        XCTAssertFalse(scrolls(a).isEmpty)
    }

    func testShortFastMoveReleasesHeldScroll() {
        // 빠르게 옆으로 조금만 움직이고 멈추면 넘기기가 아니다. 멈춰 둔 스크롤은 잃지 않고 나중에 나간다.
        let poses = path(from: Vec2(0.6, 0.4), step: Vec2(-0.035, 0), frames: 4, hand: two)
            + Array(repeating: two(Vec2(0.495, 0.4)), count: 20)
        let on = run(engine(), poses: poses)
        let off = run(engine { $0.backForwardEnabled = false }, poses: poses)
        XCTAssertTrue(navigations(on).isEmpty, "\(on)")
        XCTAssertEqual(scrolls(on).reduce(Vec2.zero, +), scrolls(off).reduce(Vec2.zero, +))
        XCTAssertNotEqual(scrolls(on).reduce(Vec2.zero, +).x, 0)
    }

    func testBackForwardOffMeansFastSidewaysIsScroll() {
        let e = engine { $0.backForwardEnabled = false }
        let a = run(e, poses: path(from: Vec2(0.6, 0.4), step: Vec2(-0.03, 0), frames: 12, hand: two))
        XCTAssertTrue(navigations(a).isEmpty)
        XCTAssertFalse(scrolls(a).isEmpty)
    }

    func testBackForwardWorksWithScrollOff() {
        let e = engine { $0.scrollEnabled = false }
        let a = run(e, poses: path(from: Vec2(0.6, 0.4), step: Vec2(-0.03, 0), frames: 12, hand: two))
        XCTAssertEqual(navigations(a), [.back])
        let m = moves(a).reduce(Vec2.zero, +)
        XCTAssertEqual(m.x, 0, accuracy: 1e-9, "넘기는 동안 커서는 멈춰 있다: \(a)")
    }

    func testOpenPalmFlickStillSwitchesSpace() {
        let e = engine()
        let a = run(e, poses: path(from: Vec2(0.6, 0.4), step: Vec2(-0.03, 0), frames: 12, hand: palm))
        XCTAssertTrue(navigations(a).isEmpty)
        XCTAssertEqual(a.filter { if case .switchSpace = $0 { return true } else { return false } }.count, 1)
    }

    func testPointingHandFastSidewaysMovesCursor() {
        let e = engine()
        let a = run(e, poses: path(from: Vec2(0.6, 0.4), step: Vec2(-0.03, 0), frames: 12, hand: point))
        XCTAssertTrue(navigations(a).isEmpty)
        XCTAssertGreaterThan(moves(a).reduce(Vec2.zero, +).x, 0)
    }

    func testNoBackForwardWhileClutchOff() {
        let e = engine()
        _ = e.handleModifiers(.none)
        XCTAssertTrue(run(e, poses: path(from: Vec2(0.6, 0.4), step: Vec2(-0.03, 0), frames: 12, hand: two)).isEmpty)
    }

    func testNoBackForwardWhileDragging() {
        let e = engine()
        _ = e.handleModifiers(.pressing(.leftOption, .leftCommand))
        let a = run(e, poses: path(from: Vec2(0.6, 0.4), step: Vec2(-0.03, 0), frames: 12, hand: two))
        XCTAssertTrue(navigations(a).isEmpty)
    }

    // MARK: 확대·축소

    private let center = Vec2(0.5, 0.4)

    private func zoomPoses(gaps: [Double]) -> [HandPose] {
        gaps.map { TestHands.zoomHand(center: center, gap: $0) }
    }

    func testZoomIsOffByDefault() {
        XCTAssertFalse(HandMouseSettings.default.zoomEnabled)
        let e = engine()
        let gaps = Array(repeating: 0.2, count: 6) + (1...30).map { 0.2 + 0.05 * Double($0) }
        XCTAssertTrue(zooms(run(e, poses: zoomPoses(gaps: gaps))).isEmpty)
    }

    func testSpreadZoomsInAndPinchZoomsOut() {
        let e = engine { $0.zoomEnabled = true }
        let spread = Array(repeating: 0.2, count: 6) + (1...30).map { 0.2 + 0.05 * Double($0) } + Array(repeating: 1.7, count: 15)
        let a = run(e, poses: zoomPoses(gaps: spread))
        XCTAssertTrue(e.isZooming)
        XCTAssertGreaterThanOrEqual(zooms(a).count, 3, "\(a)")
        XCTAssertTrue(zooms(a).allSatisfy { $0 == .zoomIn }, "\(a)")
        XCTAssertEqual(moves(a).reduce(Vec2.zero, +), .zero, "손이 제자리라 커서도 제자리다")
        XCTAssertTrue(scrolls(a).isEmpty)

        let pinch = (1...30).map { 1.7 - 0.05 * Double($0) } + Array(repeating: 0.2, count: 15)
        let b = run(e, poses: zoomPoses(gaps: pinch), startFrame: spread.count)
        XCTAssertGreaterThanOrEqual(zooms(b).count, 3, "\(b)")
        XCTAssertTrue(zooms(b).allSatisfy { $0 == .zoomOut }, "\(b)")
    }

    func testHoldingStillDoesNotZoom() {
        let e = engine { $0.zoomEnabled = true }
        let a = run(e, poses: zoomPoses(gaps: Array(repeating: 0.4, count: 60)))
        XCTAssertTrue(e.isZooming)
        XCTAssertTrue(zooms(a).isEmpty)
    }

    func testZoomEndsWhenFingersFoldAndCursorResumes() {
        let e = engine { $0.zoomEnabled = true }
        _ = run(e, poses: zoomPoses(gaps: Array(repeating: 0.4, count: 10)))
        XCTAssertTrue(e.isZooming)
        let a = run(e, poses: path(from: Vec2(0.5, 0.4), step: Vec2(-0.005, 0), frames: 8, hand: point), startFrame: 10)
        XCTAssertFalse(e.isZooming)
        XCTAssertTrue(zooms(a).isEmpty)
        XCTAssertFalse(moves(a).isEmpty)
    }

    func testZoomOnKeepsOtherGestures() {
        let e = engine { $0.zoomEnabled = true }
        let swipe = run(e, poses: path(from: Vec2(0.6, 0.4), step: Vec2(-0.03, 0), frames: 12, hand: palm))
        XCTAssertEqual(swipe.filter { if case .switchSpace = $0 { return true } else { return false } }.count, 1)
        let scroll = run(e, poses: path(from: Vec2(0.5, 0.45), step: Vec2(0, -0.01), frames: 20, hand: two), startFrame: 60)
        XCTAssertFalse(scrolls(scroll).isEmpty)
        XCTAssertTrue(zooms(swipe + scroll).isEmpty)
    }

    func testNoZoomWhileDragging() {
        let e = engine { $0.zoomEnabled = true }
        _ = e.handleModifiers(.pressing(.leftOption, .leftCommand))
        let gaps = Array(repeating: 0.2, count: 6) + (1...30).map { 0.2 + 0.05 * Double($0) }
        XCTAssertTrue(zooms(run(e, poses: zoomPoses(gaps: gaps))).isEmpty)
        XCTAssertFalse(e.isZooming)
    }

    // MARK: 설정 저장

    func testOldSettingsGetNewDefaultsAndRoundTrip() throws {
        let s = try JSONDecoder().decode(HandMouseSettings.self, from: Data(#"{"scrollEnabled": false}"#.utf8))
        XCTAssertFalse(s.scrollEnabled)
        XCTAssertTrue(s.backForwardEnabled)
        XCTAssertTrue(s.backForwardNaturalDirection)
        XCTAssertFalse(s.zoomEnabled)
        XCTAssertEqual(s.zoomEnterFrames, 4)
        var changed = s
        changed.backForwardMinDistance = 0.2
        changed.backForwardCooldown = 1.0
        changed.zoomEnabled = true
        changed.zoomStepSize = 0.5
        let data = try JSONEncoder().encode(changed)
        XCTAssertEqual(try JSONDecoder().decode(HandMouseSettings.self, from: data), changed)
    }
}
