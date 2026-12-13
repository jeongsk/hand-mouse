import Foundation

public enum ClutchMode: String, Codable, CaseIterable, Identifiable {
    /// 키를 누르고 있는 동안만 켜짐 (기본)
    case holdKey
    /// 키를 단독으로 한 번 눌렀다 떼면 켜짐, 다시 그러면 꺼짐
    case toggleKey

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .holdKey: return "키를 누르는 동안"
        case .toggleKey: return "키를 눌러 켜고 끄기"
        }
    }
}

/// 손모양 가이드를 띄울 곳.
public enum GuidePosition: String, Codable, CaseIterable, Identifiable {
    case bottomRight
    case bottomLeft
    case topRight
    case topLeft
    /// 커서 옆을 따라다닌다.
    case nearCursor

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .bottomRight: return "화면 오른쪽 아래"
        case .bottomLeft: return "화면 왼쪽 아래"
        case .topRight: return "화면 오른쪽 위"
        case .topLeft: return "화면 왼쪽 위"
        case .nearCursor: return "커서 옆 따라다니기"
        }
    }
}

/// 커서 기준점으로 쓸 손 관절.
public enum HandJoint: String, Codable, CaseIterable, Identifiable {
    case indexTip
    case indexMCP
    case middleMCP
    case wrist

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .indexTip: return "검지 끝"
        case .indexMCP: return "검지 뿌리 관절"
        case .middleMCP: return "중지 뿌리 관절 (손바닥 중심 근처)"
        case .wrist: return "손목"
        }
    }
}

/// 앱 설정. 새 항목이 생겨도 예전 저장값을 읽을 수 있도록 없는 키는 기본값으로 채운다.
public struct HandMouseSettings: Equatable {
    // 클러치와 클릭 키
    /// 클러치를 켜는 방법: 키, 등록한 물건, 둘 중 하나.
    public var activation: ActivationSource = .key
    public var clutchMode: ClutchMode = .holdKey
    public var clutchKey: ModifierKey = .leftOption
    public var leftClickKey: ModifierKey = .leftCommand
    public var rightClickKey: ModifierKey = .leftControl

    // 손 추적
    public var referenceJoint: HandJoint = .indexTip
    /// 이보다 신뢰도가 낮은 관절은 손을 놓친 것으로 본다.
    public var minConfidence: Double = 0.3
    /// 프레임 사이가 이보다 벌어지면(초) 기준점을 다시 잡는다.
    public var maxFrameGap: Double = 0.25

    // 1€ 필터. 위치 단위는 '카메라 화면 폭' (0~1), 시간 단위는 초.
    public var minCutoff: Double = 1.0
    public var beta: Double = 10.0
    public var derivativeCutoff: Double = 1.0

    // 포인터 매핑
    /// 전체 속도 배율.
    public var speed: Double = 1.0
    /// 느리게 움직일 때의 이득 (화면 폭 / 카메라 화면 폭).
    public var lowGain: Double = 1.5
    /// 빠르게 움직일 때의 이득.
    public var highGain: Double = 9.0
    /// 이 속도(카메라 화면 폭/초) 이하이면 lowGain.
    public var accelLowSpeed: Double = 0.05
    /// 이 속도 이상이면 highGain. 사이는 부드럽게 잇는다.
    public var accelHighSpeed: Double = 0.8
    /// 이보다 작은 움직임(카메라 화면 폭 단위)은 쌓아 두었다가 넘을 때 한꺼번에 보낸다.
    public var deadzone: Double = 0.0008
    /// 앞면 카메라 영상은 거울처럼 뒤집혀 있어 가로축을 뒤집는다.
    public var mirrorX: Bool = true
    public var invertY: Bool = false
    /// 세로 이동 배율. 손을 위아래로 움직이는 폭이 좁으면 보정 마법사가 키운다.
    public var verticalGain: Double = 1.0
    /// 손을 멈춘 뒤 다시 움직이기 시작할 때는 미세 떨림 무시 폭의 이 배수만큼 움직여야 커서가 따라간다.
    /// 멈춰 있는 동안의 떨림이 커서를 끌고 다니지 않게 한다. 1이면 끈다.
    public var restStartFactor: Double = 2.5
    /// 커서 이동이 이 시간(초) 동안 없으면 '멈춘 손'으로 본다.
    public var restDelay: Double = 0.3

