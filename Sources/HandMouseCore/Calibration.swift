import Foundation

/// 보정 마법사의 한 단계. 단계마다 손을 한 가지 모양으로 몇 초 들고 있게 하고, 그동안 손 추적 결과를 모은다.
public enum CalibrationStep: String, CaseIterable, Codable {
    /// 편한 자세로 검지를 펴고 가만히 가리킨다 (엄지는 평소처럼).
    case point
    /// 검지를 편 채로 편하게 닿는 범위를 위아래·좌우로 크게 훑는다.
    case range
    /// 검지를 편 채로 엄지만 손바닥 쪽으로 접는다 (정밀 모드 손).
    case thumbFolded
    /// 다섯 손가락을 모두 활짝 편 손바닥.
    case openPalm
    /// 검지·중지만 편 손.
    case twoFinger
    /// 주먹.
    case fist

    public var title: String {
        switch self {
        case .point: return "검지로 가리키기"
        case .range: return "편한 범위 훑기"
        case .thumbFolded: return "엄지 접기"
        case .openPalm: return "손바닥 펴기"
        case .twoFinger: return "두 손가락"
        case .fist: return "주먹"
        }
    }

    public var instruction: String {
        switch self {
        case .point:
            return "평소 커서를 움직일 때처럼 편한 높이에서 검지만 펴고 가만히 있어 주세요. 엄지는 평소대로 두세요."
        case .range:
            return "검지를 편 채로, 팔이 편한 범위 안에서 왼쪽 끝·오른쪽 끝·위·아래를 천천히 크게 오가 주세요."
        case .thumbFolded:
            return "검지는 편 채로 엄지만 손바닥 쪽으로 접어 주세요. 정밀 모드를 켜는 손이에요. 손을 조금씩 움직여도 괜찮아요."
        case .openPalm:
            return "엄지까지 다섯 손가락을 모두 활짝 펴고 손바닥을 카메라 쪽으로 보여 주세요."
        case .twoFinger:
            return "검지와 중지만 펴고, 약지·새끼는 접어 주세요. 스크롤할 때 손이에요."
        case .fist:
            return "가볍게 주먹을 쥐어 주세요."
        }
    }

    /// 기록하는 시간(초).
    public var duration: Double {
        switch self {
        case .range: return 6
        default: return 3
        }
    }

    /// 이 단계에서 나와야 하는 손 모양.
    public var expectedShape: HandShape {
        switch self {
        case .point, .range, .thumbFolded: return .pointing
        case .openPalm: return .openPalm
        case .twoFinger: return .twoFinger
        case .fist: return .fist
        }
    }

    /// 이 단계에서 편 손가락과 접은 손가락 (엄지 제외).
    var extendedFingers: [Finger] {
        switch self {
        case .point, .range, .thumbFolded: return [.index]
        case .openPalm: return Finger.allCases
        case .twoFinger: return [.index, .middle]
        case .fist: return []
        }
    }
}

/// 보정 마법사가 모은 손 추적 결과. 단계별로 쌓는다.
public struct CalibrationRecording: Equatable {
    public private(set) var samples: [CalibrationStep: [HandSample]] = [:]
    /// 손을 못 찾은 프레임 수.
    public private(set) var missed: [CalibrationStep: Int] = [:]

    public init() {}

    public mutating func add(_ sample: HandSample?, to step: CalibrationStep) {
        if let sample = sample {
            samples[step, default: []].append(sample)
        } else {
            missed[step, default: 0] += 1
        }
    }

    public mutating func clear(_ step: CalibrationStep) {
        samples[step] = nil
        missed[step] = nil
    }

    public func count(_ step: CalibrationStep) -> Int { samples[step]?.count ?? 0 }
}

