import XCTest
@testable import HandMouseCore

/// 실제 맥 앞면 카메라에서 제스처가 안 잡히던 경우들.
/// 손을 키보드 가까이 낮게 들면 손가락이 카메라 쪽을 향해 짧게 찍히고, 빠르게 넘기면 프레임이 흐려지며,
/// 접은 손가락은 가려져 신뢰도가 낮게 나온다.
extension TestHands {
    /// 손을 낮게 든 손바닥: 손바닥(손목~뿌리)은 길게, 손가락은 카메라 쪽을 향해 아주 짧게 찍힌다.
    /// 손가락 자체는 곧다. 예전 판단(손목~끝 / 손목~둘째 마디 ≥ 1.15)으로는 편 손가락이 아니었다.
    static func foreshortenedPalm(center c: Vec2, foldedFingers: Set<Finger> = []) -> HandPose {
        var p = HandPose()
        let mcpY = c.y - 0.02
        p[.wrist] = PoseJoint(Vec2(c.x, mcpY + 0.08))
        let xs: [Double] = [-0.03, -0.01, 0.01, 0.03]
        for (i, finger) in Finger.allCases.enumerated() {
            let x = c.x + xs[i]
            p[finger.mcp] = PoseJoint(Vec2(x, mcpY))
            if foldedFingers.contains(finger) {
                p[finger.pip] = PoseJoint(Vec2(x, mcpY - 0.012))
                p[finger.dip] = PoseJoint(Vec2(x, mcpY - 0.004))
                p[finger.tip] = PoseJoint(Vec2(x, mcpY + 0.006))
            } else {
                p[finger.pip] = PoseJoint(Vec2(x, mcpY - 0.010))
                p[finger.dip] = PoseJoint(Vec2(x, mcpY - 0.016))
                p[finger.tip] = PoseJoint(Vec2(x, mcpY - 0.022))
            }
        }
        // 편하게 둔 엄지: 검지 옆에 살짝 벌어져 있다.
        p[.thumbCMC] = PoseJoint(Vec2(c.x - 0.035, mcpY + 0.06))
        p[.thumbMP] = PoseJoint(Vec2(c.x - 0.05, mcpY + 0.04))
        p[.thumbIP] = PoseJoint(Vec2(c.x - 0.058, mcpY + 0.025))
        p[.thumbTip] = PoseJoint(Vec2(c.x - 0.062, mcpY + 0.012))
        return p
    }
}

final class ForeshortenedHandTests: XCTestCase {
    private let c = Vec2(0.5, 0.4)

    func testOldWristRatioMissesForeshortenedFingers() {
        // 예전 판단만으로는 편 손가락이 아니었음을 확인해 둔다.
        let p = TestHands.foreshortenedPalm(center: c)
        let ratio = p.extensionRatio(.middle, minConfidence: 0.3)!
        XCTAssertLessThan(ratio, 1.15)
    }

    func testForeshortenedStraightFingersAreExtended() {
        let p = TestHands.foreshortenedPalm(center: c)
        for finger in Finger.allCases {
            XCTAssertEqual(p.fingerState(finger, minConfidence: 0.3, extensionRatio: 1.15), .extended, "\(finger)")
        }
    }

    func testForeshortenedOpenPalmWithRelaxedThumbIsOpenPalm() {
        let p = TestHands.foreshortenedPalm(center: c)
        XCTAssertTrue(p.isOpenPalm(minConfidence: 0.3, extensionRatio: 1.15))
        XCTAssertEqual(p.shape(minConfidence: 0.3, extensionRatio: 1.15, foldRatio: 1.0), .openPalm)
    }

