import Foundation

/// 스크롤 판단기의 한 프레임 결과.
public enum ScrollStep: Equatable {
    /// 스크롤과 무관. 커서는 평소처럼 움직인다.
    case inactive
    /// 방금 스크롤을 시작했다. 커서를 멈추고, 들어오기 직전에 움직인 커서를 되돌린다.
    case began
    /// 스크롤 중. 내용을 옮길 양(화면 포인트, 정수로 맞춘 값). 0일 수 있다. 커서는 멈춘다.
    case scrolling(Vec2)
    /// 손 모양이 잠깐 풀렸다. 곧 다시 잡힐 수 있어 스크롤도 커서도 멈춘 채 기다린다.
    case holding
}

/// 검지·중지를 편 손으로 위아래(와 옆)로 움직이면 스크롤한다. 카메라·Vision에 기대지 않아 테스트로 확인할 수 있다.
///
/// 입력 위치는 '사용자 기준' x(오른쪽으로 갈수록 커짐)와 카메라 영상 기준 y(아래로 갈수록 커짐)다.
/// 단위는 카메라 화면 폭. 거울상 보정은 부르는 쪽에서 한다.
public struct ScrollTracker {
    public struct Config: Equatable {
        /// 손을 카메라 화면 폭만큼 움직였을 때 내용이 움직일 거리(화면 포인트).
        public var speed: Double = 3000
        /// 트랙패드처럼: 손을 올리면 내용도 올라간다 (아래 내용이 보인다). 끄면 반대.
        public var naturalDirection: Bool = true
        /// 가로 스크롤도 할지.
        public var horizontalEnabled: Bool = true
        /// 주된 방향의 이동이 다른 방향의 몇 배 이상이면 다른 방향은 버린다. 1 이하면 두 방향을 그대로 쓴다.
        public var axisLockRatio: Double = 2.0
        /// 손 모양이 이 프레임 수만큼 이어져야 스크롤을 시작한다. 검지만 편 손이 잠깐 잘못 읽혀도 스크롤로 넘어가지 않게 한다.
        public var enterFrames: Int = 3
        /// 손 모양이 이 프레임 수만큼 이어서 풀려야 스크롤을 끝낸다.
        public var exitFrames: Int = 3
        /// 떨림 거르기 (1€ 필터).
        public var minCutoff: Double = 2.0
        public var beta: Double = 5.0
        /// 프레임 사이가 이보다 벌어지면(초) 기준점을 다시 잡는다.
        public var maxFrameGap: Double = 0.25

        public init() {}
    }

    public var config: Config {
        didSet {
            filter.x.minCutoff = config.minCutoff
            filter.y.minCutoff = config.minCutoff
            filter.x.beta = config.beta
            filter.y.beta = config.beta
        }
    }

    public private(set) var isScrolling = false
    private var poseFrames = 0
    private var missFrames = 0
    private var filter: OneEuroFilter2D
    private var last: (point: Vec2, time: Double)?
    /// 아직 보내지 못한 1포인트 미만의 스크롤 양.
    private var remainder = Vec2.zero

    public init(config: Config = Config()) {
        self.config = config
        filter = OneEuroFilter2D(minCutoff: config.minCutoff, beta: config.beta, derivativeCutoff: 1.0)
    }

    /// 손을 놓쳤거나 클러치가 바뀌었을 때 모두 버린다.
    public mutating func reset() {
        isScrolling = false
        poseFrames = 0
        missFrames = 0
        resetMotion()
    }

    private mutating func resetMotion() {
        filter.reset()
        last = nil
        remainder = .zero
    }

    /// 한 프레임을 넣는다.
    /// - Parameters:
    ///   - point: 손 위치 (보통 손바닥 중심). 없으면 nil.
    ///   - isPose: 이번 프레임이 스크롤 손 모양(검지·중지만 편 손)인지.
    public mutating func process(point: Vec2?, isPose: Bool, time: Double) -> ScrollStep {
        guard isPose, let point = point else {
            poseFrames = 0
            guard isScrolling else { return .inactive }
            missFrames += 1
            resetMotion()
            if missFrames >= max(config.exitFrames, 1) {
                isScrolling = false
                missFrames = 0
                return .inactive
            }
            return .holding
        }
        missFrames = 0

        if !isScrolling {
            poseFrames += 1
            guard poseFrames >= max(config.enterFrames, 1) else { return .inactive }
            isScrolling = true
            resetMotion()
            last = (filter.filter(point, time: time), time)
            return .began
        }

        if let l = last, time - l.time > config.maxFrameGap || time <= l.time {
            resetMotion()
        }
        let filtered = filter.filter(point, time: time)
        defer { last = (filtered, time) }
        guard let l = last else { return .scrolling(.zero) }

        var d = filtered - l.point
        if !config.horizontalEnabled {
            d.x = 0
        } else if config.axisLockRatio > 1 {
            if abs(d.y) >= config.axisLockRatio * abs(d.x) {
                d.x = 0
            } else if abs(d.x) >= config.axisLockRatio * abs(d.y) {
                d.y = 0
            }
        }
        let sign: Double = config.naturalDirection ? 1 : -1
        remainder += d * (config.speed * sign)
        let whole = Vec2(remainder.x.rounded(.towardZero), remainder.y.rounded(.towardZero))
        remainder = remainder - whole
        return .scrolling(whole)
    }
}

/// 두 손가락을 옆으로 휙 넘겨 보내는 방향. macOS 단축키 Command+[ / Command+] 와 같다.
///
/// 판단은 SwipeDetector를 가로만 켜서 그대로 쓴다. 손바닥 스와이프와 같은 규칙(짧은 시간 안에 일정 거리,
/// 가로가 세로보다 충분히 클 것, 넘긴 뒤 쉬는 시간)이라, 천천히 옆으로 움직이는 가로 스크롤과는 속도로 갈린다.
public enum NavigationDirection: String, Equatable, Codable {
    /// 뒤로 (Command+[)
    case back
    /// 앞으로 (Command+])
    case forward
}