/// 보정 결과. 적용 전에 사용자에게 보여 준다.
public struct CalibrationResult: Equatable {
    /// 보정 값을 넣은 새 설정.
    public var settings: HandMouseSettings
    /// 바뀐 점과 바꾸지 못한 점 (사용자에게 보여 줄 한국어 문장).
    public var notes: [String]
    public var pointerCalibrated = false
    public var shapesCalibrated = false
    public var precisionCalibrated = false
    /// 기록한 손으로 손 모양을 맞힌 비율 (보정 전·후).
    public var shapeAccuracyBefore: Double?
    public var shapeAccuracyAfter: Double?

    /// 하나라도 바뀌었는지.
    public var changedAnything: Bool { pointerCalibrated || shapesCalibrated || precisionCalibrated }
}

/// 기록한 손으로 감도·손 모양 기준·정밀 모드 기준을 정한다. 카메라·Vision에 기대지 않아 테스트로 확인할 수 있다.
public enum Calibrator {
    /// 단계마다 이만큼은 손이 잡혀야 그 단계를 쓴다.
    public static let minSamples = 15
    /// 기본 감도가 가정하는 편한 좌우 범위(카메라 화면 폭 단위).
    public static let referenceRange = 0.25

    /// - Parameters:
    ///   - base: 지금 설정. 보정 값만 바꾸고 나머지는 그대로 둔다.
    ///   - screenAspect: 화면 폭/높이 (위아래 감도를 맞출 때 쓴다).
    ///   - now: 보정 시각(1970년부터 초). 설정에 남긴다.
    public static func calibrate(
        _ recording: CalibrationRecording,
        base: HandMouseSettings,
        screenAspect: Double = 1512.0 / 982.0,
        now: Double = Date().timeIntervalSince1970
    ) -> CalibrationResult {
        var result = CalibrationResult(settings: base, notes: [])
        let c = base.minConfidence
        func usable(_ step: CalibrationStep) -> [HandSample] {
            (recording.samples[step] ?? []).filter { $0.confidence >= c && $0.pose != nil }
        }

        calibratePointer(usable(.point) + usable(.range), rangeSamples: usable(.range), screenAspect: screenAspect, result: &result)
        calibrateShapes(recording: recording, usable: usable, result: &result)
        calibratePrecision(
            normal: usable(.point) + usable(.range),
            folded: usable(.thumbFolded),
            minConfidence: c,
            result: &result
        )

        if result.changedAnything {
            result.settings.calibratedAt = now
        } else {
            result.notes.append("손이 충분히 잡히지 않아 바꾼 값이 없어요. 밝은 곳에서 손 전체가 화면에 들어오게 하고 다시 해 보세요.")
        }
        return result
    }

    // MARK: 커서 감도

    static func calibratePointer(_ samples: [HandSample], rangeSamples: [HandSample], screenAspect: Double, result: inout CalibrationResult) {
        guard rangeSamples.count >= minSamples else {
            result.notes.append("커서 감도: 손 움직임이 충분히 잡히지 않아 그대로 뒀어요.")
            return
        }
        let xs = samples.map { $0.point.x }
        let ys = samples.map { $0.point.y }
        let rx = percentile(xs, 0.95) - percentile(xs, 0.05)
        let ry = percentile(ys, 0.95) - percentile(ys, 0.05)
        guard rx >= 0.04 else {
            result.notes.append("커서 감도: 손을 거의 움직이지 않아 그대로 뒀어요. 다시 할 때는 편한 범위를 크게 훑어 주세요.")
            return
        }
        let d = HandMouseSettings.default
        let k = clamp(rx / referenceRange, 0.5, 2.0)
        var s = result.settings
        s.speed = round2(d.speed / k)
        s.accelLowSpeed = round3(d.accelLowSpeed * k)
        s.accelHighSpeed = round3(d.accelHighSpeed * k)
        s.deadzone = clamp(d.deadzone * k, 0.0003, 0.003)
        if ry >= 0.03 {
            s.verticalGain = round2(clamp(rx / (ry * max(screenAspect, 0.5)), 0.7, 2.0))
        } else {
            s.verticalGain = d.verticalGain
        }
        result.settings = s
        result.pointerCalibrated = true
        let pct = Int((rx * 100).rounded())
        if k > 1.05 {
            result.notes.append("커서 감도: 손을 넓게(화면 폭의 \(pct)%) 움직이셔서 속도를 \(String(format: "%.2f", s.speed))배로 낮췄어요.")
        } else if k < 0.95 {
            result.notes.append("커서 감도: 손을 좁게(화면 폭의 \(pct)%) 움직이셔서 속도를 \(String(format: "%.2f", s.speed))배로 높였어요.")
        } else {
            result.notes.append("커서 감도: 움직이는 폭이 기본과 비슷해 속도는 거의 그대로예요.")
        }
        if abs(s.verticalGain - 1) >= 0.05 {
            result.notes.append("위아래 감도를 \(String(format: "%.2f", s.verticalGain))배로 맞춰, 좁은 위아래 움직임으로도 화면 끝까지 가게 했어요.")
        }
    }

