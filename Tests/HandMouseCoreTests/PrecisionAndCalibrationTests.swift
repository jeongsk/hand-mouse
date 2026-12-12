import XCTest
@testable import HandMouseCore

extension TestHands {
    /// 검지만 펴고 엄지를 손바닥 안쪽으로 깊이 접은 손 (정밀 모드 손).
    static func pointingThumbTucked(center c: Vec2, confidence: Double = 0.9) -> HandPose {
        var p = pointing(center: c, confidence: confidence)
        p[.thumbIP] = PoseJoint(Vec2(c.x - 0.01, c.y + 0.01), confidence: confidence)
        p[.thumbTip] = PoseJoint(Vec2(c.x + 0.02, c.y - 0.01), confidence: confidence)
        return p
    }

    /// 검지만 펴고 엄지를 옆으로 벌린 손.
    static func pointingThumbOut(center c: Vec2, confidence: Double = 0.9) -> HandPose {
        var p = pointing(center: c, confidence: confidence)
        let open = pose(center: c, open: true, confidence: confidence)
        p[.thumbIP] = open[.thumbIP]
        p[.thumbTip] = open[.thumbTip]
        return p
    }
}

final class PrecisionTrackerTests: XCTestCase {
    private let c = Vec2(0.5, 0.4)

    func testThumbSpreadSeparatesTuckedNormalAndOpenThumb() throws {
        let tucked = try XCTUnwrap(TestHands.pointingThumbTucked(center: c).thumbSpread(minConfidence: 0.3))
        let normal = try XCTUnwrap(TestHands.pointing(center: c).thumbSpread(minConfidence: 0.3))
        let out = try XCTUnwrap(TestHands.pointingThumbOut(center: c).thumbSpread(minConfidence: 0.3))
        XCTAssertLessThan(tucked, 0.6)
        XCTAssertGreaterThan(normal, 0.75)
        XCTAssertGreaterThan(out, 1.2)
        var hidden = TestHands.pointing(center: c)
        hidden.joints[.thumbTip] = nil
        XCTAssertNil(hidden.thumbSpread(minConfidence: 0.3))
    }

    func testFoldingThumbChangesNothingAboutPointingShape() {
        let shape = TestHands.pointingThumbTucked(center: c).shape(minConfidence: 0.3, extensionRatio: 1.15, foldRatio: 1.0)
        XCTAssertEqual(shape, .pointing)
    }

    func testEntersAfterFramesAndHysteresisPreventsFlicker() {
        var t = PrecisionTracker()
        var time = 0.0
        func step(_ spread: Double?) -> Double {
            time += 1.0 / 30
            return t.process(spread: spread, time: time)
        }
        XCTAssertEqual(step(0.9), 1)
        _ = step(0.3)
        XCTAssertFalse(t.isActive, "한 프레임만으로는 켜지지 않는다")
        _ = step(0.3)
        XCTAssertTrue(t.isActive)
        // 두 기준 사이 값은 상태를 바꾸지 않는다.
        for _ in 0..<10 { _ = step(0.68) }
        XCTAssertTrue(t.isActive)
        _ = step(0.9)
        XCTAssertTrue(t.isActive, "한 프레임만으로는 꺼지지 않는다")
        _ = step(0.9)
        XCTAssertFalse(t.isActive)
    }

    func testSingleFrameDipDoesNotEnter() {
        var t = PrecisionTracker()
        var time = 0.0
        for spread in [0.9, 0.3, 0.9, 0.3, 0.9, 0.3, 0.9] {
            time += 1.0 / 30
            _ = t.process(spread: spread, time: time)
            XCTAssertFalse(t.isActive)
        }
    }

    func testFactorRampsSmoothlyToTarget() {
        var t = PrecisionTracker()
        var time = 0.0
        var factors: [Double] = []
        _ = t.process(spread: 0.9, time: time)
        for _ in 0..<30 {
            time += 1.0 / 30
            factors.append(t.process(spread: 0.3, time: time))
        }
        // 갑자기 0.3으로 떨어지지 않고 줄어들다가 목표에 닿는다.
        XCTAssertGreaterThan(factors[1], 0.5)
        for i in 1..<factors.count {
            XCTAssertLessThanOrEqual(factors[i], factors[i - 1] + 1e-12)
        }
        XCTAssertEqual(factors.last!, 0.3, accuracy: 0.01)
        // 다시 펴면 평소 속도로 돌아간다.
        for _ in 0..<30 {
            time += 1.0 / 30
            _ = t.process(spread: 0.9, time: time)
        }
        XCTAssertEqual(t.factor, 1, accuracy: 0.01)
    }

