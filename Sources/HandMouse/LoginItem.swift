#if os(macOS)
import AppKit
import Combine
import ServiceManagement

/// '로그인할 때 HandMouse 열기'. macOS의 로그인 항목(SMAppService)에 이 앱을 넣고 뺀다.
/// 사용자가 메뉴나 설정 창에서 켜고 끌 때만 시스템 설정을 바꾼다. 앱이 혼자 켜지 않는다.
final class LoginItemController: ObservableObject {
    @Published private(set) var isEnabled = false
    /// 시스템 설정 > 로그인 항목에서 허용을 기다리는 중.
    @Published private(set) var needsApproval = false
    /// 켜고 끄다 생긴 문제를 보여 줄 글. 없으면 nil.
    @Published private(set) var message: String?

    private var service: SMAppService { SMAppService.mainApp }

    /// `swift run`처럼 .app 번들이 아닌 채로 돌면 로그인 항목에 넣을 수 없다.
    var isAppBundle: Bool { Bundle.main.bundleURL.pathExtension == "app" }

    init() {
        refresh()
    }

    /// 지금 상태를 시스템에서 다시 읽는다. 사용자가 시스템 설정에서 직접 바꿨을 수 있다.
    func refresh() {
        switch service.status {
        case .enabled:
            isEnabled = true
            needsApproval = false
        case .requiresApproval:
            isEnabled = true
            needsApproval = true
        case .notRegistered, .notFound:
            isEnabled = false
            needsApproval = false
        @unknown default:
            isEnabled = false
            needsApproval = false
        }
    }

    func setEnabled(_ enabled: Bool) {
        message = nil
        guard isAppBundle else {
            message = "앱 번들(HandMouse.app)로 실행할 때만 켤 수 있어요. ./scripts/update.sh로 설치한 앱에서 켜 주세요."
            refresh()
            return
        }
        do {
            if enabled {
                try service.register()
            } else {
                try service.unregister()
            }
        } catch {
            message = (enabled ? "로그인 항목에 넣지 못했어요: " : "로그인 항목에서 빼지 못했어요: ")
                + error.localizedDescription
        }
        refresh()
        if enabled, needsApproval {
            message = "시스템 설정 > 일반 > 로그인 항목에서 HandMouse를 허용해 주세요."
        }
    }

    /// 시스템 설정의 로그인 항목 화면을 연다.
    func openSystemSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}
#endif