    // MARK: 손 모양 기준

    static func calibrateShapes(
        recording: CalibrationRecording,
        usable: (CalibrationStep) -> [HandSample],
        result: inout CalibrationResult
    ) {
        let c = result.settings.minConfidence
        var extended: [Double] = []
        var folded: [Double] = []
        var labeled: [(HandPose, HandShape)] = []
        for step in CalibrationStep.allCases {
            let samples = usable(step)
            guard samples.count >= minSamples else { continue }
            let up = Set(step.extendedFingers)
            for sample in samples {
                guard let pose = sample.pose else { continue }
                labeled.append((pose, step.expectedShape))
                for finger in Finger.allCases {
                    guard let r = pose.extensionRatio(finger, minConfidence: c) else { continue }
                    if up.contains(finger) {
                        extended.append(r)
                    } else {
                        folded.append(r)
                    }
                }
            }
        }
        guard extended.count >= minSamples, folded.count >= minSamples, labeled.count >= minSamples * 2 else {
            result.notes.append("손 모양 기준: 손이 충분히 잡히지 않아 그대로 뒀어요.")
            return
        }
        let e = percentile(extended, 0.10)
        let f = percentile(folded, 0.90)
        let before = shapeAccuracy(labeled, settings: result.settings)
        result.shapeAccuracyBefore = before
        guard e - f >= 0.08 else {
            result.notes.append("손 모양 기준: 편 손가락과 접은 손가락이 카메라에서 잘 구분되지 않아 그대로 뒀어요. 손을 조금 더 들거나 카메라 쪽으로 손바닥을 보여 주세요.")
            return
        }
        var candidate = result.settings
        let ext = clamp(f + 0.6 * (e - f), 1.02, 1.6)
        let fold = clamp(f + 0.3 * (e - f), 0.7, min(1.15, ext - 0.02))
        candidate.openPalmExtensionRatio = round3(ext)
        candidate.scrollFoldRatio = round3(fold)
        let after = shapeAccuracy(labeled, settings: candidate)
        guard after >= before else {
            result.shapeAccuracyAfter = before
            result.notes.append("손 모양 기준: 지금 기준이 이미 더 잘 맞아서 그대로 뒀어요 (맞힌 비율 \(percentText(before))).")
            return
        }
        result.shapeAccuracyAfter = after
        result.settings.openPalmExtensionRatio = candidate.openPalmExtensionRatio
        result.settings.scrollFoldRatio = candidate.scrollFoldRatio
        result.shapesCalibrated = true
        result.notes.append("손 모양 기준: 손가락을 편 기준과 접은 기준을 이 손에 맞췄어요 (맞힌 비율 \(percentText(before)) → \(percentText(after))).")
    }