    // 클릭할 때 커서 붙잡기
    /// 클릭 키를 누르고 있는 동안과 뗀 직후 잠깐 커서를 그 자리에 붙잡아, 클릭이 밀리거나 짧은 드래그가 되지 않게 한다.
    public var clickStabilizeEnabled: Bool = true
    /// 클릭 키를 누른 채 이 거리(화면 포인트)보다 많이 움직이면 드래그로 보고 커서를 풀어 준다.
    public var clickHoldDistance: Double = 12
    /// 클릭 키를 뗀 뒤 커서를 붙잡아 둘 시간(초). 더블클릭 사이에 커서가 밀리지 않게 한다.
    public var clickSettleTime: Double = 0.3

    // 정밀 모드
    /// 검지로 가리키는 동안 엄지를 접으면 커서를 느리게 한다.
    public var precisionEnabled: Bool = true
    /// 정밀 모드일 때 커서 속도 배율.
    public var precisionFactor: Double = 0.3
    /// 엄지 벌어짐(엄지 끝~새끼 뿌리 거리 / 손바닥 폭)이 이보다 작으면 접은 것으로 본다.
    public var precisionEnterSpread: Double = 0.6
    /// 엄지 벌어짐이 이보다 크면 다시 편 것으로 본다. 사이 값에서는 지금 상태를 유지한다.
    public var precisionExitSpread: Double = 0.75
    /// 엄지가 가려 보이지 않으면 접은 것으로 본다 (보정 마법사가 정한다).
    public var precisionThumbUnseenIsFolded: Bool = false

    // 보정 마법사
    /// 마지막으로 보정한 때 (1970년부터 초). 0이면 아직 보정하지 않았다.
    public var calibratedAt: Double = 0

    /// 클러치를 놓을 때 직전 몇 프레임의 이동을 되돌릴지. 손을 내리며 커서가 튀는 것을 막는다. 0이면 끈다.
    public var releaseRollbackFrames: Int = 2
    /// 손바닥·두 손가락·주먹 모양일 때는 커서를 멈춘다. 검지로 가리키는 손일 때만 커서가 움직인다.
    public var freezeCursorOnGestureShapes: Bool = true
    /// 그 모양이 이 프레임 수만큼 이어져야 커서를 멈춘다. 한 프레임 잘못 본 것으로 커서가 끊기지 않게 한다.
    public var freezeShapeFrames: Int = 2

    // 손바닥 스와이프로 데스크탑 전환
    /// 클러치가 켜진 동안 다섯 손가락을 편 손바닥을 옆으로 휙 넘기면 데스크탑(Space)을 넘긴다.
    public var swipeEnabled: Bool = true
    /// 트랙패드처럼: 손을 왼쪽으로 넘기면 오른쪽 데스크탑으로 간다. 끄면 손이 가는 쪽 데스크탑으로 간다.
    public var swipeNaturalDirection: Bool = true
    /// 이 시간(초) 안에 가로로 swipeMinDistance 이상 움직이면 스와이프로 본다.
    public var swipeWindow: Double = 0.35
    /// 스와이프로 볼 가로 이동 거리 (카메라 화면 폭 단위).
    public var swipeMinDistance: Double = 0.12
    /// 이 속도(카메라 화면 폭/초) 이상으로 편 손바닥이 옆으로 움직이면 커서를 멈추고 스와이프인지 지켜본다.
    public var swipeStartSpeed: Double = 0.4
    /// 가로 이동이 세로 이동의 몇 배 이상이어야 하는지.
    public var swipeDirectionRatio: Double = 2.0
    /// 한 번 넘긴 뒤 다시 넘기지 않는 시간(초). 손을 되돌리는 동작이 반대로 넘기지 않게 한다.
    public var swipeCooldown: Double = 0.7
    /// 손끝이 손목에서 둘째 마디보다 몇 배 멀어야 손가락을 편 것으로 볼지.
    public var openPalmExtensionRatio: Double = 1.15

    // 손바닥 위아래 스와이프로 Mission Control, 앱 창 보기
    /// 클러치가 켜진 동안 편 손바닥을 위로 휙 올리면 Mission Control, 아래로 내리면 지금 앱의 창 모아 보기.
    public var verticalSwipeEnabled: Bool = true
    /// 위아래 스와이프로 볼 세로 이동 거리 (카메라 화면 폭 단위). 판단 시간·속도·엄격함·쉬는 시간은 가로 스와이프와 같이 쓴다.
    public var verticalSwipeMinDistance: Double = 0.10

