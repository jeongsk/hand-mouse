import Foundation

/// 확대·축소 방향. macOS 단축키 Command+= / Command+- 와 같다.
public enum ZoomDirection: String, Equatable, Codable {
    /// 확대 (Command+=)
    case zoomIn
    /// 축소 (Command+-)
    case zoomOut
}

extension HandPose {
    /// 엄지 끝과 검지 끝 사이 거리를 손바닥 폭(검지 뿌리~새끼 뿌리)으로 나눈 값.
    /// 손이 카메라에서 멀어지거나 가까워져도 크게 변하지 않는다. 관절이 없으면 nil.
    public func pinchRatio(minConfidence: Double) -> Double? {
        guard let thumbTip = point(.thumbTip, minConfidence: minConfidence),
              let indexTip = point(.indexTip, minConfidence: minConfidence),
              let indexMCP = point(.indexMCP, minConfidence: minConfidence),
              let littleMCP = point(.littleMCP, minConfidence: minConfidence) else { return nil }
        let palmWidth = (indexMCP - littleMCP).length
        guard palmWidth > 0 else { return nil }
        return (thumbTip - indexTip).length / palmWidth
    }

    /// 중지·약지·새끼를 모두 폈는지. 확대·축소 손 모양을 유지하는 조건이다.
    public func hasThreeFingersUp(minConfidence: Double, extensionRatio: Double) -> Bool {
        for finger in [Finger.middle, .ring, .little] {
            guard fingerState(finger, minConfidence: minConfidence, extensionRatio: extensionRatio) == .extended else { return false }
        }
        return true
    }

    /// 확대·축소를 시작하는 손 모양: 중지·약지·새끼는 펴고, 검지는 굽혀 엄지 쪽으로 모은 손 ('OK' 모양이나 'C' 모양).
    ///
    /// 검지를 굽혀야 하므로 다섯 손가락을 편 손바닥(스와이프)과 겹치지 않는다.
    /// 중지·약지·새끼를 펴야 하므로 검지만 편 손(커서), 검지·중지만 편 손(스크롤), 주먹과도 겹치지 않는다.
    public func isZoomStartPose(minConfidence: Double, extensionRatio: Double) -> Bool {
        guard hasThreeFingersUp(minConfidence: minConfidence, extensionRatio: extensionRatio) else { return false }
        let index = fingerState(.index, minConfidence: minConfidence, extensionRatio: extensionRatio)
        guard index == .folded || index == .unclear,
              pinchRatio(minConfidence: minConfidence) != nil else { return false }
        return true
    }
}

/// 확대·축소 판단기의 한 프레임 결과.
public enum ZoomStep: Equatable {
    /// 확대·축소와 무관. 커서는 평소처럼 움직인다.
    case inactive
    /// 방금 확대·축소 모드에 들어왔다. 지금 엄지·검지 간격이 기준이 된다. 커서는 멈춘다.
    case began
    /// 확대·축소 모드 중. 한 칸 넘었으면 방향을, 아니면 nil. 커서는 멈춘다.
    case zooming(ZoomDirection?)
    /// 손 모양이 잠깐 풀렸다. 곧 다시 잡힐 수 있어 커서도 멈춘 채 기다린다.
    case holding
}

