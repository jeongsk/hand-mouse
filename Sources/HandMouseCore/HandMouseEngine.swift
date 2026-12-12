import Foundation

public enum MouseButton: String, Equatable, Hashable, Codable {
    case left
    case right
}

/// 엔진이 커서 출력 쪽에 내리는 명령. 출력 쪽은 이 목록을 순서대로 실행하기만 한다.
public enum MouseAction: Equatable {
    /// 현재 커서 위치에서 (dx, dy) 포인트만큼 옮긴다. 버튼이 눌려 있으면 드래그로 보낸다.
    case move(Vec2)
    case buttonDown(MouseButton)
    case buttonUp(MouseButton)
}

/// 손 추적 한 프레임의 결과.
public struct HandSample: Equatable {
    /// 기준 관절 위치. 단위는 카메라 화면 폭, 왼쪽 위 원점 (PointerMapper 참고).
    public var point: Vec2
    public var confidence: Double

    public init(point: Vec2, confidence: Double) {
        self.point = point
        self.confidence = confidence
    }
}

/// 클러치를 켜는 신호의 출처. 2단계 '물건 클러치'가 붙을 자리.
public enum ClutchSource: Hashable {
    case key
    /// 등록한 물건을 쥐고 있음 (2단계에서 구현)
    case object
}

/// 클러치 상태, 포인터 매핑, 키 클릭을 하나로 묶은 상태 기계.
///
/// 핵심 약속: 클러치가 꺼져 있는 동안에는 어떤 이동도, 어떤 버튼 누름도 내보내지 않는다.
/// 카메라·키보드·커서 API에 기대지 않아 테스트로 모든 경우를 확인할 수 있다.
public final class HandMouseEngine {
    public private(set) var settings: HandMouseSettings
    private var mapper: PointerMapper

    private var keyClutchOn = false
    private var objectClutchOn = false
    private var paused = false

    // 수식키 에지 감지를 위한 이전 상태
    private var previousModifiers = ModifierState.none
    /// 토글 모드: 클러치 키가 다른 키와 함께 쓰였으면 뗄 때 토글하지 않는다.
    private var clutchKeyChorded = false

    public private(set) var pressedButtons: Set<MouseButton> = []
    /// 최근 보낸 이동들. 클러치를 놓을 때 되돌린다.
    private var recentMoves: [Vec2] = []

    /// 마지막 프레임에서 손이 보였는지 (메뉴 막대 상태 표시용).
    public private(set) var handVisible = false

    public init(settings: HandMouseSettings = .default) {
        self.settings = settings
        mapper = PointerMapper(settings: settings)
    }

    // MARK: - 상태

    public var isEngaged: Bool { !paused && (keyClutchOn || objectClutchOn) }

    public var activeSources: Set<ClutchSource> {
        var s: Set<ClutchSource> = []
        if keyClutchOn { s.insert(.key) }
        if objectClutchOn { s.insert(.object) }
        return s
    }

    public func update(settings newSettings: HandMouseSettings) -> [MouseAction] {
        let modeChanged = newSettings.clutchMode != settings.clutchMode || newSettings.clutchKey != settings.clutchKey
        settings = newSettings
        mapper.update(settings: newSettings)
        guard modeChanged else { return [] }
        // 클러치 규칙이 바뀌면 안전하게 끈다.
        return transition { keyClutchOn = false }
    }

    // MARK: - 입력

    /// 수식키 상태가 바뀔 때 (flagsChanged 이벤트) 부른다.
    public func handleModifiers(_ state: ModifierState) -> [MouseAction] {
        let previous = previousModifiers
        previousModifiers = state
        var actions: [MouseAction] = []

        let clutchWas = previous.isDown(settings.clutchKey)
        let clutchIs = state.isDown(settings.clutchKey)
        // 클러치 키를 누른 채 다른 수식키를 누르면 '함께 쓰인 것'으로 본다.
        if clutchWas && clutchIs && otherModifierPressed(previous: previous, current: state) {
            clutchKeyChorded = true
        }

        switch settings.clutchMode {
        case .holdKey:
            if clutchIs != keyClutchOn {
                actions += transition { keyClutchOn = clutchIs }
            }
        case .toggleKey:
            if !clutchWas && clutchIs {
                clutchKeyChorded = false
            } else if clutchWas && !clutchIs {
                if !clutchKeyChorded {
                    actions += transition { keyClutchOn.toggle() }
                }
                clutchKeyChorded = false
            }
        }

        actions += handleClickKeys(previous: previous, current: state)
        return actions
    }

