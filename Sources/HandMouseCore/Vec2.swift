import Foundation

/// 2차원 벡터. CoreGraphics에 기대지 않도록 핵심 로직은 이 타입만 쓴다.
public struct Vec2: Equatable, Hashable, Codable, CustomStringConvertible {
    public var x: Double
    public var y: Double

    public init(_ x: Double, _ y: Double) {
        self.x = x
        self.y = y
    }

    public static let zero = Vec2(0, 0)

    public var length: Double { (x * x + y * y).squareRoot() }

    public static func + (a: Vec2, b: Vec2) -> Vec2 { Vec2(a.x + b.x, a.y + b.y) }
    public static func - (a: Vec2, b: Vec2) -> Vec2 { Vec2(a.x - b.x, a.y - b.y) }
    public static func * (a: Vec2, s: Double) -> Vec2 { Vec2(a.x * s, a.y * s) }
    public static prefix func - (a: Vec2) -> Vec2 { Vec2(-a.x, -a.y) }
    public static func += (a: inout Vec2, b: Vec2) { a = a + b }

    public var description: String { "(\(x), \(y))" }
}

/// 화면 사각형 (전역 좌표, 왼쪽 위 원점). CGRect 대신 쓴다.
public struct Rect: Equatable, Codable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public var maxX: Double { x + width }
    public var maxY: Double { y + height }

    /// 오른쪽·아래 경계는 포함하지 않는다 (CGRect.contains와 같다).
    public func contains(_ p: Vec2) -> Bool {
        p.x >= x && p.x < maxX && p.y >= y && p.y < maxY
    }

    /// 사각형 안쪽(경계 포함 마지막 픽셀까지)으로 점을 끌어들인다.
    public func clamp(_ p: Vec2) -> Vec2 {
        Vec2(min(max(p.x, x), maxX - 1), min(max(p.y, y), maxY - 1))
    }

    func distanceSquared(to p: Vec2) -> Double {
        let c = clamp(p)
        let d = c - p
        return d.x * d.x + d.y * d.y
    }
}

public enum ScreenGeometry {
    /// 새 커서 위치가 어느 화면에도 없으면, 이전 위치가 있던 화면(없으면 가장 가까운 화면) 안으로 끌어들인다.
    /// 여러 모니터 사이를 넘나드는 이동은 그대로 허용한다.
    public static func clamp(_ point: Vec2, previous: Vec2, screens: [Rect]) -> Vec2 {
        guard !screens.isEmpty else { return point }
        if screens.contains(where: { $0.contains(point) }) { return point }
        let home = screens.first(where: { $0.contains(previous) })
            ?? screens.min(by: { $0.distanceSquared(to: previous) < $1.distanceSquared(to: previous) })!
        return home.clamp(point)
    }
}
