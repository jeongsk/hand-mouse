#if os(macOS)
import AppKit
import HandMouseCore

/// 손 조작이 켜져 있는 동안 화면 구석(또는 커서 옆)에 떠 있는 반투명 손모양 가이드.
///
/// 카메라가 본 손 뼈대를 빛나는 선으로 그리고, 지금 알아본 손 모양과 엔진 상태(포인터, 손바닥, 스크롤 …)를
/// 보여 준다. 클릭을 받지 않아 아래 창을 가리지 않는다. 메인 스레드에서만 쓴다.
final class GuideOverlay {
    private var panel: NSPanel?
    private let view = GuideView(frame: NSRect(origin: .zero, size: GuideView.baseSize))
    private var hideWork: DispatchWorkItem?
    private(set) var isShown = false

    /// 이번 프레임 정보로 다시 그린다. visible이 거짓이면 잠시 뒤 숨긴다 (키를 잠깐 떼었다 누를 때 깜빡이지 않게).
    func update(_ readout: HandReadout, settings: HandMouseSettings, visible: Bool) {
        guard visible else {
            scheduleHide()
            return
        }
        hideWork?.cancel()
        hideWork = nil

        let panel = ensurePanel()
        view.readout = readout
        view.settings = settings
        view.needsDisplay = true

        let scale = min(max(settings.guideScale, 0.5), 2.0)
        let size = NSSize(width: GuideView.baseSize.width * scale, height: GuideView.baseSize.height * scale)
        let frame = Self.frame(size: size, position: settings.guidePosition)
        if panel.frame != frame {
            panel.setFrame(frame, display: false)
        }
        if !isShown {
            panel.orderFrontRegardless()
            isShown = true
        }
    }

    /// 바로 숨긴다.
    func hide() {
        hideWork?.cancel()
        hideWork = nil
        panel?.orderOut(nil)
        isShown = false
    }

    private func scheduleHide() {
        guard isShown, hideWork == nil else { return }
        let work = DispatchWorkItem { [weak self] in self?.hide() }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
    }

    private func ensurePanel() -> NSPanel {
        if let panel = panel { return panel }
        let panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: GuideView.baseSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        view.wantsLayer = true
        panel.contentView = view
        self.panel = panel
        return panel
    }

    /// 커서가 있는 화면에서 가이드 창이 놓일 자리.
    private static func frame(size: NSSize, position: GuidePosition) -> NSRect {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        let area = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let margin: CGFloat = 16
        var origin: NSPoint
        switch position {
        case .bottomRight:
            origin = NSPoint(x: area.maxX - size.width - margin, y: area.minY + margin)
        case .bottomLeft:
            origin = NSPoint(x: area.minX + margin, y: area.minY + margin)
        case .topRight:
            origin = NSPoint(x: area.maxX - size.width - margin, y: area.maxY - size.height - margin)
        case .topLeft:
            origin = NSPoint(x: area.minX + margin, y: area.maxY - size.height - margin)
        case .nearCursor:
            // 커서 오른쪽 아래에 붙인다. 화면 끝에 닿으면 반대쪽으로 넘긴다.
            let gap: CGFloat = 28
            origin = NSPoint(x: mouse.x + gap, y: mouse.y - size.height - gap)
            if origin.x + size.width > area.maxX { origin.x = mouse.x - size.width - gap }
            if origin.y < area.minY { origin.y = mouse.y + gap }
            origin.x = min(max(origin.x, area.minX), area.maxX - size.width)
            origin.y = min(max(origin.y, area.minY), area.maxY - size.height)
        }
        return NSRect(origin: NSPoint(x: origin.x.rounded(), y: origin.y.rounded()), size: size)
    }
}

/// 가이드 창의 내용. 크기 260×340을 기준으로 그리고, 창이 커지면 통째로 늘린다.
final class GuideView: NSView {
    static let baseSize = NSSize(width: 260, height: 340)

    var readout = HandReadout()
    var settings = HandMouseSettings.default
    /// 보정 마법사처럼 엔진 상태 대신 보여 줄 맨 위 제목. nil이면 지금 상태를 보여 준다.
    var titleOverride: String?
    /// 맨 아래 제스처 안내를 숨긴다 (보정 마법사에서는 안내 문구를 따로 보여 준다).
    var showsHints = true

