import XCTest
@testable import HandMouseCore

final class ClickStabilizerTests: XCTestCase {
    // MARK: 판단기 하나만

    func testPassesThroughWhenNotClicking() {
        var c = ClickStabilizer()
        XCTAssertEqual(c.process(Vec2(1, 0), time: 0), Vec2(1, 0))
        XCTAssertFalse(c.isHolding)
    }

    func testHoldsSmallMovesWhileButtonIsDown() {
        var c = ClickStabilizer()
        c.buttonDown()
        for i in 0..<5 {
            XCTAssertNil(c.process(Vec2(2, 0), time: Double(i) / 30), "\(i)번째 작은 이동이 새어 나갔다")
        }
        XCTAssertTrue(c.isHolding)
    }

    func testReleasesAllHeldMovementOnceItLooksLikeADrag() {
        var c = ClickStabilizer()
        c.buttonDown()
        XCTAssertNil(c.process(Vec2(5, 0), time: 0))
        XCTAssertNil(c.process(Vec2(5, 0), time: 1 / 30.0))
        // 12포인트를 넘는 순간 모은 이동을 한꺼번에 보낸다. 드래그 시작점을 잃지 않는다.
        XCTAssertEqual(c.process(Vec2(5, 0), time: 2 / 30.0), Vec2(15, 0))
        XCTAssertFalse(c.isHolding)
        // 그 뒤로는 그대로 따라간다
        XCTAssertEqual(c.process(Vec2(1, 0), time: 3 / 30.0), Vec2(1, 0))
    }

    func testKeepsCursorStillBrieflyAfterRelease() {
        var c = ClickStabilizer()
        c.buttonDown()
        XCTAssertNil(c.process(Vec2(3, 0), time: 0))
        c.buttonUp()
        // 뗀 뒤 첫 프레임부터 0.3초 동안은 작은 이동을 붙잡는다
        XCTAssertNil(c.process(Vec2(3, 0), time: 1.0))
        XCTAssertNil(c.process(Vec2(3, 0), time: 1.2))
        // 시간이 지나면 모은 흔들림은 버리고 이번 이동만 보낸다
        XCTAssertEqual(c.process(Vec2(3, 0), time: 1.31), Vec2(3, 0))
        XCTAssertFalse(c.isHolding)
    }

    func testDragReleaseDoesNotFreezeCursorAfterwards() {
        var c = ClickStabilizer()
        c.buttonDown()
        XCTAssertNotNil(c.process(Vec2(20, 0), time: 0))
        c.buttonUp()
        XCTAssertEqual(c.process(Vec2(1, 0), time: 0.05), Vec2(1, 0), "드래그를 끝낸 뒤에는 바로 따라가야 한다")
    }

    func testDisabledPassesEverything() {
        var config = ClickStabilizer.Config()
        config.enabled = false
        var c = ClickStabilizer(config: config)
        c.buttonDown()
        XCTAssertEqual(c.process(Vec2(1, 0), time: 0), Vec2(1, 0))
        c.buttonUp()
        XCTAssertEqual(c.process(Vec2(1, 0), time: 0.05), Vec2(1, 0))
    }

    func testZeroSettleTimeReleasesRightAfterButtonUp() {
        var config = ClickStabilizer.Config()
        config.settleTime = 0
        var c = ClickStabilizer(config: config)
        c.buttonDown()
        XCTAssertNil(c.process(Vec2(1, 0), time: 0))
        c.buttonUp()
        XCTAssertEqual(c.process(Vec2(1, 0), time: 0.05), Vec2(1, 0))
    }

    // MARK: 엔진에서

    private let fps = 30.0
    private let screenWidth = 1512.0

    private func engine(_ configure: (inout HandMouseSettings) -> Void = { _ in }) -> HandMouseEngine {
        var s = HandMouseSettings()
        s.minCutoff = 10_000 // 필터 지연 없이 규칙만 본다
        s.beta = 0
        s.deadzone = 0
        s.releaseRollbackFrames = 0
        configure(&s)
        return HandMouseEngine(settings: s)
    }

