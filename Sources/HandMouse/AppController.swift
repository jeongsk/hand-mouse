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
    /// 보정 마법사에 손 추적 결과를 넘긴다. 메인 스레드에서 불린다.
    var onCalibrationSample: ((HandSample?, Double) -> Void)?
    /// 보정 중에 카메라가 꺼지거나 일시 정지되면 이유와 함께 불린다. 메인 스레드.
    var onCalibrationInterrupted: ((String) -> Void)?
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
    /// 보정 마법사가 손을 보는 중. 이동안 엔진을 멈춰 커서가 움직이지 않게 한다.
    private(set) var isCalibrating = false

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
        let profile = profileStore.load()
        tracker.setObjectConfig(Self.objectWatchConfig(settings, method: profile?.method ?? .shape))
        objectSwitch = ObjectSwitch(profile: profile, config: settings.objectSwitchConfig, sensitivity: settings.objectSensitivity)
        objectModel.profile = profile
        objectModel.draftMethod = profile?.method ?? .shape
        objectModel.controller = self
        settingsStore.onChange = { [weak self] settings in
            self?.apply(settings: settings)
        }
        wire()
    }

    /// 지금 '켜는 방법' (메뉴 막대 안내 문구에 쓴다).
    var activation: ActivationSource { store.settings.activation }

    var isPaused: Bool { paused }

    // MARK: - 보정 마법사

    /// engineQueue에서 본다. 보정 중이면 엔진을 멈춰 둔다.
    private var isCalibratingOnEngine = false

    /// 보정을 시작한다. 시작할 수 없으면 이유를 돌려준다.
    func beginCalibration() -> String? {
        if isCalibrating { return nil }
        if paused { return "일시 정지 중이에요. 메뉴에서 '다시 시작'을 누른 뒤 보정해 주세요." }
        if !pipelineRunning { return "카메라가 아직 켜지지 않았어요. 메뉴에서 권한을 확인해 주세요." }
        if objectModel.isRegistering { return "물건 등록을 마친 뒤 보정해 주세요." }
        isCalibrating = true
        guide.hide()
        engineQueue.async { [self] in
            isCalibratingOnEngine = true
            output.perform(engine.setPaused(true))
            tracker.isTracking = false
        }
        tracker.isCalibrating = true
        return nil
    }

    /// 보정을 끝내고 평소 손 조작으로 돌아간다.
    func endCalibration() {
        guard isCalibrating else { return }
        isCalibrating = false
        tracker.isCalibrating = false
        let p = paused
        engineQueue.async { [self] in
            isCalibratingOnEngine = false
            output.perform(engine.setPaused(p))
            tracker.isTracking = engine.isEngaged
            publishEngineStatus(force: true)
        }
    }

    /// 보정 결과를 설정에 넣는다.
    func applyCalibration(_ settings: HandMouseSettings) {
        store.settings = settings
    }

    var currentSettings: HandMouseSettings { store.settings }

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
            output.perform(engine.setPaused(value || isCalibratingOnEngine))
            tracker.isTracking = engine.isEngaged
        }
        updateObjectWatching()
        if value && isCalibrating {
            endCalibration()
            onCalibrationInterrupted?("일시 정지해서 보정을 멈췄어요.")
        }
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
        tracker.onCalibrationSample = { [weak self] sample, time in
            DispatchQueue.main.async { self?.onCalibrationSample?(sample, time) }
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
        if isCalibrating {
            endCalibration()
            onCalibrationInterrupted?("카메라가 꺼져서 보정을 멈췄어요.")
        }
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
        tracker.setObjectConfig(Self.objectWatchConfig(settings, method: currentObjectMethod))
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

    private static func objectWatchConfig(_ settings: HandMouseSettings, method: ObjectDetectionMethod) -> CameraHandTracker.ObjectWatchConfig {
        var config = CameraHandTracker.ObjectWatchConfig()
        config.interval = settings.objectCheckInterval
        config.cropScale = settings.objectCropScale
        config.method = method
        return config
    }

    /// 메인 스레드에서 부른다. 카메라가 만들 값의 종류: 등록 중이면 등록하는 방법, 아니면 등록한 물건의 방법.
    private var currentObjectMethod: ObjectDetectionMethod {
        registration?.method ?? objectModel.profile?.method ?? .shape
    }

    /// 메인 스레드에서 부른다. 등록을 시작·마치거나 물건을 지운 뒤 카메라 설정을 맞춘다.
    private func refreshObjectWatchConfig() {
        tracker.setObjectConfig(Self.objectWatchConfig(store.settings, method: currentObjectMethod))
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
    func startObjectRegistration(name: String, method: ObjectDetectionMethod) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard pipelineRunning, !paused, failure == nil else {
            objectModel.registration = .failed("카메라가 켜져 있어야 등록할 수 있어요. 권한을 확인하고 일시 정지를 풀어 주세요.")
            return
        }
        stopRegistrationTimer()
        registration = ObjectRegistration(name: trimmed.isEmpty ? "물건" : trimmed, method: method)
        refreshObjectWatchConfig()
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
        refreshObjectWatchConfig()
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
        var message = "'\(profile.name)' 등록을 마쳤어요."
        if let color = profile.colorName {
            message += " \(color) 계열 색으로 알아봐요."
        }
        message += " 시험해 보니 쥔 손은 \(heldPercent)%, 빈손은 \(emptyPercent)% 맞혔어요."
        if profile.margin <= 0 || min(profile.heldAccuracy, profile.emptyAccuracy) < 0.9 {
            switch profile.method {
            case .shape:
                message += " 빈손과 잘 구분되지 않아요. 물건에 색 스티커를 붙이고 '알아보는 방법'을 색 스티커로 바꿔 다시 등록해 보세요."
            case .colorSticker:
                message += " 빈손과 잘 구분되지 않아요. 스티커를 더 크게 하거나, 손과 주변에 없는 색으로 바꿔 다시 등록해 보세요."
            }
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
        refreshObjectWatchConfig()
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
