#if os(macOS)
import CoreGraphics
import Foundation

/// 어느 앱에 있든 수식키 변화를 듣는다.
/// 이벤트를 가로채지 않는 '듣기만 하는' 이벤트 탭이다 (설계 문서 '권한' 절). 입력 모니터링 권한이 필요하다.
final class KeyMonitor {
    /// flagsChanged 이벤트의 원시 플래그. 메인 스레드에서 불린다.
    var onFlagsChanged: ((UInt64) -> Void)?
    /// 수식키가 아닌 키가 눌렸을 때. 토글 모드에서 Option+글자 입력을 걸러 내는 데 쓴다.
    var onKeyDown: (() -> Void)?

    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?

    var isRunning: Bool { tap != nil }

    /// 탭을 만들고 메인 런 루프에 붙인다. 권한이 없으면 false.
    func start() -> Bool {
        if tap != nil { return true }
        let mask: CGEventMask =
            (CGEventMask(1) << CGEventType.flagsChanged.rawValue) |
            (CGEventMask(1) << CGEventType.keyDown.rawValue)

        let callback: CGEventTapCallBack = { _, type, event, refcon in
            if let refcon = refcon {
                let monitor = Unmanaged<KeyMonitor>.fromOpaque(refcon).takeUnretainedValue()
                monitor.handle(type: type, event: event)
            }
            return Unmanaged.passUnretained(event)
        }

        guard let newTap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .listenOnly,
            eventsOfInterest: mask,
            callback: callback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            return false
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, newTap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: newTap, enable: true)
        tap = newTap
        runLoopSource = source
        return true
    }

    func stop() {
        if let tap = tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        tap = nil
        runLoopSource = nil
    }

    /// 지금 눌려 있는 수식키 상태.
    static func currentFlags() -> UInt64 {
        CGEventSource.flagsState(.combinedSessionState).rawValue
    }

    private func handle(type: CGEventType, event: CGEvent) {
        // 데스크탑 전환 때 이 앱이 보낸 Control+화살표는 사용자의 키 입력이 아니다.
        if event.getIntegerValueField(.eventSourceUserData) == CursorOutput.syntheticEventTag {
            return
        }
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            // 시스템이 탭을 꺼 버리면 다시 켠다.
            if let tap = tap { CGEvent.tapEnable(tap: tap, enable: true) }
            // 꺼져 있던 동안 놓친 키 변화를 맞춘다.
            onFlagsChanged?(Self.currentFlags())
        case .flagsChanged:
            onFlagsChanged?(event.flags.rawValue)
        case .keyDown:
            onKeyDown?()
        default:
            break
        }
    }

    deinit {
        stop()
    }
}
#endif
