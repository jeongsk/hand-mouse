import Foundation

/// 1€ 필터 (Casiez, Roussel, Vogel, CHI 2012).
/// 느릴 때는 떨림을 강하게 거르고, 빠를 때는 차단 주파수를 올려 지연을 줄이는 속도 기반 저역 필터.
/// https://gery.casiez.net/1euro/
public struct OneEuroFilter: Equatable {
    /// 손을 멈췄을 때의 차단 주파수(Hz). 낮을수록 떨림을 더 거른다.
    public var minCutoff: Double
    /// 속도에 따라 차단 주파수를 올리는 정도. 클수록 빠른 움직임에 바로 따라온다.
    public var beta: Double
    /// 속도 추정에 쓰는 차단 주파수(Hz).
    public var derivativeCutoff: Double

    private var previousValue: Double?
    private var previousDerivative: Double = 0
    private var previousTime: Double?

    public init(minCutoff: Double = 1.0, beta: Double = 0.0, derivativeCutoff: Double = 1.0) {
        self.minCutoff = minCutoff
        self.beta = beta
        self.derivativeCutoff = derivativeCutoff
    }

    public mutating func reset() {
        previousValue = nil
        previousDerivative = 0
        previousTime = nil
    }

    static func smoothingFactor(cutoff: Double, dt: Double) -> Double {
        let tau = 1.0 / (2.0 * Double.pi * max(cutoff, 1e-6))
        return 1.0 / (1.0 + tau / dt)
    }

    /// 새 값을 넣고 거른 값을 돌려준다. `time`은 초 단위.
    public mutating func filter(_ value: Double, time: Double) -> Double {
        guard let prevValue = previousValue, let prevTime = previousTime, time > prevTime else {
            // 첫 값(또는 시간이 거꾸로 간 경우)은 그대로 통과시키고 기준으로 삼는다.
            previousValue = value
            previousTime = time
            previousDerivative = 0
            return value
        }
        let dt = time - prevTime
        let derivative = (value - prevValue) / dt
        let aD = Self.smoothingFactor(cutoff: derivativeCutoff, dt: dt)
        let smoothedDerivative = aD * derivative + (1 - aD) * previousDerivative
        let cutoff = minCutoff + beta * abs(smoothedDerivative)
        let a = Self.smoothingFactor(cutoff: cutoff, dt: dt)
        let result = a * value + (1 - a) * prevValue
        previousValue = result
        previousDerivative = smoothedDerivative
        previousTime = time
        return result
    }
}

/// x, y 축에 각각 1€ 필터를 건다.
public struct OneEuroFilter2D: Equatable {
    public var x: OneEuroFilter
    public var y: OneEuroFilter

    public init(minCutoff: Double, beta: Double, derivativeCutoff: Double) {
        x = OneEuroFilter(minCutoff: minCutoff, beta: beta, derivativeCutoff: derivativeCutoff)
        y = OneEuroFilter(minCutoff: minCutoff, beta: beta, derivativeCutoff: derivativeCutoff)
    }

    public mutating func reset() {
        x.reset()
        y.reset()
    }

    public mutating func filter(_ p: Vec2, time: Double) -> Vec2 {
        Vec2(x.filter(p.x, time: time), y.filter(p.y, time: time))
    }
}