    // 두 손가락 스크롤
    /// 클러치가 켜진 동안 검지와 중지만 편 손을 움직이면 스크롤한다. 그동안 커서는 멈춘다.
    public var scrollEnabled: Bool = true
    /// 손을 카메라 화면 폭만큼 움직였을 때 내용이 움직일 거리(화면 포인트).
    public var scrollSpeed: Double = 3000
    /// 트랙패드처럼: 손을 올리면 내용도 올라간다. 끄면 반대.
    public var scrollNaturalDirection: Bool = true
    /// 손을 옆으로 움직이면 가로로도 스크롤한다.
    public var scrollHorizontalEnabled: Bool = true
    /// 약지·새끼의 끝이 손목에서 둘째 마디보다 이 배수보다 가까워야 접은 것으로 본다.
    public var scrollFoldRatio: Double = 1.0
    /// 두 손가락 모양이 이 프레임 수만큼 이어져야 스크롤을 시작한다 (30fps에서 3프레임 = 0.1초).
    public var scrollEnterFrames: Int = 3

    // 두 손가락 옆 넘기기로 뒤로/앞으로
    /// 클러치가 켜진 동안 검지·중지만 편 손을 옆으로 휙 넘기면 뒤로/앞으로 간다 (Command+[ / Command+]).
    public var backForwardEnabled: Bool = true
    /// 트랙패드처럼: 손을 오른쪽으로 넘기면 뒤로, 왼쪽이면 앞으로. 끄면 반대.
    public var backForwardNaturalDirection: Bool = true
    /// 이 시간(초) 안에 옆으로 backForwardMinDistance 이상 움직이면 넘긴 것으로 본다.
    public var backForwardWindow: Double = 0.25
    /// 넘긴 것으로 볼 가로 이동 거리 (카메라 화면 폭 단위).
    public var backForwardMinDistance: Double = 0.12
    /// 이 속도(카메라 화면 폭/초) 이상으로 옆으로 움직이면 스크롤을 잠시 멈추고 넘기는지 지켜본다.
    /// 이보다 느린 가로 이동은 그냥 가로 스크롤이다.
    public var backForwardStartSpeed: Double = 0.6
    /// 가로 이동이 세로 이동의 몇 배 이상이어야 하는지. 빠른 세로 스크롤이 넘기기로 잡히지 않게 한다.
    public var backForwardDirectionRatio: Double = 2.5
    /// 한 번 넘긴 뒤 다시 넘기지 않는 시간(초). 그동안 스크롤과 커서도 멈춘다.
    public var backForwardCooldown: Double = 0.7

    // 엄지·검지로 확대·축소
    /// 클러치가 켜진 동안 중지·약지·새끼는 펴고 검지를 굽혀 엄지 쪽으로 모은 손('OK' 모양)으로 들어가,
    /// 엄지와 검지를 벌리면 확대, 오므리면 축소한다 (Command+= / Command+-).
    /// 손가락 끝이 가까우면 인식이 흔들려 기본으로 꺼 둔다.
    public var zoomEnabled: Bool = false
    /// 한 칸의 크기. 엄지·검지 간격(손바닥 폭 대비)이 이만큼 바뀌면 한 번 확대·축소한다. 클수록 덜 민감하다.
    public var zoomStepSize: Double = 0.35
    /// 한 번 확대·축소한 뒤 다시 보내기까지 쉬는 시간(초).
    public var zoomMinInterval: Double = 0.15
    /// 'OK' 손 모양이 이 프레임 수만큼 이어져야 확대·축소 모드에 들어간다.
    public var zoomEnterFrames: Int = 4

    // 물건 스위치
    /// 물건을 쥐었는지 확인하는 간격(초). 손 추적은 매 프레임, 물건 확인은 이 간격으로만 돈다.
    public var objectCheckInterval: Double = 0.35
    /// 연속 이 횟수만큼 '쥠'으로 판정되면 켠다.
    public var objectOnCount: Int = 2
    /// 마지막 '쥠' 판정에서 이 시간(초)이 지나도록 다시 '쥠'이 없으면 끈다. 잠깐 가려져도 끊기지 않게 하는 여유.
    public var objectOffDelay: Double = 1.0
    /// 판정 기준에 더하는 값. 올리면 더 쉽게 켜지고(못 켜짐이 줄고), 내리면 덜 켜진다(잘못 켜짐이 준다).
    public var objectSensitivity: Double = 0
    /// 손을 감싸는 사각형을 몇 배로 넓혀 잘라 볼지. 펜이 손 밖으로 길게 나오면 키운다.
    public var objectCropScale: Double = 1.8

