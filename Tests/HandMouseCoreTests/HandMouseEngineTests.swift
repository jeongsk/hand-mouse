import XCTest
@testable import HandMouseCore

final class HandMouseEngineTests: XCTestCase {
    private let fps = 30.0
    private let screenWidth = 1512.0

    private func engine(_ configure: (inout HandMouseSettings) -> Void = { _ in }) -> HandMouseEngine {
        var s = HandMouseSettings()
        s.minCutoff = 10_000 // 필터 지연 없이 규칙만 본다
        s.beta = 0
        s.deadzone = 0
        configure(&s)
        return HandMouseEngine(settings: s)
    }

    private func sample(_ x: Double, _ y: Double = 0.4, confidence: Double = 0.9) -> HandSample {
        HandSample(point: Vec2(x, y), confidence: confidence)
    }

    /// 손을 오른쪽(영상 기준 왼쪽)으로 몇 프레임 움직이고 나온 동작을 모은다.
    private func sweep(_ e: HandMouseEngine, from start: Int, frames: Int = 5) -> [MouseAction] {
        var actions: [MouseAction] = []
        for i in start..<(start + frames) {
            actions += e.handleHandSample(sample(0.6 - 0.01 * Double(i)), time: Double(i) / fps, screenWidth: screenWidth)
        }
        return actions
    }

    // MARK: 클러치가 꺼져 있으면 아무것도 나가지 않는다

    func testNoOutputWhileClutchOff() {
        let e = engine()
        XCTAssertFalse(e.isEngaged)
        XCTAssertTrue(sweep(e, from: 0, frames: 30).isEmpty)
        // 클릭 키를 눌러도 클릭이 나가지 않는다
        XCTAssertTrue(e.handleModifiers(.pressing(.leftCommand)).isEmpty)
        XCTAssertTrue(e.handleModifiers(.none).isEmpty)
        XCTAssertTrue(e.handleModifiers(.pressing(.leftControl)).isEmpty)
        XCTAssertTrue(e.handleModifiers(.none).isEmpty)
    }

    func testRightOptionDoesNotEngageLeftOptionClutch() {
        let e = engine()
        _ = e.handleModifiers(.pressing(.rightOption))
        XCTAssertFalse(e.isEngaged)
    }

    // MARK: 키 클러치

    func testHoldClutchMovesCursorAndFirstFrameIsReference() {
        let e = engine()
        _ = e.handleModifiers(.pressing(.leftOption))
        XCTAssertTrue(e.isEngaged)
        let first = e.handleHandSample(sample(0.6), time: 0, screenWidth: screenWidth)
        XCTAssertTrue(first.isEmpty, "누른 직후 첫 프레임은 기준점이어야 한다")
        let next = e.handleHandSample(sample(0.59), time: 1 / fps, screenWidth: screenWidth)
        guard case .move(let d)? = next.first else { return XCTFail("이동이 없다: \(next)") }
        XCTAssertGreaterThan(d.x, 0)
    }

    func testReleasingClutchStopsImmediately() {
        let e = engine { $0.releaseRollbackFrames = 0 }
        _ = e.handleModifiers(.pressing(.leftOption))
        XCTAssertFalse(sweep(e, from: 0).isEmpty)
        let release = e.handleModifiers(.none)
        XCTAssertTrue(release.isEmpty)
        XCTAssertTrue(sweep(e, from: 5).isEmpty)
    }

    func testRegrabStartsFromNewReference() {
        let e = engine { $0.releaseRollbackFrames = 0 }
        _ = e.handleModifiers(.pressing(.leftOption))
        _ = sweep(e, from: 0)
        _ = e.handleModifiers(.none)
        // 손을 가운데로 크게 옮긴 뒤 다시 누름: 그 큰 이동은 커서에 반영되지 않는다
        _ = e.handleModifiers(.pressing(.leftOption))
        let jump = e.handleHandSample(sample(0.9), time: 10 / fps, screenWidth: screenWidth)
        XCTAssertTrue(jump.isEmpty)
    }

