#if os(macOS)
import AppKit
import HandMouseCore
import SwiftUI

/// 보정 마법사의 진행 상태. 메인 스레드 전용.
final class CalibrationModel: ObservableObject {
    enum Phase: Equatable {
        /// 처음 화면: 무엇을 하는지 알려 주고 시작하거나 나중에 하게 한다.
        case intro
        /// 단계 안내를 보여 주고 손을 준비할 시간을 준다 (남은 초).
        case getReady(CalibrationStep, Int)
        /// 손을 기록하는 중 (0~1 진행).
        case recording(CalibrationStep, Double)
        /// 이 단계에서 손이 충분히 잡히지 않았다.
        case tooFew(CalibrationStep)
        /// 결과를 보여 주고 적용할지 묻는다.
        case result
        /// 시작할 수 없거나 도중에 멈췄다.
        case stopped(String)
        /// 적용했다.
        case applied
    }

    @Published private(set) var phase: Phase = .intro
    @Published private(set) var readout = HandReadout()
    @Published private(set) var result: CalibrationResult?
    @Published private(set) var stepIndex = 0

    let steps = CalibrationStep.allCases
    weak var controller: AppController?
    /// 창을 닫으라고 할 때.
    var onClose: (() -> Void)?

    private var recording = CalibrationRecording()
    private var timer: Timer?
    private var recordStart = Date()
    private var running = false
    /// 단계로 들어간 직후 손 모양을 바꾸는 동안은 기록하지 않는다.
    private static let getReadySeconds = 3

    var currentStep: CalibrationStep? {
        switch phase {
        case .getReady(let step, _), .recording(let step, _), .tooFew(let step): return step
        default: return nil
        }
    }

    // MARK: 진행

    /// 처음 화면으로 돌아간다 (창을 다시 열 때).
    func resetToIntro() {
        stopTimer()
        endIfRunning()
        recording = CalibrationRecording()
        result = nil
        stepIndex = 0
        phase = .intro
    }

    func start() {
        guard let controller = controller else { return }
        if let problem = controller.beginCalibration() {
            phase = .stopped(problem)
            return
        }
        running = true
        recording = CalibrationRecording()
        result = nil
        stepIndex = 0
        beginStep()
    }

    /// 창을 닫거나 '나중에'를 눌렀을 때. 아무것도 바꾸지 않는다.
    func cancel() {
        stopTimer()
        endIfRunning()
        if phase != .applied {
            phase = .intro
        }
    }

    func retryStep() {
        guard running, stepIndex < steps.count else { return }
        recording.clear(steps[stepIndex])
        beginStep()
    }

    func skipStep() {
        guard running else { return }
        recording.clear(steps[stepIndex])
        nextStep()
    }

    func apply() {
        guard let result = result, let controller = controller else { return }
        controller.applyCalibration(result.settings)
        phase = .applied
    }

    func interrupted(_ message: String) {
        guard running else { return }
        stopTimer()
        running = false
        phase = .stopped(message)
    }

    /// 카메라 큐에서 메인으로 넘어온 손 추적 결과.
    func handle(_ sample: HandSample?, time: Double) {
        guard running, let controller = controller else { return }
        var r = readout
        r.fill(from: sample, settings: controller.currentSettings, time: time)
        r.engaged = true
        r.mode = sample == nil ? .searching : .pointer
        readout = r
        if case .recording(let step, _) = phase {
            recording.add(sample, to: step)
        }
    }

    private func beginStep() {
        stopTimer()
        let step = steps[stepIndex]
        var remaining = Self.getReadySeconds
        phase = .getReady(step, remaining)
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] t in
            guard let self = self else { return t.invalidate() }
            remaining -= 1
            if remaining > 0 {
                self.phase = .getReady(step, remaining)
            } else {
                t.invalidate()
                self.beginRecording(step)
            }
        }
    }

    private func beginRecording(_ step: CalibrationStep) {
        recording.clear(step)
        recordStart = Date()
        phase = .recording(step, 0)
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] t in
            guard let self = self else { return t.invalidate() }
            let progress = Date().timeIntervalSince(self.recordStart) / step.duration
            if progress < 1 {
                self.phase = .recording(step, progress)
            } else {
                t.invalidate()
                self.finishRecording(step)
            }
        }
    }

    private func finishRecording(_ step: CalibrationStep) {
        let good = (recording.samples[step] ?? []).filter { $0.pose != nil }.count
        if good < Calibrator.minSamples {
            phase = .tooFew(step)
        } else {
            nextStep()
        }
    }

    private func nextStep() {
        stepIndex += 1
        if stepIndex < steps.count {
            beginStep()
        } else {
            finish()
        }
    }

    private func finish() {
        stopTimer()
        guard let controller = controller else { return }
        let aspect: Double
        if let frame = NSScreen.main?.frame, frame.height > 0 {
            aspect = Double(frame.width / frame.height)
        } else {
            aspect = 1512.0 / 982.0
        }
        result = Calibrator.calibrate(recording, base: controller.currentSettings, screenAspect: aspect)
        endIfRunning()
        phase = .result
    }

    private func endIfRunning() {
        guard running else { return }
        running = false
        controller?.endCalibration()
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }
}

/// 보정 마법사 창.
final class CalibrationWindowController: NSObject, NSWindowDelegate {
    let model = CalibrationModel()
    private var window: NSWindow?
    private let settings: () -> HandMouseSettings

