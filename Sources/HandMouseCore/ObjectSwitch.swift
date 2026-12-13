import Foundation

// 물건 스위치 (설계 문서 2단계 '물건 클러치').
//
// 등록한 물건(볼펜, 지우개)을 손에 쥐고 있는 동안만 손 추적을 켠다.
// 판정은 Vision 이미지 특징값(feature print)으로 하고, 이 파일은 그 숫자들만 다룬다.
// 카메라·Vision에 기대지 않아 테스트로 확인할 수 있다.
//
// 판정 방법:
// - 등록할 때 '물건을 쥔 손' 사진 묶음과 '빈손' 사진 묶음의 특징값을 저장한다.
// - 새 사진의 점수 = 쥔 손 묶음까지 가장 가까운 거리 / (쥔 손 묶음까지 + 빈손 묶음까지).
//   0에 가까울수록 쥔 손, 1에 가까울수록 빈손이다. 0.5면 양쪽에서 같은 거리다.
// - 등록 사진마다 '자기 자신을 뺀' 점수를 구해, 두 묶음을 가장 잘 나누는 기준값을 정한다.

/// 클러치를 켜는 방법.
public enum ActivationSource: String, Codable, CaseIterable, Identifiable {
    /// 클러치 키만 (기본)
    case key
    /// 등록한 물건을 쥐고 있을 때만
    case object
    /// 키를 누르거나 물건을 쥐면
    case keyOrObject

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .key: return "키로만"
        case .object: return "물건을 쥐면 (키는 안 씀)"
        case .keyOrObject: return "키 또는 물건"
        }
    }

    public var allowsKey: Bool { self != .object }
    public var allowsObject: Bool { self != .key }
}

/// 이미지 특징값 두 개의 거리 (유클리드). 길이가 다르면 nil.
public func featureDistance(_ a: [Float], _ b: [Float]) -> Double? {
    guard a.count == b.count, !a.isEmpty else { return nil }
    var sum: Double = 0
    for i in 0..<a.count {
        let d = Double(a[i]) - Double(b[i])
        sum += d * d
    }
    return sum.squareRoot()
}

/// 등록한 물건 하나.
public struct ObjectProfile: Codable, Equatable {
    public var name: String
    /// 물건을 쥔 손 사진들의 특징값
    public var held: [[Float]]
    /// 빈손 사진들의 특징값
    public var empty: [[Float]]
    /// 점수가 이보다 작으면 쥔 것으로 본다.
    public var threshold: Double
    /// 등록 사진 중 '쥠'을 쥠으로 맞힌 비율 (자기 자신을 뺀 판정)
    public var heldAccuracy: Double
    /// 등록 사진 중 '빈손'을 빈손으로 맞힌 비율
    public var emptyAccuracy: Double
    /// 두 묶음 사이 틈. 양수면 등록 사진은 완전히 나뉜다. 클수록 실제로도 안정적일 가능성이 높다.
    public var margin: Double
    public var createdAt: Date
    /// 알아보는 방법. 예전에 저장한 물건에는 없으므로 모양 방식으로 읽는다.
    public var method: ObjectDetectionMethod
    /// 색 스티커 방식에서 고른 색 범위 (ColorHistogram 칸 번호). 모양 방식이면 빈 목록.
    public var colorBins: [Int]

    public init(name: String, held: [[Float]], empty: [[Float]], threshold: Double,
                heldAccuracy: Double, emptyAccuracy: Double, margin: Double, createdAt: Date = Date(),
                method: ObjectDetectionMethod = .shape, colorBins: [Int] = []) {
        self.name = name
        self.held = held
        self.empty = empty
        self.threshold = threshold
        self.heldAccuracy = heldAccuracy
        self.emptyAccuracy = emptyAccuracy
        self.margin = margin
        self.createdAt = createdAt
        self.method = method
        self.colorBins = colorBins
    }

