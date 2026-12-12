import Foundation

extension HandPose {
    /// 엄지가 얼마나 벌어져 있는지. 엄지 끝과 새끼 뿌리 사이 거리를 손바닥 폭(검지 뿌리~새끼 뿌리)으로 나눈 값.
    ///
    /// 엄지를 옆으로 벌리면 1.2를 넘고, 손바닥 쪽으로 접어 넣으면 0.5 안팎까지 줄어든다.
    /// 엄지 끝이나 손바닥 뿌리 관절이 보이지 않으면 nil.
    public func thumbSpread(minConfidence: Double) -> Double? {
        guard let thumbTip = point(.thumbTip, minConfidence: minConfidence),
              let indexMCP = point(.indexMCP, minConfidence: minConfidence),
              let littleMCP = point(.littleMCP, minConfidence: minConfidence) else { return nil }
        let palmWidth = (indexMCP - littleMCP).length
        guard palmWidth > 1e-6 else { return nil }
        return (thumbTip - littleMCP).length / palmWidth
    }
}

/// 정밀 모드: 검지로 가리키는 동안 엄지를 접으면 커서를 느리게 한다.
///
/// - 엄지 벌어짐(`HandPose.thumbSpread`)이 `enterSpread` 아래로 `enterFrames` 프레임 이어지면 켜고,
///   `exitSpread` 위로 같은 프레임 수만큼 이어지면 끈다. 두 값 사이에서는 그대로 둔다 (깜빡이지 않게).
/// - 켜고 끌 때 배율을 `rampTime`초에 걸쳐 부드럽게 바꿔, 커서가 갑자기 멈칫하지 않게 한다.
/// - 손 모양 판단(검지·손바닥·주먹 …)에는 관여하지 않는다. 엔진이 '커서를 움직일 때'의 이동에만 배율을 곱한다.
public struct PrecisionTracker {
    public struct Config: Equatable {
        public var enabled: Bool = true
        /// 정밀 모드일 때 커서 이동 배율 (0.3이면 30% 속도).
        public var factor: Double = 0.3
        /// 엄지 벌어짐이 이 값보다 작으면 접은 것으로 본다.
        public var enterSpread: Double = 0.6
        /// 엄지 벌어짐이 이 값보다 크면 편 것으로 본다. enterSpread보다 커야 한다.
        public var exitSpread: Double = 0.75
        /// 켜고 끄는 판단이 이 프레임 수만큼 이어져야 바꾼다.
        public var enterFrames: Int = 2
        /// 배율이 목표에 다가가는 시간 상수(초).
        public var rampTime: Double = 0.12
        /// 엄지가 다른 손가락에 가려 보이지 않으면 접은 것으로 볼지. 보정 마법사가 정한다.
        public var unseenThumbIsFolded: Bool = false

        public init() {}
    }

    public var config: Config {
        didSet {
            if !config.enabled { reset() }
        }
    }

    /// 지금 정밀 모드인지 (판단 기준. 배율은 아직 바뀌는 중일 수 있다).
    public private(set) var isActive = false
    /// 지금 커서 이동에 곱하는 배율. 1이면 평소 속도.
    public private(set) var factor: Double = 1
    private var candidateFrames = 0
    private var lastTime: Double?

    public init(config: Config = Config()) {
        self.config = config
    }

    /// 손을 놓쳤거나 다른 손 모양으로 바뀌었을 때. 평소 속도로 돌아간다.
    public mutating func reset() {
        isActive = false
        factor = 1
        candidateFrames = 0
        lastTime = nil
    }

    /// 엄지 벌어짐 하나로 '접었는지'를 판단한다. 두 기준 사이이거나 알 수 없으면 nil.
    public func thumbFolded(spread: Double?) -> Bool? {
        guard let spread = spread else {
            return config.unseenThumbIsFolded ? true : nil
        }
        let enter = config.enterSpread
        let exit = max(config.exitSpread, enter)
        if spread < enter { return true }
        if spread > exit { return false }
        return nil
    }

    /// 검지로 가리키는 한 프레임을 넣고, 이번 프레임의 커서 배율을 돌려준다.
    /// - Parameter spread: `HandPose.thumbSpread` (엄지가 안 보이면 nil)
    public mutating func process(spread: Double?, time: Double) -> Double {
        guard config.enabled else {
            reset()
            return 1
        }
        if let folded = thumbFolded(spread: spread), folded != isActive {
            candidateFrames += 1
            if candidateFrames >= max(1, config.enterFrames) {
                isActive = folded
                candidateFrames = 0
            }
        } else {
            candidateFrames = 0
        }

        let target = isActive ? min(max(config.factor, 0.05), 1) : 1
        if let last = lastTime, time > last, config.rampTime > 0 {
            let dt = min(time - last, 1)
            let k = 1 - exp(-dt / config.rampTime)
            factor += (target - factor) * k
            if abs(factor - target) < 0.005 { factor = target }
        } else if lastTime == nil || config.rampTime <= 0 {
            factor = target
        }
        lastTime = time
        return factor
    }
}