    /// 기록한 손 모양을 이 설정으로 몇 %나 맞히는지.
    public static func shapeAccuracy(_ labeled: [(HandPose, HandShape)], settings: HandMouseSettings) -> Double {
        guard !labeled.isEmpty else { return 0 }
        let hits = labeled.filter { pose, expected in
            pose.shape(
                minConfidence: settings.minConfidence,
                extensionRatio: settings.openPalmExtensionRatio,
                foldRatio: settings.scrollFoldRatio
            ) == expected
        }.count
        return Double(hits) / Double(labeled.count)
    }

    // MARK: 정밀 모드 기준

    static func calibratePrecision(normal: [HandSample], folded: [HandSample], minConfidence c: Double, result: inout CalibrationResult) {
        guard normal.count >= minSamples, folded.count >= minSamples else {
            result.notes.append("정밀 모드: 엄지 접은 손이 충분히 잡히지 않아 기준을 그대로 뒀어요.")
            return
        }
        let normalSpreads = normal.compactMap { $0.pose?.thumbSpread(minConfidence: c) }
        let foldedSpreads = folded.compactMap { $0.pose?.thumbSpread(minConfidence: c) }
        let normalUnseen = 1 - Double(normalSpreads.count) / Double(normal.count)
        let foldedUnseen = 1 - Double(foldedSpreads.count) / Double(folded.count)
        var s = result.settings
        let unseenIsFolded = foldedUnseen >= 0.6 && normalUnseen <= 0.2
        s.precisionThumbUnseenIsFolded = unseenIsFolded

        var enter: Double?
        var exit: Double?
        if normalSpreads.count >= minSamples, foldedSpreads.count >= 5 {
            let fHigh = percentile(foldedSpreads, 0.80)
            let nLow = percentile(normalSpreads, 0.20)
            let gap = nLow - fHigh
            if gap >= 0.08 {
                enter = fHigh + 0.4 * gap
                exit = fHigh + 0.7 * gap
            } else {
                let medN = percentile(normalSpreads, 0.5)
                let medF = percentile(foldedSpreads, 0.5)
                if medN - medF >= 0.2 {
                    enter = medF + 0.4 * (medN - medF)
                    exit = medF + 0.65 * (medN - medF)
                }
            }
        }

        if let en = enter, let ex = exit {
            let e = clamp(en, 0.2, 1.4)
            s.precisionEnterSpread = round3(e)
            s.precisionExitSpread = round3(clamp(ex, e + 0.05, 1.6))
            result.settings = s
            result.precisionCalibrated = true
            result.notes.append("정밀 모드: 엄지를 접었다고 보는 기준을 이 손에 맞췄어요.")
        } else if unseenIsFolded {
            result.settings = s
            result.precisionCalibrated = true
            result.notes.append("정밀 모드: 엄지를 접으면 카메라에서 가려지는 손이라, 엄지가 안 보이면 접은 것으로 보게 했어요.")
        } else {
            result.notes.append("정밀 모드: 엄지를 접은 손과 편 손이 카메라에서 잘 구분되지 않아 기준을 그대로 뒀어요. 엄지를 손바닥 안쪽으로 더 깊이 접어 보세요.")
        }
    }

    // MARK: 도움 함수

    /// 정렬한 뒤 선형 보간한 백분위수 (q는 0~1).
    public static func percentile(_ values: [Double], _ q: Double) -> Double {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        let pos = clamp(q, 0, 1) * Double(sorted.count - 1)
        let lo = Int(pos.rounded(.down))
        let hi = min(lo + 1, sorted.count - 1)
        let t = pos - Double(lo)
        return sorted[lo] + (sorted[hi] - sorted[lo]) * t
    }

    static func clamp(_ v: Double, _ lo: Double, _ hi: Double) -> Double { min(max(v, lo), hi) }
    static func round2(_ v: Double) -> Double { (v * 100).rounded() / 100 }
    static func round3(_ v: Double) -> Double { (v * 1000).rounded() / 1000 }
    static func percentText(_ v: Double) -> String { "\(Int((v * 100).rounded()))%" }
}