    /// 수식키가 아닌 일반 키가 눌렸을 때 부른다. 토글 모드에서 Option+글자 입력이 클러치를 토글하지 않게 한다.
    public func handleOtherKeyDown() {
        if previousModifiers.isDown(settings.clutchKey) {
            clutchKeyChorded = true
        }
    }

    /// 손 추적 결과가 나올 때마다 부른다. 손을 못 찾았으면 sample에 nil.
    public func handleHandSample(_ sample: HandSample?, time: Double, screenWidth: Double) -> [MouseAction] {
        guard let sample = sample, sample.confidence >= settings.minConfidence else {
            handVisible = false
            // 손을 놓치면 기준점을 버려, 다시 찾았을 때 커서가 튀지 않게 한다.
            mapper.reset()
            return []
        }
        handVisible = true
        guard isEngaged else {
            mapper.reset()
            return []
        }
        guard let delta = mapper.process(point: sample.point, time: time, screenWidth: screenWidth) else {
            return []
        }
        recordMove(delta)
        return [.move(delta)]
    }

    /// 2단계 물건 클러치용 연결점. 지금은 아무도 부르지 않는다.
    public func setObjectHeld(_ held: Bool) -> [MouseAction] {
        guard held != objectClutchOn else { return [] }
        return transition { objectClutchOn = held }
    }

    /// 일시 정지. 켜져 있으면 모든 출력을 멈추고 눌린 버튼을 뗀다.
    public func setPaused(_ value: Bool) -> [MouseAction] {
        guard value != paused else { return [] }
        return transition { paused = value }
    }

    /// 권한이 빠졌을 때처럼 강제로 끌 때. 키 상태도 잊는다.
    public func forceDisengage() -> [MouseAction] {
        let actions = transition {
            keyClutchOn = false
            objectClutchOn = false
        }
        previousModifiers = .none
        clutchKeyChorded = false
        return actions
    }

    // MARK: - 내부

    private func otherModifierPressed(previous: ModifierState, current: ModifierState) -> Bool {
        for key in ModifierKey.allCases where key != settings.clutchKey {
            if !previous.isDown(key) && current.isDown(key) { return true }
        }
        return false
    }

    /// 클러치 관련 상태를 바꾸고, 켜짐·꺼짐이 바뀌었으면 그에 맞는 정리 동작을 돌려준다.
    private func transition(_ change: () -> Void) -> [MouseAction] {
        let wasEngaged = isEngaged
        change()
        let nowEngaged = isEngaged
        if wasEngaged == nowEngaged { return [] }

        var actions: [MouseAction] = []
        if nowEngaged {
            // 켜지는 순간: 다음 손 위치가 새 기준점이 된다.
            mapper.reset()
            recentMoves.removeAll()
        } else {
            // 꺼지는 순간: 직전 몇 프레임의 이동을 되돌리고, 눌린 버튼을 뗀다.
            let rollback = recentMoves.reduce(Vec2.zero, +)
            if settings.releaseRollbackFrames > 0 && rollback.length > 0 {
                actions.append(.move(-rollback))
            }
            for button in [MouseButton.left, .right] where pressedButtons.contains(button) {
                actions.append(.buttonUp(button))
            }
            pressedButtons.removeAll()
            recentMoves.removeAll()
            mapper.reset()
        }
        return actions
    }

    private func recordMove(_ delta: Vec2) {
        let limit = settings.releaseRollbackFrames
        guard limit > 0 else {
            recentMoves.removeAll()
            return
        }
        recentMoves.append(delta)
        if recentMoves.count > limit {
            recentMoves.removeFirst(recentMoves.count - limit)
        }
    }

    private func handleClickKeys(previous: ModifierState, current: ModifierState) -> [MouseAction] {
        var actions: [MouseAction] = []
        let bindings: [(MouseButton, ModifierKey)] = [
            (.left, settings.leftClickKey),
            (.right, settings.rightClickKey),
        ]
        for (button, key) in bindings {
            if key == settings.clutchKey { continue }
            let was = previous.isDown(key)
            let now = current.isDown(key)
            if !was && now {
                // 클러치가 켜진 동안 새로 누른 경우에만 클릭한다. 미리 누르고 있던 키는 무시한다.
                if isEngaged && !pressedButtons.contains(button) {
                    pressedButtons.insert(button)
                    actions.append(.buttonDown(button))
                }
            } else if was && !now {
                if pressedButtons.contains(button) {
                    pressedButtons.remove(button)
                    actions.append(.buttonUp(button))
                }
            }
        }
        return actions
    }
}