    // 손모양 가이드
    /// 손 조작이 켜진 동안 화면 구석에 손 뼈대와 지금 알아본 손 모양을 띄운다.
    public var guideEnabled: Bool = true
    /// 가이드를 띄울 곳.
    public var guidePosition: GuidePosition = .bottomRight
    /// 가이드 크기 배율.
    public var guideScale: Double = 1.0

    public init() {}

    public var objectSwitchConfig: ObjectSwitchDebouncer.Config {
        var c = ObjectSwitchDebouncer.Config()
        c.onCount = objectOnCount
        c.offDelay = objectOffDelay
        return c
    }

    var backForwardConfig: SwipeDetector.Config {
        var c = SwipeDetector.Config()
        c.horizontalEnabled = true
        c.verticalEnabled = false
        c.window = backForwardWindow
        c.minDistance = backForwardMinDistance
        c.startSpeed = backForwardStartSpeed
        c.directionRatio = backForwardDirectionRatio
        c.cooldown = backForwardCooldown
        c.maxFrameGap = maxFrameGap
        return c
    }

    var zoomConfig: PinchZoomTracker.Config {
        var c = PinchZoomTracker.Config()
        c.stepSize = zoomStepSize
        c.minInterval = zoomMinInterval
        c.enterFrames = zoomEnterFrames
        c.maxFrameGap = maxFrameGap
        return c
    }

    var scrollConfig: ScrollTracker.Config {
        var c = ScrollTracker.Config()
        c.speed = scrollSpeed
        c.naturalDirection = scrollNaturalDirection
        c.horizontalEnabled = scrollHorizontalEnabled
        c.enterFrames = scrollEnterFrames
        c.exitFrames = scrollEnterFrames
        c.maxFrameGap = maxFrameGap
        return c
    }

    var swipeConfig: SwipeDetector.Config {
        var c = SwipeDetector.Config()
        c.horizontalEnabled = swipeEnabled
        c.verticalEnabled = verticalSwipeEnabled
        c.verticalMinDistance = verticalSwipeMinDistance
        c.window = swipeWindow
        c.minDistance = swipeMinDistance
        c.startSpeed = swipeStartSpeed
        c.directionRatio = swipeDirectionRatio
        c.cooldown = swipeCooldown
        c.maxFrameGap = maxFrameGap
        return c
    }

    public var clickStabilizerConfig: ClickStabilizer.Config {
        var c = ClickStabilizer.Config()
        c.enabled = clickStabilizeEnabled
        c.holdDistance = clickHoldDistance
        c.settleTime = clickSettleTime
        return c
    }

    public var precisionConfig: PrecisionTracker.Config {
        var c = PrecisionTracker.Config()
        c.enabled = precisionEnabled
        c.factor = precisionFactor
        c.enterSpread = precisionEnterSpread
        c.exitSpread = max(precisionExitSpread, precisionEnterSpread)
        c.unseenThumbIsFolded = precisionThumbUnseenIsFolded
        return c
    }

    public static let `default` = HandMouseSettings()

    /// 보정 마법사가 바꾸는 값들만 기본값으로 되돌린 설정. 나머지 설정은 그대로 둔다.
    public func resettingCalibration() -> HandMouseSettings {
        var s = self
        let d = HandMouseSettings.default
        for key in Self.calibratedKeys {
            key.copy(from: d, to: &s)
        }
        return s
    }

    /// 보정 마법사가 정하는 값.
    public enum CalibratedKey: CaseIterable {
        case speed, accelLowSpeed, accelHighSpeed, deadzone, verticalGain
        case openPalmExtensionRatio, scrollFoldRatio
        case precisionEnterSpread, precisionExitSpread, precisionThumbUnseenIsFolded
        case calibratedAt