    /// 뼈대 크기를 프레임마다 흔들리지 않게 부드럽게 바꾼다.
    private var smoothedHandSize: Double?
    private var smoothedCenter: Vec2?

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }

    // MARK: 색

    private static let cyan = NSColor(calibratedRed: 0.35, green: 0.9, blue: 1.0, alpha: 1)
    private static let dimBlue = NSColor(calibratedRed: 0.35, green: 0.5, blue: 0.7, alpha: 0.8)
    private static let amber = NSColor(calibratedRed: 1.0, green: 0.75, blue: 0.3, alpha: 1)
    private static let red = NSColor(calibratedRed: 1.0, green: 0.4, blue: 0.4, alpha: 1)
    private static let green = NSColor(calibratedRed: 0.45, green: 1.0, blue: 0.6, alpha: 1)
    private static let precisionColor = NSColor(calibratedRed: 1.0, green: 0.55, blue: 0.85, alpha: 1)

    private static func color(for state: FingerState?) -> NSColor {
        switch state {
        case .extended?: return cyan
        case .folded?: return dimBlue
        case .unclear?: return amber
        case .unseen?, nil: return red
        }
    }

    private static func modeColor(_ mode: GestureMode) -> NSColor {
        switch mode {
        case .off, .searching: return NSColor(white: 0.8, alpha: 1)
        case .lowConfidence: return amber
        case .pointer: return cyan
        case .precisionPointer: return precisionColor
        case .swipeWatching, .flickWatching, .scrolling, .zooming: return green
        case .coolingDown: return amber
        case .holdingStill: return NSColor(white: 0.92, alpha: 1)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.clear(bounds)
        let s = bounds.width / Self.baseSize.width
        ctx.saveGState()
        ctx.scaleBy(x: s, y: s)
        drawContent()
        ctx.restoreGState()
    }

    private func drawContent() {
        let size = Self.baseSize
        // 바탕
        let bg = NSBezierPath(roundedRect: NSRect(origin: .zero, size: size).insetBy(dx: 1, dy: 1), xRadius: 18, yRadius: 18)
        NSColor(calibratedRed: 0.02, green: 0.06, blue: 0.1, alpha: 0.62).setFill()
        bg.fill()
        Self.cyan.withAlphaComponent(0.45).setStroke()
        bg.lineWidth = 1
        bg.stroke()

        // 맨 위: 지금 상태와 손 모양
        let mode = readout.engaged ? readout.mode : .off
        if let title = titleOverride {
            text(title, at: NSPoint(x: 16, y: 12), size: 22, weight: .semibold, color: Self.cyan)
        } else {
            text(mode.displayName, at: NSPoint(x: 16, y: 12), size: 22, weight: .semibold, color: Self.modeColor(mode))
        }
        var shapeLine = readout.pose == nil ? "손 모양: -" : "손 모양: \(readout.shape.displayName)"
        if titleOverride == nil, readout.engaged, readout.precision {
            shapeLine += " · 정밀 (느리게)"
        }
        text(shapeLine, at: NSPoint(x: 16, y: 42), size: 12, weight: .regular, color: NSColor(white: 0.85, alpha: 1))

        // 가운데: 손 뼈대
        let skeletonRect = NSRect(x: 14, y: 64, width: size.width - 28, height: 160)
        drawGrid(in: skeletonRect)
        if let pose = readout.pose {
            drawSkeleton(pose, in: skeletonRect)
        } else {
            smoothedHandSize = nil
            smoothedCenter = nil
            let msg = readout.engaged ? "손을 카메라 앞에 보여 주세요" : "손 조작 키를 누르면 시작해요"
            text(msg, center: NSPoint(x: skeletonRect.midX, y: skeletonRect.midY - 8), size: 13, color: NSColor(white: 0.75, alpha: 1))
        }

        // 방금 보낸 제스처를 크게 보여 준다.
        if let event = readout.recentEvent(within: 1.0), let t = readout.lastEventTime {
            let age = max(0, readout.time - t)
            let alpha = CGFloat(max(0.15, 1 - age))
            let label = NSRect(x: 20, y: skeletonRect.midY - 20, width: size.width - 40, height: 40)
            let pill = NSBezierPath(roundedRect: label, xRadius: 12, yRadius: 12)
            NSColor(calibratedRed: 0.02, green: 0.12, blue: 0.16, alpha: 0.85 * alpha).setFill()
            pill.fill()
            text(event.displayName, center: NSPoint(x: label.midX, y: label.midY - 10), size: 17, weight: .bold, color: Self.green.withAlphaComponent(alpha))
        }

        // 손가락 상태 줄
        drawFingerRow(y: 232)

        // 맨 아래: 쓸 수 있는 제스처 안내
        var y: CGFloat = 262
        for line in showsHints ? hintLines() : [] {
            text(line, at: NSPoint(x: 16, y: y), size: 11, weight: .regular, color: NSColor(white: 0.78, alpha: 1))
            y += 16
        }
    }

    private func hintLines() -> [String] {
        var lines: [String] = []
        var palm: [String] = []
        if settings.swipeEnabled { palm.append("←→ 데스크탑") }
        if settings.verticalSwipeEnabled { palm.append("↑ 미션 컨트롤 ↓ 앱 창") }
        if !palm.isEmpty { lines.append("🖐 손바닥 휙: " + palm.joined(separator: " · ")) }
        var two: [String] = []
        if settings.scrollEnabled { two.append("움직여 스크롤") }
        if settings.backForwardEnabled { two.append("옆으로 휙 뒤로/앞으로") }
        if !two.isEmpty { lines.append("✌️ 두 손가락: " + two.joined(separator: " · ")) }
        if settings.zoomEnabled { lines.append("👌 OK 손 + 엄지·검지 벌리기: 확대·축소") }
        if settings.freezeCursorOnGestureShapes {
            lines.append("☝️ 검지만 커서 · ✊ 주먹은 멈춤")
        } else {
            lines.append("☝️ 검지: 커서")
        }
        if settings.precisionEnabled {
            lines.append("☝️ + 엄지 접기: 정밀 (느린 커서)")
        }
        return Array(lines.prefix(5))
    }

    private func drawGrid(in rect: NSRect) {
        let path = NSBezierPath()
        let step: CGFloat = 20
        var x = rect.minX
        while x <= rect.maxX {
            path.move(to: NSPoint(x: x, y: rect.minY))
            path.line(to: NSPoint(x: x, y: rect.maxY))
            x += step
        }
        var y = rect.minY
        while y <= rect.maxY {
            path.move(to: NSPoint(x: rect.minX, y: y))
            path.line(to: NSPoint(x: rect.maxX, y: y))
            y += step
        }
        Self.cyan.withAlphaComponent(0.07).setStroke()
        path.lineWidth = 0.5
        path.stroke()
    }

    /// 손을 가운데 맞춰, 손 크기에 맞게 키워 그린다. 앞면 카메라면 거울처럼 좌우를 뒤집어 사용자가 보는 방향과 맞춘다.
    private func drawSkeleton(_ pose: HandPose, in rect: NSRect) {
        let minConf = readout.minConfidence
        let visible = pose.joints.filter { $0.value.confidence > 0.05 }
        guard !visible.isEmpty else { return }

        // 기준 크기: 손목~중지 뿌리 거리 (없으면 보이는 관절의 퍼짐)
        var handSize: Double
        if let w = pose[.wrist]?.point, let m = pose[.middleMCP]?.point, (m - w).length > 0.001 {
            handSize = (m - w).length * 2.4
        } else {
            let xs = visible.values.map { $0.point.x }, ys = visible.values.map { $0.point.y }
            handSize = max((xs.max()! - xs.min()!), (ys.max()! - ys.min()!), 0.02)
        }
        var sum = Vec2.zero
        for j in visible.values { sum += j.point }
        var center = sum * (1 / Double(visible.count))
        if let prev = smoothedHandSize { handSize = prev + (handSize - prev) * 0.3 }
        if let prev = smoothedCenter { center = prev + (center - prev) * 0.5 }
        smoothedHandSize = handSize
        smoothedCenter = center

        let scale = Double(min(rect.width, rect.height)) * 0.85 / max(handSize, 0.01)
        let mirror = settings.mirrorX
        func map(_ p: Vec2) -> NSPoint {
            let dx = (p.x - center.x) * scale * (mirror ? -1 : 1)
            let dy = (p.y - center.y) * scale
            return NSPoint(x: rect.midX + CGFloat(dx), y: rect.midY + CGFloat(dy))
        }

        // 손가락별 색
        var boneColor: [HandPoseJoint: NSColor] = [:]
        for finger in Finger.allCases {
            let c = Self.color(for: readout.fingers[finger])
            for j in [finger.mcp, finger.pip, finger.dip, finger.tip] { boneColor[j] = c }
        }
        let thumbColor: NSColor = readout.thumbOut == true ? Self.cyan : (readout.thumbOut == false ? Self.dimBlue : Self.red)
        for j in HandSkeleton.thumbChain { boneColor[j] = thumbColor }
        let palmColor = Self.cyan.withAlphaComponent(0.6)

        let glow = NSShadow()
        glow.shadowBlurRadius = 6
        glow.shadowOffset = .zero

        for (a, b) in HandSkeleton.bones {
            guard let ja = pose[a], let jb = pose[b], ja.confidence > 0.05, jb.confidence > 0.05 else { continue }
            let weak = ja.confidence < minConf || jb.confidence < minConf
            let isPalm = (a == .wrist && b != .thumbCMC) || (a.isMCP && b.isMCP)
            let base = isPalm ? palmColor : (boneColor[b] ?? palmColor)
            let color = weak ? base.withAlphaComponent(0.3) : base
            let path = NSBezierPath()
            path.move(to: map(ja.point))
            path.line(to: map(jb.point))
            path.lineCapStyle = .round
            if weak { path.setLineDash([3, 3], count: 2, phase: 0) }
            NSGraphicsContext.saveGraphicsState()
            glow.shadowColor = color.withAlphaComponent(0.9)
            glow.set()
            color.withAlphaComponent(color.alphaComponent * 0.35).setStroke()
            path.lineWidth = 6
            path.stroke()
            NSGraphicsContext.restoreGraphicsState()
            color.setStroke()
            path.lineWidth = 2
            path.stroke()
        }

        for (joint, j) in visible {
            let p = map(j.point)
            let r: CGFloat = joint.isTip ? 4 : 2.8
            let dot = NSBezierPath(ovalIn: NSRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2))
            if j.confidence < minConf {
                Self.red.withAlphaComponent(0.6).setStroke()
                dot.lineWidth = 1
                dot.stroke()
            } else {
                NSGraphicsContext.saveGraphicsState()
                glow.shadowColor = Self.cyan
                glow.set()
                NSColor.white.withAlphaComponent(0.95).setFill()
                dot.fill()
                NSGraphicsContext.restoreGraphicsState()
            }
        }

        // 커서 기준 관절 표시
        if let ptr = readout.pointer {
            let p = map(ptr)
            let ring = NSBezierPath(ovalIn: NSRect(x: p.x - 8, y: p.y - 8, width: 16, height: 16))
            Self.green.withAlphaComponent(0.9).setStroke()
            ring.lineWidth = 1.5
            ring.stroke()
        }
    }

    private func drawFingerRow(y: CGFloat) {
        var thumb: FingerState?
        if let out = readout.thumbOut {
            thumb = out ? .extended : .folded
        } else if readout.pose != nil {
            thumb = .unseen
        }
        let names: [(String, FingerState?)] = [
            ("엄지", thumb),
            ("검지", readout.fingers[.index]),
            ("중지", readout.fingers[.middle]),
            ("약지", readout.fingers[.ring]),
            ("새끼", readout.fingers[.little]),
        ]
        let width = Self.baseSize.width - 32
        let cell = width / CGFloat(names.count)
        for (i, (name, state)) in names.enumerated() {
            let cx = 16 + cell * (CGFloat(i) + 0.5)
            let color: NSColor = readout.pose == nil ? NSColor(white: 0.5, alpha: 1) : Self.color(for: state)
            let dot = NSBezierPath(ovalIn: NSRect(x: cx - 4, y: y, width: 8, height: 8))
            if state == .extended { color.setFill(); dot.fill() } else { color.setStroke(); dot.lineWidth = 1.2; dot.stroke() }
            text(name, center: NSPoint(x: cx, y: y + 10), size: 10, color: color)
        }
    }

    // MARK: 글자

    private func attributes(size: CGFloat, weight: NSFont.Weight, color: NSColor) -> [NSAttributedString.Key: Any] {
        [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color]
    }

    private func text(_ string: String, at point: NSPoint, size: CGFloat, weight: NSFont.Weight = .regular, color: NSColor) {
        NSAttributedString(string: string, attributes: attributes(size: size, weight: weight, color: color)).draw(at: point)
    }

    /// point의 x를 가운데로, y를 글자 위쪽으로 맞춰 쓴다.
    private func text(_ string: String, center point: NSPoint, size: CGFloat, weight: NSFont.Weight = .regular, color: NSColor) {
        let str = NSAttributedString(string: string, attributes: attributes(size: size, weight: weight, color: color))
        let w = str.size().width
        str.draw(at: NSPoint(x: point.x - w / 2, y: point.y))
    }
}

private extension HandPoseJoint {
    var isMCP: Bool { [.indexMCP, .middleMCP, .ringMCP, .littleMCP].contains(self) }
    var isTip: Bool { [.thumbTip, .indexTip, .middleTip, .ringTip, .littleTip].contains(self) }
}
#endif
