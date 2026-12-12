#if os(macOS)
import AppKit

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
// 독(Dock)에 아이콘 없이 메뉴 막대에만 뜬다. 번들의 Info.plist에도 LSUIElement가 있다.
app.setActivationPolicy(.accessory)

// update.sh가 보내는 SIGTERM을 받으면 바로 죽지 않고 보통 종료처럼 끝낸다.
// 그래야 applicationWillTerminate에서 눌린 채 남은 버튼을 정리한다.
signal(SIGTERM, SIG_IGN)
let terminationSource = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
terminationSource.setEventHandler {
    MainActor.assumeIsolated {
        NSApp.terminate(nil)
    }
}
terminationSource.resume()

app.run()
#else
print("HandMouse는 macOS 전용 앱입니다. 다른 플랫폼에서는 HandMouseCore 테스트만 실행할 수 있어요.")
#endif