        func copy(from source: HandMouseSettings, to target: inout HandMouseSettings) {
            switch self {
            case .speed: target.speed = source.speed
            case .accelLowSpeed: target.accelLowSpeed = source.accelLowSpeed
            case .accelHighSpeed: target.accelHighSpeed = source.accelHighSpeed
            case .deadzone: target.deadzone = source.deadzone
            case .verticalGain: target.verticalGain = source.verticalGain
            case .openPalmExtensionRatio: target.openPalmExtensionRatio = source.openPalmExtensionRatio
            case .scrollFoldRatio: target.scrollFoldRatio = source.scrollFoldRatio
            case .precisionEnterSpread: target.precisionEnterSpread = source.precisionEnterSpread
            case .precisionExitSpread: target.precisionExitSpread = source.precisionExitSpread
            case .precisionThumbUnseenIsFolded: target.precisionThumbUnseenIsFolded = source.precisionThumbUnseenIsFolded
            case .calibratedAt: target.calibratedAt = source.calibratedAt
            }
        }
    }

    public static var calibratedKeys: [CalibratedKey] { CalibratedKey.allCases }

    /// 설정 화면에서 같은 키를 두 역할에 고르면 알려 준다.
    public var keyConflicts: [String] {
        var problems: [String] = []
        if clutchKey == leftClickKey { problems.append("클러치 키와 왼쪽 클릭 키가 같아요.") }
        if clutchKey == rightClickKey { problems.append("클러치 키와 오른쪽 클릭 키가 같아요.") }
        if leftClickKey == rightClickKey { problems.append("왼쪽 클릭 키와 오른쪽 클릭 키가 같아요.") }
        return problems
    }
}

