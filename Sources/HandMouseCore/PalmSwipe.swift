import Foundation

/// 손바닥 스와이프 판단에 쓰는 손 관절. Vision의 관절 이름과 일대일로 맞는다.
public enum HandPoseJoint: String, CaseIterable, Hashable, Codable {
    case wrist
    case thumbIP, thumbTip
    case indexMCP, indexPIP, indexTip
    case middleMCP, middlePIP, middleTip
    case ringMCP, ringPIP, ringTip
    case littleMCP, littlePIP, littleTip
}

/// 관절 하나의 위치와 신뢰도. 위치 단위는 HandSample.point와 같다 (카메라 화면 폭, 왼쪽 위 원점).
public struct PoseJoint: Equatable {
    public var point: Vec2
    public var confidence: Double

    public init(_ point: Vec2, confidence: Double = 1) {
        self.point = point
        self.confidence = confidence
    }
}

/// 한 프레임의 손 관절들. 못 찾은 관절은 빠져 있을 수 있다.
public struct HandPose: Equatable {
    public var joints: [HandPoseJoint: PoseJoint]

    public init(joints: [HandPoseJoint: PoseJoint] = [:]) {
        self.joints = joints
    }

    public subscript(_ joint: HandPoseJoint) -> PoseJoint? {
        get { joints[joint] }
        set { joints[joint] = newValue }
    }

    /// 신뢰도가 minConfidence 이상인 관절 위치.
    public func point(_ joint: HandPoseJoint, minConfidence: Double) -> Vec2? {
        guard let j = joints[joint], j.confidence >= minConfidence else { return nil }
        return j.point
    }

    /// 손바닥 중심: 손목과 네 손가락 뿌리 관절의 평균. 하나라도 없으면 nil.
    public func palmCenter(minConfidence: Double) -> Vec2? {
        let names: [HandPoseJoint] = [.wrist, .indexMCP, .middleMCP, .ringMCP, .littleMCP]
        var sum = Vec2.zero
        for name in names {
            guard let p = point(name, minConfidence: minConfidence) else { return nil }
            sum += p
        }
        return sum * (1 / Double(names.count))
    }

    /// 다섯 손가락을 모두 편 손바닥인지.
    ///
    /// - 네 손가락: 손목에서 손끝까지가 손목에서 둘째 마디(PIP)까지보다 `extensionRatio`배 이상 멀면 편 것으로 본다.
    ///   접은 손가락은 끝이 손바닥 쪽으로 돌아와 이 비율이 1 아래로 떨어진다.
    /// - 엄지: 엄지 끝이 새끼손가락 뿌리에서 손바닥 폭(검지 뿌리~새끼 뿌리)의 `thumbSpreadRatio`배 이상 떨어져 있으면 편 것으로 본다.
    ///   엄지를 손바닥 안으로 접으면 끝이 중지·약지 뿌리 근처로 와서 이 거리가 줄어든다.
    public func isOpenPalm(minConfidence: Double, extensionRatio: Double, thumbSpreadRatio: Double = 1.3) -> Bool {
        guard let wrist = point(.wrist, minConfidence: minConfidence) else { return false }
        let fingers: [(HandPoseJoint, HandPoseJoint)] = [
            (.indexPIP, .indexTip),
            (.middlePIP, .middleTip),
            (.ringPIP, .ringTip),
            (.littlePIP, .littleTip),
        ]
        for (pipName, tipName) in fingers {
            guard let pip = point(pipName, minConfidence: minConfidence),
                  let tip = point(tipName, minConfidence: minConfidence) else { return false }
            let toPip = (pip - wrist).length
            guard toPip > 0 else { return false }
            if (tip - wrist).length < toPip * extensionRatio { return false }
        }
        guard let thumbTip = point(.thumbTip, minConfidence: minConfidence),
              let indexMCP = point(.indexMCP, minConfidence: minConfidence),
              let littleMCP = point(.littleMCP, minConfidence: minConfidence) else { return false }
        let palmWidth = (indexMCP - littleMCP).length
        guard palmWidth > 0 else { return false }
        return (thumbTip - littleMCP).length >= palmWidth * thumbSpreadRatio
    }
}

