import Foundation

// 물건 스위치의 '색 스티커' 방식.
//
// Vision 특징값은 손 전체 모양을 보므로, 볼펜처럼 가는 물건은 빈손과 잘 갈리지 않을 수 있다.
// 그럴 때 물건에 눈에 띄는 색 스티커(파랑, 초록, 분홍 등)를 붙이고 이 방식으로 등록한다.
//
// 방법:
// - 손 주변을 잘라 '색이 또렷한 점'만 색상(15도씩 24칸) × 채도(보통, 진함 2단계)로 센다.
//   각 칸은 잘라낸 영역 전체 점 가운데 그 색인 점의 비율이다. 흰색·회색·어두운 점은 세지 않는다.
// - 등록할 때 '쥔 손'에서는 많고 '빈손'에서는 적은 색 범위(이웃한 색상 1~3칸)를 고른다.
// - 새 사진에서는 그 색 범위의 비율을 재서, 쥔 손 묶음의 가운데값에 가까우면 0, 빈손 쪽이면 1인 점수를 낸다.
//   점수 규칙이 모양 방식과 같아 기준값 정하기, 민감도, 여유 두기를 그대로 쓴다.

/// 물건을 알아보는 방법.
public enum ObjectDetectionMethod: String, Codable, CaseIterable, Identifiable {
    /// Vision 이미지 특징값으로 손 주변 모양 전체를 본다 (기본).
    case shape
    /// 물건에 붙인 색 스티커의 색을 본다.
    case colorSticker

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .shape: return "물건 모양 (기본)"
        case .colorSticker: return "색 스티커"
        }
    }
}

/// 손 주변 색 분포. 길이는 `count`(= 색상 칸 × 채도 단계)인 비율 목록이다.
public enum ColorHistogram {
    /// 색상 칸 수 (한 칸 15도)
    public static let hueBins = 24
    /// 채도 단계 수 (0: 보통, 1: 진함)
    public static let levels = 2
    public static var count: Int { hueBins * levels }

    /// 이보다 채도가 낮은 점(흰색, 회색, 옅은 살색)은 세지 않는다.
    public static let minSaturation = 0.4
    /// 이 채도 이상이면 '진함' 단계
    public static let strongSaturation = 0.7
    /// 이보다 어두운 점은 색이 흔들리므로 세지 않는다.
    public static let minBrightness = 0.25

    /// RGB(0~1)가 들어갈 칸. 색이 또렷하지 않으면 nil.
    public static func bin(red: Double, green: Double, blue: Double) -> Int? {
        let maxC = max(red, green, blue)
        let minC = min(red, green, blue)
        guard maxC >= minBrightness else { return nil }
        let delta = maxC - minC
        guard delta > 0 else { return nil }
        let saturation = delta / maxC
        guard saturation >= minSaturation else { return nil }

        var hue: Double
        if maxC == red {
            hue = 60 * ((green - blue) / delta)
        } else if maxC == green {
            hue = 60 * ((blue - red) / delta + 2)
        } else {
            hue = 60 * ((red - green) / delta + 4)
        }
        if hue < 0 { hue += 360 }
        let hueIndex = min(hueBins - 1, Int(hue / 360 * Double(hueBins)))
        let level = saturation >= strongSaturation ? 1 : 0
        return level * hueBins + hueIndex
    }

    /// 카메라 영상(YCbCr 4:2:0, full range, BT.709)의 한 점을 RGB(0~1)로 바꾼다.
    public static func rgb(y: UInt8, cb: UInt8, cr: UInt8) -> (red: Double, green: Double, blue: Double) {
        let yy = Double(y) / 255
        let pb = (Double(cb) - 128) / 255
        let pr = (Double(cr) - 128) / 255
        func clamp(_ v: Double) -> Double { min(1, max(0, v)) }
        return (
            clamp(yy + 1.5748 * pr),
            clamp(yy - 0.1873 * pb - 0.4681 * pr),
            clamp(yy + 1.8556 * pb)
        )
    }

    /// 칸들의 비율 합.
    public static func fraction(_ histogram: [Float], bins: [Int]) -> Double {
        var sum: Double = 0
        for b in bins where b >= 0 && b < histogram.count {
            sum += Double(histogram[b])
        }
        return sum
    }

    /// 색 범위의 가운데 색상(도).
    public static func centerHue(of bins: [Int]) -> Double? {
        let hues = bins.map { $0 % hueBins }
        guard let first = hues.first else { return nil }
        // 이웃한 칸들이라 0도를 넘어갈 수 있다. 첫 칸을 기준으로 펼쳐서 평균을 낸다.
        let unwrapped = hues.map { h -> Int in
            var d = h - first
            if d > hueBins / 2 { d -= hueBins }
            if d < -hueBins / 2 { d += hueBins }
            return first + d
        }
        let mean = Double(unwrapped.reduce(0, +)) / Double(unwrapped.count) + 0.5
        var degrees = mean * 360 / Double(hueBins)
        degrees = degrees.truncatingRemainder(dividingBy: 360)
        if degrees < 0 { degrees += 360 }
        return degrees
    }

