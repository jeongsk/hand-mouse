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
        }
    }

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