    func testReleaseRollsBackRecentFrames() {
        let e = engine { $0.releaseRollbackFrames = 2 }
        _ = e.handleModifiers(.pressing(.leftOption))
        let moves = sweep(e, from: 0, frames: 6).compactMap { action -> Vec2? in
            if case .move(let v) = action { return v } else { return nil }
        }
        XCTAssertEqual(moves.count, 5)
        let lastTwo = moves.suffix(2).reduce(Vec2.zero, +)
        let release = e.handleModifiers(.none)
        XCTAssertEqual(release, [.move(-lastTwo)])
    }

    func testHandLostResetsReferenceSoNoJump() {
        let e = engine()
        _ = e.handleModifiers(.pressing(.leftOption))
        _ = e.handleHandSample(sample(0.6), time: 0, screenWidth: screenWidth)
        XCTAssertTrue(e.handleHandSample(nil, time: 1 / fps, screenWidth: screenWidth).isEmpty)
        XCTAssertFalse(e.handVisible)
        // 다시 찾은 손이 멀리 있어도 그 프레임은 기준점일 뿐이다
        XCTAssertTrue(e.handleHandSample(sample(0.2), time: 2 / fps, screenWidth: screenWidth).isEmpty)
        XCTAssertTrue(e.handVisible)
    }

    func testLowConfidenceCountsAsLost() {
        let e = engine()
        _ = e.handleModifiers(.pressing(.leftOption))
        _ = e.handleHandSample(sample(0.6), time: 0, screenWidth: screenWidth)
        XCTAssertTrue(e.handleHandSample(sample(0.5, confidence: 0.1), time: 1 / fps, screenWidth: screenWidth).isEmpty)
        XCTAssertFalse(e.handVisible)
    }

    // MARK: 키 클릭

    func testLeftClickOnlyWhileClutchOn() {
        let e = engine()
        _ = e.handleModifiers(.pressing(.leftOption))
        XCTAssertEqual(e.handleModifiers(.pressing(.leftOption, .leftCommand)), [.buttonDown(.left)])
        XCTAssertEqual(e.handleModifiers(.pressing(.leftOption)), [.buttonUp(.left)])
    }

    func testRightClickWithControl() {
        let e = engine()
        _ = e.handleModifiers(.pressing(.leftOption))
        XCTAssertEqual(e.handleModifiers(.pressing(.leftOption, .leftControl)), [.buttonDown(.right)])
        XCTAssertEqual(e.handleModifiers(.pressing(.leftOption)), [.buttonUp(.right)])
    }

    func testClickKeyHeldBeforeClutchDoesNotClick() {
        let e = engine()
        _ = e.handleModifiers(.pressing(.leftCommand))
        // Command를 먼저 누르고 있다가 Option을 눌러도 클릭은 일어나지 않는다 (에지만 센다)
        XCTAssertEqual(e.handleModifiers(.pressing(.leftCommand, .leftOption)), [])
        XCTAssertEqual(e.handleModifiers(.pressing(.leftOption)), [])
    }

    func testDragThenReleaseClutchLiftsButton() {
        let e = engine { $0.releaseRollbackFrames = 0 }
        _ = e.handleModifiers(.pressing(.leftOption))
        _ = e.handleModifiers(.pressing(.leftOption, .leftCommand))
        XCTAssertEqual(e.pressedButtons, [.left])
        XCTAssertFalse(sweep(e, from: 0).isEmpty)
        // 클러치를 먼저 떼면 버튼도 같이 뗀다 (버튼이 눌린 채 남지 않게)
        XCTAssertEqual(e.handleModifiers(.pressing(.leftCommand)), [.buttonUp(.left)])
        XCTAssertTrue(e.pressedButtons.isEmpty)
        // 그 뒤 Command를 떼도 아무것도 나가지 않는다
        XCTAssertEqual(e.handleModifiers(.none), [])
    }

    func testRollbackComesBeforeButtonUp() {
        let e = engine { $0.releaseRollbackFrames = 1 }
        _ = e.handleModifiers(.pressing(.leftOption))
        _ = e.handleModifiers(.pressing(.leftOption, .leftCommand))
        _ = sweep(e, from: 0, frames: 3)
        let release = e.handleModifiers(.pressing(.leftCommand))
        XCTAssertEqual(release.count, 2)
        if case .move = release[0] {} else { XCTFail("되돌리기 이동이 먼저 와야 한다: \(release)") }
        XCTAssertEqual(release[1], .buttonUp(.left))
    }

