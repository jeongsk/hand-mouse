import Foundation

/// 더블클릭·세 번 클릭을 위해 마우스 이벤트의 클릭 횟수(click state)를 센다.
public struct ClickCounter {
    public var doubleClickInterval: Double
    /// 이 거리(포인트)보다 멀리 움직였으면 새 클릭으로 센다.
    public var maxDistance: Double

    private var lastDown: (button: MouseButton, time: Double, location: Vec2)?
    private var count = 0

    public init(doubleClickInterval: Double = 0.5, maxDistance: Double = 5) {
        self.doubleClickInterval = doubleClickInterval
        self.maxDistance = maxDistance
    }

    /// 버튼을 누를 때 부른다. 이 누름의 클릭 횟수(1, 2, 3...)를 돌려준다.
    public mutating func registerDown(_ button: MouseButton, time: Double, location: Vec2) -> Int {
        if let last = lastDown,
           last.button == button,
           time - last.time <= doubleClickInterval,
           (location - last.location).length <= maxDistance {
            count += 1
        } else {
            count = 1
        }
        lastDown = (button, time, location)
        return count
    }

    /// 버튼을 뗄 때 쓸 클릭 횟수 (마지막 누름과 같다).
    public var currentCount: Int { max(count, 1) }
}
