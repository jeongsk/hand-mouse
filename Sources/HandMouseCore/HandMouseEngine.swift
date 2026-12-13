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
    /// 데스크탑(Space)을 넘긴다 (Control+왼쪽/오른쪽 화살표).
    case switchSpace(SpaceDirection)
    /// Mission Control을 연다 (Control+위쪽 화살표).
    case missionControl
    /// 지금 앱의 창을 모아 본다 (Control+아래쪽 화살표).
    case appWindows
    /// 스크롤한다. 내용이 움직일 양(화면 포인트, 정수). y가 양수면 내용이 아래로, x가 양수면 오른쪽으로 간다.
    case scroll(Vec2)
    /// 뒤로·앞으로 간다 (Command+[ / Command+]).
    case navigate(NavigationDirection)
    /// 한 칸 확대·축소한다 (Command+= / Command+-).
    case zoom(ZoomDirection)
}

/// 손 추적 한 프레임의 결과.
public struct HandSample: Equatable {
    /// 기준 관절 위치. 단위는 카메라 화면 폭, 왼쪽 위 원점 (PointerMapper 참고).
    public var point: Vec2
    public var confidence: Double
    /// 손바닥 스와이프·스크롤 판단용 관절들. 없으면 둘 다 보지 않는다.
    public var pose: HandPose?
    /// 영상 세로 길이를 가로 폭 단위로 잰 값 (16:9이면 0.5625). 손모양 가이드가 그림 비율을 맞출 때 쓴다.
    public var frameHeight: Double

    public init(point: Vec2, confidence: Double, pose: HandPose? = nil, frameHeight: Double = 0.5625) {
        self.point = point
        self.confidence = confidence
        self.pose = pose
        self.frameHeight = frameHeight
    }
}

/// 클러치를 켜는 신호의 출처.
public enum ClutchSource: Hashable {
    case key
    /// 등록한 물건을 쥐고 있음 (물건 스위치)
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

    /// 손바닥 스와이프 판단기.
    private var swipe: SwipeDetector
    /// 스와이프 후보로 지켜보는 동안 멈춰 둔 커서 이동. 스와이프가 아니면 한꺼번에 보내고, 맞으면 버린다.
    private var heldMove = Vec2.zero
    /// 두 손가락 스크롤 판단기.
    private var scroll: ScrollTracker
    /// 두 손가락 옆 넘기기(뒤로/앞으로) 판단기. 손바닥 스와이프와 같은 판단기를 가로만 켜서 쓴다.
    private var flick: SwipeDetector
    /// 넘기기 후보로 지켜보는 동안 멈춰 둔 스크롤. 넘기기가 아니면 한꺼번에 보내고, 맞으면 버린다.
    private var heldScroll = Vec2.zero
    /// 엄지·검지 확대·축소 판단기.
    private var zoom: PinchZoomTracker
    /// 마지막으로 손을 또렷하게 본 시간. 빠르게 움직여 흐려진 프레임 한두 장 때문에 제스처를 버리지 않으려고 쓴다.
    private var lastHandTime: Double?
    /// 손바닥·두 손가락·주먹 모양이 이어진 프레임 수.
    private var stillShapeFrames = 0
    /// 엄지를 접으면 커서를 느리게 하는 정밀 모드 판단기.
    private var precision: PrecisionTracker
    /// 클릭하는 동안 커서를 붙잡아 두는 판단기.
    private var clickHold: ClickStabilizer

    /// 손모양 가이드에 보여 줄 이번 프레임의 손 정보와 엔진 상태.
    public private(set) var readout = HandReadout()

    public init(settings: HandMouseSettings = .default) {
        self.settings = settings
        mapper = PointerMapper(settings: settings)
        swipe = SwipeDetector(config: settings.swipeConfig)
        scroll = ScrollTracker(config: settings.scrollConfig)
        flick = SwipeDetector(config: settings.backForwardConfig)
        zoom = PinchZoomTracker(config: settings.zoomConfig)
        precision = PrecisionTracker(config: settings.precisionConfig)
        clickHold = ClickStabilizer(config: settings.clickStabilizerConfig)
    }