    /// 사용자에게 보여 줄 색 이름.
    public static func colorName(of bins: [Int]) -> String {
        guard let hue = centerHue(of: bins) else { return "알 수 없는 색" }
        switch hue {
        case ..<15: return "빨강"
        case ..<45: return "주황"
        case ..<70: return "노랑"
        case ..<100: return "연두"
        case ..<150: return "초록"
        case ..<195: return "청록"
        case ..<255: return "파랑"
        case ..<290: return "보라"
        case ..<345: return "분홍"
        default: return "빨강"
        }
    }
}

/// 점을 하나씩 넣어 색 분포를 만든다.
public struct ColorHistogramBuilder {
    private var counts = [Int](repeating: 0, count: ColorHistogram.count)
    /// 넣은 점 수 (색이 또렷하지 않은 점 포함)
    public private(set) var total = 0

    public init() {}

    public mutating func add(red: Double, green: Double, blue: Double) {
        total += 1
        if let b = ColorHistogram.bin(red: red, green: green, blue: blue) {
            counts[b] += 1
        }
    }

    public mutating func add(y: UInt8, cb: UInt8, cr: UInt8) {
        let c = ColorHistogram.rgb(y: y, cb: cb, cr: cr)
        add(red: c.red, green: c.green, blue: c.blue)
    }

    /// 칸마다 비율. 점을 하나도 넣지 않았으면 nil.
    public var fractions: [Float]? {
        guard total > 0 else { return nil }
        let t = Float(total)
        return counts.map { Float($0) / t }
    }
}

/// 색 스티커 판정.
public enum ColorSticker {
    /// 쥔 손과 빈손의 비율 차이가 이보다 작으면 '눈에 띄는 색이 없다'고 본다 (잘라낸 영역의 1%).
    public static let minimumDifference = 0.01

    /// 고를 수 있는 색 범위들: 이웃한 색상 1~3칸 × (보통+진함, 진함만).
    static let candidateWindows: [[Int]] = {
        var result: [[Int]] = []
        let n = ColorHistogram.hueBins
        for width in 1...3 {
            for start in 0..<n {
                let hues = (0..<width).map { (start + $0) % n }
                result.append(hues + hues.map { $0 + n })
                result.append(hues.map { $0 + n })
            }
        }
        return result
    }()

    /// 쥔 손에서만 많이 보이는 색 범위를 고른다. 그런 색이 없으면 nil.
    ///
    /// 두 묶음 평균의 차이를 두 묶음의 흔들림(표준편차) 합으로 나눈 값이 가장 큰 범위를 고른다.
    /// 같으면 좁은 범위를 고른다 (후보 순서가 좁은 것부터).
    public static func chooseBins(held: [[Float]], empty: [[Float]]) -> [Int]? {
        guard !held.isEmpty, !empty.isEmpty else { return nil }
        var best: [Int]?
        var bestValue = -Double.infinity
        for bins in candidateWindows {
            let h = held.map { ColorHistogram.fraction($0, bins: bins) }
            let e = empty.map { ColorHistogram.fraction($0, bins: bins) }
            let diff = mean(h) - mean(e)
            guard diff >= minimumDifference else { continue }
            // 흔들림이 0이어도 아주 작은 차이를 과하게 믿지 않도록 바닥을 둔다.
            let value = diff / (deviation(h) + deviation(e) + 0.005)
            if value > bestValue + 1e-9 {
                bestValue = value
                best = bins
            }
        }
        return best
    }

    /// 점수: 쥔 손 묶음 가운데값 이상이면 0, 빈손 묶음 가운데값 이하이면 1, 그 사이는 직선으로.
    /// 모양 방식의 '쥔 쪽까지 거리 / (양쪽 거리 합)'과 같은 뜻이다.
    public static func score(_ vector: [Float], bins: [Int], held: [[Float]], empty: [[Float]]) -> Double? {
        guard !held.isEmpty, !empty.isEmpty, !bins.isEmpty else { return nil }
        let f = ColorHistogram.fraction(vector, bins: bins)
        let h = median(held.map { ColorHistogram.fraction($0, bins: bins) })
        let e = median(empty.map { ColorHistogram.fraction($0, bins: bins) })
        guard h > e else { return 0.5 }
        if f >= h { return 0 }
        if f <= e { return 1 }
        return (h - f) / (h - e)
    }

    static func mean(_ values: [Double]) -> Double {
        values.isEmpty ? 0 : values.reduce(0, +) / Double(values.count)
    }

    static func deviation(_ values: [Double]) -> Double {
        guard values.count > 1 else { return 0 }
        let m = mean(values)
        let v = values.reduce(0) { $0 + ($1 - m) * ($1 - m) } / Double(values.count)
        return v.squareRoot()
    }

    static func median(_ values: [Double]) -> Double {
        let s = values.sorted()
        guard !s.isEmpty else { return 0 }
        let mid = s.count / 2
        return s.count % 2 == 1 ? s[mid] : (s[mid - 1] + s[mid]) / 2
    }
}