    func testClickKeySameAsClutchKeyIsIgnored() {
        let e = engine { $0.leftClickKey = .leftOption }
        XCTAssertEqual(e.handleModifiers(.pressing(.leftOption)), [])
        XCTAssertTrue(e.isEngaged)
    }

    // MARK: 토글 모드

    func testToggleModeTapTurnsOnAndOff() {
        let e = engine { $0.clutchMode = .toggleKey }
        _ = e.handleModifiers(.pressing(.leftOption))
        XCTAssertFalse(e.isEngaged, "누르는 순간이 아니라 뗄 때 켜진다")
        _ = e.handleModifiers(.none)
        XCTAssertTrue(e.isEngaged)
        _ = e.handleModifiers(.pressing(.leftOption))
        _ = e.handleModifiers(.none)
        XCTAssertFalse(e.isEngaged)
    }

    func testToggleModeIgnoresOptionUsedForTyping() {
        let e = engine { $0.clutchMode = .toggleKey }
        _ = e.handleModifiers(.pressing(.leftOption))
        e.handleOtherKeyDown() // Option+글자로 특수문자 입력
        _ = e.handleModifiers(.none)
        XCTAssertFalse(e.isEngaged)
    }

    func testToggleModeIgnoresOptionChordedWithOtherModifier() {
        let e = engine { $0.clutchMode = .toggleKey }
        _ = e.handleModifiers(.pressing(.leftOption))
        _ = e.handleModifiers(.pressing(.leftOption, .leftShift))
        _ = e.handleModifiers(.none)
        XCTAssertFalse(e.isEngaged)
    }

    func testToggleModeClickWorksWhileOn() {
        let e = engine { $0.clutchMode = .toggleKey }
        _ = e.handleModifiers(.pressing(.leftOption))
        _ = e.handleModifiers(.none)
        XCTAssertEqual(e.handleModifiers(.pressing(.leftCommand)), [.buttonDown(.left)])
        XCTAssertEqual(e.handleModifiers(.none), [.buttonUp(.left)])
    }

    // MARK: 일시 정지, 강제 해제, 물건 클러치 자리

    func testPauseBlocksEverything() {
        let e = engine()
        _ = e.setPaused(true)
        _ = e.handleModifiers(.pressing(.leftOption))
        XCTAssertFalse(e.isEngaged)
        XCTAssertTrue(sweep(e, from: 0).isEmpty)
        XCTAssertEqual(e.handleModifiers(.pressing(.leftOption, .leftCommand)), [])
    }

    func testPauseWhileDraggingReleasesButton() {
        let e = engine { $0.releaseRollbackFrames = 0 }
        _ = e.handleModifiers(.pressing(.leftOption))
        _ = e.handleModifiers(.pressing(.leftOption, .leftCommand))
        XCTAssertEqual(e.setPaused(true), [.buttonUp(.left)])
    }

    func testForceDisengage() {
        let e = engine { $0.releaseRollbackFrames = 0 }
        _ = e.handleModifiers(.pressing(.leftOption))
        _ = e.handleModifiers(.pressing(.leftOption, .leftControl))
        XCTAssertEqual(e.forceDisengage(), [.buttonUp(.right)])
        XCTAssertFalse(e.isEngaged)
    }

    func testObjectClutchHookEngagesIndependently() {
        let e = engine { $0.activation = .keyOrObject }
        _ = e.setObjectHeld(true)
        XCTAssertTrue(e.isEngaged)
        XCTAssertEqual(e.activeSources, [.object])
        _ = e.setObjectHeld(false)
        XCTAssertFalse(e.isEngaged)
    }

    func testChangingClutchKeyDisengagesSafely() {
        let e = engine { $0.releaseRollbackFrames = 0 }
        _ = e.handleModifiers(.pressing(.leftOption))
        XCTAssertTrue(e.isEngaged)
        var s = e.settings
        s.clutchKey = .function
        _ = e.update(settings: s)
        XCTAssertFalse(e.isEngaged)
    }
}