    /// 지금 클릭 때문에 커서를 붙잡아 두고 있는지.
    public var isHoldingForClick: Bool { clickHold.isHolding }

    /// 지금 정밀 모드인지 (메뉴 막대 상태 표시용).
    public var isPrecise: Bool { precision.isActive }

    /// 지금 스크롤 중인지 (메뉴 막대 상태 표시용).
    public var isScrolling: Bool { scroll.isScrolling }

    /// 지금 확대·축소 모드인지 (메뉴 막대 상태 표시용).
    public var isZooming: Bool { zoom.isActive }

    // MARK: - 상태

    public var isEngaged: Bool { !paused && !activeSources.isEmpty }

    /// 지금 클러치를 켜고 있는 신호들. 설정의 '켜는 방법'이 허락하지 않는 신호는 빼고 센다.
    public var activeSources: Set<ClutchSource> {
        var s: Set<ClutchSource> = []
        if keyClutchOn && settings.activation.allowsKey { s.insert(.key) }
        if objectClutchOn && settings.activation.allowsObject { s.insert(.object) }
        return s
    }

    public func update(settings newSettings: HandMouseSettings) -> [MouseAction] {
        let modeChanged = newSettings.clutchMode != settings.clutchMode || newSettings.clutchKey != settings.clutchKey
        let activationChanged = newSettings.activation != settings.activation
        var actions: [MouseAction] = []
        if modeChanged || activationChanged {
            // 클러치 규칙이 바뀌면 안전하게 끈다. 설정 바꾸기도 transition 안에서 해야
            // '바뀌기 전에 켜져 있었는지'를 옳게 보고 눌린 버튼을 뗀다.
            actions = transition {
                keyClutchOn = false
                if activationChanged { objectClutchOn = false }
                settings = newSettings
            }
        }
        settings = newSettings
        mapper.update(settings: newSettings)
        swipe.config = newSettings.swipeConfig
        if !newSettings.swipeEnabled && !newSettings.verticalSwipeEnabled {
            swipe.resetHistory()
        }
        scroll.config = newSettings.scrollConfig
        if !newSettings.scrollEnabled {
            scroll.reset()
        }
        flick.config = newSettings.backForwardConfig
        if !newSettings.backForwardEnabled {
            flick.resetHistory()
            heldScroll = .zero
        }
        zoom.config = newSettings.zoomConfig
        if !newSettings.zoomEnabled {
            zoom.reset()
        }
        precision.config = newSettings.precisionConfig
        clickHold.config = newSettings.clickStabilizerConfig
        return actions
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

        // '물건을 쥐면'만 고른 경우 클러치 키는 아무 일도 하지 않는다. 클릭 키는 그대로 산다.
        if settings.activation.allowsKey {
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
        let actions = processHandSample(sample, time: time, screenWidth: screenWidth)
        for action in actions {
            if let event = GestureEvent(action: action) {
                readout.lastEvent = event
                readout.lastEventTime = time
            }
        }
        return actions
    }

    /// 이번 프레임의 손 모양을 가이드용으로 적어 둔다.
    private func fillReadout(_ sample: HandSample?, time: Double) {
        readout.engaged = isEngaged
        readout.fill(from: sample, settings: settings, time: time)
    }

    private func processHandSample(_ sample: HandSample?, time: Double, screenWidth: Double) -> [MouseAction] {
        fillReadout(sample, time: time)
        // 정밀 모드는 검지로 커서를 움직이는 프레임에서만 살아 있다. 그 밖의 경우(손을 놓침, 제스처, 멈춤)에는 평소 속도로 돌아간다.
        var keepPrecision = false
        defer {
            if !keepPrecision { precision.reset() }
            readout.precision = precision.isActive
        }
        guard let sample = sample, sample.confidence >= settings.minConfidence else {
            handVisible = false
            readout.mode = !isEngaged ? .off : (sample == nil ? .searching : .lowConfidence)
            // 손을 놓치면 기준점을 버려, 다시 찾았을 때 커서가 튀지 않게 한다.
            mapper.reset()
            if isEngaged, let last = lastHandTime, time >= last, time - last <= settings.maxFrameGap {
                // 손을 빠르게 넘기면 한두 프레임이 흐려져 손을 놓친다. 그 정도는 제스처 기록을 버리지 않고
                // 판단기들에 '이번 프레임은 못 봤다'고만 알린다. 오래 못 보면 그때 모두 버린다.
                _ = swipe.process(palm: nil, time: time)
                _ = flick.process(palm: nil, time: time)
                _ = scroll.process(point: nil, isPose: false, time: time)
            } else {
                resetGestures()
            }
            return []
        }
        handVisible = true
        lastHandTime = time
        guard isEngaged else {
            readout.mode = .off
            mapper.reset()
            resetGestures()
            return []
        }
        readout.mode = .pointer
        if settings.freezeCursorOnGestureShapes && readout.shape.holdsCursorStill {
            stillShapeFrames += 1
        } else {
            stillShapeFrames = 0
        }
        let enterFrames = max(1, settings.freezeShapeFrames)
        let holdStill = stillShapeFrames >= enterFrames
        let holdStillBegan = stillShapeFrames == enterFrames

        // 확대·축소가 가장 먼저다. 확대·축소 모드 중에는 커서, 스크롤, 스와이프를 모두 멈춘다.
        // (엄지를 크게 벌리면 편 손바닥처럼 보일 수 있어, 모드 중에는 스와이프를 보지 않는다.)
        switch zoomStep(for: sample, time: time) {
        case .inactive:
            break
        case .began:
            readout.mode = .zooming
            let actions = rollbackRecentMoves()
            resetTwoFinger()
            freezeCursor()
            return actions
        case .zooming(let direction):
            readout.mode = .zooming
            resetTwoFinger()
            freezeCursor()
            if let direction = direction {
                return [.zoom(direction)]
            }
            return []
        case .holding:
            readout.mode = .zooming
            resetTwoFinger()
            freezeCursor()
            return []
        }

        // 다음은 두 손가락 손 모양. 옆으로 휙 넘기면 뒤로/앞으로, 그 밖의 움직임은 스크롤이다.
        let two = twoFingerInput(for: sample)
        let flickPhase = flickStep(for: two, time: time)
        switch flickPhase {
        case .fired(let direction):
            readout.mode = .coolingDown
            // 넘기기 직전에 움직인 커서를 되돌리고, 멈춰 둔 스크롤과 커서 이동은 버린다.
            var actions = rollbackRecentMoves()
            scroll.reset()
            heldScroll = .zero
            freezeCursor()
            // 트랙패드처럼: 두 손가락을 오른쪽으로 넘기면 뒤로 간다.
            let handMovedRight = direction == .right
            let back = settings.backForwardNaturalDirection ? handMovedRight : !handMovedRight
            actions.append(.navigate(back ? .back : .forward))
            return actions
        case .coolingDown:
            readout.mode = .coolingDown
            // 넘긴 직후 손을 되돌리는 동안에는 스크롤도 커서도 움직이지 않는다.
            scroll.reset()
            heldScroll = .zero
            freezeCursor()
            return []
        case .idle, .tracking:
            break
        }
        let flickTracking = flickPhase == .tracking

        // 스크롤 중에는 커서와 스와이프를 모두 멈춘다.
        switch scrollStep(for: two, time: time) {
        case .inactive:
            break
        case .began:
            readout.mode = .scrolling
            let actions = rollbackRecentMoves()
            freezeCursor()
            return actions
        case .scrolling(let amount):
            readout.mode = flickTracking ? .flickWatching : .scrolling
            freezeCursor()
            if flickTracking {
                // 옆으로 빠르게 움직이는 중: 넘기기일 수 있으니 스크롤을 잠시 쌓아 둔다.
                heldScroll += amount
                return []
            }
            let total = heldScroll + amount
            heldScroll = .zero
            return total == .zero ? [] : [.scroll(total)]
        case .holding:
            readout.mode = .scrolling
            freezeCursor()
            return []
        }

        var palmPhase = swipePhase(for: sample, time: time)
        if flickTracking && palmPhase == .idle {
            // 스크롤에 들어가기 전에 두 손가락을 옆으로 넘기는 중이면 커서를 잠시 멈춰 둔다.
            palmPhase = .tracking
        }
        switch palmPhase {
        case .fired(let direction):
            readout.mode = .coolingDown
            // 스와이프 직전 몇 프레임에 움직인 커서를 되돌리고, 멈춰 둔 이동은 버린다.
            var actions = rollbackRecentMoves()
            heldMove = .zero
            mapper.reset()
            switch direction {
            case .left, .right:
                // 트랙패드처럼: 손을 오른쪽으로 넘기면 왼쪽 데스크탑이 나온다.
                let handMovedRight = direction == .right
                let goLeft = settings.swipeNaturalDirection ? handMovedRight : !handMovedRight
                actions.append(.switchSpace(goLeft ? .left : .right))
            case .up:
                actions.append(.missionControl)
            case .down:
                actions.append(.appWindows)
            }
            return actions
        case .coolingDown:
            readout.mode = .coolingDown
            // 넘긴 직후 손을 되돌리는 동안에는 커서도 움직이지 않는다.
            heldMove = .zero
            mapper.reset()
            return []
        case .tracking:
            readout.mode = flickTracking ? .flickWatching : .swipeWatching
            if holdStill {
                // 커서를 멈춰 두는 모양이면, 스와이프가 아니어도 나중에 풀어 줄 이동을 모으지 않는다.
                let actions = holdStillBegan ? rollbackRecentMoves() : []
                heldMove = .zero
                mapper.reset()
                return actions
            }
            if let delta = mapper.process(point: sample.point, time: time, screenWidth: screenWidth) {
                heldMove += delta
            }
            return []
        case .idle:
            if holdStill {
                // 손바닥·두 손가락·주먹: 커서를 그 자리에 둔다. 모양이 바뀌던 몇 프레임의 이동도 되돌린다.
                readout.mode = .holdingStill
                let actions = holdStillBegan ? rollbackRecentMoves() : []
                heldMove = .zero
                mapper.reset()
                return actions
            }
            keepPrecision = true
            // 엄지를 접으면 느리게 (정밀 모드). 손 모양 판단에는 엄지를 쓰지 않으므로 검지 손 모양은 그대로다.
            let factor = precision.process(spread: readout.thumbSpread, time: time)
            readout.mode = precision.isActive ? .precisionPointer : .pointer
            let delta = mapper.process(point: sample.point, time: time, screenWidth: screenWidth).map { $0 * factor }
            let held = heldMove
            heldMove = .zero
            // 스와이프가 아니었으면 멈춰 둔 이동을 이번 이동과 합쳐 보낸다.
            guard delta != nil || held.length > 0 else { return [] }
            // 클릭하는 동안에는 작은 이동을 붙잡아 둔다. 드래그할 만큼 움직이면 그때 한꺼번에 보낸다.
            guard let total = clickHold.process(held + (delta ?? .zero), time: time) else { return [] }
            recordMove(total)
            return [.move(total)]
        }
    }

    /// 스크롤 중에는 커서를 멈추고 스와이프 기록도 버린다. 스크롤이 끝나면 그 자리에서 새 기준점을 잡는다.
    private func freezeCursor() {
        mapper.reset()
        swipe.resetHistory()
        heldMove = .zero
    }

    /// 직전 몇 프레임에 움직인 커서를 되돌리는 이동. 제스처에 들어가는 순간 쓴다.
    private func rollbackRecentMoves() -> [MouseAction] {
        let rollback = recentMoves.reduce(Vec2.zero, +)
        recentMoves.removeAll()
        return rollback.length > 0 ? [.move(-rollback)] : []
    }

    /// 두 손가락 손 모양 판단을 모두 버린다.
    private func resetTwoFinger() {
        scroll.reset()
        flick.resetHistory()
        heldScroll = .zero
    }

    /// 손을 놓치거나 클러치가 바뀌었을 때 모든 제스처 판단을 버린다. 쉬는 시간은 그대로 둔다.
    private func resetGestures() {
        swipe.resetHistory()
        resetTwoFinger()
        zoom.reset()
        precision.reset()
        readout.precision = false
        heldMove = .zero
        stillShapeFrames = 0
    }

    /// 손바닥 중심(사용자 기준 x)과, 검지·중지만 편 손 모양인지.
    private func twoFingerInput(for sample: HandSample) -> (point: Vec2?, isPose: Bool) {
        guard let pose = sample.pose,
              let center = pose.palmCenter(minConfidence: settings.minConfidence) else { return (nil, false) }
        let point = Vec2(settings.mirrorX ? -center.x : center.x, center.y)
        let isPose = pose.isTwoFingerPose(
            minConfidence: settings.minConfidence,
            extensionRatio: settings.openPalmExtensionRatio,
            foldRatio: settings.scrollFoldRatio
        )
        return (point, isPose)
    }

    /// 이번 프레임의 스크롤 판단. 꺼져 있거나 버튼을 누르고 있으면(드래그 중) 보지 않는다.
    private func scrollStep(for input: (point: Vec2?, isPose: Bool), time: Double) -> ScrollStep {
        guard settings.scrollEnabled, pressedButtons.isEmpty else {
            scroll.reset()
            return .inactive
        }
        return scroll.process(point: input.point, isPose: input.isPose, time: time)
    }

    /// 이번 프레임의 두 손가락 넘기기 판단. 꺼져 있거나 버튼을 누르고 있으면(드래그 중) 보지 않는다.
    private func flickStep(for input: (point: Vec2?, isPose: Bool), time: Double) -> SwipePhase {
        guard settings.backForwardEnabled, pressedButtons.isEmpty else {
            flick.resetHistory()
            heldScroll = .zero
            return .idle
        }
        return flick.process(palm: input.isPose ? input.point : nil, time: time)
    }

    /// 이번 프레임의 확대·축소 판단. 꺼져 있거나 버튼을 누르고 있으면(드래그 중) 보지 않는다.
    private func zoomStep(for sample: HandSample, time: Double) -> ZoomStep {
        guard settings.zoomEnabled, pressedButtons.isEmpty else {
            zoom.reset()
            return .inactive
        }
        guard let pose = sample.pose else {
            return zoom.process(ratio: nil, isStartPose: false, isHoldPose: false, time: time)
        }
        let minConfidence = settings.minConfidence
        let ratio = settings.openPalmExtensionRatio
        return zoom.process(
            ratio: pose.pinchRatio(minConfidence: minConfidence),
            isStartPose: pose.isZoomStartPose(minConfidence: minConfidence, extensionRatio: ratio),
            isHoldPose: pose.hasThreeFingersUp(minConfidence: minConfidence, extensionRatio: ratio),
            time: time
        )
    }

    /// 이번 프레임의 스와이프 판단. 꺼져 있거나 버튼을 누르고 있으면(드래그 중) 보지 않는다.
    private func swipePhase(for sample: HandSample, time: Double) -> SwipePhase {
        guard settings.swipeEnabled || settings.verticalSwipeEnabled, pressedButtons.isEmpty else {
            swipe.resetHistory()
            return .idle
        }
        var palm: Vec2?
        if let pose = sample.pose,
           pose.isOpenPalm(minConfidence: settings.minConfidence, extensionRatio: settings.openPalmExtensionRatio),
           let center = pose.palmCenter(minConfidence: settings.minConfidence) {
            // 앞면 카메라 거울상을 보정해 '사용자 기준' 가로 위치로 바꾼다.
            palm = Vec2(settings.mirrorX ? -center.x : center.x, center.y)
        }
        return swipe.process(palm: palm, time: time)
    }

    /// 물건 스위치 판정 결과를 알린다 (여유 두기를 거친 켜짐·꺼짐).
    /// '켜는 방법'이 물건을 허락하지 않으면 켜지지 않는다.
    public func setObjectHeld(_ held: Bool) -> [MouseAction] {
        let value = held && settings.activation.allowsObject
        guard value != objectClutchOn else { return [] }
        return transition { objectClutchOn = value }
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
            clickHold.reset()
        }
        resetGestures()
        readout.engaged = nowEngaged
        if !nowEngaged { readout.mode = .off }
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
                    clickHold.buttonDown()
                    actions.append(.buttonDown(button))
                }
            } else if was && !now {
                if pressedButtons.contains(button) {
                    pressedButtons.remove(button)
                    if pressedButtons.isEmpty { clickHold.buttonUp() }
                    actions.append(.buttonUp(button))
                }
            }
        }
        return actions
    }
}