/// 엄지와 검지를 벌리면 확대, 오므리면 축소를 한 칸씩 보낸다. 카메라·Vision에 기대지 않아 테스트로 확인할 수 있다.
///
/// 손가락 끝이 가까우면 관절 위치가 흔들리므로 세 겹으로 거른다.
/// 1€ 필터로 떨림을 줄이고, 기준에서 한 칸(stepSize) 넘게 벌어져야 보내며 (넘으면 기준을 한 칸 옮긴다),
/// 한 번 보낸 뒤 minInterval 동안은 다시 보내지 않는다. 기준을 한 칸씩 옮기므로 경계에서 흔들려도
/// 확대·축소가 번갈아 나가지 않는다 (반대로 가려면 다시 한 칸을 움직여야 한다).
public struct PinchZoomTracker {
    public struct Config: Equatable {
        /// 한 칸의 크기. 엄지·검지 간격(손바닥 폭 대비)이 기준에서 이만큼 바뀌면 한 번 확대·축소한다.
        public var stepSize: Double = 0.35
        /// 한 번 보낸 뒤 다시 보내기까지 쉬는 시간(초).
        public var minInterval: Double = 0.15
        /// 시작 손 모양이 이 프레임 수만큼 이어져야 확대·축소 모드에 들어간다.
        public var enterFrames: Int = 4
        /// 유지 손 모양이 이 프레임 수만큼 이어서 풀려야 모드를 끝낸다.
        public var exitFrames: Int = 3
        /// 떨림 거르기 (1€ 필터).
        public var minCutoff: Double = 1.0
        public var beta: Double = 1.0
        /// 프레임 사이가 이보다 벌어지면(초) 지금 간격을 새 기준으로 삼는다.
        public var maxFrameGap: Double = 0.25

        public init() {}
    }

    public var config: Config {
        didSet {
            filter.minCutoff = config.minCutoff
            filter.beta = config.beta
        }
    }

    public private(set) var isActive = false
    private var poseFrames = 0
    private var missFrames = 0
    private var filter: OneEuroFilter
    private var reference: Double = 0
    private var lastTime: Double?
    private var lastFire = -Double.infinity

    public init(config: Config = Config()) {
        self.config = config
        filter = OneEuroFilter(minCutoff: config.minCutoff, beta: config.beta, derivativeCutoff: 1.0)
    }

    /// 손을 놓쳤거나 클러치가 바뀌었을 때 모두 버린다.
    public mutating func reset() {
        isActive = false
        poseFrames = 0
        missFrames = 0
        filter.reset()
        lastTime = nil
        lastFire = -Double.infinity
    }

    /// 한 프레임을 넣는다.
    /// - Parameters:
    ///   - ratio: 엄지·검지 간격 (손바닥 폭 대비). 없으면 nil.
    ///   - isStartPose: 모드에 들어가는 손 모양인지 (`HandPose.isZoomStartPose`).
    ///   - isHoldPose: 모드를 유지하는 손 모양인지 (`HandPose.hasThreeFingersUp`).
    public mutating func process(ratio: Double?, isStartPose: Bool, isHoldPose: Bool, time: Double) -> ZoomStep {
        if !isActive {
            guard isStartPose, let ratio = ratio else {
                poseFrames = 0
                return .inactive
            }
            poseFrames += 1
            guard poseFrames >= max(config.enterFrames, 1) else { return .inactive }
            isActive = true
            missFrames = 0
            filter.reset()
            reference = filter.filter(ratio, time: time)
            lastTime = time
            lastFire = -Double.infinity
            return .began
        }

        guard isHoldPose, let ratio = ratio else {
            missFrames += 1
            if missFrames >= max(config.exitFrames, 1) {
                reset()
                return .inactive
            }
            return .holding
        }
        missFrames = 0

        if let l = lastTime, time - l > config.maxFrameGap || time <= l {
            // 오래 놓쳤다가 다시 찾았으면 지금 간격에서 새로 시작한다 (튀지 않게).
            filter.reset()
            reference = filter.filter(ratio, time: time)
            lastTime = time
            return .zooming(nil)
        }
        lastTime = time
        let value = filter.filter(ratio, time: time)
        let step = max(config.stepSize, 0.01)
        guard time - lastFire >= config.minInterval else { return .zooming(nil) }
        if value - reference >= step {
            reference += step
            lastFire = time
            return .zooming(.zoomIn)
        }
        if reference - value >= step {
            reference -= step
            lastFire = time
            return .zooming(.zoomOut)
        }
        return .zooming(nil)
    }
}