    func testForeshortenedTwoFingersIsScrollPose() {
        let p = TestHands.foreshortenedPalm(center: c, foldedFingers: [.ring, .little])
        XCTAssertEqual(p.fingerState(.ring, minConfidence: 0.3, extensionRatio: 1.15), .folded)
        XCTAssertTrue(p.isTwoFingerPose(minConfidence: 0.3, extensionRatio: 1.15, foldRatio: 1.0))
        XCTAssertFalse(p.isOpenPalm(minConfidence: 0.3, extensionRatio: 1.15))
        XCTAssertEqual(p.shape(minConfidence: 0.3, extensionRatio: 1.15, foldRatio: 1.0), .twoFinger)
    }

    func testForeshortenedFistIsFist() {
        let p = TestHands.foreshortenedPalm(center: c, foldedFingers: Set(Finger.allCases))
        XCTAssertFalse(p.isOpenPalm(minConfidence: 0.3, extensionRatio: 1.15))
        XCTAssertFalse(p.isTwoFingerPose(minConfidence: 0.3, extensionRatio: 1.15, foldRatio: 1.0))
        XCTAssertEqual(p.shape(minConfidence: 0.3, extensionRatio: 1.15, foldRatio: 1.0), .fist)
    }

    func testShapesOfStandardFixtures() {
        let shape = { (p: HandPose) in p.shape(minConfidence: 0.3, extensionRatio: 1.15, foldRatio: 1.0) }
        XCTAssertEqual(shape(TestHands.pose(center: c, open: true)), .openPalm)
        XCTAssertEqual(shape(TestHands.pose(center: c, open: false)), .fist)
        XCTAssertEqual(shape(TestHands.twoFingers(center: c)), .twoFinger)
        XCTAssertEqual(shape(TestHands.pointing(center: c)), .pointing)
        XCTAssertEqual(shape(HandPose()), HandShape.none)
    }
}

final class EngineReliabilityTests: XCTestCase {
    private let fps = 30.0
    private let screenWidth = 1512.0

    private func engine(engaged: Bool = true) -> HandMouseEngine {
        var s = HandMouseSettings()
        s.minCutoff = 10_000
        s.beta = 0
        s.deadzone = 0
        let e = HandMouseEngine(settings: s)
        if engaged { _ = e.handleModifiers(.pressing(.leftOption)) }
        return e
    }

    private func sample(_ pose: HandPose) -> HandSample {
        HandSample(point: pose[.indexTip]!.point, confidence: 0.9, pose: pose)
    }

    func testForeshortenedPalmSwipeSwitchesSpace() {
        let e = engine()
        var actions: [MouseAction] = []
        for i in 0..<12 {
            let pose = TestHands.foreshortenedPalm(center: Vec2(0.6 - 0.02 * Double(i), 0.4))
            actions += e.handleHandSample(sample(pose), time: Double(i) / fps, screenWidth: screenWidth)
        }
        XCTAssertTrue(actions.contains(.switchSpace(.left)), "\(actions)")
        XCTAssertEqual(e.readout.lastEvent, .spaceLeft)
    }

    func testBlurryFramesDuringSwipeDoNotCancelIt() {
        let e = engine()
        var actions: [MouseAction] = []
        for i in 0..<12 {
            let s: HandSample?
            if i % 4 == 3 {
                s = nil // 빠르게 넘겨 흐려진 프레임: 손을 못 찾음
            } else {
                s = sample(TestHands.pose(center: Vec2(0.6 - 0.02 * Double(i), 0.4), open: true))
            }
            actions += e.handleHandSample(s, time: Double(i) / fps, screenWidth: screenWidth)
        }
        XCTAssertTrue(actions.contains(.switchSpace(.left)), "\(actions)")
    }

    func testLongHandLossStillResetsGestures() {
        let e = engine()
        var actions: [MouseAction] = []
        for i in 0..<3 {
            actions += e.handleHandSample(sample(TestHands.pose(center: Vec2(0.6 - 0.02 * Double(i), 0.4), open: true)), time: Double(i) / fps, screenWidth: screenWidth)
        }
        // 0.5초 동안 손이 없다
        for i in 3..<18 {
            actions += e.handleHandSample(nil, time: Double(i) / fps, screenWidth: screenWidth)
        }
        for i in 18..<21 {
            actions += e.handleHandSample(sample(TestHands.pose(center: Vec2(0.6 - 0.02 * Double(i - 15), 0.4), open: true)), time: Double(i) / fps, screenWidth: screenWidth)
        }
        XCTAssertFalse(actions.contains(.switchSpace(.left)), "\(actions)")
        XCTAssertFalse(actions.contains(.switchSpace(.right)), "\(actions)")
    }

