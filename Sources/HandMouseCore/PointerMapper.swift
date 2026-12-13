import Foundation

/// 손 기준점의 위치를 트랙패드처럼 '움직인 만큼'의 커서 이동으로 바꾼다.
/// 처리 순서 (설계 문서 '포인터 매핑' 절): 1€ 필터 → 데드존 → 가속 곡선 → 축 방향.
///
/// 입력 좌표 단위는 '카메라 화면 폭'이다. x는 0~1, y는 0~(높이/폭), 왼쪽 위가 원점.
/// 두 축을 같은 단위로 두어야 대각선 이동이 찌그러지지 않는다.
public struct PointerMapper {
    public private(set) var settings: HandMouseSettings
    private var filter: OneEuroFilter2D
    /// 마지막으로 이동을 내보낸 시점의 거른 위치와 시간. 데드존 안의 작은 움직임은 여기서부터 쌓인다.
    private var anchor: (point: Vec2, time: Double)?
    private var lastSampleTime: Double?

    public init(settings: HandMouseSettings) {
        self.settings = settings
        filter = OneEuroFilter2D(
            minCutoff: settings.minCutoff,
            beta: settings.beta,
            derivativeCutoff: settings.derivativeCutoff
        )
    }

    public mutating func update(settings: HandMouseSettings) {
        self.settings = settings
        filter.x.minCutoff = settings.minCutoff
        filter.y.minCutoff = settings.minCutoff
        filter.x.beta = settings.beta
        filter.y.beta = settings.beta
        filter.x.derivativeCutoff = settings.derivativeCutoff
        filter.y.derivativeCutoff = settings.derivativeCutoff
    }

    /// 기준점을 버린다. 다음 샘플이 새 기준점이 되어 그 프레임에는 이동이 없다.
    public mutating func reset() {
        filter.reset()
        anchor = nil
        lastSampleTime = nil
    }

    public var hasReference: Bool { anchor != nil }

    /// 속도(카메라 화면 폭/초)에 따른 이득. 느리면 정밀하게, 빠르면 멀리.
    public func gain(forSpeed speed: Double) -> Double {
        let lo = settings.accelLowSpeed
        let hi = max(settings.accelHighSpeed, lo + 1e-6)
        let t = min(max((speed - lo) / (hi - lo), 0), 1)
        let smooth = t * t * (3 - 2 * t)
        return (settings.lowGain + (settings.highGain - settings.lowGain) * smooth) * settings.speed
    }

    /// 이번에 커서를 움직이려면 넘어야 하는 이동 폭(카메라 화면 폭 단위).
    /// 움직이는 중에는 미세 떨림 무시 폭이고, 한동안 멈춰 있었으면 그 배수다 (두 기준: 멈출 때와 움직일 때).
    /// 멈춘 손의 떨림은 작은 폭에서 오가므로 큰 기준을 넘지 못하고, 일부러 움직이면 곧 넘는다.
    public func startThreshold(sinceLastMove elapsed: Double) -> Double {
        let resting = settings.restDelay > 0 && elapsed >= settings.restDelay
        return resting ? settings.deadzone * max(settings.restStartFactor, 1) : settings.deadzone
    }

    /// 새 손 위치를 넣고, 보낼 커서 이동(화면 포인트)을 돌려준다. 보낼 것이 없으면 nil.
    /// - Parameter screenWidth: 커서가 있는 화면의 폭(포인트). 이득 1이면 카메라 화면 폭만큼 움직였을 때 화면 폭만큼 간다.
    public mutating func process(point: Vec2, time: Double, screenWidth: Double) -> Vec2? {
        if let last = lastSampleTime, time - last > settings.maxFrameGap || time <= last {
            // 프레임이 오래 끊겼거나 시간이 거꾸로 가면 튀지 않게 기준점을 다시 잡는다.
            reset()
        }
        lastSampleTime = time
        let filtered = filter.filter(point, time: time)

        guard let a = anchor else {
            anchor = (filtered, time)
            return nil
        }

        let delta = filtered - a.point
        if delta.length < startThreshold(sinceLastMove: time - a.time) {
            // 아주 작은 움직임은 버리지 않고 쌓아 둔다. 느린 미세 조정도 결국 커서에 반영된다.
            return nil
        }

        let dt = max(time - a.time, 1e-3)
        let speed = delta.length / dt
        let g = gain(forSpeed: speed)
        anchor = (filtered, time)

        var out = delta * (g * screenWidth)
        if settings.mirrorX { out.x = -out.x }
        out.y *= min(max(settings.verticalGain, 0.3), 3)
        if settings.invertY { out.y = -out.y }
        return out
    }
}