    private enum CodingKeys: String, CodingKey {
        case name, held, empty, threshold, heldAccuracy, emptyAccuracy, margin, createdAt, method, colorBins
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        held = try c.decode([[Float]].self, forKey: .held)
        empty = try c.decode([[Float]].self, forKey: .empty)
        threshold = try c.decode(Double.self, forKey: .threshold)
        heldAccuracy = try c.decode(Double.self, forKey: .heldAccuracy)
        emptyAccuracy = try c.decode(Double.self, forKey: .emptyAccuracy)
        margin = try c.decode(Double.self, forKey: .margin)
        createdAt = try c.decode(Date.self, forKey: .createdAt)
        method = try c.decodeIfPresent(ObjectDetectionMethod.self, forKey: .method) ?? .shape
        colorBins = try c.decodeIfPresent([Int].self, forKey: .colorBins) ?? []
    }

    /// 색 스티커 방식에서 찾은 색 이름. 모양 방식이면 nil.
    public var colorName: String? {
        method == .colorSticker && !colorBins.isEmpty ? ColorHistogram.colorName(of: colorBins) : nil
    }

    /// 특징값 길이. OS가 바뀌어 Vision 모델이 달라지면 새 사진과 길이가 달라질 수 있다.
    public var dimension: Int { held.first?.count ?? 0 }

    /// 새 사진의 점수. 0에 가까울수록 쥔 손. 길이가 맞지 않으면 nil.
    public func score(_ vector: [Float]) -> Double? {
        Self.score(vector, method: method, colorBins: colorBins, held: held, empty: empty)
    }

    /// 쥔 것으로 볼지. sensitivity를 올리면 더 쉽게 켜진다.
    public func isHeld(_ vector: [Float], sensitivity: Double = 0) -> Bool {
        guard let s = score(vector) else { return false }
        return s < threshold + sensitivity
    }

    static func score(_ vector: [Float], method: ObjectDetectionMethod, colorBins: [Int],
                      held: [[Float]], empty: [[Float]]) -> Double? {
        switch method {
        case .shape:
            return score(vector, held: held, empty: empty)
        case .colorSticker:
            guard vector.count == held.first?.count else { return nil }
            return ColorSticker.score(vector, bins: colorBins, held: held, empty: empty)
        }
    }

    /// 모양 방식 점수.
    static func score(_ vector: [Float], held: [[Float]], empty: [[Float]]) -> Double? {
        guard let dh = nearest(vector, in: held), let de = nearest(vector, in: empty) else { return nil }
        let total = dh + de
        guard total > 0 else { return 0.5 }
        return dh / total
    }

    private static func nearest(_ vector: [Float], in set: [[Float]]) -> Double? {
        var best: Double?
        for item in set {
            guard let d = featureDistance(vector, item) else { return nil }
            if best == nil || d < best! { best = d }
        }
        return best
    }
}

public enum ObjectCalibrationError: Error, Equatable, LocalizedError {
    /// 쥔 손 또는 빈손 사진이 너무 적다.
    case notEnoughSamples(held: Int, empty: Int, needed: Int)
    /// 특징값 길이가 서로 다르다.
    case mismatchedDimensions
    /// 색 스티커 방식에서 쥔 손에만 보이는 색을 찾지 못했다.
    case noDistinctColor

    public var errorDescription: String? {
        switch self {
        case .notEnoughSamples(let held, let empty, let needed):
            return "사진이 모자라요 (쥔 손 \(held)장, 빈손 \(empty)장, 각각 \(needed)장 이상 필요). 손이 카메라에 잘 보이게 해서 다시 등록해 주세요."
        case .mismatchedDimensions:
            return "사진 특징값 길이가 서로 달라요. 다시 등록해 주세요."
        case .noDistinctColor:
            return "쥔 손에서만 보이는 색을 찾지 못했어요. 파랑, 초록, 분홍처럼 손과 주변에 없는 색 스티커를 물건의 잘 보이는 곳에 붙이고 다시 등록해 주세요."
        }
    }
}

extension ObjectProfile {
    public static let minimumSamples = 3

