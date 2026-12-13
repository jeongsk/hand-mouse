#if os(macOS)
import AVFoundation
import Foundation
import HandMouseCore
import Vision

enum CameraError: LocalizedError {
    case noCamera
    case cannotAddInput
    case cannotAddOutput

    var errorDescription: String? {
        switch self {
        case .noCamera: return "내장 카메라를 찾지 못했어요."
        case .cannotAddInput: return "카메라 입력을 연결하지 못했어요."
        case .cannotAddOutput: return "카메라 영상 출력을 연결하지 못했어요."
        }
    }
}

/// 맥북 앞면 내장 카메라 영상에서 손 관절 하나의 위치를 뽑는다.
/// 클러치가 꺼져 있는 동안에는 카메라만 켜 두고 손 추적은 돌리지 않는다 (CPU 절약).
final class CameraHandTracker: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    /// 손 추적 결과와 프레임 시간(초). 카메라 큐에서 불린다. 클러치가 켜진 동안만 불린다.
    var onSample: ((HandSample?, Double) -> Void)?
    /// 물건 판정용 특징값(손을 못 찾으면 nil), 프레임 시간, 등록용으로 찍은 것인지. 카메라 큐에서 불린다.
    var onObjectFeature: (([Float]?, Double, Bool) -> Void)?
    /// 보정 마법사가 손을 기록하는 동안 매 프레임 불린다 (클러치와 상관없이). 카메라 큐에서 불린다.
    var onCalibrationSample: ((HandSample?, Double) -> Void)?

    /// 물건 확인 설정. 앱 컨트롤러가 정한다.
    struct ObjectWatchConfig {
        var interval: Double = 0.35
        var cropScale: Double = 1.8
        var minConfidence: Double = 0.3
        /// 만들 값: 모양이면 Vision 특징값, 색 스티커면 색 분포
        var method: ObjectDetectionMethod = .shape
    }

    private let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "handmouse.camera.session")
    private let videoQueue = DispatchQueue(label: "handmouse.camera.video", qos: .userInteractive)
    private let request: VNDetectHumanHandPoseRequest = {
        let r = VNDetectHumanHandPoseRequest()
        r.maximumHandCount = 1
        return r
    }()

    private let lock = NSLock()
    private var tracking = false
    private var watching = false
    private var capturing = false
    private var calibrating = false
    private var objectConfig = ObjectWatchConfig()
    private let extractor = ObjectFeatureExtractor()
    private let colorExtractor = ColorHistogramExtractor()
    // 영상 큐 전용
    private var lastHandFrameTime = -Double.infinity
    private var lastObjectCheckTime = -Double.infinity
    private var joint: VNHumanHandPoseObservation.JointName = .indexTip
    private var configured = false

    private(set) var deviceName: String?

    var isTracking: Bool {
        get { lock.lock(); defer { lock.unlock() }; return tracking }
        set { lock.lock(); tracking = newValue; lock.unlock() }
    }

    /// 물건 스위치를 쓰는 동안 켠다. 클러치가 꺼져 있어도 손 추적을 1초에 10번 돌리고, 물건 확인을 정한 간격으로 돌린다.
    var isWatchingObject: Bool {
        get { lock.lock(); defer { lock.unlock() }; return watching }
        set { lock.lock(); watching = newValue; lock.unlock() }
    }

    /// 물건 등록 중 사진을 모으는 동안 켠다. 손 추적은 매 프레임, 특징값은 0.25초마다 만든다.
    var isCapturingObject: Bool {
        get { lock.lock(); defer { lock.unlock() }; return capturing }
        set { lock.lock(); capturing = newValue; lock.unlock() }
    }

    /// 보정 마법사가 열려 있는 동안 켠다. 클러치가 꺼져 있어도 손 추적을 매 프레임 돌린다.
    var isCalibrating: Bool {
        get { lock.lock(); defer { lock.unlock() }; return calibrating }
        set { lock.lock(); calibrating = newValue; lock.unlock() }
    }

    func setObjectConfig(_ config: ObjectWatchConfig) {
        lock.lock()
        objectConfig = config
        lock.unlock()
    }

    private func snapshot() -> (tracking: Bool, watching: Bool, capturing: Bool, calibrating: Bool, config: ObjectWatchConfig) {
        lock.lock(); defer { lock.unlock() }
        return (tracking, watching, capturing, calibrating, objectConfig)
    }

    func setJoint(_ j: HandJoint) {
        let name: VNHumanHandPoseObservation.JointName
        switch j {
        case .indexTip: name = .indexTip
        case .indexMCP: name = .indexMCP
        case .middleMCP: name = .middleMCP
        case .wrist: name = .wrist
        }
        lock.lock()
        joint = name
        lock.unlock()
    }

    private var currentJoint: VNHumanHandPoseObservation.JointName {
        lock.lock(); defer { lock.unlock() }; return joint
    }

    func configureIfNeeded() throws {
        if configured { return }
        session.beginConfiguration()
        defer { session.commitConfiguration() }

        // 손 하나를 찾기에는 720p로 충분하고, 1080p보다 손 추적이 가볍다.
        if session.canSetSessionPreset(.hd1280x720) {
            session.sessionPreset = .hd1280x720
        }

        // 연속성 카메라(아이폰)가 아니라 내장 FaceTime HD 카메라를 고른다.
        let discovery = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera],
            mediaType: .video,
            position: .unspecified
        )
        guard let device = discovery.devices.first ?? AVCaptureDevice.default(for: .video) else {
            throw CameraError.noCamera
        }
        let input = try AVCaptureDeviceInput(device: device)
        guard session.canAddInput(input) else { throw CameraError.cannotAddInput }
        session.addInput(input)

        let output = AVCaptureVideoDataOutput()
        output.alwaysDiscardsLateVideoFrames = true
        output.videoSettings = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
        ]
        output.setSampleBufferDelegate(self, queue: videoQueue)
        guard session.canAddOutput(output) else { throw CameraError.cannotAddOutput }
        session.addOutput(output)

        deviceName = device.localizedName
        configured = true
    }

    func start() {
        sessionQueue.async { [session] in
            if !session.isRunning { session.startRunning() }
        }
    }

    func stop() {
        isTracking = false
        sessionQueue.async { [session] in
            if session.isRunning { session.stopRunning() }
        }
    }

    // MARK: - AVCaptureVideoDataOutputSampleBufferDelegate

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        let state = snapshot()
        guard state.tracking || state.watching || state.capturing || state.calibrating,
              let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let time = CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds
        // 물건만 기다리는 동안에는 손 추적을 1초에 10번만 돌린다 (CPU 절약).
        if !state.tracking && !state.capturing && !state.calibrating && time >= lastHandFrameTime && time - lastHandFrameTime < 0.095 {
            return
        }
        lastHandFrameTime = time
        let width = Double(CVPixelBufferGetWidth(pixelBuffer))
        let height = Double(CVPixelBufferGetHeight(pixelBuffer))

        let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: .up, options: [:])
        var observation: VNHumanHandPoseObservation?
        if (try? handler.perform([request])) != nil {
            observation = request.results?.first
        }

        // Vision 좌표는 0~1, 왼쪽 아래 원점이다.
        // 엔진은 '카메라 화면 폭' 단위, 왼쪽 위 원점을 쓰므로 y를 뒤집고 세로를 폭 기준으로 맞춘다.
        func convert(_ p: CGPoint) -> Vec2 {
            Vec2(Double(p.x), (1 - Double(p.y)) * height / width)
        }
        // 손바닥 스와이프 판단과 물건 확인용 관절들. 한 번에 모두 꺼낸다.
        var pose: HandPose?
        if let observation = observation, let all = try? observation.recognizedPoints(.all) {
            var p = HandPose()
            for (joint, name) in Self.poseJoints {
                if let point = all[name] {
                    p[joint] = PoseJoint(convert(point.location), confidence: Double(point.confidence))
                }
            }
            pose = p
        }

        if state.tracking || state.calibrating {
            var sample: HandSample?
            if let observation = observation, let point = try? observation.recognizedPoint(currentJoint) {
                sample = HandSample(
                    point: convert(point.location),
                    confidence: Double(point.confidence),
                    pose: pose,
                    frameHeight: height / width
                )
            }
            if state.tracking { onSample?(sample, time) }
            if state.calibrating { onCalibrationSample?(sample, time) }
        }

        // 물건 확인은 손 추적보다 드물게 돌린다.
        if state.watching || state.capturing {
            let interval = state.capturing ? 0.25 : max(0.1, state.config.interval)
            if time - lastObjectCheckTime >= interval || time < lastObjectCheckTime {
                lastObjectCheckTime = time
                var vector: [Float]?
                let frameHeight = height / width
                if let box = pose?.objectCropBox(
                    minConfidence: state.config.minConfidence,
                    scale: state.config.cropScale,
                    frameHeight: frameHeight
                ) {
                    switch state.config.method {
                    case .shape:
                        vector = extractor.featurePrint(pixelBuffer: pixelBuffer, box: box, frameHeight: frameHeight)
                    case .colorSticker:
                        vector = colorExtractor.histogram(pixelBuffer: pixelBuffer, box: box)
                    }
                }
                onObjectFeature?(vector, time, state.capturing)
            }
        }
    }

    private static let poseJoints: [(HandPoseJoint, VNHumanHandPoseObservation.JointName)] = [
        (.wrist, .wrist),
        (.thumbCMC, .thumbCMC), (.thumbMP, .thumbMP), (.thumbIP, .thumbIP), (.thumbTip, .thumbTip),
        (.indexMCP, .indexMCP), (.indexPIP, .indexPIP), (.indexDIP, .indexDIP), (.indexTip, .indexTip),
        (.middleMCP, .middleMCP), (.middlePIP, .middlePIP), (.middleDIP, .middleDIP), (.middleTip, .middleTip),
        (.ringMCP, .ringMCP), (.ringPIP, .ringPIP), (.ringDIP, .ringDIP), (.ringTip, .ringTip),
        (.littleMCP, .littleMCP), (.littlePIP, .littlePIP), (.littleDIP, .littleDIP), (.littleTip, .littleTip),
    ]
}
#endif
