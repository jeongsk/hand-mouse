import XCTest
@testable import HandMouseCore

final class ObjectSwitchTests: XCTestCase {
    // 쥔 손은 [1, 0, …] 근처, 빈손은 [0, 1, …] 근처인 가짜 특징값.
    private func heldVector(_ noise: Float) -> [Float] { [1 + noise, noise, 0.2] }
    private func emptyVector(_ noise: Float) -> [Float] { [noise, 1 + noise, 0.2] }

    private func separableProfile() throws -> ObjectProfile {
        let held = (0..<6).map { heldVector(Float($0) * 0.02) }
        let empty = (0..<6).map { emptyVector(Float($0) * 0.02) }
        return try ObjectProfile.calibrate(name: "볼펜", held: held, empty: empty)
    }

    // MARK: 거리와 점수

    func testFeatureDistance() {
        XCTAssertEqual(featureDistance([0, 0], [3, 4])!, 5, accuracy: 1e-9)
        XCTAssertNil(featureDistance([0, 0], [1]))
        XCTAssertNil(featureDistance([], []))
    }

    func testScoreIsLowForHeldAndHighForEmpty() throws {
        let p = try separableProfile()
        XCTAssertLessThan(p.score(heldVector(0.01))!, 0.5)
        XCTAssertGreaterThan(p.score(emptyVector(0.01))!, 0.5)
        XCTAssertNil(p.score([1, 0]), "길이가 다르면 점수를 내지 않는다")
    }

    // MARK: 등록 기준값

    func testCalibrateSeparableGivesPerfectAccuracy() throws {
        let p = try separableProfile()
        XCTAssertEqual(p.heldAccuracy, 1)
        XCTAssertEqual(p.emptyAccuracy, 1)
        XCTAssertGreaterThan(p.margin, 0)
        XCTAssertTrue(p.isHeld(heldVector(0.03)))
        XCTAssertFalse(p.isHeld(emptyVector(0.03)))
        XCTAssertEqual(p.dimension, 3)
    }

    func testCalibrateNeedsEnoughSamples() {
        XCTAssertThrowsError(try ObjectProfile.calibrate(name: "x", held: [heldVector(0), heldVector(0.1)], empty: (0..<5).map { emptyVector(Float($0)) })) { error in
            XCTAssertEqual(error as? ObjectCalibrationError, .notEnoughSamples(held: 2, empty: 5, needed: 3))
        }
    }

    func testCalibrateRejectsMismatchedDimensions() {
        let held = [heldVector(0), heldVector(0.1), [1, 0]]
        let empty = (0..<3).map { emptyVector(Float($0) * 0.1) }
        XCTAssertThrowsError(try ObjectProfile.calibrate(name: "x", held: held, empty: empty)) { error in
            XCTAssertEqual(error as? ObjectCalibrationError, .mismatchedDimensions)
        }
    }

    func testThresholdIsMidpointWhenSeparable() {
        XCTAssertEqual(ObjectProfile.chooseThreshold(held: [0.1, 0.2], empty: [0.6, 0.8]), 0.4, accuracy: 1e-9)
    }

    func testThresholdPrefersFewerFalseOnsWhenOverlapping() {
        // 0.5 하나가 두 묶음에 겹친다. 빈손을 쥠으로 잘못 보는 쪽을 피한다.
        let t = ObjectProfile.chooseThreshold(held: [0.1, 0.2, 0.5], empty: [0.5, 0.7, 0.8])
        XCTAssertLessThanOrEqual(t, 0.5)
        XCTAssertGreaterThan(t, 0.2)
    }

    func testProfileCodableRoundTrip() throws {
        let p = try separableProfile()
        let data = try JSONEncoder().encode(p)
        XCTAssertEqual(try JSONDecoder().decode(ObjectProfile.self, from: data), p)
    }

    // MARK: 여유 두기

    func testDebouncerTurnsOnAfterConsecutiveHits() {
        var d = ObjectSwitchDebouncer()
        XCTAssertFalse(d.update(held: true, time: 0))
        XCTAssertFalse(d.isOn)
        XCTAssertTrue(d.update(held: true, time: 0.35))
        XCTAssertTrue(d.isOn)
    }

