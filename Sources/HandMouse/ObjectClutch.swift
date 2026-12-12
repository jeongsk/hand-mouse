#if os(macOS)
import Combine
import CoreGraphics
import CoreVideo
import Foundation
import HandMouseCore
import Vision

// 물건 스위치의 macOS 쪽 (설계 문서 2단계 '물건 클러치', 사용자 아이디어).
//
// - ObjectFeatureExtractor: 손 주변을 잘라 Vision 이미지 특징값(feature print)을 만든다.
// - ObjectProfileStore: 등록한 물건을 파일로 저장한다.
// - ObjectSwitchModel: 설정 창이 보는 상태 (등록 진행, 지금 판정).
// 판정 규칙(점수, 기준값, 여유 두기)은 HandMouseCore/ObjectSwitch.swift에 있다.

/// 손 주변 영역의 이미지 특징값을 만든다. 카메라 영상 큐에서만 부른다.
final class ObjectFeatureExtractor {
    private let request: VNGenerateImageFeaturePrintRequest = {
        let r = VNGenerateImageFeaturePrintRequest()
        r.imageCropAndScaleOption = .scaleFill
        return r
    }()

    /// box는 엔진 좌표 (카메라 화면 폭 단위, 왼쪽 위 원점), frameHeight는 세로/가로 비.
    func featurePrint(pixelBuffer: CVPixelBuffer, box: CropBox, frameHeight: Double) -> [Float]? {
        guard frameHeight > 0, box.width > 0, box.height > 0 else { return nil }
        // Vision 좌표는 0~1, 왼쪽 아래 원점이다.
        let roi = CGRect(
            x: box.minX,
            y: 1 - box.maxY / frameHeight,
            width: box.width,
            height: box.height / frameHeight
        ).intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        guard !roi.isNull, roi.width > 0.01, roi.height > 0.01 else { return nil }
        request.regionOfInterest = roi

        let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: .up, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return nil
        }
        guard let observation = request.results?.first else { return nil }
        return Self.vector(from: observation)
    }

    static func vector(from observation: VNFeaturePrintObservation) -> [Float]? {
        let count = observation.elementCount
        guard count > 0 else { return nil }
        var result = [Float](repeating: 0, count: count)
        var ok = true
        observation.data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            switch observation.elementType {
            case .float:
                let values = raw.bindMemory(to: Float.self)
                guard values.count >= count else { ok = false; return }
                for i in 0..<count { result[i] = values[i] }
            case .double:
                let values = raw.bindMemory(to: Double.self)
                guard values.count >= count else { ok = false; return }
                for i in 0..<count { result[i] = Float(values[i]) }
            default:
                ok = false
            }
        }
        return ok ? result : nil
    }
}

/// 등록한 물건을 ~/Library/Application Support/HandMouse/object-profile.json에 저장한다.
/// 사진은 저장하지 않고 특징값(숫자 목록)만 저장한다.
final class ObjectProfileStore {
    private let url: URL

    init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        url = base.appendingPathComponent("HandMouse", isDirectory: true)
            .appendingPathComponent("object-profile.json")
    }

    func load() -> ObjectProfile? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(ObjectProfile.self, from: data)
    }

    func save(_ profile: ObjectProfile) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(profile)
        try data.write(to: url, options: .atomic)
    }

    func clear() {
        try? FileManager.default.removeItem(at: url)
    }
}

/// 설정 창이 보는 물건 스위치 상태. 메인 스레드에서만 바꾼다.
final class ObjectSwitchModel: ObservableObject {
    enum RegistrationState: Equatable {
        case idle
        /// 찍기 전 남은 초
        case countdown(ObjectRegistration.Phase, Int)
        /// 찍는 중: 모은 장수 / 필요한 장수
        case capturing(ObjectRegistration.Phase, Int, Int)
        case finished(String)
        case failed(String)
    }

    @Published var profile: ObjectProfile?
    @Published var registration: RegistrationState = .idle
    @Published var draftName = "볼펜"
    /// 지금 판정 점수 (0에 가까울수록 쥔 손). 판정을 돌리지 않거나 손이 없으면 nil.
    @Published var liveScore: Double?
    @Published var liveHeld = false
    /// 여유 두기를 거친 스위치 상태
    @Published var switchOn = false
    /// OS 업데이트 등으로 특징값 길이가 달라져 다시 등록해야 함
    @Published var needsReRegistration = false

    weak var controller: AppController?

    var isRegistering: Bool {
        switch registration {
        case .countdown, .capturing: return true
        default: return false
        }
    }

    func startRegistration() { controller?.startObjectRegistration(name: draftName) }
    func cancelRegistration() { controller?.cancelObjectRegistration() }
    func clearProfile() { controller?.clearObjectProfile() }
}
#endif
