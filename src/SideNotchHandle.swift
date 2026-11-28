import AppKit
import QuartzCore
import SwiftUI

@MainActor
private final class HandleGlassState: ObservableObject {
    @Published var geometry: SideNotchContour.HandleGeometry
    @Published var edge: SideNotchEdge
    @Published var useGlass: Bool

    init(geometry: SideNotchContour.HandleGeometry, edge: SideNotchEdge, useGlass: Bool) {
        self.geometry = geometry
        self.edge = edge
        self.useGlass = useGlass
    }
}

private struct HandleArcShape: Shape {
    let geometry: SideNotchContour.HandleGeometry
    let edge: SideNotchEdge
    let thickness: CGFloat

    func path(in rect: CGRect) -> Path {
        let centerline = geometry.path(in: rect, edge: edge)
        let outline = centerline.copy(strokingWithWidth: thickness, lineCap: .round,
                                      lineJoin: .round, miterLimit: 2)
        var flip = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: rect.height)
        return Path(outline.copy(using: &flip) ?? outline)
    }
}

private struct HandleGlassView: View {
    @ObservedObject var state: HandleGlassState

    var body: some View {
        let shape = HandleArcShape(geometry: state.geometry, edge: state.edge, thickness: 5.0)
        Group {
            if #available(macOS 26.0, *), state.useGlass {
                Color.clear
                    .glassEffect(.regular, in: shape)
                    .overlay {
                        shape.stroke(Color.white.opacity(0.28), lineWidth: 0.75)
                    }
                    .shadow(color: .black.opacity(0.22), radius: 3, x: 0, y: 1)
            } else {
                shape
                    .fill(Color(white: 0.22, opacity: 0.88))
                    .overlay {
                        shape.stroke(Color.white.opacity(0.38), lineWidth: 0.9)
                    }
                    .shadow(color: .black.opacity(0.20), radius: 2.5, x: 0, y: 1)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

final class SideNotchHandle: NSView {
    static let size = CGSize(width: 64, height: 68)
    static let bottomClearance: CGFloat = 20
    static let hoverTriggerDelay: TimeInterval = 2.0
    private static let holdDelay: TimeInterval = 0.16

    private struct Press {
        let y: CGFloat
        let time: TimeInterval
        var dragging = false
    }

    private let glassState: HandleGlassState
    private let glassHost: NSHostingView<HandleGlassView>
    private var hoverTrackingArea: NSTrackingArea?
    private var hoverStartedAt: TimeInterval?
    private var hoverRevealTimer: Timer?
    private var press: Press?
    private(set) var showsHandle = false

    var contour = SideNotchContour(edge: .right) {
        didSet {
            guard contour != oldValue else { return }
            syncPresentation()
        }
    }
    var shellSize = CGSize(width: 58, height: 400) {
        didSet {
            guard shellSize != oldValue else { return }
            syncPresentation()
        }
    }
    var usesLiquidGlass = false {
        didSet {
            guard usesLiquidGlass != oldValue else { return }
            glassState.useGlass = usesLiquidGlass
        }
    }
    var visibilityChanged: (() -> Void)?
    var dragBegan: ((CGFloat) -> Void)?
    var dragMoved: ((CGFloat) -> Void)?
    var dragEnded: (() -> Void)?

    private var geometry: SideNotchContour.HandleGeometry {
        contour.handleGeometry(shellSize: shellSize, bottomClearance: Self.bottomClearance)
    }

    var requiredWidth: CGFloat {
        ceil(max(shellSize.width, geometry.leftInset + 12))
    }

    private func x(inset: CGFloat) -> CGFloat {
        contour.edge == .right ? bounds.maxX - inset : bounds.minX + inset
    }

    private var gripRegion: CGRect {
        let g = geometry
        let left = min(x(inset: g.leftInset), x(inset: g.rightInset))
        let width = abs(g.leftInset - g.rightInset)
        let height = g.topY - g.bottomY
        return CGRect(x: left - 6, y: g.bottomY - 6, width: width + 12, height: height + 12)
    }

    private var triggerRegion: CGRect {
        geometry.triggerRect(in: bounds, edge: contour.edge)
    }

    override init(frame: NSRect) {
        let initial = SideNotchContour(edge: .right)
        let state = HandleGlassState(geometry: initial.handleGeometry(shellSize: CGSize(width: 58, height: 400),
                                                                      bottomClearance: Self.bottomClearance),
                                     edge: initial.edge, useGlass: false)
        self.glassState = state
        self.glassHost = NSHostingView(rootView: HandleGlassView(state: state))
        super.init(frame: frame)
        toolTip = "按住圆弧，上下拖动侧边刘海"
        if #available(macOS 13.3, *) { glassHost.safeAreaRegions = [] }
        glassHost.wantsLayer = true
        glassHost.layer?.isOpaque = false
        glassHost.layer?.backgroundColor = NSColor.clear.cgColor
        glassHost.alphaValue = 0
        glassHost.isHidden = true
        addSubview(glassHost)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func syncPresentation() {
        glassState.geometry = geometry
        glassState.edge = contour.edge
        needsLayout = true
        window?.invalidateCursorRects(for: self)
    }

    override func layout() {
        super.layout()
        if glassHost.frame != bounds { glassHost.frame = bounds }
    }

    override func resetCursorRects() {
        if showsHandle { addCursorRect(gripRegion, cursor: .openHand) }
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
        guard showsHandle else { return nil }
        let local = convert(point, from: superview)
        return gripRegion.contains(local) ? self : nil
    }

    func refreshHover(at point: NSPoint?) {
        if press?.dragging == true {
            cancelPendingReveal()
            setShowsHandle(true)
            return
        }
        let local = point.map { convert($0, from: superview) }
        if showsHandle {
            let keepAlive = triggerRegion.union(gripRegion).insetBy(dx: -8, dy: -8)
            if local.map({ keepAlive.contains($0) }) != true {
                cancelPendingReveal()
                setShowsHandle(false)
            }
            return
        }
        let inTrigger = local.map { triggerRegion.contains($0) } ?? false
        guard inTrigger else {
            cancelPendingReveal()
            return
        }
        let now = CACurrentMediaTime()
        if let started = hoverStartedAt {
            if now - started >= Self.hoverTriggerDelay {
                cancelPendingReveal()
                setShowsHandle(true)
            }
        } else {
            hoverStartedAt = now
            let timer = Timer(timeInterval: Self.hoverTriggerDelay, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.evaluatePendingHover() }
            }
            RunLoop.main.add(timer, forMode: .common)
            hoverRevealTimer = timer
        }
    }

    private func evaluatePendingHover() {
        hoverRevealTimer = nil
        guard let window, window.isVisible, let superview else {
            hoverStartedAt = nil
            return
        }
        let mouse = superview.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        refreshHover(at: mouse)
    }

    private func cancelPendingReveal() {
        hoverRevealTimer?.invalidate()
        hoverRevealTimer = nil
        hoverStartedAt = nil
    }

    private func setShowsHandle(_ visible: Bool) {
        guard visible != showsHandle else { return }
        showsHandle = visible
        window?.invalidateCursorRects(for: self)
        if visible {
            glassHost.isHidden = false
            visibilityChanged?()
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.2
            glassHost.animator().alphaValue = visible ? 1 : 0
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self, !self.showsHandle else { return }
                self.glassHost.isHidden = true
                self.visibilityChanged?()
            }
        }
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override func mouseDown(with event: NSEvent) {
        guard showsHandle, let window else { return }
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
            setShowsHandle(true)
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
        refreshHover(at: superview?.convert(event.locationInWindow, from: nil))
    }
}