extension HandMouseSettings: Codable {
    private enum CodingKeys: String, CodingKey {
        case activation, clutchMode, clutchKey, leftClickKey, rightClickKey
        case referenceJoint, minConfidence, maxFrameGap
        case minCutoff, beta, derivativeCutoff
        case speed, lowGain, highGain, accelLowSpeed, accelHighSpeed, deadzone, mirrorX, invertY
        case verticalGain, restStartFactor, restDelay
        case clickStabilizeEnabled, clickHoldDistance, clickSettleTime
        case precisionEnabled, precisionFactor, precisionEnterSpread, precisionExitSpread, precisionThumbUnseenIsFolded
        case calibratedAt
        case releaseRollbackFrames
        case swipeEnabled, swipeNaturalDirection, swipeWindow, swipeMinDistance, swipeStartSpeed
        case swipeDirectionRatio, swipeCooldown, openPalmExtensionRatio
        case verticalSwipeEnabled, verticalSwipeMinDistance
        case scrollEnabled, scrollSpeed, scrollNaturalDirection, scrollHorizontalEnabled, scrollFoldRatio, scrollEnterFrames
        case backForwardEnabled, backForwardNaturalDirection, backForwardWindow, backForwardMinDistance
        case backForwardStartSpeed, backForwardDirectionRatio, backForwardCooldown
        case zoomEnabled, zoomStepSize, zoomMinInterval, zoomEnterFrames
        case objectCheckInterval, objectOnCount, objectOffDelay, objectSensitivity, objectCropScale
        case guideEnabled, guidePosition, guideScale
        case freezeCursorOnGestureShapes, freezeShapeFrames
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        var s = HandMouseSettings()
        func read<T: Decodable>(_ key: CodingKeys, into value: inout T) {
            if let v = try? c.decodeIfPresent(T.self, forKey: key) { value = v }
        }
        read(.activation, into: &s.activation)
        read(.clutchMode, into: &s.clutchMode)
        read(.clutchKey, into: &s.clutchKey)
        read(.leftClickKey, into: &s.leftClickKey)
        read(.rightClickKey, into: &s.rightClickKey)
        read(.referenceJoint, into: &s.referenceJoint)
        read(.minConfidence, into: &s.minConfidence)
        read(.maxFrameGap, into: &s.maxFrameGap)
        read(.minCutoff, into: &s.minCutoff)
        read(.beta, into: &s.beta)
        read(.derivativeCutoff, into: &s.derivativeCutoff)
        read(.speed, into: &s.speed)
        read(.lowGain, into: &s.lowGain)
        read(.highGain, into: &s.highGain)
        read(.accelLowSpeed, into: &s.accelLowSpeed)
        read(.accelHighSpeed, into: &s.accelHighSpeed)
        read(.deadzone, into: &s.deadzone)
        read(.mirrorX, into: &s.mirrorX)
        read(.invertY, into: &s.invertY)
        read(.verticalGain, into: &s.verticalGain)
        read(.restStartFactor, into: &s.restStartFactor)
        read(.restDelay, into: &s.restDelay)
        read(.clickStabilizeEnabled, into: &s.clickStabilizeEnabled)
        read(.clickHoldDistance, into: &s.clickHoldDistance)
        read(.clickSettleTime, into: &s.clickSettleTime)
        read(.precisionEnabled, into: &s.precisionEnabled)
        read(.precisionFactor, into: &s.precisionFactor)
        read(.precisionEnterSpread, into: &s.precisionEnterSpread)
        read(.precisionExitSpread, into: &s.precisionExitSpread)
        read(.precisionThumbUnseenIsFolded, into: &s.precisionThumbUnseenIsFolded)
        read(.calibratedAt, into: &s.calibratedAt)
        read(.releaseRollbackFrames, into: &s.releaseRollbackFrames)
        read(.swipeEnabled, into: &s.swipeEnabled)
        read(.swipeNaturalDirection, into: &s.swipeNaturalDirection)
        read(.swipeWindow, into: &s.swipeWindow)
        read(.swipeMinDistance, into: &s.swipeMinDistance)
        read(.swipeStartSpeed, into: &s.swipeStartSpeed)
        read(.swipeDirectionRatio, into: &s.swipeDirectionRatio)
        read(.swipeCooldown, into: &s.swipeCooldown)
        read(.openPalmExtensionRatio, into: &s.openPalmExtensionRatio)
        read(.verticalSwipeEnabled, into: &s.verticalSwipeEnabled)
        read(.verticalSwipeMinDistance, into: &s.verticalSwipeMinDistance)
        read(.scrollEnabled, into: &s.scrollEnabled)
        read(.scrollSpeed, into: &s.scrollSpeed)
        read(.scrollNaturalDirection, into: &s.scrollNaturalDirection)
        read(.scrollHorizontalEnabled, into: &s.scrollHorizontalEnabled)
        read(.scrollFoldRatio, into: &s.scrollFoldRatio)
        read(.scrollEnterFrames, into: &s.scrollEnterFrames)
        read(.backForwardEnabled, into: &s.backForwardEnabled)
        read(.backForwardNaturalDirection, into: &s.backForwardNaturalDirection)
        read(.backForwardWindow, into: &s.backForwardWindow)
        read(.backForwardMinDistance, into: &s.backForwardMinDistance)
        read(.backForwardStartSpeed, into: &s.backForwardStartSpeed)
        read(.backForwardDirectionRatio, into: &s.backForwardDirectionRatio)
        read(.backForwardCooldown, into: &s.backForwardCooldown)
        read(.zoomEnabled, into: &s.zoomEnabled)
        read(.zoomStepSize, into: &s.zoomStepSize)
        read(.zoomMinInterval, into: &s.zoomMinInterval)
        read(.zoomEnterFrames, into: &s.zoomEnterFrames)
        read(.objectCheckInterval, into: &s.objectCheckInterval)
        read(.objectOnCount, into: &s.objectOnCount)
        read(.objectOffDelay, into: &s.objectOffDelay)
        read(.objectSensitivity, into: &s.objectSensitivity)
        read(.objectCropScale, into: &s.objectCropScale)
        read(.guideEnabled, into: &s.guideEnabled)
        read(.guidePosition, into: &s.guidePosition)
        read(.guideScale, into: &s.guideScale)
        read(.freezeCursorOnGestureShapes, into: &s.freezeCursorOnGestureShapes)
        read(.freezeShapeFrames, into: &s.freezeShapeFrames)
        self = s
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(activation, forKey: .activation)
        try c.encode(clutchMode, forKey: .clutchMode)
        try c.encode(clutchKey, forKey: .clutchKey)
        try c.encode(leftClickKey, forKey: .leftClickKey)
        try c.encode(rightClickKey, forKey: .rightClickKey)
        try c.encode(referenceJoint, forKey: .referenceJoint)
        try c.encode(minConfidence, forKey: .minConfidence)
        try c.encode(maxFrameGap, forKey: .maxFrameGap)
        try c.encode(minCutoff, forKey: .minCutoff)
        try c.encode(beta, forKey: .beta)
        try c.encode(derivativeCutoff, forKey: .derivativeCutoff)
        try c.encode(speed, forKey: .speed)
        try c.encode(lowGain, forKey: .lowGain)
        try c.encode(highGain, forKey: .highGain)
        try c.encode(accelLowSpeed, forKey: .accelLowSpeed)
        try c.encode(accelHighSpeed, forKey: .accelHighSpeed)
        try c.encode(deadzone, forKey: .deadzone)
        try c.encode(mirrorX, forKey: .mirrorX)
        try c.encode(invertY, forKey: .invertY)
        try c.encode(verticalGain, forKey: .verticalGain)
        try c.encode(restStartFactor, forKey: .restStartFactor)
        try c.encode(restDelay, forKey: .restDelay)
        try c.encode(clickStabilizeEnabled, forKey: .clickStabilizeEnabled)
        try c.encode(clickHoldDistance, forKey: .clickHoldDistance)
        try c.encode(clickSettleTime, forKey: .clickSettleTime)
        try c.encode(precisionEnabled, forKey: .precisionEnabled)
        try c.encode(precisionFactor, forKey: .precisionFactor)
        try c.encode(precisionEnterSpread, forKey: .precisionEnterSpread)
        try c.encode(precisionExitSpread, forKey: .precisionExitSpread)
        try c.encode(precisionThumbUnseenIsFolded, forKey: .precisionThumbUnseenIsFolded)
        try c.encode(calibratedAt, forKey: .calibratedAt)
        try c.encode(releaseRollbackFrames, forKey: .releaseRollbackFrames)
        try c.encode(swipeEnabled, forKey: .swipeEnabled)
        try c.encode(swipeNaturalDirection, forKey: .swipeNaturalDirection)
        try c.encode(swipeWindow, forKey: .swipeWindow)
        try c.encode(swipeMinDistance, forKey: .swipeMinDistance)
        try c.encode(swipeStartSpeed, forKey: .swipeStartSpeed)
        try c.encode(swipeDirectionRatio, forKey: .swipeDirectionRatio)
        try c.encode(swipeCooldown, forKey: .swipeCooldown)
        try c.encode(openPalmExtensionRatio, forKey: .openPalmExtensionRatio)
        try c.encode(verticalSwipeEnabled, forKey: .verticalSwipeEnabled)
        try c.encode(verticalSwipeMinDistance, forKey: .verticalSwipeMinDistance)
        try c.encode(scrollEnabled, forKey: .scrollEnabled)
        try c.encode(scrollSpeed, forKey: .scrollSpeed)
        try c.encode(scrollNaturalDirection, forKey: .scrollNaturalDirection)
        try c.encode(scrollHorizontalEnabled, forKey: .scrollHorizontalEnabled)
        try c.encode(scrollFoldRatio, forKey: .scrollFoldRatio)
        try c.encode(scrollEnterFrames, forKey: .scrollEnterFrames)
        try c.encode(backForwardEnabled, forKey: .backForwardEnabled)
        try c.encode(backForwardNaturalDirection, forKey: .backForwardNaturalDirection)
        try c.encode(backForwardWindow, forKey: .backForwardWindow)
        try c.encode(backForwardMinDistance, forKey: .backForwardMinDistance)
        try c.encode(backForwardStartSpeed, forKey: .backForwardStartSpeed)
        try c.encode(backForwardDirectionRatio, forKey: .backForwardDirectionRatio)
        try c.encode(backForwardCooldown, forKey: .backForwardCooldown)
        try c.encode(zoomEnabled, forKey: .zoomEnabled)
        try c.encode(zoomStepSize, forKey: .zoomStepSize)
        try c.encode(zoomMinInterval, forKey: .zoomMinInterval)
        try c.encode(zoomEnterFrames, forKey: .zoomEnterFrames)
        try c.encode(objectCheckInterval, forKey: .objectCheckInterval)
        try c.encode(objectOnCount, forKey: .objectOnCount)
        try c.encode(objectOffDelay, forKey: .objectOffDelay)
        try c.encode(objectSensitivity, forKey: .objectSensitivity)
        try c.encode(objectCropScale, forKey: .objectCropScale)
        try c.encode(guideEnabled, forKey: .guideEnabled)
        try c.encode(guidePosition, forKey: .guidePosition)
        try c.encode(guideScale, forKey: .guideScale)
        try c.encode(freezeCursorOnGestureShapes, forKey: .freezeCursorOnGestureShapes)
        try c.encode(freezeShapeFrames, forKey: .freezeShapeFrames)
    }
}
