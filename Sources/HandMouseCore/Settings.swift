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

    /// 클러치를 놓을 때 직전 몇 프레임의 이동을 되돌릴지. 손을 내리며 커서가 튀는 것을 막는다. 0이면 끈다.
    public var releaseRollbackFrames: Int = 2

    public init() {}

    public static let `default` = HandMouseSettings()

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
        case clutchMode, clutchKey, leftClickKey, rightClickKey
        case referenceJoint, minConfidence, maxFrameGap
        case minCutoff, beta, derivativeCutoff
        case speed, lowGain, highGain, accelLowSpeed, accelHighSpeed, deadzone, mirrorX, invertY
        case releaseRollbackFrames
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        var s = HandMouseSettings()
        func read<T: Decodable>(_ key: CodingKeys, into value: inout T) {
            if let v = try? c.decodeIfPresent(T.self, forKey: key) { value = v }
        }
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
        read(.releaseRollbackFrames, into: &s.releaseRollbackFrames)
        self = s
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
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
        try c.encode(releaseRollbackFrames, forKey: .releaseRollbackFrames)
    }
}