/// 넘길 데스크탑(Space) 방향. macOS 단축키 Control+왼쪽/오른쪽 화살표와 같다.
public enum SpaceDirection: String, Equatable, Codable {
    /// 왼쪽 데스크탑으로 (Control+←)
    case left
    /// 오른쪽 데스크탑으로 (Control+→)
    case right
}

/// 스와이프 판단기의 한 프레임 결과.
public enum SwipePhase: Equatable {
    /// 스와이프와 무관. 커서는 평소처럼 움직인다.
    case idle
    /// 편 손바닥이 옆으로 빠르게 움직이는 중. 스와이프일 수 있으니 커서를 잠시 멈춘다.
    case tracking
    /// 스와이프로 판단했다. 손이 움직인 방향(사용자 기준)을 알려 준다.
    case fired(handMovedRight: Bool)
    /// 방금 넘긴 직후라 쉬는 중. 손을 되돌리는 동작이 반대로 넘기지 않게 한다.
    case coolingDown
}

/// 편 손바닥의 가로 스와이프를 찾는다. 카메라·Vision에 기대지 않아 테스트로 확인할 수 있다.
///
/// 입력 x는 '사용자 기준' 가로 위치다 (오른쪽으로 갈수록 커짐). 거울상 보정은 부르는 쪽에서 한다.
public struct SwipeDetector {
    public struct Config: Equatable {
        /// 이 시간(초) 안의 이동만 본다.
        public var window: Double = 0.3
        /// 창 안에서 가로로 이만큼(카메라 화면 폭 단위) 움직이면 스와이프.
        public var minDistance: Double = 0.15
        /// 가로 이동이 세로 이동의 몇 배 이상이어야 하는지.
        public var directionRatio: Double = 2.0
        /// 창 안의 평균 가로 속도(카메라 화면 폭/초)가 이 이상이면 스와이프 후보로 보고 커서를 멈춘다.
        public var startSpeed: Double = 0.5
        /// 넘긴 뒤 쉬는 시간(초).
        public var cooldown: Double = 0.7
        /// 프레임 사이가 이보다 벌어지면(초) 기록을 버린다.
        public var maxFrameGap: Double = 0.25

        public init() {}
    }

    public var config: Config
    private var history: [(time: Double, point: Vec2)] = []
    private var cooldownUntil: Double = -Double.infinity

    public init(config: Config = Config()) {
        self.config = config
    }

    /// 손을 놓쳤거나 클러치가 바뀌었을 때 기록을 버린다. 쉬는 시간은 그대로 둔다.
    public mutating func resetHistory() {
        history.removeAll()
    }

    /// 한 프레임을 넣는다. palm은 편 손바닥일 때의 손바닥 중심(사용자 기준 x), 아니면 nil.
    public mutating func process(palm: Vec2?, time: Double) -> SwipePhase {
        if time < cooldownUntil {
            history.removeAll()
            return .coolingDown
        }
        guard let palm = palm else {
            history.removeAll()
            return .idle
        }
        if let last = history.last, time - last.time > config.maxFrameGap || time < last.time {
            history.removeAll()
        }
        history.append((time, palm))
        history.removeAll { time - $0.time > config.window }

        guard let first = history.first, history.count >= 2 else { return .idle }
        let dx = palm.x - first.point.x
        let dy = palm.y - first.point.y
        let dt = time - first.time
        let horizontal = abs(dx) >= config.directionRatio * abs(dy)

        if horizontal && abs(dx) >= config.minDistance {
            cooldownUntil = time + config.cooldown
            history.removeAll()
            return .fired(handMovedRight: dx > 0)
        }
        if horizontal && dt > 0 && abs(dx) / dt >= config.startSpeed {
            return .tracking
        }
        return .idle
    }
}