    func testDisabledAlwaysReturnsOne() {
        var config = PrecisionTracker.Config()
        config.enabled = false
        var t = PrecisionTracker(config: config)
        for i in 0..<10 {
            XCTAssertEqual(t.process(spread: 0.1, time: Double(i) / 30), 1)
        }
        XCTAssertFalse(t.isActive)
    }

    func testUnseenThumbCountsAsFoldedOnlyWhenConfigured() {
        var t = PrecisionTracker()
        for i in 0..<5 { _ = t.process(spread: nil, time: Double(i) / 30) }
        XCTAssertFalse(t.isActive)
        var config = PrecisionTracker.Config()
        config.unseenThumbIsFolded = true
        var u = PrecisionTracker(config: config)
        for i in 0..<5 { _ = u.process(spread: nil, time: Double(i) / 30) }
        XCTAssertTrue(u.isActive)
    }
}

final class PrecisionEngineTests: XCTestCase {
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

    /// 손을 천천히 옮기며 커서 이동을 모은다.
    private func run(_ e: HandMouseEngine, frames: Int, startFrame: Int = 0, hand: (Vec2) -> HandPose) -> Vec2 {
        var total = Vec2.zero
        for i in 0..<frames {
            let pose = hand(Vec2(0.6 - 0.003 * Double(startFrame + i), 0.4))
            let sample = HandSample(point: pose[.indexTip]!.point, confidence: 0.9, pose: pose)
            for action in e.handleHandSample(sample, time: Double(startFrame + i) / fps, screenWidth: screenWidth) {
                if case .move(let v) = action { total += v }
            }
        }
        return total
    }

    func testTuckedThumbSlowsCursorButKeepsPointing() {
        let normal = run(engine(), frames: 30, hand: { TestHands.pointing(center: $0) })
        let e = engine()
        let precise = run(e, frames: 30, hand: { TestHands.pointingThumbTucked(center: $0) })
        XCTAssertGreaterThan(normal.x, 0)
        XCTAssertGreaterThan(precise.x, 0)
        XCTAssertLessThan(precise.x, normal.x * 0.45)
        XCTAssertEqual(e.readout.shape, .pointing)
        XCTAssertEqual(e.readout.mode, .precisionPointer)
        XCTAssertTrue(e.readout.precision)
        XCTAssertTrue(e.isPrecise)
    }

    func testNormalPointingIsNotPrecise() {
        let e = engine()
        _ = run(e, frames: 20, hand: { TestHands.pointing(center: $0) })
        XCTAssertEqual(e.readout.mode, .pointer)
        XCTAssertFalse(e.readout.precision)
    }

    func testPrecisionCanBeTurnedOff() {
        let normal = run(engine(), frames: 30, hand: { TestHands.pointing(center: $0) })
        let e = engine { $0.precisionEnabled = false }
        let off = run(e, frames: 30, hand: { TestHands.pointingThumbTucked(center: $0) })
        XCTAssertEqual(off.x, normal.x, accuracy: 1e-6)
        XCTAssertEqual(e.readout.mode, .pointer)
    }

    func testOtherShapeEndsPrecision() {
        let e = engine()
        _ = run(e, frames: 20, hand: { TestHands.pointingThumbTucked(center: $0) })
        XCTAssertTrue(e.readout.precision)
        _ = run(e, frames: 10, startFrame: 20, hand: { TestHands.pose(center: $0, open: false) })
        XCTAssertFalse(e.readout.precision)
        XCTAssertFalse(e.isPrecise)
        // 다시 엄지를 편 검지로 돌아오면 평소 속도다.
        _ = run(e, frames: 10, startFrame: 30, hand: { TestHands.pointing(center: $0) })
        XCTAssertEqual(e.readout.mode, .pointer)
    }

    func testReleasingClutchEndsPrecision() {
        let e = engine()
        _ = run(e, frames: 20, hand: { TestHands.pointingThumbTucked(center: $0) })
        XCTAssertTrue(e.isPrecise)
        _ = e.handleModifiers(.none)
        XCTAssertFalse(e.isPrecise)
        XCTAssertFalse(e.readout.precision)
    }
}

final class CalibrationTests: XCTestCase {
    private let now = 1_800_000_000.0

