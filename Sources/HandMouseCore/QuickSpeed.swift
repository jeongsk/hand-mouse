import Foundation

/// 메뉴 막대 메뉴에서 바로 바꾸는 '커서 속도' 슬라이더의 범위와 값 다듬기.
/// 설정 창의 '속도' 슬라이더와 같은 범위를 쓴다.
public enum QuickSpeed {
    /// 슬라이더 범위 (배).
    public static let range: ClosedRange<Double> = 0.3...3.0
    /// 메뉴 슬라이더는 이 단위로 끊는다. 메뉴에서 조금 끌었을 때 숫자가 지저분해지지 않게.
    public static let step: Double = 0.05

    /// 범위 안으로 넣고 `step` 단위로 반올림한 값.
    public static func snapped(_ value: Double) -> Double {
        guard value.isFinite else { return 1.0 }
        let clamped = min(max(value, range.lowerBound), range.upperBound)
        let snapped = (clamped / step).rounded() * step
        // 부동소수 오차로 범위를 살짝 넘지 않게 한 번 더 자른다.
        let result = min(max(snapped, range.lowerBound), range.upperBound)
        // 0.30000000000000004 같은 꼬리를 없앤다.
        return (result * 100).rounded() / 100
    }

    /// 메뉴에 보일 글자 (예: "1.25배").
    public static func displayText(_ value: Double) -> String {
        String(format: "%.2f배", snapped(value))
    }
}
