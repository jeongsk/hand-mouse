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
    /// 설정 창의 '물건 스위치' 칸이 본다. 메인 스레드 전용.
    let objectModel = ObjectSwitchModel()

    private let store: SettingsStore
    private let engine: HandMouseEngine
    private let tracker = CameraHandTracker()
    private let keys = KeyMonitor()
    private let output = CursorOutput()
    private let engineQueue = DispatchQueue(label: "handmouse.engine", qos: .userInteractive)
    private let profileStore = ObjectProfileStore()
    /// 손모양 가이드 창. 메인 스레드 전용.
    private let guide = GuideOverlay()

    // 메인 스레드 전용
    private var pipelineRunning = false
    private var paused = false
    private var permissionTimer: Timer?
    private var failure: String?
    private var lastStatus: AppStatus?
    private var registration: ObjectRegistration?
    private var registrationTimer: Timer?
    private var countdownRemaining = 0
    private var captureDeadline = Date.distantFuture

    // engineQueue 전용
    private var lastEngineStatus: AppStatus?
    private var objectSwitch = ObjectSwitch()
    /// 물건 등록 중에는 판정을 멈춘다.
    private var objectDetectionSuspended = false
    /// 손모양 가이드를 마지막으로 보이라고 했는지.
    private var guideRequested = false

    init(settingsStore: SettingsStore) {
        store = settingsStore
        let settings = settingsStore.settings
        engine = HandMouseEngine(settings: settings)
        tracker.setJoint(settings.referenceJoint)
        tracker.setObjectConfig(Self.objectWatchConfig(settings))
        let profile = profileStore.load()
        objectSwitch = ObjectSwitch(profile: profile, config: settings.objectSwitchConfig, sensitivity: settings.objectSensitivity)
        objectModel.profile = profile
        objectModel.controller = self
        settingsStore.onChange = { [weak self] settings in
            self?.apply(settings: settings)
        }
        wire()
    }

    /// 지금 '켜는 방법' (메뉴 막대 안내 문구에 쓴다).
    var activation: ActivationSource { store.settings.activation }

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
        if value && objectModel.isRegistering {
            failRegistration("일시 정지해서 등록을 멈췄어요.")
        }
        engineQueue.async { [self] in
            if value {
                // 다시 켤 때 물건을 쥐지 않았는데 켜져 있지 않도록 물건 판정을 처음부터 다시 한다.
                objectSwitch.reset()
                output.perform(engine.setObjectHeld(false))
            }
            output.perform(engine.setPaused(value))
            tracker.isTracking = engine.isEngaged
        }
        updateObjectWatching()
        if value {
            guide.hide()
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
        tracker.onObjectFeature = { [weak self] vector, time, capturing in
            guard let self = self else { return }
            if capturing {
                DispatchQueue.main.async { self.handleRegistrationSample(vector) }
            } else {
                self.engineQueue.async { self.handleObjectCheck(vector, time: time) }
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
        updateObjectWatching()
    }

    private func stopPipeline() {
        pipelineRunning = false
        if objectModel.isRegistering {
            failRegistration("카메라가 꺼져서 등록을 멈췄어요.")
        }
        keys.stop()
        tracker.stop()
        guide.hide()
        updateObjectWatching()
        engineQueue.async { [self] in
            objectSwitch.reset()
            output.perform(engine.forceDisengage())
            tracker.isTracking = false
        }
    }

    private func apply(settings: HandMouseSettings) {
        tracker.setJoint(settings.referenceJoint)
        tracker.setObjectConfig(Self.objectWatchConfig(settings))
        engineQueue.async { [self] in
            let activationChanged = engine.settings.activation != settings.activation
            output.perform(engine.update(settings: settings))
            objectSwitch.config = settings.objectSwitchConfig
            objectSwitch.sensitivity = settings.objectSensitivity
            if activationChanged {
                objectSwitch.reset()
            }
            tracker.isTracking = engine.isEngaged
            publishEngineStatus(force: true)
        }
        updateObjectWatching()
        if !settings.activation.allowsObject {
            clearLiveObjectState()
        }
    }

    private static func objectWatchConfig(_ settings: HandMouseSettings) -> CameraHandTracker.ObjectWatchConfig {
        var config = CameraHandTracker.ObjectWatchConfig()
        config.interval = settings.objectCheckInterval
        config.cropScale = settings.objectCropScale
        return config
    }

    // MARK: - 물건 스위치

    /// 메인 스레드에서 부른다. 물건을 쓰는 설정이고, 등록한 물건이 있고, 카메라가 돌 때만 물건을 확인한다.
    private func updateObjectWatching() {
        let watch = store.settings.activation.allowsObject
            && objectModel.profile != nil
            && pipelineRunning
            && !paused
        tracker.isWatchingObject = watch
        if !watch {
            clearLiveObjectState()
        }
    }

    private func clearLiveObjectState() {
        objectModel.liveScore = nil
        objectModel.liveHeld = false
        objectModel.switchOn = false
    }

    /// engineQueue에서 부른다.
    private func handleObjectCheck(_ vector: [Float]?, time: Double) {
        guard engine.settings.activation.allowsObject,
              !objectDetectionSuspended,
              objectSwitch.profile != nil else { return }
        let check = objectSwitch.process(vector, time: time)
        if check.changed {
            output.perform(engine.setObjectHeld(check.isOn))
            tracker.isTracking = engine.isEngaged
            publishEngineStatus()
        }
        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.tracker.isWatchingObject else { return }
            self.objectModel.liveScore = check.score
            self.objectModel.liveHeld = check.held
            self.objectModel.switchOn = check.isOn
            if check.needsReRegistration {
                self.objectModel.needsReRegistration = true
            }
        }
    }

    /// 설정 창의 '등록' 버튼. 쥔 손 3초, 빈손 3초를 찍는다.
    func startObjectRegistration(name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard pipelineRunning, !paused, failure == nil else {
            objectModel.registration = .failed("카메라가 켜져 있어야 등록할 수 있어요. 권한을 확인하고 일시 정지를 풀어 주세요.")
            return
        }
        stopRegistrationTimer()
        registration = ObjectRegistration(name: trimmed.isEmpty ? "물건" : trimmed)
        engineQueue.async { [self] in
            // 등록하는 동안에는 물건으로 켜지지 않게 한다.
            objectDetectionSuspended = true
            objectSwitch.reset()
            output.perform(engine.setObjectHeld(false))
            tracker.isTracking = engine.isEngaged
            publishEngineStatus()
        }
        clearLiveObjectState()
        beginCountdown(.held)
    }

    func cancelObjectRegistration() {
        guard registration != nil else { return }
        endRegistration()
        objectModel.registration = .idle
    }

    func clearObjectProfile() {
        if registration != nil {
            endRegistration()
        }
        profileStore.clear()
        objectModel.profile = nil
        objectModel.needsReRegistration = false
        objectModel.registration = .idle
        engineQueue.async { [self] in
            objectSwitch.profile = nil
            objectSwitch.reset()
            output.perform(engine.setObjectHeld(false))
            tracker.isTracking = engine.isEngaged
            publishEngineStatus(force: true)
        }
        updateObjectWatching()
    }

    private func beginCountdown(_ phase: ObjectRegistration.Phase) {
        tracker.isCapturingObject = false
        stopRegistrationTimer()
        countdownRemaining = 3
        objectModel.registration = .countdown(phase, countdownRemaining)
        registrationTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            self.countdownRemaining -= 1
            if self.countdownRemaining <= 0 {
                self.beginCapture(phase)
            } else {
                self.objectModel.registration = .countdown(phase, self.countdownRemaining)
            }
        }
    }

    private func beginCapture(_ phase: ObjectRegistration.Phase) {
        guard let registration = registration else { return }
        stopRegistrationTimer()
        objectModel.registration = .capturing(phase, registration.currentCount, registration.samplesPerPhase)
        captureDeadline = Date().addingTimeInterval(10)
        tracker.isCapturingObject = true
        registrationTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            guard let self = self, Date() > self.captureDeadline else { return }
            self.failRegistration("손을 찾지 못했어요. 손이 카메라에 잘 보이게 하고 다시 등록해 주세요.")
        }
    }

    /// 메인 스레드에서 부른다. 등록용으로 찍은 특징값 하나.
    private func handleRegistrationSample(_ vector: [Float]?) {
        guard case .capturing(let phase, _, _) = objectModel.registration,
              var current = registration,
              let vector = vector else { return }
        let phaseDone = current.add(vector)
        registration = current
        if !phaseDone {
            objectModel.registration = .capturing(phase, current.currentCount, current.samplesPerPhase)
        } else if current.phase == .empty {
            beginCountdown(.empty)
        } else {
            finishRegistration(current)
        }
    }

    private func finishRegistration(_ done: ObjectRegistration) {
        let profile: ObjectProfile
        do {
            profile = try done.finish()
            try profileStore.save(profile)
        } catch {
            failRegistration("등록하지 못했어요. \(error.localizedDescription)")
            return
        }
        objectModel.profile = profile
        objectModel.needsReRegistration = false
        engineQueue.async { [self] in
            objectSwitch.profile = profile
            objectSwitch.reset()
        }
        endRegistration()
        let heldPercent = Int((profile.heldAccuracy * 100).rounded())
        let emptyPercent = Int((profile.emptyAccuracy * 100).rounded())
        var message = "'\(profile.name)' 등록을 마쳤어요. 시험해 보니 쥔 손은 \(heldPercent)%, 빈손은 \(emptyPercent)% 맞혔어요."
        if profile.margin <= 0 || min(profile.heldAccuracy, profile.emptyAccuracy) < 0.9 {
            message += " 빈손과 잘 구분되지 않아요. 색이 눈에 띄는 물건을 쓰거나 색 스티커를 붙여 다시 등록해 보세요."
        }
        objectModel.registration = .finished(message)
        updateObjectWatching()
    }

    private func failRegistration(_ message: String) {
        endRegistration()
        objectModel.registration = .failed(message)
    }

    /// 등록을 끝내고 판정을 다시 켠다. 결과 표시는 부른 쪽이 정한다.
    private func endRegistration() {
        stopRegistrationTimer()
        tracker.isCapturingObject = false
        registration = nil
        engineQueue.async { [self] in
            objectDetectionSuspended = false
            objectSwitch.reset()
        }
    }

    private func stopRegistrationTimer() {
        registrationTimer?.invalidate()
        registrationTimer = nil
    }

    /// engineQueue에서 부른다. 바뀐 경우에만 메인으로 넘긴다.
    private func publishEngineStatus(force: Bool = false) {
        updateGuide()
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

    /// engineQueue에서 부른다. 손 조작이 켜져 있고 가이드를 켠 설정이면 이번 프레임 정보로 가이드를 다시 그린다.
    private func updateGuide() {
        let settings = engine.settings
        let show = engine.isEngaged && settings.guideEnabled
        guard show || guideRequested else { return }
        guideRequested = show
        let readout = engine.readout
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            let visible = show && self.pipelineRunning && !self.paused
            self.guide.update(readout, settings: settings, visible: visible)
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
