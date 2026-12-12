#if os(macOS)
import AppKit
import HandMouseCore

/// 메뉴 막대에 보여 줄 상태.
enum AppStatus: Equatable {
    case starting
    case needsPermission([Permission])
    case failed(String)
    case paused
    /// 클러치 꺼짐, 키를 기다리는 중
    case ready
    /// 클러치 켜짐
    case active(handVisible: Bool)
}

/// 카메라 → 손 추적 → 엔진 → 커서 출력, 그리고 키 감시를 잇는다.
///
/// 스레드: 메뉴와 권한 확인은 메인, 엔진과 커서 출력은 engineQueue 하나에서만 돈다.
final class AppController {
    /// 메인 스레드에서 불린다.
    var onStatusChange: ((AppStatus) -> Void)?

    private let store: SettingsStore
    private let engine: HandMouseEngine
    private let tracker = CameraHandTracker()
    private let keys = KeyMonitor()
    private let output = CursorOutput()
    private let engineQueue = DispatchQueue(label: "handmouse.engine", qos: .userInteractive)

    // 메인 스레드 전용
    private var pipelineRunning = false
    private var paused = false
    private var permissionTimer: Timer?
    private var failure: String?
    private var lastStatus: AppStatus?

    // engineQueue 전용
    private var lastEngineStatus: AppStatus?

    init(settingsStore: SettingsStore) {
        store = settingsStore
        engine = HandMouseEngine(settings: settingsStore.settings)
        tracker.setJoint(settingsStore.settings.referenceJoint)
        settingsStore.onChange = { [weak self] settings in
            self?.apply(settings: settings)
        }
        wire()
    }

    var isPaused: Bool { paused }

    // MARK: - 시작과 종료

    func start() {
        publish(.starting)
        requestMissingPermissions(Permission.missing) { [weak self] in
            self?.refresh()
        }
        // 권한을 켜고 끄는 것을 3초마다 확인한다. 권한이 빠지면 클러치를 강제로 끈다.
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            self?.refresh()
        }
    }

    func shutdown() {
        permissionTimer?.invalidate()
        stopPipeline()
        engineQueue.sync {
            output.releaseAll()
        }
    }

    func setPaused(_ value: Bool) {
        paused = value
        engineQueue.async { [self] in
            output.perform(engine.setPaused(value))
            tracker.isTracking = engine.isEngaged
        }
        if value {
            // 카메라도 끈다 (초록 불이 꺼진다).
            tracker.stop()
        } else if pipelineRunning {
            tracker.start()
        }
        refresh()
    }

    /// 권한을 다시 확인하고 필요하면 파이프라인을 켜거나 끈다. 메뉴의 '권한 다시 확인'도 이것을 부른다.
    func refresh() {
        let missing = Permission.missing
        if !missing.isEmpty {
            if pipelineRunning { stopPipeline() }
            publish(.needsPermission(missing))
            return
        }
        if !pipelineRunning {
            startPipeline()
        }
        if let failure = failure {
            publish(.failed(failure))
        } else if paused {
            publish(.paused)
        } else {
            engineQueue.async { [self] in publishEngineStatus(force: true) }
        }
    }

    // MARK: - 내부

    /// 빠진 권한을 하나씩 차례로 묻는다. 이미 거절된 권한은 시스템이 다시 묻지 않으므로 메뉴에서 설정을 열어 켠다.
    private func requestMissingPermissions(_ list: [Permission], then done: @escaping () -> Void) {
        guard let first = list.first else { return done() }
        first.request { [weak self] in
            self?.requestMissingPermissions(Array(list.dropFirst()), then: done)
        }
    }

    private func wire() {
        keys.onFlagsChanged = { [weak self] raw in
            guard let self = self else { return }
            self.engineQueue.async {
                self.output.perform(self.engine.handleModifiers(ModifierState(rawFlags: raw)))
                self.tracker.isTracking = self.engine.isEngaged
                self.publishEngineStatus()
            }
        }
        keys.onKeyDown = { [weak self] in
            guard let self = self else { return }
            self.engineQueue.async {
                self.engine.handleOtherKeyDown()
            }
        }
        tracker.onSample = { [weak self] sample, time in
            guard let self = self else { return }
            let screenWidth = CursorOutput.screenWidthAtCursor()
            self.engineQueue.async {
                self.output.perform(self.engine.handleHandSample(sample, time: time, screenWidth: screenWidth))
                self.publishEngineStatus()
            }
        }
    }

    private func startPipeline() {
        failure = nil
        do {
            try tracker.configureIfNeeded()
        } catch {
            failure = error.localizedDescription
            return
        }
        guard keys.start() else {
            // 입력 모니터링 권한을 방금 켰다면 앱을 다시 실행해야 탭이 만들어지는 경우가 있다.
            failure = "키 감시를 시작하지 못했어요. 입력 모니터링 권한을 켠 뒤 앱을 다시 실행해 주세요."
            return
        }
        pipelineRunning = true
        let flags = KeyMonitor.currentFlags()
        engineQueue.async { [self] in
            // 시작 시점에 이미 눌려 있는 키를 엔진에 알려, 떼는 순간 잘못 클릭하지 않게 한다.
            output.perform(engine.handleModifiers(ModifierState(rawFlags: flags)))
            tracker.isTracking = engine.isEngaged
        }
        if !paused {
            tracker.start()
        }
    }

    private func stopPipeline() {
        pipelineRunning = false
        keys.stop()
        tracker.stop()
        engineQueue.async { [self] in
            output.perform(engine.forceDisengage())
            tracker.isTracking = false
        }
    }

    private func apply(settings: HandMouseSettings) {
        tracker.setJoint(settings.referenceJoint)
        engineQueue.async { [self] in
            output.perform(engine.update(settings: settings))
            tracker.isTracking = engine.isEngaged
            publishEngineStatus(force: true)
        }
    }

    /// engineQueue에서 부른다. 바뀐 경우에만 메인으로 넘긴다.
    private func publishEngineStatus(force: Bool = false) {
        let status: AppStatus = engine.isEngaged ? .active(handVisible: engine.handVisible) : .ready
        guard force || status != lastEngineStatus else { return }
        lastEngineStatus = status
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            // 권한 문제나 일시 정지가 엔진 상태보다 먼저 보인다.
            guard self.pipelineRunning, !self.paused, self.failure == nil else { return }
            self.publish(status)
        }
    }

    /// 메인 스레드에서 부른다.
    private func publish(_ status: AppStatus) {
        guard status != lastStatus else { return }
        lastStatus = status
        onStatusChange?(status)
    }
}
#endif