    func testDebouncerMissResetsCount() {
        var d = ObjectSwitchDebouncer()
        _ = d.update(held: true, time: 0)
        _ = d.update(held: false, time: 0.35)
        _ = d.update(held: true, time: 0.7)
        XCTAssertFalse(d.isOn, "연속이 아니면 켜지지 않는다")
    }

    func testDebouncerStaysOnThroughShortMisses() {
        var d = ObjectSwitchDebouncer()
        _ = d.update(held: true, time: 0)
        _ = d.update(held: true, time: 0.3)
        XCTAssertTrue(d.isOn)
        XCTAssertFalse(d.update(held: false, time: 0.6))
        XCTAssertFalse(d.update(held: false, time: 1.0))
        XCTAssertTrue(d.isOn, "1초 안에 잠깐 놓쳐도 켜져 있다")
        XCTAssertTrue(d.update(held: false, time: 1.31))
        XCTAssertFalse(d.isOn)
    }

    func testDebouncerReset() {
        var d = ObjectSwitchDebouncer()
        _ = d.update(held: true, time: 0)
        _ = d.update(held: true, time: 0.3)
        d.reset()
        XCTAssertFalse(d.isOn)
        XCTAssertFalse(d.update(held: true, time: 0.6))
    }

    func testDebouncerOnCountOfOne() {
        var config = ObjectSwitchDebouncer.Config()
        config.onCount = 1
        var d = ObjectSwitchDebouncer(config: config)
        XCTAssertTrue(d.update(held: true, time: 0))
    }

    // MARK: 스위치

    func testSwitchTurnsOnWithHeldObjectAndOffWhenHandLost() throws {
        var s = ObjectSwitch(profile: try separableProfile())
        XCTAssertFalse(s.process(heldVector(0.01), time: 0).isOn)
        let on = s.process(heldVector(0.02), time: 0.35)
        XCTAssertTrue(on.isOn)
        XCTAssertTrue(on.changed)
        XCTAssertTrue(on.held)
        // 손이 화면 밖으로 나가면 쥐지 않은 것으로 센다.
        let lost = s.process(nil, time: 0.7)
        XCTAssertNil(lost.score)
        XCTAssertFalse(lost.held)
        XCTAssertTrue(lost.isOn)
        XCTAssertFalse(s.process(nil, time: 1.5).isOn)
    }

    func testSwitchIgnoresEmptyHand() throws {
        var s = ObjectSwitch(profile: try separableProfile())
        for i in 0..<5 {
            XCTAssertFalse(s.process(emptyVector(0.01), time: Double(i) * 0.35).isOn)
        }
    }

    func testSwitchFlagsDimensionMismatch() throws {
        var s = ObjectSwitch(profile: try separableProfile())
        let check = s.process([1, 0], time: 0)
        XCTAssertTrue(check.needsReRegistration)
        XCTAssertFalse(check.held)
    }

    func testSwitchWithoutProfileNeverTurnsOn() {
        var s = ObjectSwitch()
        XCTAssertFalse(s.process(heldVector(0), time: 0).isOn)
        XCTAssertFalse(s.process(heldVector(0), time: 1).isOn)
    }

    func testSensitivityShiftsDecision() throws {
        let p = try separableProfile()
        // 기준값 바로 위 점수를 내는 특징값: 쥔 손과 빈손의 가운데쯤.
        let middle: [Float] = [0.5, 0.5, 0.2]
        let score = p.score(middle)!
        var strict = ObjectSwitch(profile: p, sensitivity: -1)
        var loose = ObjectSwitch(profile: p, sensitivity: 1)
        XCTAssertFalse(strict.process(middle, time: 0).held, "점수 \(score)")
        XCTAssertTrue(loose.process(middle, time: 0).held, "점수 \(score)")
    }

    // MARK: 등록 진행

    func testRegistrationPhases() throws {
        var r = ObjectRegistration(name: "볼펜", samplesPerPhase: 3)
        XCTAssertEqual(r.phase, .held)
        XCTAssertFalse(r.add(heldVector(0)))
        XCTAssertFalse(r.add(heldVector(0.01)))
        XCTAssertTrue(r.add(heldVector(0.02)))
        XCTAssertEqual(r.phase, .empty)
        XCTAssertEqual(r.currentCount, 0)
        r.add(emptyVector(0))
        r.add(emptyVector(0.01))
        XCTAssertTrue(r.add(emptyVector(0.02)))
        XCTAssertEqual(r.phase, .done)
        let profile = try r.finish()
        XCTAssertEqual(profile.name, "볼펜")
        XCTAssertEqual(profile.held.count, 3)
        XCTAssertEqual(profile.empty.count, 3)
    }