    /// 두 묶음으로 기준값을 정해 물건을 만든다.
    public static func calibrate(name: String, held: [[Float]], empty: [[Float]], createdAt: Date = Date(),
                                 method: ObjectDetectionMethod = .shape) throws -> ObjectProfile {
        guard held.count >= minimumSamples, empty.count >= minimumSamples else {
            throw ObjectCalibrationError.notEnoughSamples(held: held.count, empty: empty.count, needed: minimumSamples)
        }
        let dim = held[0].count
        guard dim > 0, (held + empty).allSatisfy({ $0.count == dim }) else {
            throw ObjectCalibrationError.mismatchedDimensions
        }

        var colorBins: [Int] = []
        if method == .colorSticker {
            guard dim == ColorHistogram.count else { throw ObjectCalibrationError.mismatchedDimensions }
            // 색 범위는 모든 사진으로 고른다. 아래 '자기 자신을 뺀' 시험은 그 범위 안에서 한다.
            guard let bins = ColorSticker.chooseBins(held: held, empty: empty) else {
                throw ObjectCalibrationError.noDistinctColor
            }
            colorBins = bins
        }
        func score(_ v: [Float], _ h: [[Float]], _ e: [[Float]]) -> Double? {
            Self.score(v, method: method, colorBins: colorBins, held: h, empty: e)
        }

        // 자기 자신을 뺀 점수. 새 사진을 판정할 때와 같은 조건을 흉내 낸다.
        var heldScores: [Double] = []
        for i in held.indices {
            var others = held
            others.remove(at: i)
            if let s = score(held[i], others, empty) { heldScores.append(s) }
        }
        var emptyScores: [Double] = []
        for i in empty.indices {
            var others = empty
            others.remove(at: i)
            if let s = score(empty[i], held, others) { emptyScores.append(s) }
        }

        let threshold = chooseThreshold(held: heldScores, empty: emptyScores)
        let heldAccuracy = Double(heldScores.filter { $0 < threshold }.count) / Double(heldScores.count)
        let emptyAccuracy = Double(emptyScores.filter { $0 >= threshold }.count) / Double(emptyScores.count)
        let margin = (emptyScores.min() ?? 1) - (heldScores.max() ?? 0)

        return ObjectProfile(
            name: name, held: held, empty: empty, threshold: threshold,
            heldAccuracy: heldAccuracy, emptyAccuracy: emptyAccuracy, margin: margin, createdAt: createdAt,
            method: method, colorBins: colorBins
        )
    }

    /// 두 점수 묶음을 가장 잘 나누는 기준값.
    ///
    /// 완전히 나뉘면 틈의 가운데. 겹치면 맞힌 비율 합이 가장 큰 곳을 고르고,
    /// 같으면 잘못 켜지는 쪽이 더 나쁘므로 낮은 기준값(덜 켜짐)을 고른다.
    static func chooseThreshold(held: [Double], empty: [Double]) -> Double {
        guard let maxHeld = held.max(), let minEmpty = empty.min() else { return 0.5 }
        if maxHeld < minEmpty {
            return (maxHeld + minEmpty) / 2
        }
        let all = (held + empty).sorted()
        var candidates: [Double] = []
        for i in 0..<(all.count - 1) where all[i] < all[i + 1] {
            candidates.append((all[i] + all[i + 1]) / 2)
        }
        candidates.append(all[0] - 1e-6)
        candidates.append(all[all.count - 1] + 1e-6)
        var best = candidates[0]
        var bestScore = -Double.infinity
        for t in candidates.sorted() {
            let heldOK = Double(held.filter { $0 < t }.count) / Double(held.count)
            let emptyOK = Double(empty.filter { $0 >= t }.count) / Double(empty.count)
            // 잘못 켜짐을 조금 더 무겁게 본다.
            let value = heldOK + emptyOK * 1.2
            if value > bestScore + 1e-12 {
                bestScore = value
                best = t
            }
        }
        return best
    }
}

