import AppKit

final class SideNotchHandle: NSView {
    static let size = CGSize(width: 62, height: 48)
    static let bottomClearance: CGFloat = 20
    private static let holdDelay: TimeInterval = 0.16

    private struct Press {
        let y: CGFloat
        let time: TimeInterval
        var dragging = false
    }

    private let settingsButton = NSButton()
    private var showsSettings = false
    private var hoverTrackingArea: NSTrackingArea?
    private var press: Press?
    var contour = SideNotchContour(edge: .right) {
        didSet {
            guard contour != oldValue else { return }
            needsDisplay = true
            needsLayout = true
            window?.invalidateCursorRects(for: self)
        }
    }
    var openSettings: (() -> Void)?
    var dragBegan: ((CGFloat) -> Void)?
    var dragMoved: ((CGFloat) -> Void)?
    var dragEnded: (() -> Void)?

    private var arcTop: CGFloat { 19 + min(10, contour.radius * 0.32) }
    private var arcBottom: CGFloat { max(4, arcTop - 20) }

    private func x(inset: CGFloat) -> CGFloat {
        contour.edge == .right ? bounds.maxX - inset : bounds.minX + inset
    }

    private var gripRegion: CGRect {
        let left = min(x(inset: 27), x(inset: 7))
        return CGRect(x: left - 5, y: arcBottom - 4, width: 30, height: arcTop - arcBottom + 9)
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        toolTip = "按住圆弧，上下拖动侧边刘海"
        settingsButton.isBordered = false
        settingsButton.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: "侧边刘海设置")?
            .withSymbolConfiguration(.init(pointSize: 13, weight: .medium))
        settingsButton.imagePosition = .imageOnly
        settingsButton.contentTintColor = .white
        settingsButton.setAccessibilityLabel("侧边刘海设置")
        settingsButton.toolTip = "打开侧边刘海大小调节"
        settingsButton.target = self
        settingsButton.action = #selector(showSettings)
        settingsButton.wantsLayer = true
        settingsButton.layer?.backgroundColor = NSColor(white: 0.09, alpha: 0.98).cgColor
        settingsButton.layer?.cornerRadius = 13
        settingsButton.alphaValue = 0
        settingsButton.isHidden = true
        addSubview(settingsButton)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        let x = contour.edge == .right ? 3 : bounds.width - 29
        let y = max(0, (arcTop + arcBottom) / 2 - 13)
        settingsButton.frame = CGRect(x: x, y: y, width: 26, height: 26)
    }

    override func draw(_ dirtyRect: NSRect) {
        let arc = NSBezierPath()
        arc.move(to: CGPoint(x: x(inset: 27), y: arcTop))
        arc.curve(to: CGPoint(x: x(inset: 7), y: arcBottom),
                  controlPoint1: CGPoint(x: x(inset: 14), y: arcTop),
                  controlPoint2: CGPoint(x: x(inset: 7), y: arcBottom + (arcTop - arcBottom) * 0.64))
        arc.lineCapStyle = .round
        NSColor(white: 1, alpha: 0.57).setStroke()
        arc.lineWidth = 4.25
        arc.stroke()
        NSColor(white: 0.10, alpha: 0.96).setStroke()
        arc.lineWidth = 2.75
        arc.stroke()
    }

    override func resetCursorRects() {
        addCursorRect(gripRegion, cursor: .openHand)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverTrackingArea { removeTrackingArea(hoverTrackingArea) }
        let area = NSTrackingArea(rect: .zero, options: [.inVisibleRect, .activeAlways, .mouseEnteredAndExited],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        hoverTrackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        refreshHover(at: superview?.convert(event.locationInWindow, from: nil))
    }

    override func mouseExited(with event: NSEvent) {
        refreshHover(at: nil)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        guard gripRegion.contains(local) || (showsSettings && settingsButton.frame.contains(local)) else { return nil }
        return super.hitTest(point)
    }

    func refreshHover(at point: NSPoint?) {
        let target = showsSettings ? gripRegion.union(settingsButton.frame) : gripRegion
        let isNear = point.map { target.insetBy(dx: -3, dy: -4).contains(convert($0, from: superview)) } ?? false
        let visible = isNear && press?.dragging != true
        guard visible != showsSettings else { return }
        showsSettings = visible
        if visible { settingsButton.isHidden = false }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.13
            settingsButton.animator().alphaValue = visible ? 1 : 0
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                if let self, !self.showsSettings { self.settingsButton.isHidden = true }
            }
        }
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        press = Press(y: window.convertPoint(toScreen: event.locationInWindow).y, time: event.timestamp)
        refreshHover(at: superview?.convert(event.locationInWindow, from: nil))
    }

    override func mouseDragged(with event: NSEvent) {
        guard var press, let window else { return }
        let y = window.convertPoint(toScreen: event.locationInWindow).y
        if !press.dragging {
            guard event.timestamp - press.time >= Self.holdDelay || abs(y - press.y) >= 5 else { return }
            press.dragging = true
            self.press = press
            refreshHover(at: nil)
            NSCursor.closedHand.set()
            dragBegan?(press.y)
        }
        dragMoved?(y)
    }

    override func mouseUp(with event: NSEvent) {
        let wasDragging = press?.dragging == true
        press = nil
        if wasDragging {
            dragEnded?()
            NSCursor.openHand.set()
        }
    }

    @objc private func showSettings() { openSettings?() }
}
