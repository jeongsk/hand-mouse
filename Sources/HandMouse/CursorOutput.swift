#if os(macOS)
import AppKit
import CoreGraphics
import HandMouseCore

/// 엔진의 MouseAction을 실제 커서 이동·클릭 이벤트로 바꾼다. 손쉬운 사용 권한이 필요하다.
/// 한 큐(엔진 큐)에서만 부른다.
final class CursorOutput {
    // 실제 키보드의 수식키 상태와 섞이지 않도록 자체 상태를 가진 이벤트 소스를 쓴다.
    private let source = CGEventSource(stateID: .privateState)
    private var pressed: Set<MouseButton> = []
    private var clicks = ClickCounter()

    init() {
        clicks.doubleClickInterval = NSEvent.doubleClickInterval
    }

    func perform(_ actions: [MouseAction]) {
        for action in actions {
            perform(action)
        }
    }

    /// 앱을 끝낼 때처럼 눌린 버튼을 모두 뗀다.
    func releaseAll() {
        for button in pressed {
            perform(.buttonUp(button))
        }
    }

    private func perform(_ action: MouseAction) {
        switch action {
        case .move(let delta):
            let current = Self.cursorLocation()
            let from = Vec2(Double(current.x), Double(current.y))
            let target = ScreenGeometry.clamp(from + delta, previous: from, screens: Self.displayRects())
            let type: CGEventType
            let button: CGMouseButton
            if pressed.contains(.left) {
                type = .leftMouseDragged
                button = .left
            } else if pressed.contains(.right) {
                type = .rightMouseDragged
                button = .right
            } else {
                type = .mouseMoved
                button = .left
            }
            post(type, at: CGPoint(x: target.x, y: target.y), button: button, clickState: nil, delta: target - from)

        case .buttonDown(let b):
            guard !pressed.contains(b) else { return }
            let location = Self.cursorLocation()
            let count = clicks.registerDown(
                b,
                time: ProcessInfo.processInfo.systemUptime,
                location: Vec2(Double(location.x), Double(location.y))
            )
            pressed.insert(b)
            post(b == .left ? .leftMouseDown : .rightMouseDown, at: location, button: Self.cgButton(b), clickState: count, delta: nil)

        case .buttonUp(let b):
            guard pressed.contains(b) else { return }
            pressed.remove(b)
            post(b == .left ? .leftMouseUp : .rightMouseUp, at: Self.cursorLocation(), button: Self.cgButton(b), clickState: clicks.currentCount, delta: nil)

        case .switchSpace(let direction):
            // 시스템 설정 > 키보드 > 키보드 단축키 > Mission Control의 '왼쪽/오른쪽 스페이스로 이동'
            controlArrow(direction == .left ? 123 : 124) // ← / →

        case .missionControl:
            // 같은 곳의 'Mission Control' (⌃↑)
            controlArrow(126)

        case .appWindows:
            // 같은 곳의 '응용 프로그램 윈도우' (⌃↓)
            controlArrow(125)

        case .scroll(let amount):
            scroll(amount)

        case .navigate(let direction):
            // 브라우저·Finder 등의 '뒤로' (⌘[) / '앞으로' (⌘])
            commandKey(direction == .back ? 33 : 30)

        case .zoom(let direction):
            // '확대' (⌘=) / '축소' (⌘-)
            commandKey(direction == .zoomIn ? 24 : 27)
        }
    }

