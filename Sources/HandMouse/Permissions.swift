#if os(macOS)
import AppKit
import AVFoundation
import CoreGraphics

/// 앱에 필요한 세 가지 권한 (설계 문서 '권한' 절).
enum Permission: String, CaseIterable {
    /// 손 추적
    case camera
    /// 다른 앱으로 커서 이동·클릭 이벤트 보내기
    case accessibility
    /// 어느 앱에 있든 클러치·클릭 키 감지 (듣기만 하는 이벤트 탭)
    case inputMonitoring

    var displayName: String {
        switch self {
        case .camera: return "카메라"
        case .accessibility: return "손쉬운 사용"
        case .inputMonitoring: return "입력 모니터링"
        }
    }

    private var settingsAnchor: String {
        switch self {
        case .camera: return "Privacy_Camera"
        case .accessibility: return "Privacy_Accessibility"
        case .inputMonitoring: return "Privacy_ListenEvent"
        }
    }

    var isGranted: Bool {
        switch self {
        case .camera: return AVCaptureDevice.authorizationStatus(for: .video) == .authorized
        case .accessibility: return CGPreflightPostEventAccess()
        case .inputMonitoring: return CGPreflightListenEventAccess()
        }
    }

    /// 시스템 권한 요청 창을 띄운다 (처음 한 번만 뜨고, 그 뒤로는 시스템 설정에서 켜야 한다).
    func request(completion: @escaping () -> Void) {
        switch self {
        case .camera:
            AVCaptureDevice.requestAccess(for: .video) { _ in
                DispatchQueue.main.async { completion() }
            }
        case .accessibility:
            _ = CGRequestPostEventAccess()
            completion()
        case .inputMonitoring:
            _ = CGRequestListenEventAccess()
            completion()
        }
    }

    func openSystemSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(settingsAnchor)") {
            NSWorkspace.shared.open(url)
        }
    }

    static var missing: [Permission] {
        allCases.filter { !$0.isGranted }
    }
}
#endif
