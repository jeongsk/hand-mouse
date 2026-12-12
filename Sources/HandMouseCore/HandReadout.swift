import Foundation

/// 지금 알아본 손 모양. 손모양 가이드에 보여 주고, 제스처가 왜 안 잡히는지 볼 때 쓴다.
public enum HandShape: String, Equatable, Codable {
    /// 손을 못 찾았다.
    case none
    /// 네 손가락을 모두 편 손바닥 (스와이프).
    case openPalm
    /// 검지·중지만 편 손 (스크롤, 뒤로/앞으로).
    case twoFinger
    /// 검지만 편 손 (평소 커서).
    case pointing
    /// 중지·약지·새끼를 펴고 검지를 굽힌 'OK' 손 (확대·축소).
    case zoomStart
    /// 네 손가락을 모두 접은 손.
    case fist
    /// 그 밖의 모양.
    case other

    public var displayName: String {
        switch self {
        case .none: return "손 없음"
        case .openPalm: return "손바닥"
        case .twoFinger: return "두 손가락"
        case .pointing: return "검지"
        case .zoomStart: return "OK 손"
        case .fist: return "주먹"
        case .other: return "그 밖의 모양"
        }
    }

    /// 이 모양일 때는 커서를 움직이지 않는다 (설정에서 끌 수 있다).
    public var holdsCursorStill: Bool {
        switch self {
        case .openPalm, .twoFinger, .fist: return true
        default: return false
        }
    }
}

/// 이번 프레임에 엔진이 한 일. 가이드의 큰 글씨로 보여 준다.
public enum GestureMode: String, Equatable, Codable {
    /// 손 조작이 꺼져 있다.
    case off
    /// 손이 보이지 않는다.
    case searching
    /// 손은 보이지만 기준 관절의 신뢰도가 낮다.
    case lowConfidence
    /// 커서를 움직인다.
    case pointer
    /// 엄지를 접어 커서를 느리게 움직인다 (정밀 모드).
    case precisionPointer
    /// 편 손바닥이 빠르게 움직여 스와이프인지 지켜보는 중 (커서를 잠시 멈춤).
    case swipeWatching
    /// 두 손가락이 옆으로 빠르게 움직여 뒤로/앞으로인지 지켜보는 중.
    case flickWatching
    /// 두 손가락 스크롤 중.
    case scrolling
    /// 확대·축소 모드.
    case zooming
    /// 방금 제스처를 보내고 쉬는 중.
    case coolingDown
    /// 손바닥·두 손가락·주먹 모양이라 커서를 멈춰 둔 상태.
    case holdingStill

    public var displayName: String {
        switch self {
        case .off: return "대기"
        case .searching: return "손을 찾는 중"
        case .lowConfidence: return "손이 흐릿해요"
        case .pointer: return "포인터"
        case .precisionPointer: return "정밀 포인터"
        case .swipeWatching: return "손바닥 넘기는 중"
        case .flickWatching: return "두 손가락 넘기는 중"
        case .scrolling: return "스크롤"
        case .zooming: return "확대·축소"
        case .coolingDown: return "잠깐 쉬는 중"
        case .holdingStill: return "커서 멈춤"
        }
    }
}

/// 엔진이 보낸 제스처 하나.
public enum GestureEvent: String, Equatable, Codable {
    case spaceLeft, spaceRight, missionControl, appWindows, back, forward, zoomIn, zoomOut

    public var displayName: String {
        switch self {
        case .spaceLeft: return "← 왼쪽 데스크탑"
        case .spaceRight: return "오른쪽 데스크탑 →"
        case .missionControl: return "↑ Mission Control"
        case .appWindows: return "↓ 앱 창 보기"
        case .back: return "← 뒤로"
        case .forward: return "앞으로 →"
        case .zoomIn: return "확대 +"
        case .zoomOut: return "축소 −"
        }
    }

    /// 엔진 출력 중 제스처에 해당하는 것.
    public init?(action: MouseAction) {
        switch action {
        case .switchSpace(.left): self = .spaceLeft
        case .switchSpace(.right): self = .spaceRight
        case .missionControl: self = .missionControl
        case .appWindows: self = .appWindows
        case .navigate(.back): self = .back
        case .navigate(.forward): self = .forward
        case .zoom(.zoomIn): self = .zoomIn
        case .zoom(.zoomOut): self = .zoomOut
        default: return nil
        }
    }
}

