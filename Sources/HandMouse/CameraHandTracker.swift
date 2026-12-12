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
    /// 손 추적 결과와 프레임 시간(초). 카메라 큐에서 불린다.
    var onSample: ((HandSample?, Double) -> Void)?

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
    private var joint: VNHumanHandPoseObservation.JointName = .indexTip
    private var configured = false

    private(set) var deviceName: String?

    var isTracking: Bool {
        get { lock.lock(); defer { lock.unlock() }; return tracking }
        set { lock.lock(); tracking = newValue; lock.unlock() }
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
        guard isTracking, let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let time = CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds
        let width = Double(CVPixelBufferGetWidth(pixelBuffer))
        let height = Double(CVPixelBufferGetHeight(pixelBuffer))

        let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: .up, options: [:])
        do {
            try handler.perform([request])
        } catch {
            onSample?(nil, time)
            return
        }
        guard let observation = request.results?.first,
              let point = try? observation.recognizedPoint(currentJoint) else {
            onSample?(nil, time)
            return
        }
        // Vision 좌표는 0~1, 왼쪽 아래 원점이다.
        // 엔진은 '카메라 화면 폭' 단위, 왼쪽 위 원점을 쓰므로 y를 뒤집고 세로를 폭 기준으로 맞춘다.
        let sample = HandSample(
            point: Vec2(Double(point.location.x), (1 - Double(point.location.y)) * height / width),
            confidence: Double(point.confidence)
        )
        onSample?(sample, time)
    }
}
#endif
