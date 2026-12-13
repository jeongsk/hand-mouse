#if os(macOS)
import AppKit
import SwiftUI
import HandMouseCore

/// 메뉴 막대 아이콘과 메뉴, 설정 창.
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let store = SettingsStore()
    private let updater = UpdateController()
    private let loginItem = LoginItemController()
    private var controller: AppController!
    private var statusItem: NSStatusItem!
    private var settingsWindow: NSWindow?
    private var status: AppStatus = .starting
    /// 자동 업데이트 스크립트에 마지막으로 알린 손 조작 상태.
    private var lastReportedActive: Bool?
    private var updatePopover: NSPopover?
    private var updatePopoverCloseWork: DispatchWorkItem?
    private var calibration: CalibrationWindowController?
    /// 보정 마법사를 처음 한 번 권했는지. 이 키가 없으면 준비가 끝났을 때 한 번 연다.
    private static let calibrationOfferedKey = "CalibrationOffered.v1"

    private let statusLine = NSMenuItem(title: "시작하는 중…", action: nil, keyEquivalent: "")
    private let pauseItem = NSMenuItem(title: "일시 정지", action: #selector(togglePause), keyEquivalent: "")
    private let permissionHeader = NSMenuItem(title: "필요한 권한", action: nil, keyEquivalent: "")
    private var permissionItems: [Permission: NSMenuItem] = [:]
    private let recheckItem = NSMenuItem(title: "권한 다시 확인", action: #selector(recheck), keyEquivalent: "")
    private let relaunchItem = NSMenuItem(title: "앱 다시 실행", action: #selector(relaunch), keyEquivalent: "")
    private let permissionSeparator = NSMenuItem.separator()
    private let updateItem = NSMenuItem(title: "업데이트 확인", action: #selector(checkForUpdates), keyEquivalent: "")
    private let speedItem = NSMenuItem()
    private let speedSlider = MenuSliderView(title: "커서 속도", range: QuickSpeed.range, format: QuickSpeed.displayText)
    private let loginItemMenu = NSMenuItem(title: "로그인할 때 열기", action: #selector(toggleLoginItem), keyEquivalent: "")

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.menu = buildMenu()

        updater.onWorkingChange = { [weak self] working in
            self?.updateItem.title = working ? "업데이트 확인 중…" : "업데이트 확인"
            self?.updateItem.isEnabled = !working
        }
        updater.onResult = { [weak self] result in
            self?.showUpdateResult(result)
        }

        controller = AppController(settingsStore: store)
        calibration = CalibrationWindowController(controller: controller) { [weak self] in
            self?.store.settings ?? .default
        }
        controller.onStatusChange = { [weak self] status in
            self?.show(status)
        }
        show(.starting)
        controller.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        // 누른 채로 남은 버튼이 없게 정리한다.
        controller?.shutdown()
        ActivityMarker.write(active: false)
    }

    // MARK: - 메뉴

    private func buildMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.delegate = self

        statusLine.isEnabled = false
        menu.addItem(statusLine)
        menu.addItem(.separator())

        pauseItem.target = self
        menu.addItem(pauseItem)

        // 설정 창을 열지 않고 바로 커서 속도를 바꾼다. 설정 창의 '속도'와 같은 값이다.
        speedSlider.onChange = { [weak self] value in
            guard let self else { return }
            let snapped = QuickSpeed.snapped(value)
            if self.store.settings.speed != snapped {
                self.store.settings.speed = snapped
            }
        }
        speedItem.view = speedSlider
        menu.addItem(speedItem)

        menu.addItem(permissionSeparator)
        permissionHeader.isEnabled = false
        menu.addItem(permissionHeader)
        for p in Permission.allCases {
            let item = NSMenuItem(title: "\(p.displayName) 설정 열기", action: #selector(openPermission(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = p.rawValue
            permissionItems[p] = item
            menu.addItem(item)
        }
        recheckItem.target = self
        menu.addItem(recheckItem)
        relaunchItem.target = self
        menu.addItem(relaunchItem)

        menu.addItem(.separator())
        loginItemMenu.target = self
        menu.addItem(loginItemMenu)
        updateItem.target = self
        menu.addItem(updateItem)
        let calibrate = NSMenuItem(title: "손 보정…", action: #selector(openCalibration), keyEquivalent: "")
        calibrate.target = self
        menu.addItem(calibrate)
        let settings = NSMenuItem(title: "설정…", action: #selector(openSettings), keyEquivalent: ",")
        settings.target = self
        menu.addItem(settings)
        let quit = NSMenuItem(title: "HandMouse 종료", action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)

        updatePermissionItems(missing: [])
        return menu
    }

    func menuWillOpen(_ menu: NSMenu) {
        // 메뉴를 열 때마다 권한을 새로 확인한다.
        controller.refresh()
        if case .needsPermission(let missing) = status {
            updatePermissionItems(missing: missing)
        }
        // '켜는 방법'이나 등록한 물건이 바뀌었을 수 있으니 안내 문구를 새로 쓴다.
        show(status)
        // 설정 창이나 보정 마법사가 속도를 바꿨을 수 있다.
        speedSlider.setValue(store.settings.speed)
        // 사용자가 시스템 설정에서 로그인 항목을 직접 바꿨을 수 있다.
        loginItem.refresh()
        updateLoginItemMenu()
    }

    private func updateLoginItemMenu() {
        loginItemMenu.state = loginItem.isEnabled ? .on : .off
        loginItemMenu.title = loginItem.needsApproval
            ? "로그인할 때 열기 (시스템 설정에서 허용 필요)"
            : "로그인할 때 열기"
    }

    private func updatePermissionItems(missing: [Permission]) {
        let needed = !missing.isEmpty
        permissionSeparator.isHidden = !needed
        permissionHeader.isHidden = !needed
        recheckItem.isHidden = !needed
        relaunchItem.isHidden = !needed
        for (p, item) in permissionItems {
            item.isHidden = !missing.contains(p)
        }
    }

    private func show(_ newStatus: AppStatus) {
        status = newStatus
        let symbol: String
        let text: String
        switch newStatus {
        case .starting:
            symbol = "hand.raised"
            text = "시작하는 중…"
        case .needsPermission(let missing):
            symbol = "exclamationmark.triangle"
            text = "권한 필요: " + missing.map(\.displayName).joined(separator: ", ")
        case .failed(let message):
            symbol = "exclamationmark.triangle"
            text = message
        case .paused:
            symbol = "hand.raised.slash"
            text = "일시 정지됨"
        case .ready:
            symbol = "hand.raised"
            text = readyText()
        case .active(let handVisible):
            symbol = "hand.raised.fill"
            text = handVisible ? "조작 중" : "조작 중: 손이 보이지 않아요"
        }
        if let button = statusItem.button {
            button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "HandMouse")
            button.image?.isTemplate = true
            button.appearsDisabled = newStatus == .paused
        }
        statusLine.title = text
        reportActivity(newStatus)
        offerCalibrationIfNeeded(newStatus)
        pauseItem.title = controller.isPaused ? "다시 시작" : "일시 정지"
        if case .needsPermission(let missing) = newStatus {
            updatePermissionItems(missing: missing)
        } else {
            updatePermissionItems(missing: [])
        }
    }

    private func readyText() -> String {
        let settings = store.settings
        let keyText = "\(settings.clutchKey.displayName) 키를 \(settings.clutchMode == .holdKey ? "누르는 동안" : "눌러") 조작"
        let objectName = controller.objectModel.profile?.name
        switch settings.activation {
        case .key:
            return "대기 중: " + keyText
        case .object:
            if let name = objectName {
                return "대기 중: \(name)을(를) 쥐면 조작"
            }
            return "물건을 아직 등록하지 않았어요. 설정에서 등록해 주세요."
        case .keyOrObject:
            if let name = objectName {
                return "대기 중: \(keyText), 또는 \(name)을(를) 쥐면 조작"
            }
            return "대기 중: " + keyText + " (물건은 아직 등록 전)"
        }
    }

    /// 손 조작을 켜고 끌 때 자동 업데이트 스크립트가 볼 파일을 고친다.
    private func reportActivity(_ status: AppStatus) {
        let active: Bool
        if case .active = status {
            active = true
        } else {
            active = false
        }
        guard active != lastReportedActive else { return }
        // 처음 켜질 때는 '방금 썼다'로 보이지 않게 idle 을 쓰지 않는다.
        if lastReportedActive != nil || active {
            ActivityMarker.write(active: active)
        }
        lastReportedActive = active
    }

    // MARK: - 업데이트

    @objc private func checkForUpdates() {
        updater.checkAndUpdate()
    }

    /// 메뉴 막대 아이콘 아래에 결과를 잠깐 보인다.
    private func showUpdateResult(_ result: UpdateResult) {
        guard let button = statusItem.button else { return }
        updatePopoverCloseWork?.cancel()
        updatePopover?.close()

        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = NSHostingController(rootView: UpdateResultView(result: result))
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        updatePopover = popover

        // 업데이트 중 안내는 앱이 꺼질 때까지 두고, 나머지는 잠시 뒤 닫는다.
        guard result.kind != .updating else { return }
        let work = DispatchWorkItem { [weak popover] in popover?.close() }
        updatePopoverCloseWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + (result.kind == .failed ? 20 : 6), execute: work)
    }

    // MARK: - 동작

    @objc private func togglePause() {
        controller.setPaused(!controller.isPaused)
        pauseItem.title = controller.isPaused ? "다시 시작" : "일시 정지"
    }

    @objc private func toggleLoginItem() {
        if loginItem.needsApproval {
            // 이미 넣었고 허용만 남았으면 허용할 곳을 연다.
            loginItem.openSystemSettings()
            return
        }
        loginItem.setEnabled(!loginItem.isEnabled)
        updateLoginItemMenu()
        if loginItem.needsApproval {
            loginItem.openSystemSettings()
        } else if loginItem.message != nil {
            // 메뉴에는 문제를 길게 적을 곳이 없어 설정 창을 열어 보인다.
            openSettings()
        }
    }

    @objc private func openPermission(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let p = Permission(rawValue: raw) else { return }
        p.openSystemSettings()
    }

    @objc private func recheck() {
        controller.refresh()
    }

    /// 입력 모니터링은 켠 뒤 앱을 다시 실행해야 적용되는 경우가 있다.
    @objc private func relaunch() {
        let path = Bundle.main.bundlePath
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = ["-c", "sleep 0.5; open \"$0\"", path]
        try? task.run()
        NSApp.terminate(nil)
    }

    /// 이 업데이트 뒤 처음 준비가 끝났을 때 보정 마법사를 한 번 권한다. 이미 보정했으면 권하지 않는다.
    private func offerCalibrationIfNeeded(_ status: AppStatus) {
        guard status == .ready else { return }
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: Self.calibrationOfferedKey) else { return }
        defaults.set(true, forKey: Self.calibrationOfferedKey)
        guard store.settings.calibratedAt == 0 else { return }
        DispatchQueue.main.async { [weak self] in
            self?.openCalibration()
        }
    }

    @objc private func openCalibration() {
        calibration?.show()
    }

    @objc private func openSettings() {
        updater.refreshAutoUpdateState()
        loginItem.refresh()
        if settingsWindow == nil {
            let host = NSHostingController(rootView: SettingsView(
                store: store,
                objectModel: controller.objectModel,
                updater: updater,
                loginItem: loginItem,
                openCalibration: { [weak self] in self?.openCalibration() }
            ))
            let window = NSWindow(contentViewController: host)
            window.title = "HandMouse 설정"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.center()
            settingsWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}
#endif