    func testRegistrationNeedsAtLeastMinimumSamples() {
        XCTAssertEqual(ObjectRegistration(name: "x", samplesPerPhase: 1).samplesPerPhase, ObjectProfile.minimumSamples)
    }

    // MARK: 잘라낼 영역

    private func pose(_ points: [(HandPoseJoint, Double, Double)], confidence: Double = 0.9) -> HandPose {
        var p = HandPose()
        for (joint, x, y) in points {
            p[joint] = PoseJoint(Vec2(x, y), confidence: confidence)
        }
        return p
    }

    func testCropBoxSurroundsHandWithScale() throws {
        let p = pose([(.wrist, 0.4, 0.3), (.indexTip, 0.5, 0.2), (.littleTip, 0.45, 0.25)])
        let box = try XCTUnwrap(p.objectCropBox(minConfidence: 0.3, scale: 2, minSize: 0.05, frameHeight: 0.5625))
        XCTAssertEqual(box.width, 0.2, accuracy: 1e-9)
        XCTAssertEqual(box.height, 0.2, accuracy: 1e-9)
        XCTAssertEqual((box.minX + box.maxX) / 2, 0.45, accuracy: 1e-9)
        XCTAssertEqual((box.minY + box.maxY) / 2, 0.25, accuracy: 1e-9)
    }

    func testCropBoxUsesMinimumSize() throws {
        let p = pose([(.wrist, 0.5, 0.3), (.indexTip, 0.51, 0.3), (.littleTip, 0.5, 0.31)])
        let box = try XCTUnwrap(p.objectCropBox(minConfidence: 0.3, scale: 1.8, minSize: 0.15, frameHeight: 0.5625))
        XCTAssertEqual(box.width, 0.15, accuracy: 1e-9)
    }

    func testCropBoxStaysInsideFrame() throws {
        let p = pose([(.wrist, 0.02, 0.02), (.indexTip, 0.08, 0.05), (.littleTip, 0.05, 0.08)])
        let box = try XCTUnwrap(p.objectCropBox(minConfidence: 0.3, scale: 2, minSize: 0.15, frameHeight: 0.5625))
        XCTAssertGreaterThanOrEqual(box.minX, 0)
        XCTAssertGreaterThanOrEqual(box.minY, 0)
        XCTAssertEqual(box.width, 0.15, accuracy: 1e-9)

        let edge = pose([(.wrist, 0.98, 0.55), (.indexTip, 0.95, 0.5), (.littleTip, 0.97, 0.52)])
        let box2 = try XCTUnwrap(edge.objectCropBox(minConfidence: 0.3, scale: 2, minSize: 0.15, frameHeight: 0.5625))
        XCTAssertLessThanOrEqual(box2.maxX, 1 + 1e-9)
        XCTAssertLessThanOrEqual(box2.maxY, 0.5625 + 1e-9)
    }

    func testCropBoxClipsWhenLargerThanFrame() throws {
        let p = pose([(.wrist, 0.1, 0.1), (.indexTip, 0.9, 0.5), (.littleTip, 0.5, 0.3)])
        let box = try XCTUnwrap(p.objectCropBox(minConfidence: 0.3, scale: 2, minSize: 0.15, frameHeight: 0.5625))
        XCTAssertEqual(box.minX, 0)
        XCTAssertEqual(box.maxX, 1)
        XCTAssertEqual(box.minY, 0)
        XCTAssertEqual(box.maxY, 0.5625)
    }

    func testCropBoxNeedsThreeConfidentJoints() {
        let few = pose([(.wrist, 0.4, 0.3), (.indexTip, 0.5, 0.2)])
        XCTAssertNil(few.objectCropBox(minConfidence: 0.3, frameHeight: 0.5625))
        let weak = pose([(.wrist, 0.4, 0.3), (.indexTip, 0.5, 0.2), (.littleTip, 0.45, 0.25)], confidence: 0.1)
        XCTAssertNil(weak.objectCropBox(minConfidence: 0.3, frameHeight: 0.5625))
    }
}