    /// Command+키 단축키를 보낸다. 사용자가 누르고 있는 Option은 섞지 않는다.
    private func commandKey(_ keyCode: CGKeyCode) {
        for keyDown in [true, false] {
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: keyDown) else { return }
            event.flags = [.maskCommand]
            // 키 감시가 이 가짜 키를 사용자의 입력으로 착각하지 않게 표시해 둔다.
            event.setIntegerValueField(.eventSourceUserData, value: Self.syntheticEventTag)
            event.post(tap: .cghidEventTap)
        }
    }

    /// 픽셀 단위 스크롤 이벤트를 보낸다. amount는 내용이 움직일 양(y 양수 = 내용이 아래로).
    /// 스크롤 이벤트의 wheel 값도 같은 뜻이다 (양수면 위쪽 내용이 보이도록 내용이 내려간다).
    private func scroll(_ amount: Vec2) {
        let dy = Int32(clamping: Int(amount.y.rounded()))
        let dx = Int32(clamping: Int(amount.x.rounded()))
        guard dx != 0 || dy != 0,
              let event = CGEvent(scrollWheelEvent2Source: source, units: .pixel, wheelCount: 2, wheel1: dy, wheel2: dx, wheel3: 0)
        else { return }
        // 클러치(Option)를 누른 채 보내지만 수식키 없는 스크롤로 보이게 한다. Option·Control 스크롤은 앱마다 다른 뜻이다.
        event.flags = []
        event.setIntegerValueField(.eventSourceUserData, value: Self.syntheticEventTag)
        event.post(tap: .cghidEventTap)
    }

    /// Control+화살표 단축키를 보낸다.
    private func controlArrow(_ keyCode: CGKeyCode) {
        // 화살표 키는 원래 Fn·숫자 키패드 플래그를 함께 달고 온다. 사용자가 누르고 있는 Option은 섞지 않는다.
        let flags: CGEventFlags = [.maskControl, .maskSecondaryFn, .maskNumericPad]
        for keyDown in [true, false] {
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: keyDown) else { return }
            event.flags = flags
            // 키 감시가 이 가짜 키를 사용자의 입력으로 착각하지 않게 표시해 둔다.
            event.setIntegerValueField(.eventSourceUserData, value: Self.syntheticEventTag)
            event.post(tap: .cghidEventTap)
        }
    }

    /// 이 앱이 만들어 보낸 이벤트에 붙이는 표시.
    static let syntheticEventTag: Int64 = 0x48_4D_53_50 // "HMSP"

    private func post(_ type: CGEventType, at point: CGPoint, button: CGMouseButton, clickState: Int?, delta: Vec2?) {
        guard let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: button) else {
            return
        }
        // 클러치(Option)나 클릭 키(Command, Control)를 누른 채 보내지만, 앱에는 수식키 없는 클릭으로 보이게 한다.
        // 그렇지 않으면 Command-클릭(새 탭 열기)이나 Control-클릭으로 처리될 수 있다.
        event.flags = []
        if let clickState = clickState {
            event.setIntegerValueField(.mouseEventClickState, value: Int64(clickState))
        }
        if let delta = delta {
            event.setIntegerValueField(.mouseEventDeltaX, value: Int64(delta.x.rounded()))
            event.setIntegerValueField(.mouseEventDeltaY, value: Int64(delta.y.rounded()))
        }
        event.post(tap: .cghidEventTap)
    }

    private static func cgButton(_ b: MouseButton) -> CGMouseButton {
        b == .left ? .left : .right
    }

    /// 현재 커서 위치 (전역 좌표, 왼쪽 위 원점).
    static func cursorLocation() -> CGPoint {
        CGEvent(source: nil)?.location ?? .zero
    }

    static func displayRects() -> [Rect] {
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &count) == .success, count > 0 else { return [] }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetActiveDisplayList(count, &ids, &count) == .success else { return [] }
        return ids.prefix(Int(count)).map { id in
            let b = CGDisplayBounds(id)
            return Rect(x: Double(b.origin.x), y: Double(b.origin.y), width: Double(b.width), height: Double(b.height))
        }
    }

    /// 커서가 있는 화면의 폭(포인트). 이득 계산의 기준이 된다.
    static func screenWidthAtCursor() -> Double {
        let p = cursorLocation()
        let here = Vec2(Double(p.x), Double(p.y))
        let rects = displayRects()
        return (rects.first(where: { $0.contains(here) }) ?? rects.first)?.width ?? 1512
    }
}
#endif