    /// 단계마다 손 모양을 만들어 기록한다. range 단계는 손을 rangeX × rangeY 만큼 훑는다.
    private func recording(
        rangeX: Double = 0.3,
        rangeY: Double = 0.12,
        steps: [CalibrationStep] = CalibrationStep.allCases,
        foldedThumb: (Vec2) -> HandPose = { TestHands.pointingThumbTucked(center: $0) }
    ) -> CalibrationRecording {
        var r = CalibrationRecording()
        let n = 40
        for step in steps {
            for i in 0..<n {
                let t = Double(i) / Double(n - 1)
                var c = Vec2(0.5 + 0.005 * sin(Double(i)), 0.4)
                if step == .range {
                    // 좌우로 두 번, 위아래로 한 번 오간다.
                    c = Vec2(0.5 + rangeX / 2 * sin(t * 4 * .pi), 0.4 + rangeY / 2 * sin(t * 2 * .pi + 0.3))
                }
                let pose: HandPose
                switch step {
                case .point, .range: pose = TestHands.pointing(center: c)
                case .thumbFolded: pose = foldedThumb(c)
                case .openPalm: pose = TestHands.pose(center: c, open: true)
                case .twoFinger: pose = TestHands.twoFingers(center: c)
                case .fist: pose = TestHands.pose(center: c, open: false)
                }
                let point = pose[.indexTip]?.point ?? c
                r.add(HandSample(point: point, confidence: 0.9, pose: pose), to: step)
            }
        }
        return r
    }

    func testFullRecordingCalibratesEverything() {
        let base = HandMouseSettings()
        let result = Calibrator.calibrate(recording(), base: base, screenAspect: 1512.0 / 982.0, now: now)
        XCTAssertTrue(result.pointerCalibrated)
        XCTAssertTrue(result.shapesCalibrated)
        XCTAssertTrue(result.precisionCalibrated)
        XCTAssertEqual(result.settings.calibratedAt, now)
        XCTAssertFalse(result.notes.isEmpty)

        // 정밀 모드 기준은 접은 엄지(약 0.3)와 평소 엄지(약 0.77) 사이에 놓인다.
        let s = result.settings
        XCTAssertGreaterThan(s.precisionEnterSpread, 0.35)
        XCTAssertLessThan(s.precisionExitSpread, 0.75)
        XCTAssertGreaterThan(s.precisionExitSpread, s.precisionEnterSpread)
        XCTAssertFalse(s.precisionThumbUnseenIsFolded)

        // 손 모양 기준은 편 손가락(약 1.3)과 접은 손가락(약 0.72) 사이에 놓이고, 기록한 손 모양을 모두 맞힌다.
        XCTAssertGreaterThan(s.openPalmExtensionRatio, s.scrollFoldRatio)
        XCTAssertLessThan(s.openPalmExtensionRatio, 1.3)
        XCTAssertGreaterThan(s.scrollFoldRatio, 0.72)
        XCTAssertEqual(result.shapeAccuracyAfter ?? 0, 1, accuracy: 1e-9)

        // 위아래로 좁게 움직였으니 위아래 감도가 올라간다.
        XCTAssertGreaterThan(s.verticalGain, 1.2)

        // 보정한 설정으로도 정밀 모드 손과 평소 손이 구분된다.
        var t = PrecisionTracker(config: s.precisionConfig)
        let c = Vec2(0.5, 0.4)
        for i in 0..<5 { _ = t.process(spread: TestHands.pointingThumbTucked(center: c).thumbSpread(minConfidence: 0.3), time: Double(i) / 30) }
        XCTAssertTrue(t.isActive)
        for i in 5..<10 { _ = t.process(spread: TestHands.pointing(center: c).thumbSpread(minConfidence: 0.3), time: Double(i) / 30) }
        XCTAssertFalse(t.isActive)
    }

    func testNarrowRangeSpeedsUpAndWideRangeSlowsDown() {
        let narrow = Calibrator.calibrate(recording(rangeX: 0.12), base: HandMouseSettings(), now: now).settings
        let wide = Calibrator.calibrate(recording(rangeX: 0.55), base: HandMouseSettings(), now: now).settings
        XCTAssertGreaterThan(narrow.speed, 1.5)
        XCTAssertLessThan(wide.speed, 0.6)
        XCTAssertLessThan(narrow.accelHighSpeed, HandMouseSettings.default.accelHighSpeed)
        XCTAssertGreaterThan(wide.accelHighSpeed, HandMouseSettings.default.accelHighSpeed)
    }

    func testCalibrationKeepsOtherSettings() {
        var base = HandMouseSettings()
        base.guideScale = 1.4
        base.scrollSpeed = 1234
        base.precisionFactor = 0.2
        let s = Calibrator.calibrate(recording(), base: base, now: now).settings
        XCTAssertEqual(s.guideScale, 1.4)
        XCTAssertEqual(s.scrollSpeed, 1234)
        XCTAssertEqual(s.precisionFactor, 0.2)
    }

    func testEmptyRecordingChangesNothing() {
        let base = HandMouseSettings()
        let result = Calibrator.calibrate(CalibrationRecording(), base: base, now: now)
        XCTAssertFalse(result.changedAnything)
        XCTAssertEqual(result.settings, base)
        XCTAssertFalse(result.notes.isEmpty)
    }