    /// 프레임마다 영상 x를 step만큼 바꾸며 (사용자 기준 오른쪽으로) 손을 움직이고, 커서 이동을 모두 더한다.
    private func move(_ e: HandMouseEngine, x: inout Double, step: Double, frames: Range<Int>) -> Vec2 {
        var total = Vec2.zero
        for i in frames {
            x -= step
            for action in e.handleHandSample(HandSample(point: Vec2(x, 0.4), confidence: 0.9), time: Double(i) / fps, screenWidth: screenWidth) {
                if case .move(let d) = action { total += d }
            }
        }
        return total
    }

    func testSmallHandWobbleDuringClickDoesNotMoveCursor() {
        let e = engine()
        var x = 0.6
        _ = e.handleModifiers(.pressing(.leftOption))
        // 기준점 프레임과 평소 이동: 작은 움직임도 따라간다 (프레임마다 약 2pt)
        XCTAssertGreaterThan(move(e, x: &x, step: 0.001, frames: 0..<4).x, 0)

        XCTAssertEqual(e.handleModifiers(.pressing(.leftOption, .leftCommand)), [.buttonDown(.left)])
        // 누른 채 살짝 흔들림 (합계 약 7pt): 드래그가 되지 않는다
        XCTAssertEqual(move(e, x: &x, step: 0.001, frames: 4..<7), .zero)
        XCTAssertTrue(e.isHoldingForClick)
        XCTAssertEqual(e.handleModifiers(.pressing(.leftOption)), [.buttonUp(.left)])

        // 뗀 직후 손을 가만히 두는 동안에도 커서는 그 자리
        XCTAssertEqual(move(e, x: &x, step: 0, frames: 7..<15), .zero)
        // 0.3초가 지나면 다시 작은 움직임도 따라간다
        XCTAssertGreaterThan(move(e, x: &x, step: 0.001, frames: 20..<24).x, 0)
        XCTAssertFalse(e.isHoldingForClick)
    }

    func testDoubleClickStaysOnTheSameSpot() {
        let e = engine()
        var x = 0.6
        _ = e.handleModifiers(.pressing(.leftOption))
        _ = move(e, x: &x, step: 0.001, frames: 0..<3)
        var total = Vec2.zero
        for (n, start) in [3, 8].enumerated() {
            XCTAssertEqual(e.handleModifiers(.pressing(.leftOption, .leftCommand)), [.buttonDown(.left)], "\(n + 1)번째 누름")
            total += move(e, x: &x, step: 0.0007, frames: start..<(start + 2))
            XCTAssertEqual(e.handleModifiers(.pressing(.leftOption)), [.buttonUp(.left)])
            total += move(e, x: &x, step: 0.0007, frames: (start + 2)..<(start + 5))
        }
        XCTAssertEqual(total, .zero, "두 번 누르는 사이에 커서가 밀렸다")
    }

    func testDragStillMovesTheWholeDistance() {
        func dragDistance(stabilize: Bool) -> Vec2 {
            let e = engine { $0.clickStabilizeEnabled = stabilize }
            var x = 0.6
            _ = e.handleModifiers(.pressing(.leftOption))
            _ = move(e, x: &x, step: 0, frames: 0..<1)
            _ = e.handleModifiers(.pressing(.leftOption, .leftCommand))
            return move(e, x: &x, step: 0.004, frames: 1..<12)
        }
        let held = dragDistance(stabilize: true)
        let plain = dragDistance(stabilize: false)
        XCTAssertGreaterThan(held.x, 12)
        XCTAssertEqual(held.x, plain.x, accuracy: 1e-6, "붙잡아 둔 이동이 드래그에서 빠졌다")
    }

    func testTurningOffRestoresOldBehaviour() {
        let e = engine { $0.clickStabilizeEnabled = false }
        var x = 0.6
        _ = e.handleModifiers(.pressing(.leftOption))
        _ = move(e, x: &x, step: 0, frames: 0..<1)
        _ = e.handleModifiers(.pressing(.leftOption, .leftCommand))
        XCTAssertGreaterThan(move(e, x: &x, step: 0.001, frames: 1..<4).x, 0)
    }