final class ActivationSourceTests: XCTestCase {
    private func engine(_ activation: ActivationSource) -> HandMouseEngine {
        var s = HandMouseSettings()
        s.activation = activation
        s.releaseRollbackFrames = 0
        return HandMouseEngine(settings: s)
    }

    func testKeyOnlyIgnoresObject() {
        let e = engine(.key)
        XCTAssertTrue(e.setObjectHeld(true).isEmpty)
        XCTAssertFalse(e.isEngaged)
        _ = e.handleModifiers(.pressing(.leftOption))
        XCTAssertEqual(e.activeSources, [.key])
    }

    func testObjectOnlyIgnoresClutchKeyButClicksWork() {
        let e = engine(.object)
        _ = e.handleModifiers(.pressing(.leftOption))
        XCTAssertFalse(e.isEngaged, "물건만 쓰는 방식에서는 Option이 켜지 않는다")
        _ = e.handleModifiers(.none)
        _ = e.setObjectHeld(true)
        XCTAssertTrue(e.isEngaged)
        XCTAssertEqual(e.activeSources, [.object])
        XCTAssertEqual(e.handleModifiers(.pressing(.leftCommand)), [.buttonDown(.left)])
        XCTAssertEqual(e.handleModifiers(.none), [.buttonUp(.left)])
    }

    func testKeyOrObjectEngagesWithEither() {
        let e = engine(.keyOrObject)
        _ = e.setObjectHeld(true)
        XCTAssertTrue(e.isEngaged)
        _ = e.handleModifiers(.pressing(.leftOption))
        XCTAssertEqual(e.activeSources, [.key, .object])
        _ = e.setObjectHeld(false)
        XCTAssertTrue(e.isEngaged, "키가 아직 눌려 있다")
        _ = e.handleModifiers(.none)
        XCTAssertFalse(e.isEngaged)
    }

    func testReleasingObjectReleasesHeldButton() {
        let e = engine(.object)
        _ = e.setObjectHeld(true)
        XCTAssertEqual(e.handleModifiers(.pressing(.leftCommand)), [.buttonDown(.left)])
        XCTAssertTrue(e.setObjectHeld(false).contains(.buttonUp(.left)))
        XCTAssertFalse(e.isEngaged)
    }

    func testChangingActivationDisengagesAndReleases() {
        let e = engine(.keyOrObject)
        _ = e.setObjectHeld(true)
        XCTAssertEqual(e.handleModifiers(.pressing(.leftCommand)), [.buttonDown(.left)])
        var s = e.settings
        s.activation = .key
        let actions = e.update(settings: s)
        XCTAssertTrue(actions.contains(.buttonUp(.left)))
        XCTAssertFalse(e.isEngaged)
    }

    func testChangingOtherSettingsKeepsObjectClutch() {
        let e = engine(.object)
        _ = e.setObjectHeld(true)
        var s = e.settings
        s.speed = 2
        _ = e.update(settings: s)
        XCTAssertTrue(e.isEngaged)
    }

    func testSettingsDefaultsAndRoundTrip() throws {
        let d = HandMouseSettings()
        XCTAssertEqual(d.activation, .key, "기존 사용자는 지금처럼 키로만 쓴다")
        var s = HandMouseSettings()
        s.activation = .keyOrObject
        s.objectSensitivity = 0.05
        s.objectOnCount = 3
        s.objectOffDelay = 1.5
        s.objectCheckInterval = 0.5
        s.objectCropScale = 2.2
        let data = try JSONEncoder().encode(s)
        let back = try JSONDecoder().decode(HandMouseSettings.self, from: data)
        XCTAssertEqual(back, s)
        XCTAssertEqual(back.objectSwitchConfig.onCount, 3)
        XCTAssertEqual(back.objectSwitchConfig.offDelay, 1.5)
    }

    func testOldSettingsFileDefaultsToKey() throws {
        let s = try JSONDecoder().decode(HandMouseSettings.self, from: Data(#"{"speed": 2}"#.utf8))
        XCTAssertEqual(s.activation, .key)
        XCTAssertEqual(s.objectOnCount, 2)
    }
}