    init(controller: AppController, settings: @escaping () -> HandMouseSettings) {
        self.settings = settings
        super.init()
        model.controller = controller
        model.onClose = { [weak self] in self?.window?.close() }
        controller.onCalibrationSample = { [weak self] sample, time in
            self?.model.handle(sample, time: time)
        }
        controller.onCalibrationInterrupted = { [weak self] message in
            self?.model.interrupted(message)
        }
    }

    func show() {
        if window == nil {
            let view = CalibrationView(model: model, settings: settings)
            let host = NSHostingController(rootView: view)
            let w = NSWindow(contentViewController: host)
            w.title = "HandMouse 손 보정"
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            w.delegate = self
            w.center()
            window = w
        }
        if let w = window, !w.isVisible {
            model.resetToIntro()
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        model.cancel()
    }
}

struct CalibrationView: View {
    @ObservedObject var model: CalibrationModel
    let settings: () -> HandMouseSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            content
        }
        .padding(20)
        .frame(width: 560)
    }

    @ViewBuilder
    private var content: some View {
        switch model.phase {
        case .intro:
            intro
        case .getReady(let step, let seconds):
            stepView(step, footer: "\(seconds)초 뒤 기록을 시작해요. 손을 미리 그 모양으로 해 주세요.", progress: nil)
        case .recording(let step, let progress):
            stepView(step, footer: "기록 중이에요. 그대로 있어 주세요.", progress: progress)
        case .tooFew(let step):
            stepView(step, footer: "손이 잘 잡히지 않았어요. 손 전체가 카메라에 들어오게 하고 다시 해 주세요.", progress: nil)
            HStack {
                Button("이 단계 건너뛰기") { model.skipStep() }
                Spacer()
                Button("다시 하기") { model.retryStep() }
                    .keyboardShortcut(.defaultAction)
            }
        case .result:
            resultView
        case .stopped(let message):
            Text("보정을 멈췄어요").font(.title2).bold()
            Text(message)
            HStack {
                Button("닫기") { model.onClose?() }
                Spacer()
                Button("다시 시작") { model.start() }
                    .keyboardShortcut(.defaultAction)
            }
        case .applied:
            Text("보정 값을 적용했어요").font(.title2).bold()
            Text("이제 평소처럼 클러치 키를 누르고 써 보세요. 어색하면 설정의 '손 보정'에서 '보정 값 되돌리기'로 원래대로 돌릴 수 있어요.")
            HStack {
                Spacer()
                Button("닫기") { model.onClose?() }
                    .keyboardShortcut(.defaultAction)
            }
        }
    }

    private var intro: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("내 손에 맞추기").font(.title2).bold()
            Text("손을 여섯 가지로 몇 초씩 보여 주면, 손 높이와 카메라 각도에 맞춰 커서 감도, 손 모양 기준, 정밀 모드 기준을 맞춰요. 30초쯤 걸려요.")
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(model.steps.enumerated()), id: \.offset) { index, step in
                    Text("\(index + 1). \(step.title)")
                        .foregroundColor(.secondary)
                }
            }
            Text("평소 쓰는 자세로 앉아 해 주세요. 보정하는 동안 커서는 움직이지 않아요. 결과를 본 뒤 적용할지 고를 수 있어요.")
                .font(.caption)
                .foregroundColor(.secondary)
            HStack {
                Button("나중에") { model.onClose?() }
                Spacer()
                Button("시작") { model.start() }
                    .keyboardShortcut(.defaultAction)
            }
        }
    }

    private func stepView(_ step: CalibrationStep, footer: String, progress: Double?) -> some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 10) {
                Text("\(model.stepIndex + 1) / \(model.steps.count)")
                    .font(.caption)
                    .foregroundColor(.secondary)
                Text(step.title).font(.title2).bold()
                Text(step.instruction)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Text(footer)
                    .font(.callout)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let progress = progress {
                    ProgressView(value: min(max(progress, 0), 1))
                }
                Text(handLine(step))
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            GuidePreview(readout: model.readout, settings: settings(), title: step.title)
                .frame(width: GuideView.baseSize.width * 0.8, height: GuideView.baseSize.height * 0.8)
        }
        .frame(minHeight: 280)
    }

    private func handLine(_ step: CalibrationStep) -> String {
        guard model.readout.pose != nil else { return "손이 보이지 않아요." }
        let now = model.readout.shape
        if now == step.expectedShape {
            return "지금 손 모양: \(now.displayName) (맞아요)"
        }
        return "지금 손 모양: \(now.displayName). 보정 전 기준이라 달라도 괜찮아요."
    }

    private var resultView: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("보정 결과").font(.title2).bold()
            if let result = model.result {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(result.notes, id: \.self) { note in
                        Text("• " + note).fixedSize(horizontal: false, vertical: true)
                    }
                }
                HStack {
                    Button("닫기 (적용 안 함)") { model.onClose?() }
                    Spacer()
                    Button("다시 하기") { model.start() }
                    if result.changedAnything {
                        Button("적용") { model.apply() }
                            .keyboardShortcut(.defaultAction)
                    }
                }
            }
        }
    }
}

/// 보정 화면 안에 손모양 가이드를 그대로 보여 준다.
private struct GuidePreview: NSViewRepresentable {
    let readout: HandReadout
    let settings: HandMouseSettings
    let title: String

    func makeNSView(context: Context) -> GuideView {
        let view = GuideView(frame: NSRect(origin: .zero, size: GuideView.baseSize))
        view.showsHints = false
        return view
    }

    func updateNSView(_ view: GuideView, context: Context) {
        view.readout = readout
        view.settings = settings
        view.titleOverride = title
        view.needsDisplay = true
    }
}
#endif