/// 판정 결과로 스위치를 켜고 끈다. 잠깐 가려져도 끊기지 않게 여유를 둔다.
///
/// - 꺼져 있을 때: 연속 onCount번 '쥠'이면 켠다.
/// - 켜져 있을 때: 마지막 '쥠'에서 offDelay초가 지나도록 '쥠'이 없으면 끈다.
public struct ObjectSwitchDebouncer: Equatable {
    public struct Config: Equatable {
        public var onCount: Int = 2
        public var offDelay: Double = 1.0
        public init() {}
    }

    public var config: Config
    public private(set) var isOn = false
    private var hits = 0
    private var lastHeldTime = -Double.infinity

    public init(config: Config = Config()) {
        self.config = config
    }

    public mutating func reset() {
        isOn = false
        hits = 0
        lastHeldTime = -Double.infinity
    }

    /// 판정 한 번을 넣는다. 켜짐·꺼짐이 바뀌었으면 true.
    public mutating func update(held: Bool, time: Double) -> Bool {
        let before = isOn
        if held {
            hits += 1
            lastHeldTime = time
            if !isOn && hits >= max(1, config.onCount) {
                isOn = true
            }
        } else {
            hits = 0
            if isOn && time - lastHeldTime >= config.offDelay {
                isOn = false
            }
        }
        return isOn != before
    }
}

/// 물건 판정 한 번의 결과.
public struct ObjectCheck: Equatable {
    /// 점수 (0에 가까울수록 쥔 손). 손을 못 찾았거나 물건이 없으면 nil.
    public var score: Double?
    /// 이번 사진만 보면 쥐었는지
    public var held: Bool
    /// 여유를 둔 뒤의 스위치 상태
    public var isOn: Bool
    /// 이번에 스위치가 바뀌었는지
    public var changed: Bool
    /// 저장한 물건과 특징값 길이가 달라 판정할 수 없다 (다시 등록 필요).
    public var needsReRegistration: Bool
}

/// 등록한 물건 + 여유 두기. 앱은 1초에 2~3번 특징값을 넣기만 한다.
public struct ObjectSwitch {
    public var profile: ObjectProfile?
    public var sensitivity: Double
    private var debouncer: ObjectSwitchDebouncer

    public init(profile: ObjectProfile? = nil, config: ObjectSwitchDebouncer.Config = .init(), sensitivity: Double = 0) {
        self.profile = profile
        self.sensitivity = sensitivity
        debouncer = ObjectSwitchDebouncer(config: config)
    }

    public var isOn: Bool { debouncer.isOn }

    public var config: ObjectSwitchDebouncer.Config {
        get { debouncer.config }
        set { debouncer.config = newValue }
    }

    public mutating func reset() {
        debouncer.reset()
    }

    /// 판정 한 번. vector가 nil이면 손을 못 찾은 것으로, '쥐지 않음'으로 센다.
    public mutating func process(_ vector: [Float]?, time: Double) -> ObjectCheck {
        var score: Double?
        var held = false
        var mismatch = false
        if let profile = profile, let vector = vector {
            if vector.count == profile.dimension {
                score = profile.score(vector)
                if let s = score { held = s < profile.threshold + sensitivity }
            } else {
                mismatch = true
            }
        }
        let changed = debouncer.update(held: held, time: time)
        return ObjectCheck(score: score, held: held, isOn: debouncer.isOn, changed: changed, needsReRegistration: mismatch)
    }
}

/// 물건 등록 중에 모으는 사진들.
public struct ObjectRegistration: Equatable {
    public enum Phase: Equatable {
        /// 물건을 쥔 손을 찍는 중
        case held
        /// 빈손을 찍는 중
        case empty
        /// 다 모음
        case done
    }

    public let name: String
    public let method: ObjectDetectionMethod
    public let samplesPerPhase: Int
    public private(set) var phase: Phase = .held
    public private(set) var held: [[Float]] = []
    public private(set) var empty: [[Float]] = []

    public init(name: String, method: ObjectDetectionMethod = .shape, samplesPerPhase: Int = 12) {
        self.name = name
        self.method = method
        self.samplesPerPhase = max(ObjectProfile.minimumSamples, samplesPerPhase)
    }

