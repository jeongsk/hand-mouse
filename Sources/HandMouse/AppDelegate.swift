#if os(macOS)
import AppKit
import SwiftUI
import HandMouseCore

/// 메뉴 막대 아이콘과 메뉴, 설정 창.
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let store = SettingsStore()
    private var controller: AppController!
    private var statusItem: NSStatusItem!
    private var settingsWindow: NSWindow?
    private var status: AppStatus = .starting

    private let statusLine = NSMenuItem(title: "시작하는 중…", action: nil, keyEquivalent: "")
    private let pauseItem = NSMenuItem(title: "일시 정지", action: #selector(togglePause), keyEquivalent: "")
    private let permissionHeader = NSMenuItem(title: "필요한 권한", action: nil, keyEquivalent: "")
    private var permissionItems: [Permission: NSMenuItem] = [:]
    private let recheckItem = NSMenuItem(title: "권한 다시 확인", action: #selector(recheck), keyEquivalent: "")
    private let relaunchItem = NSMenuItem(title: "앱 다시 실행", action: #selector(relaunch), keyEquivalent: "")
    private let permissionSeparator = NSMenuItem.separator()

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.menu = buildMenu()

        controller = AppController(settingsStore: store)
        controller.onStatusChange = { [weak self] status in
            self?.show(status)
        }
        show(.starting)
        controller.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        // 누른 채로 남은 버튼이 없게 정리한다.
        controller?.shutdown()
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
            text = "대기 중: \(store.settings.clutchKey.displayName) 키를 \(store.settings.clutchMode == .holdKey ? "누르는 동안" : "눌러") 조작"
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
        pauseItem.title = controller.isPaused ? "다시 시작" : "일시 정지"
        if case .needsPermission(let missing) = newStatus {
            updatePermissionItems(missing: missing)
        } else {
            updatePermissionItems(missing: [])
        }
    }

    // MARK: - 동작

    @objc private func togglePause() {
        controller.setPaused(!controller.isPaused)
        pauseItem.title = controller.isPaused ? "다시 시작" : "일시 정지"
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

    @objc private func openSettings() {
        if settingsWindow == nil {
            let host = NSHostingController(rootView: SettingsView(store: store))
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