/// 가이드에 그릴 한 프레임의 손 정보. 엔진이 프레임마다 채운다.
public struct HandReadout: Equatable {
    /// 손 조작이 켜져 있는지.
    public var engaged = false
    /// 손 관절들 (못 찾았으면 nil). 단위는 카메라 화면 폭, 왼쪽 위 원점, 거울상 보정 전.
    public var pose: HandPose?
    /// 커서 기준 관절 위치.
    public var pointer: Vec2?
    /// 엄지를 뺀 네 손가락의 상태.
    public var fingers: [Finger: FingerState] = [:]
    /// 엄지를 벌렸는지 (보이지 않으면 nil).
    public var thumbOut: Bool?
    /// 엄지 벌어짐 (엄지 끝~새끼 뿌리 거리 / 손바닥 폭). 보이지 않으면 nil.
    public var thumbSpread: Double?
    /// 정밀 모드(엄지를 접어 커서를 느리게)인지.
    public var precision = false
    public var shape: HandShape = .none
    public var mode: GestureMode = .off
    /// 마지막으로 보낸 제스처와 그 시간(초, 프레임 시간).
    public var lastEvent: GestureEvent?
    public var lastEventTime: Double?
    /// 이번 프레임 시간(초).
    public var time: Double = 0
    /// 영상 세로 길이를 가로 폭 단위로 잰 값 (16:9이면 0.5625).
    public var frameHeight: Double = 0.5625
    /// 관절을 믿을 만하다고 보는 신뢰도.
    public var minConfidence: Double = 0.3

    public init() {}

    /// 한 프레임의 손 추적 결과로 손 정보(관절, 손가락 상태, 손 모양)를 채운다. 엔진 상태(mode, engaged)는 건드리지 않는다.
    public mutating func fill(from sample: HandSample?, settings: HandMouseSettings, time: Double) {
        self.time = time
        minConfidence = settings.minConfidence
        pose = sample?.pose
        pointer = sample?.point
        if let h = sample?.frameHeight, h > 0 { frameHeight = h }
        guard let pose = sample?.pose, let sample = sample, sample.confidence >= settings.minConfidence else {
            fingers = [:]
            thumbOut = nil
            thumbSpread = nil
            shape = .none
            return
        }
        let c = settings.minConfidence
        fingers = pose.fingerStates(minConfidence: c, extensionRatio: settings.openPalmExtensionRatio, foldRatio: settings.scrollFoldRatio)
        thumbOut = pose.isThumbOut(minConfidence: c, spreadRatio: 0.9)
        thumbSpread = pose.thumbSpread(minConfidence: c)
        shape = pose.shape(minConfidence: c, extensionRatio: settings.openPalmExtensionRatio, foldRatio: settings.scrollFoldRatio)
    }

    /// 방금(within초 안에) 제스처를 보냈으면 그 제스처.
    public func recentEvent(within seconds: Double) -> GestureEvent? {
        guard let event = lastEvent, let t = lastEventTime, time - t >= 0, time - t <= seconds else { return nil }
        return event
    }
}

extension HandPose {
    /// 손 모양을 하나로 분류한다. 엔진이 제스처를 판단하는 규칙과 같은 판단을 쓴다.
    public func shape(minConfidence: Double, extensionRatio: Double, foldRatio: Double) -> HandShape {
        guard palmCenter(minConfidence: minConfidence) != nil else { return .none }
        if isOpenPalm(minConfidence: minConfidence, extensionRatio: extensionRatio) { return .openPalm }
        if isTwoFingerPose(minConfidence: minConfidence, extensionRatio: extensionRatio, foldRatio: foldRatio) { return .twoFinger }
        if isZoomStartPose(minConfidence: minConfidence, extensionRatio: extensionRatio) { return .zoomStart }
        let s = fingerStates(minConfidence: minConfidence, extensionRatio: extensionRatio, foldRatio: foldRatio)
        let down: (Finger) -> Bool = { s[$0]?.isDown ?? true }
        if s[.index] == .extended && down(.middle) && down(.ring) && down(.little) { return .pointing }
        if Finger.allCases.allSatisfy(down) { return .fist }
        return .other
    }
}

/// 손 뼈대를 그릴 때 잇는 관절 쌍.
public enum HandSkeleton {
    public static let bones: [(HandPoseJoint, HandPoseJoint)] = [
        (.wrist, .thumbCMC), (.thumbCMC, .thumbMP), (.thumbMP, .thumbIP), (.thumbIP, .thumbTip),
        (.wrist, .indexMCP), (.indexMCP, .indexPIP), (.indexPIP, .indexDIP), (.indexDIP, .indexTip),
        (.wrist, .middleMCP), (.middleMCP, .middlePIP), (.middlePIP, .middleDIP), (.middleDIP, .middleTip),
        (.wrist, .ringMCP), (.ringMCP, .ringPIP), (.ringPIP, .ringDIP), (.ringDIP, .ringTip),
        (.wrist, .littleMCP), (.littleMCP, .littlePIP), (.littlePIP, .littleDIP), (.littleDIP, .littleTip),
        // 손바닥 가로선
        (.indexMCP, .middleMCP), (.middleMCP, .ringMCP), (.ringMCP, .littleMCP),
    ]

    /// 손가락마다 뼈대 선의 관절들 (뿌리에서 끝으로). 손가락별 색을 칠할 때 쓴다.
    public static func chain(_ finger: Finger) -> [HandPoseJoint] {
        [finger.mcp, finger.pip, finger.dip, finger.tip]
    }

    public static let thumbChain: [HandPoseJoint] = [.thumbCMC, .thumbMP, .thumbIP, .thumbTip]
}
