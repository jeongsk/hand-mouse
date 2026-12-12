import XCTest
@testable import HandMouseCore

final class PointerMapperTests: XCTestCase {
    private let fps = 30.0
    private let screenWidth = 1512.0 // 14인치 MacBook Pro 기본 해상도의 포인트 폭

    private func settingsWithoutSmoothing() -> HandMouseSettings {
        var s = HandMouseSettings()
        // 필터 영향을 거의 없애 매핑 규칙만 본다.
        s.minCutoff = 10_000
        s.beta = 0
        s.deadzone = 0
        return s
    }

    func testFirstSampleIsReferenceOnly() {
        var m = PointerMapper(settings: .default)
        XCTAssertNil(m.process(point: Vec2(0.5, 0.3), time: 0, screenWidth: screenWidth))
        XCTAssertTrue(m.hasReference)
    }

    func testMirrorXMovesCursorOppositeToImageX() {
        var m = PointerMapper(settings: settingsWithoutSmoothing())
        _ = m.process(point: Vec2(0.5, 0.3), time: 0, screenWidth: screenWidth)
        // 카메라 영상에서 x가 줄면(거울상) 실제 손은 사용자 기준 오른쪽으로 간 것이다.
        let d = m.process(point: Vec2(0.49, 0.3), time: 1 / fps, screenWidth: screenWidth)
        XCTAssertNotNil(d)
        XCTAssertGreaterThan(d!.x, 0)
        XCTAssertEqual(d!.y, 0, accuracy: 1e-9)
    }

    func testWithoutMirrorFollowsImageX() {
        var s = settingsWithoutSmoothing()
        s.mirrorX = false
        var m = PointerMapper(settings: s)
        _ = m.process(point: Vec2(0.5, 0.3), time: 0, screenWidth: screenWidth)
        let d = m.process(point: Vec2(0.49, 0.3), time: 1 / fps, screenWidth: screenWidth)!
        XCTAssertLessThan(d.x, 0)
    }

    func testHandUpMovesCursorUp() {
        var m = PointerMapper(settings: settingsWithoutSmoothing())
        _ = m.process(point: Vec2(0.5, 0.3), time: 0, screenWidth: screenWidth)
        // 왼쪽 위 원점이므로 손을 올리면 y가 준다. 화면 좌표도 왼쪽 위 원점이라 커서도 위(음수)로 간다.
        let d = m.process(point: Vec2(0.5, 0.29), time: 1 / fps, screenWidth: screenWidth)!
        XCTAssertLessThan(d.y, 0)
    }

    func testGainCurveIsMonotonicAndBounded() {
        let m = PointerMapper(settings: .default)
        let s = HandMouseSettings.default
        XCTAssertEqual(m.gain(forSpeed: 0), s.lowGain, accuracy: 1e-9)
        XCTAssertEqual(m.gain(forSpeed: 100), s.highGain, accuracy: 1e-9)
        var previous = -Double.infinity
        for i in 0...100 {
            let g = m.gain(forSpeed: Double(i) * 0.01)
            XCTAssertGreaterThanOrEqual(g, previous)
            previous = g
        }
    }

    func testSpeedMultiplierScalesGain() {
        var s = HandMouseSettings()
        s.speed = 2
        let fast = PointerMapper(settings: s)
        let normal = PointerMapper(settings: .default)
        XCTAssertEqual(fast.gain(forSpeed: 0.3), normal.gain(forSpeed: 0.3) * 2, accuracy: 1e-9)
    }

    /// 설계 문서의 시작 기준: 카메라 화면 폭의 약 20%를 보통 속도로 움직이면 화면 끝에서 끝까지 간다.
    func testTwentyPercentSweepCrossesRoughlyOneScreen() {
        var s = HandMouseSettings()
        s.deadzone = 0
        var m = PointerMapper(settings: s)
        var total = Vec2.zero
        let frames = 15 // 0.5초 동안 0.2 이동 → 초당 0.4
        for i in 0...frames {
            let x = 0.6 - 0.2 * Double(i) / Double(frames)
            if let d = m.process(point: Vec2(x, 0.4), time: Double(i) / fps, screenWidth: screenWidth) {
                total += d
            }
        }
        // 필터 지연으로 마지막 일부가 남으니, 손을 멈춘 채 몇 프레임 더 흘려 보낸다.
        for i in (frames + 1)...(frames + 30) {
            if let d = m.process(point: Vec2(0.4, 0.4), time: Double(i) / fps, screenWidth: screenWidth) {
                total += d
            }
        }
        let screens = total.x / screenWidth
        XCTAssertGreaterThan(screens, 0.6, "너무 둔하다: 화면 \(screens)개")
        XCTAssertLessThan(screens, 1.6, "너무 민감하다: 화면 \(screens)개")
    }

    func testDeadzoneAccumulatesSlowMotionInsteadOfDroppingIt() {
        var s = settingsWithoutSmoothing()
        s.deadzone = 0.001
        var m = PointerMapper(settings: s)
        _ = m.process(point: Vec2(0.5, 0.5), time: 0, screenWidth: screenWidth)
        // 프레임마다 0.0004씩: 하나하나는 데드존보다 작다.
        var emitted: [Vec2] = []
        for i in 1...10 {
            if let d = m.process(point: Vec2(0.5 - 0.0004 * Double(i), 0.5), time: Double(i) / fps, screenWidth: screenWidth) {
                emitted.append(d)
            }
        }
        XCTAssertFalse(emitted.isEmpty, "느린 움직임이 완전히 사라졌다")
        XCTAssertLessThan(emitted.count, 10, "데드존이 작은 움직임을 모으지 않았다")
    }

    func testJitterAloneProducesLittleMotion() {
        var seed: UInt64 = 99
        func noise() -> Double {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Double(seed >> 11) / Double(1 << 53) - 0.5
        }
        var m = PointerMapper(settings: .default)
        var travelled = 0.0
        for i in 0..<300 { // 10초 동안 손을 멈추고 있음, 떨림 ±0.002
            let p = Vec2(0.5 + noise() * 0.004, 0.4 + noise() * 0.004)
            if let d = m.process(point: p, time: Double(i) / fps, screenWidth: screenWidth) {
                travelled += d.length
            }
        }
        // 10초 동안 쌓인 떨림 이동이 화면 폭의 10% 미만
        XCTAssertLessThan(travelled, screenWidth * 0.1, "떨림 이동 합계 \(travelled)pt")
    }

    func testLongFrameGapResetsReference() {
        var m = PointerMapper(settings: settingsWithoutSmoothing())
        _ = m.process(point: Vec2(0.5, 0.5), time: 0, screenWidth: screenWidth)
        // 1초 뒤 프레임은 기준점만 다시 잡고 이동은 없다.
        XCTAssertNil(m.process(point: Vec2(0.1, 0.1), time: 1.0, screenWidth: screenWidth))
    }
}