    /// 지금 단계에서 모은 사진 수
    public var currentCount: Int {
        switch phase {
        case .held: return held.count
        case .empty, .done: return empty.count
        }
    }

    /// 사진 하나를 넣는다. 지금 단계를 다 채웠으면 true (다음 단계로 넘어간다).
    @discardableResult
    public mutating func add(_ vector: [Float]) -> Bool {
        switch phase {
        case .held:
            held.append(vector)
            if held.count >= samplesPerPhase {
                phase = .empty
                return true
            }
        case .empty:
            empty.append(vector)
            if empty.count >= samplesPerPhase {
                phase = .done
                return true
            }
        case .done:
            break
        }
        return false
    }

    public func finish(createdAt: Date = Date()) throws -> ObjectProfile {
        try ObjectProfile.calibrate(name: name, held: held, empty: empty, createdAt: createdAt, method: method)
    }
}

/// 손 주변을 잘라낼 사각형. 단위는 HandSample.point와 같다 (카메라 화면 폭, 왼쪽 위 원점).
public struct CropBox: Equatable {
    public var minX: Double
    public var minY: Double
    public var maxX: Double
    public var maxY: Double

    public init(minX: Double, minY: Double, maxX: Double, maxY: Double) {
        self.minX = minX
        self.minY = minY
        self.maxX = maxX
        self.maxY = maxY
    }

    public var width: Double { maxX - minX }
    public var height: Double { maxY - minY }
}

extension HandPose {
    /// 물건 판정에 쓸, 손을 넉넉히 감싸는 정사각형.
    ///
    /// - 믿을 만한 관절이 3개 이상이어야 한다.
    /// - 관절들을 감싸는 사각형의 긴 변 × scale 크기의 정사각형 (펜이 손 밖으로 삐져나와도 담기게).
    /// - 손이 작게 보여도 minSize보다 작게 자르지 않는다.
    /// - 영상 밖으로 나가면 안쪽으로 밀어 넣고, 그래도 크면 영상에 맞게 자른다.
    ///
    /// frameHeight는 영상 세로 길이를 가로 폭 단위로 잰 값이다 (16:9 영상이면 0.5625).
    /// 자를 영역을 정할 때 보는 관절. 이미 등록한 물건과 같은 영역을 자르도록, 가이드용으로 늘린 관절은 넣지 않는다.
    static let cropJoints: [HandPoseJoint] = [
        .wrist,
        .thumbIP, .thumbTip,
        .indexMCP, .indexPIP, .indexTip,
        .middleMCP, .middlePIP, .middleTip,
        .ringMCP, .ringPIP, .ringTip,
        .littleMCP, .littlePIP, .littleTip,
    ]

    public func objectCropBox(minConfidence: Double, scale: Double = 1.8, minSize: Double = 0.15, frameHeight: Double) -> CropBox? {
        var xs: [Double] = []
        var ys: [Double] = []
        for joint in Self.cropJoints {
            if let p = point(joint, minConfidence: minConfidence) {
                xs.append(p.x)
                ys.append(p.y)
            }
        }
        guard xs.count >= 3, let minX = xs.min(), let maxX = xs.max(), let minY = ys.min(), let maxY = ys.max(),
              frameHeight > 0 else { return nil }
        let center = Vec2((minX + maxX) / 2, (minY + maxY) / 2)
        let side = max(max(maxX - minX, maxY - minY) * scale, minSize)

        func place(_ c: Double, _ length: Double, limit: Double) -> (Double, Double) {
            if length >= limit { return (0, limit) }
            var lo = c - length / 2
            var hi = c + length / 2
            if lo < 0 { hi -= lo; lo = 0 }
            if hi > limit { lo -= hi - limit; hi = limit }
            return (lo, hi)
        }
        let (x0, x1) = place(center.x, side, limit: 1)
        let (y0, y1) = place(center.y, side, limit: frameHeight)
        return CropBox(minX: x0, minY: y0, maxX: x1, maxY: y1)
    }
}
