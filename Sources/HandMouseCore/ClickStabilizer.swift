import Foundation

/// 클릭할 때 커서를 그 자리에 붙잡아 두는 판단기.
///
/// 클릭 키를 누르는 순간 손이 조금 흔들리거나, 1€ 필터가 멈춘 손을 뒤늦게 따라가며 커서가 몇 포인트 밀린다.
/// 그러면 클릭이 엉뚱한 곳에 떨어지거나, 누른 채 밀려서 짧은 드래그(글자 선택)가 되거나,
/// 두 번째 클릭이 멀어져 더블클릭으로 세지지 않는다.
///
/// 그래서 버튼을 누르고 있는 동안과 뗀 직후 잠깐은 커서 이동을 내보내지 않고 모아 둔다.
/// - 모은 이동이 `holdDistance`(화면 포인트)를 넘으면 일부러 움직인 것(드래그)으로 보고,
///   모은 이동을 한꺼번에 내보낸 뒤 그다음부터는 평소처럼 따라간다.
/// - 넘지 않은 채 버튼을 떼면 그 자리에서 클릭한 것이다. 모은 작은 이동은 버린다.
/// - 뗀 뒤 `settleTime`초 동안도 같은 기준으로 붙잡아, 더블클릭 사이에 커서가 밀리지 않게 한다.
public struct ClickStabilizer {
    public struct Config: Equatable {
        /// 꺼 두면 이동을 그대로 내보낸다.
        public var enabled = true
        /// 이 거리(화면 포인트)보다 많이 움직이면 드래그로 본다.
        public var holdDistance = 12.0
        /// 버튼을 뗀 뒤 커서를 붙잡아 둘 시간(초). 0이면 뗀 직후 바로 풀어 준다.
        public var settleTime = 0.3

        public init() {}
    }

    public var config: Config {
        didSet {
            if !config.enabled { reset() }
        }
    }

    /// 버튼을 누른 뒤 아직 드래그로 넘어가지 않았는지.
    private var holdingPress = false
    /// 뗀 뒤 붙잡아 둘 시간을 다음 손 프레임에서 재기 시작해야 하는지. 키 이벤트에는 시간이 없어서다.
    private var settlePending = false
    /// 뗀 뒤 붙잡아 두는 시간이 끝나는 때.
    private var settleUntil: Double?
    /// 붙잡아 두는 동안 모은 이동.
    private var pending = Vec2.zero

    public init(config: Config = Config()) {
        self.config = config
    }

    /// 지금 커서를 붙잡아 두고 있는지 (손모양 가이드·테스트용).
    public var isHolding: Bool { holdingPress || settlePending || settleUntil != nil }

    /// 클릭 버튼을 눌렀을 때 부른다.
    public mutating func buttonDown() {
        guard config.enabled else { return }
        holdingPress = true
        settlePending = false
        settleUntil = nil
        pending = .zero
    }

    /// 클릭 버튼을 뗐을 때 부른다. 드래그로 넘어가지 않은 클릭이었으면 잠깐 더 붙잡는다.
    public mutating func buttonUp() {
        guard config.enabled, holdingPress else { return }
        holdingPress = false
        pending = .zero
        if config.settleTime > 0 {
            settlePending = true
        }
    }

    /// 모든 상태를 버린다 (클러치가 꺼지거나 설정이 바뀔 때).
    public mutating func reset() {
        holdingPress = false
        settlePending = false
        settleUntil = nil
        pending = .zero
    }

    /// 보낼 커서 이동을 넣고, 실제로 보낼 이동을 돌려준다. 붙잡아 두는 중이면 nil.
    public mutating func process(_ delta: Vec2, time: Double) -> Vec2? {
        guard config.enabled else { return delta }
        if settlePending {
            settlePending = false
            settleUntil = time + config.settleTime
        }
        if let until = settleUntil, time >= until {
            // 뗀 뒤 쉬는 시간이 끝났다. 모은 작은 흔들림은 버리고 평소처럼 따라간다.
            settleUntil = nil
            pending = .zero
        }
        guard holdingPress || settleUntil != nil else { return delta }

        pending += delta
        guard pending.length > max(config.holdDistance, 0) else { return nil }
        // 일부러 움직였다: 모은 이동을 한꺼번에 보내고 붙잡기를 끝낸다 (누른 채면 드래그가 시작된다).
        let out = pending
        holdingPress = false
        settleUntil = nil
        pending = .zero
        return out
    }
}