    func testReleasingClutchForgetsTheHold() {
        let e = engine()
        var x = 0.6
        _ = e.handleModifiers(.pressing(.leftOption))
        _ = move(e, x: &x, step: 0, frames: 0..<1)
        _ = e.handleModifiers(.pressing(.leftOption, .leftCommand))
        XCTAssertTrue(e.isHoldingForClick)
        // 클러치를 먼저 떼면 버튼도 떼고, 붙잡기도 잊는다
        XCTAssertEqual(e.handleModifiers(.pressing(.leftCommand)), [.buttonUp(.left)])
        XCTAssertFalse(e.isHoldingForClick)
        _ = e.handleModifiers(.none)
        _ = e.handleModifiers(.pressing(.leftOption))
        _ = move(e, x: &x, step: 0, frames: 2..<3)
        XCTAssertGreaterThan(move(e, x: &x, step: 0.001, frames: 3..<6).x, 0)
    }

    // MARK: 멈춘 손 떨림 막기 (PointerMapper)

    private func restMapper(factor: Double) -> PointerMapper {
        var s = HandMouseSettings()
        s.minCutoff = 10_000
        s.beta = 0
        s.deadzone = 0.001
        s.restStartFactor = factor
        return PointerMapper(settings: s)
    }

    func testRestingHandNeedsALargerMoveToStart() {
        var m = restMapper(factor: 2.5)
        _ = m.process(point: Vec2(0.5, 0.4), time: 0, screenWidth: screenWidth)
        // 0.5초 동안 가만히
        for i in 1...15 {
            XCTAssertNil(m.process(point: Vec2(0.5, 0.4), time: Double(i) / fps, screenWidth: screenWidth))
        }
        // 미세 떨림 무시 폭의 1.5배: 멈춘 손에서는 아직 떨림으로 본다
        XCTAssertNil(m.process(point: Vec2(0.4985, 0.4), time: 16 / fps, screenWidth: screenWidth))
        // 2.5배를 넘으면 움직이기 시작한다
        XCTAssertNotNil(m.process(point: Vec2(0.497, 0.4), time: 17 / fps, screenWidth: screenWidth))
        // 움직이는 중에는 다시 원래 폭으로 따라간다
        XCTAssertNotNil(m.process(point: Vec2(0.4958, 0.4), time: 18 / fps, screenWidth: screenWidth))
    }

    func testRestFactorOneKeepsOldDeadzone() {
        var m = restMapper(factor: 1)
        _ = m.process(point: Vec2(0.5, 0.4), time: 0, screenWidth: screenWidth)
        for i in 1...15 {
            _ = m.process(point: Vec2(0.5, 0.4), time: Double(i) / fps, screenWidth: screenWidth)
        }
        XCTAssertNotNil(m.process(point: Vec2(0.4985, 0.4), time: 16 / fps, screenWidth: screenWidth))
    }

    func testStartThresholdUsesTwoLevels() {
        let m = restMapper(factor: 2.5)
        XCTAssertEqual(m.startThreshold(sinceLastMove: 0.1), 0.001, accuracy: 1e-12)
        XCTAssertEqual(m.startThreshold(sinceLastMove: 0.5), 0.0025, accuracy: 1e-12)
    }

    // MARK: 설정 저장

    func testOldSettingsGetClickDefaultsAndRoundTrip() throws {
        let s = try JSONDecoder().decode(HandMouseSettings.self, from: Data(#"{"speed": 1.5}"#.utf8))
        XCTAssertTrue(s.clickStabilizeEnabled)
        XCTAssertEqual(s.clickHoldDistance, 12)
        XCTAssertEqual(s.clickSettleTime, 0.3)
        XCTAssertEqual(s.restStartFactor, 2.5)
        XCTAssertEqual(s.restDelay, 0.3)
        var changed = s
        changed.clickStabilizeEnabled = false
        changed.clickHoldDistance = 20
        changed.clickSettleTime = 0.5
        changed.restStartFactor = 1.5
        changed.restDelay = 0.4
        let data = try JSONEncoder().encode(changed)
        XCTAssertEqual(try JSONDecoder().decode(HandMouseSettings.self, from: data), changed)
        XCTAssertFalse(changed.clickStabilizerConfig.enabled)
        XCTAssertEqual(changed.clickStabilizerConfig.holdDistance, 20)
    }
}