    func testScrollWorksWhenFoldedFingersAreHidden() {
        let e = engine()
        var actions: [MouseAction] = []
        for i in 0..<15 {
            var pose = TestHands.twoFingers(center: Vec2(0.5, 0.3 + 0.01 * Double(i)))
            // 접은 약지·새끼 끝이 가려 신뢰도가 낮다.
            for j in [HandPoseJoint.ringTip, .littleTip, .littlePIP] {
                pose[j] = PoseJoint(pose[j]!.point, confidence: 0.1)
            }
            actions += e.handleHandSample(sample(pose), time: Double(i) / fps, screenWidth: screenWidth)
        }
        let scrolls = actions.filter { if case .scroll = $0 { return true } else { return false } }
        XCTAssertFalse(scrolls.isEmpty, "\(actions)")
        XCTAssertEqual(e.readout.shape, .twoFinger)
        XCTAssertEqual(e.readout.mode, .scrolling)
    }

    func testReadoutFollowsTheHand() {
        let e = engine()
        let pose = TestHands.pose(center: Vec2(0.5, 0.4), open: true)
        _ = e.handleHandSample(sample(pose), time: 0, screenWidth: screenWidth)
        XCTAssertTrue(e.readout.engaged)
        XCTAssertEqual(e.readout.shape, .openPalm)
        XCTAssertEqual(e.readout.fingers[.index], .extended)
        XCTAssertEqual(e.readout.thumbOut, true)
        XCTAssertEqual(e.readout.mode, .pointer)
        XCTAssertNotNil(e.readout.pose)

        _ = e.handleHandSample(nil, time: 1 / fps, screenWidth: screenWidth)
        XCTAssertEqual(e.readout.mode, .searching)
        XCTAssertEqual(e.readout.shape, HandShape.none)
        XCTAssertNil(e.readout.pose)
    }

    func testReadoutWhenNotEngaged() {
        let e = engine(engaged: false)
        _ = e.handleHandSample(sample(TestHands.pose(center: Vec2(0.5, 0.4), open: true)), time: 0, screenWidth: screenWidth)
        XCTAssertFalse(e.readout.engaged)
        XCTAssertEqual(e.readout.mode, .off)
    }

    func testRecentEventFadesOut() {
        var r = HandReadout()
        r.lastEvent = .back
        r.lastEventTime = 1.0
        r.time = 1.5
        XCTAssertEqual(r.recentEvent(within: 1.0), .back)
        r.time = 2.5
        XCTAssertNil(r.recentEvent(within: 1.0))
    }
}

final class GuideSettingsTests: XCTestCase {
    func testGuideDefaults() {
        let s = HandMouseSettings.default
        XCTAssertTrue(s.guideEnabled)
        XCTAssertEqual(s.guidePosition, .bottomRight)
        XCTAssertEqual(s.guideScale, 1.0)
    }

    func testGuideSettingsRoundTrip() throws {
        var changed = HandMouseSettings.default
        changed.guideEnabled = false
        changed.guidePosition = .nearCursor
        changed.guideScale = 1.4
        let data = try JSONEncoder().encode(changed)
        XCTAssertEqual(try JSONDecoder().decode(HandMouseSettings.self, from: data), changed)
    }

    func testOldSettingsFileGetsGuideDefaults() throws {
        let s = try JSONDecoder().decode(HandMouseSettings.self, from: Data(#"{"speed": 2.0}"#.utf8))
        XCTAssertTrue(s.guideEnabled)
        XCTAssertEqual(s.guidePosition, .bottomRight)
    }
}