    func testStandingStillDoesNotChangeSpeed() {
        let result = Calibrator.calibrate(recording(rangeX: 0.01, rangeY: 0.01), base: HandMouseSettings(), now: now)
        XCTAssertFalse(result.pointerCalibrated)
        XCTAssertEqual(result.settings.speed, HandMouseSettings.default.speed)
    }

    func testHiddenFoldedThumbIsLearned() {
        let r = recording(foldedThumb: { c in
            var p = TestHands.pointing(center: c)
            p.joints[.thumbTip] = nil
            return p
        })
        let result = Calibrator.calibrate(r, base: HandMouseSettings(), now: now)
        XCTAssertTrue(result.precisionCalibrated)
        XCTAssertTrue(result.settings.precisionThumbUnseenIsFolded)
    }

    func testIndistinctThumbLeavesPrecisionAlone() {
        let result = Calibrator.calibrate(recording(foldedThumb: { TestHands.pointing(center: $0) }), base: HandMouseSettings(), now: now)
        XCTAssertFalse(result.precisionCalibrated)
        XCTAssertEqual(result.settings.precisionEnterSpread, HandMouseSettings.default.precisionEnterSpread)
    }

    func testResettingCalibrationRestoresOnlyCalibratedValues() {
        var base = HandMouseSettings()
        base.guideScale = 1.3
        let calibrated = Calibrator.calibrate(recording(rangeX: 0.12), base: base, now: now).settings
        XCTAssertNotEqual(calibrated.speed, HandMouseSettings.default.speed)
        let reset = calibrated.resettingCalibration()
        XCTAssertEqual(reset.speed, HandMouseSettings.default.speed)
        XCTAssertEqual(reset.verticalGain, HandMouseSettings.default.verticalGain)
        XCTAssertEqual(reset.precisionEnterSpread, HandMouseSettings.default.precisionEnterSpread)
        XCTAssertEqual(reset.openPalmExtensionRatio, HandMouseSettings.default.openPalmExtensionRatio)
        XCTAssertEqual(reset.calibratedAt, 0)
        XCTAssertEqual(reset.guideScale, 1.3)
    }

    func testPercentile() {
        XCTAssertEqual(Calibrator.percentile([], 0.5), 0)
        XCTAssertEqual(Calibrator.percentile([3, 1, 2], 0.5), 2)
        XCTAssertEqual(Calibrator.percentile([0, 10], 0.25), 2.5, accuracy: 1e-9)
        XCTAssertEqual(Calibrator.percentile([0, 10], 1), 10)
    }
}

final class PrecisionSettingsTests: XCTestCase {
    func testOldSavedSettingsGetNewDefaults() throws {
        let s = try JSONDecoder().decode(HandMouseSettings.self, from: Data(#"{"speed": 2.0}"#.utf8))
        XCTAssertEqual(s.speed, 2.0)
        XCTAssertTrue(s.precisionEnabled)
        XCTAssertEqual(s.precisionFactor, 0.3)
        XCTAssertEqual(s.verticalGain, 1.0)
        XCTAssertEqual(s.calibratedAt, 0)
    }

    func testNewSettingsRoundTrip() throws {
        var s = HandMouseSettings()
        s.precisionEnabled = false
        s.precisionFactor = 0.45
        s.precisionEnterSpread = 0.5
        s.precisionExitSpread = 0.9
        s.precisionThumbUnseenIsFolded = true
        s.verticalGain = 1.6
        s.calibratedAt = 123
        let data = try JSONEncoder().encode(s)
        XCTAssertEqual(try JSONDecoder().decode(HandMouseSettings.self, from: data), s)
    }

    func testVerticalGainScalesOnlyVerticalMovement() {
        var s = HandMouseSettings()
        s.minCutoff = 10_000
        s.beta = 0
        s.deadzone = 0
        var plain = PointerMapper(settings: s)
        s.verticalGain = 2
        var tall = PointerMapper(settings: s)
        _ = plain.process(point: Vec2(0.5, 0.3), time: 0, screenWidth: 1512)
        _ = tall.process(point: Vec2(0.5, 0.3), time: 0, screenWidth: 1512)
        let a = plain.process(point: Vec2(0.49, 0.31), time: 1.0 / 30, screenWidth: 1512)!
        let b = tall.process(point: Vec2(0.49, 0.31), time: 1.0 / 30, screenWidth: 1512)!
        XCTAssertEqual(b.x, a.x, accuracy: 1e-9)
        XCTAssertEqual(b.y, a.y * 2, accuracy: 1e-9)
    }
}
