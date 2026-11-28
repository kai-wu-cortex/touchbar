import AppKit
import CoreGraphics
import SwiftUI

enum StripOrientation: Int {
    case horizontal, vertical, passport, dock, dockZones, sideNotch

    var usesVerticalStrip: Bool { self == .vertical || self == .sideNotch }
    var hasSideControls: Bool { usesVerticalStrip || self == .passport }
    var usesDock: Bool { self == .dock || self == .dockZones }
    var isEdgeAttached: Bool { usesDock || self == .sideNotch }
    var hasSizeSettings: Bool { usesVerticalStrip || self == .dockZones }

    var backgroundKey: String? {
        switch self {
        case .horizontal: "horizontalBackground"
        case .vertical: "verticalBackground"
        case .sideNotch: "sideNotchBackground"
        case .dock, .dockZones: "dockBackground"
        case .passport: nil
        }
    }

    var buttonMaterialKey: String {
        switch self {
        case .horizontal: "horizontalButtonMaterial"
        case .vertical, .sideNotch: "verticalSizePreferences"
        case .dock: "dockButtonMaterial"
        case .dockZones: "dockZonesButtonMaterial"
        case .passport: "passportButtonMaterial"
        }
    }

    var preferredBackground: StripBackground {
        if let backgroundKey, let value = UserDefaults.standard.object(forKey: backgroundKey) as? Int,
           let background = StripBackground(rawValue: value) {
            return background
        }
        return usesDock ? .liquidGlass : .black
    }

    var presentation: DFRMirrorPresentation {
        switch self {
        case .horizontal: .horizontal
        case .vertical, .sideNotch: .vertical
        case .passport: .passport
        case .dock, .dockZones: .dock
        }
    }
}

enum StripBackground: Int {
    case liquidGlass, black, transparent
}

enum WindowControls: Int {
    case hover, always, hidden
}

final class LabPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    var usesActiveGlass = false { didSet { refreshGlassAppearance() } }
    private var ownsGlassAppearance = false

    override func orderFrontRegardless() {
        super.orderFrontRegardless()
        refreshGlassAppearance()
    }

    override func orderOut(_ sender: Any?) {
        releaseGlassAppearance()
        super.orderOut(sender)
    }

    func refreshGlassAppearance() {
        guard usesActiveGlass, isVisible else {
            releaseGlassAppearance()
            return
        }
        guard hasGlassAppearance == false,
              responds(to: NSSelectorFromString("resignKeyAppearance")) else { return }
        ownsGlassAppearance = invokeGlassAppearance("acquireKeyAppearance") || ownsGlassAppearance
    }

    func releaseGlassAppearance() {
        if ownsGlassAppearance, hasGlassAppearance == true {
            _ = invokeGlassAppearance("resignKeyAppearance")
        }
        ownsGlassAppearance = false
    }

    // The connection preview uses active appearance without keyboard focus.
    // These optional AppKit selectors only affect this panel's appearance.
    private var hasGlassAppearance: Bool? {
        let selector = NSSelectorFromString("hasKeyAppearance")
        guard responds(to: selector) else { return nil }
        let get = unsafeBitCast(method(for: selector),
                                to: (@convention(c) (AnyObject, Selector) -> Bool).self)
        return get(self, selector)
    }

    private func invokeGlassAppearance(_ name: String) -> Bool {
        let selector = NSSelectorFromString(name)
        guard responds(to: selector) else { return false }
        let invoke = unsafeBitCast(method(for: selector),
                                   to: (@convention(c) (AnyObject, Selector) -> Void).self)
        invoke(self, selector)
        return true
    }
}

@MainActor
private final class StripGlassState: ObservableObject {
    @Published var notch: SideNotchContour?
}

@available(macOS 26.0, *)
private struct StripGlass: View {
    @ObservedObject var state: StripGlassState

    var body: some View {
        Color.clear
            .glassEffect(.clear, in: StripSilhouette(notch: state.notch))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

private struct StripSilhouette: Shape {
    let notch: SideNotchContour?

    func path(in rect: CGRect) -> Path {
        if let notch { return Path(notch.path(in: rect)) }
        return RoundedRectangle(cornerRadius: 14, style: .continuous).path(in: rect)
    }
}

@MainActor
private final class ButtonPlateState: ObservableObject {
    struct Layout: Equatable {
        var revision: UInt
        var glass: Bool
        var canvasSize = CGSize.zero
        var canvasPlates: [CGRect] = []
    }

    let strip: DFRMirrorView
    @Published private(set) var layout = Layout(revision: 0, glass: false)

    init(strip: DFRMirrorView) { self.strip = strip }

    func update(glass: Bool) {
        let revision = strip.buttonPlateRevision
        guard revision != layout.revision || glass != layout.glass else { return }
        let canvas = strip.verticalButtonCanvasSize
        layout = Layout(revision: revision, glass: glass, canvasSize: canvas,
                        canvasPlates: canvas.isEmpty ? [] : strip.buttonPlateRects(for: canvas).map(\.rectValue))
    }
}

private extension CGSize {
    var isEmpty: Bool { width <= 0 || height <= 0 }
}

private struct ButtonBackplates: View {
    @ObservedObject var state: ButtonPlateState

    var body: some View {
        GeometryReader { geometry in
            let layout = state.layout
            if layout.canvasSize.isEmpty {
                ButtonPlateShapes(rects: state.strip.buttonPlateRects(for: geometry.size).map(\.rectValue),
                                  height: geometry.size.height, glass: layout.glass)
                    .equatable()
            } else {
                let target = state.strip.verticalButtonCanvasRect(for: geometry.size)
                ButtonPlateShapes(rects: layout.canvasPlates, height: layout.canvasSize.height, glass: layout.glass)
                    .equatable()
                    .frame(width: layout.canvasSize.width, height: layout.canvasSize.height)
                    .scaleEffect(target.width / layout.canvasSize.width)
                    .position(x: target.midX, y: geometry.size.height - target.midY)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct ButtonPlateShapes: View, Equatable {
    let rects: [CGRect]
    let height: CGFloat
    let glass: Bool

    var body: some View {
        if #available(macOS 26.0, *), glass {
            GlassEffectContainer(spacing: 0) { plates }
        } else {
            plates
        }
    }

    private var plates: some View {
        ZStack {
            ForEach(rects.indices, id: \.self) { index in
                let rect = rects[index]
                let radius = min(8, min(rect.width, rect.height) * 0.24)
                let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
                Group {
                    if #available(macOS 26.0, *), glass {
                        Color.clear
                            .frame(width: rect.width, height: rect.height)
                            .glassEffect(.regular.tint(.black.opacity(0.56)), in: shape)
                            .environment(\.colorScheme, .dark)
                    } else {
                        shape.fill(Color(white: 0.267))
                            .frame(width: rect.width, height: rect.height)
                    }
                }
                .position(x: rect.midX, y: height - rect.midY)
            }
        }
    }
}

final class WindowDragBar: NSView {
    private let grip = CALayer()
    private var dragOffset: NSPoint?
    var isDragging: Bool { dragOffset != nil }
    var orientation = StripOrientation.horizontal {
        didSet { needsLayout = true }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        grip.backgroundColor = NSColor(white: 0.56, alpha: 1).cgColor
        grip.cornerRadius = 1.5
        layer?.addSublayer(grip)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        grip.frame = orientation.hasSideControls
            ? CGRect(x: bounds.midX - 1.5, y: 8, width: 3, height: 16)
            : CGRect(x: bounds.midX - 15, y: bounds.midY - 1.5, width: 30, height: 3)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override func mouseDown(with event: NSEvent) {
        if window?.isMovable == true { dragOffset = event.locationInWindow }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let window, let dragOffset else { return }
        let point = window.convertPoint(toScreen: event.locationInWindow)
        window.setFrameOrigin(NSPoint(x: point.x - dragOffset.x, y: point.y - dragOffset.y))
    }

    override func mouseUp(with event: NSEvent) {
        dragOffset = nil
    }
}

private final class StripShell: NSView {
    private let strip: DFRMirrorView
    private let notchFill = CAShapeLayer()
    private let morphMask = CAShapeLayer()
    var frozenContentRect: CGRect? {
        didSet { if frozenContentRect != oldValue { needsLayout = true } }
    }
    var clipsMorphContent = false {
        didSet {
            layer?.mask = clipsMorphContent ? morphMask : nil
            needsLayout = true
        }
    }
    var notch: SideNotchContour? {
        didSet {
            if notch != oldValue {
                updateFill()
                needsLayout = true
            }
        }
    }
    var surfaceColor = NSColor.black.cgColor {
        didSet { updateFill() }
    }
    var padding: CGSize {
        didSet { if padding != oldValue { needsLayout = true } }
    }

    init(strip: DFRMirrorView, padding: CGSize) {
        self.strip = strip
        self.padding = padding
        super.init(frame: .zero)
        addSubview(strip)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        layer?.cornerRadius = 14
        layer?.cornerCurve = .continuous
        layer?.insertSublayer(notchFill, at: 0)
        notchFill.isHidden = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        if let notch {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            notchFill.frame = bounds
            notchFill.path = notch.path(in: notchFill.bounds)
            if clipsMorphContent {
                morphMask.frame = bounds
                morphMask.path = notchFill.path
            }
            CATransaction.commit()
        }
        let frame = contentRect
        if frame != strip.frame { strip.frame = frame }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        if clipsMorphContent {
            let local = convert(point, from: superview)
            guard strip.alphaValue > 0.95, notch?.path(in: bounds).contains(local) == true else { return nil }
        }
        return super.hitTest(point)
    }

    private func updateFill() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.backgroundColor = notch == nil ? surfaceColor : NSColor.clear.cgColor
        notchFill.fillColor = surfaceColor
        notchFill.isHidden = notch == nil
        CATransaction.commit()
    }

    var contentRect: CGRect {
        if let frozenContentRect { return frozenContentRect }
        let ends = notch?.shoulder ?? 0
        return Self.contentRect(in: bounds, padding: CGSize(width: padding.width, height: padding.height + ends))
    }

    static func contentRect(in shell: CGRect, padding: CGSize) -> CGRect {
        shell.insetBy(dx: min(padding.width, shell.width / 2),
                      dy: min(padding.height, shell.height / 2))
    }
}

final class HoverStripView: NSView, WindowMotionViewport {
    private static let toolbarThickness: CGFloat = 28
    private static let toolbarBackground = NSColor(white: 0.14, alpha: 1).cgColor
    private static let toolbarGap: CGFloat = 4
    private static let padding: CGFloat = 8
    private static let barAspect: CGFloat = 60.0 / 2170
    static let verticalAspect = barAspect * CGFloat(CompactStripVerticalWidthPercent) / 100
    private static let defaultPadding = CGSize(width: padding, height: padding)
    static let controlsClearance = toolbarThickness + toolbarGap
    static let horizontalLength: CGFloat = 1085 + 2 * padding
    static let totalPadding = 2 * padding
    static let verticalLength: CGFloat = 880
    static let passportScreen = CGSize(width: 240, height: 320)

    private let strip: DFRMirrorView
    private let buttons: [NSButton]
    private let stripShell: StripShell
    private var nativeGlass: NSView?
    private let glassState = StripGlassState()
    private var buttonPlatesHost: NSHostingView<ButtonBackplates>?
    private lazy var buttonPlateState = ButtonPlateState(strip: strip)
    private var buttonGlassVisible = false
    private let toolbar = WindowDragBar()
    let notchHandle = SideNotchHandle(frame: .zero)
    private var hovered = false
    private var controlsVisible = false
    var notch: SideNotchContour? {
        didSet { updateSilhouette() }
    }
    var orientation = StripOrientation.horizontal {
        didSet {
            strip.presentation = orientation.presentation
            toolbar.orientation = orientation
            layer?.masksToBounds = orientation == .sideNotch
            updatePadding()
            updateSilhouette()
            needsLayout = true
        }
    }
    var verticalPadding = VerticalSizePreferences().padding {
        didSet { updatePadding() }
    }
    var buttonMaterial = ButtonPlateMaterial.dark {
        didSet {
            if buttonMaterial == oldValue { return }
            strip.usesGlassButtonPlates = buttonMaterial == .liquidGlass
            updateButtonPlates()
        }
    }
    private var canShowButtonGlass = false
    var background = StripBackground.black {
        didSet { updateBackground() }
    }
    var windowControls = WindowControls.hover {
        didSet { updateControlsVisibility() }
    }

    init(strip: DFRMirrorView, buttons: [NSButton]) {
        self.strip = strip
        self.buttons = buttons
        self.stripShell = StripShell(strip: strip, padding: Self.defaultPadding)
        super.init(frame: .zero)
        wantsLayer = true
        addSubview(stripShell)
        strip.buttonPlatesChanged = { [weak self] in self?.updateButtonPlates() }
        strip.layer?.cornerRadius = 6
        strip.layer?.cornerCurve = .continuous
        strip.layer?.masksToBounds = true

        addSubview(toolbar)
        toolbar.wantsLayer = true
        toolbar.layer?.backgroundColor = Self.toolbarBackground
        toolbar.layer?.cornerRadius = 9
        toolbar.isHidden = true
        toolbar.alphaValue = 0

        buttons.forEach { toolbar.addSubview($0) }
        notchHandle.isHidden = true
        notchHandle.visibilityChanged = { [weak self] in self?.refreshGlassAppearance() }
        addSubview(notchHandle)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    static func size(forLength length: CGFloat, orientation: StripOrientation) -> CGSize {
        let aspect = orientation.usesDock ? barAspect * 2 : barAspect
        let thickness = max(0, length - 2 * padding) * aspect + 2 * padding + controlsClearance
        return CGSize(width: length, height: thickness)
    }

    static func compactedLength(_ length: CGFloat, ratio: CGFloat) -> CGFloat {
        let content = max(0, length - 2 * padding)
        // Keep room for the existing window controls when only one key is visible.
        return min(length, max(76, ceil(content * ratio + 2 * padding)))
    }

    static func horizontalShellHeight(_ windowHeight: CGFloat) -> CGFloat {
        max(0, windowHeight - controlsClearance)
    }

    static func sideShellWidth(_ windowWidth: CGFloat) -> CGFloat {
        max(0, windowWidth - controlsClearance)
    }

    private func updatePadding() {
        stripShell.padding = orientation.usesVerticalStrip ? verticalPadding : Self.defaultPadding
    }

    private func updateSilhouette() {
        let contour = orientation == .sideNotch ? notch : nil
        guard stripShell.notch != contour else { return }
        stripShell.notch = contour
        notchHandle.isHidden = contour == nil
        if let contour { notchHandle.contour = contour }
        else { notchHandle.refreshHover(at: nil) }
        if nativeGlass != nil { glassState.notch = contour }
        needsLayout = true
    }

    func updateBackground() {
        canShowButtonGlass = ButtonPlateMaterial.supportsGlass &&
            !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        let glassEnabled = background == .liquidGlass && canShowButtonGlass
        window?.appearance = !orientation.usesDock && background == .black ? NSAppearance(named: .darkAqua) : nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if #available(macOS 26.0, *), glassEnabled {
            if nativeGlass == nil {
                glassState.notch = stripShell.notch
                let host = NSHostingView(rootView: StripGlass(state: glassState))
                host.safeAreaRegions = []
                host.frame = stripShell.bounds
                host.autoresizingMask = [.width, .height]
                stripShell.addSubview(host, positioned: .below, relativeTo: buttonPlatesHost ?? strip)
                nativeGlass = host
            }
            nativeGlass?.isHidden = false
            stripShell.surfaceColor = NSColor.clear.cgColor
        } else {
            nativeGlass?.isHidden = true
            let color: NSColor
            switch background {
            case .liquidGlass: color = NSColor(srgbRed: 0.16, green: 0.18, blue: 0.21, alpha: 1)
            case .black: color = .black
            case .transparent: color = .clear
            }
            stripShell.surfaceColor = color.cgColor
        }
        toolbar.layer?.backgroundColor = background == .transparent ? NSColor.clear.cgColor : Self.toolbarBackground
        strip.removesBlackBackground = background != .black
        updateButtonPlates()
        notchHandle.usesLiquidGlass = canShowButtonGlass
        refreshGlassAppearance()
        CATransaction.commit()
        needsLayout = true
    }

    func updateButtonPlates() {
        let visible = strip.hasButtonPlates
        let glass = visible && buttonMaterial == .liquidGlass && canShowButtonGlass
        if visible {
            buttonPlateState.update(glass: glass)
            let frame = stripShell.contentRect
            if let host = buttonPlatesHost {
                if host.frame != frame { host.frame = frame }
                if host.isHidden { host.isHidden = false }
            } else {
                let host = NSHostingView(rootView: ButtonBackplates(state: buttonPlateState))
                if #available(macOS 13.3, *) { host.safeAreaRegions = [] }
                host.frame = frame
                stripShell.addSubview(host, positioned: .below, relativeTo: strip)
                buttonPlatesHost = host
            }
        } else if let host = buttonPlatesHost, !host.isHidden {
            host.isHidden = true
        }
        buttonPlatesHost?.alphaValue = notchMorph?.contentOpacity(at: motionContentRect ?? bounds) ?? 1
        if glass != buttonGlassVisible {
            buttonGlassVisible = glass
            refreshGlassAppearance()
        }
    }

    func refreshGlassAppearance() {
        let showingGlass = nativeGlass?.isHidden == false
        if let glass = nativeGlass, showingGlass {
            glass.wantsLayer = true
            glass.layer?.isOpaque = false
            glass.layer?.masksToBounds = false
            glass.layer?.backgroundColor = NSColor.clear.cgColor
        }
        let handleGlass = orientation == .sideNotch && canShowButtonGlass && notchHandle.showsHandle
        (window as? LabPanel)?.usesActiveGlass = showingGlass || buttonGlassVisible || handleGlass
    }

    private(set) var motionContentRect: CGRect?
    private var notchMorph: SideNotchMorph?
    var motionNotchRadius: Double? { stripShell.notch?.radius }
    var motionLayoutChanged: (() -> Void)?

    func prepareNotchMorph(_ morph: SideNotchMorph?) {
        notchMorph = morph
        stripShell.clipsMorphContent = morph != nil
        if morph == nil {
            stripShell.frozenContentRect = nil
            stripShell.alphaValue = 1
            strip.alphaValue = 1
            buttonPlatesHost?.alphaValue = 1
            notchHandle.alphaValue = 1
            toolbar.isHidden = !controlsVisible
        }
    }

    func presentMotionContent(in rect: CGRect?, notchRadius: Double?) {
        let radiusChanged = notchRadius.map { $0 != motionNotchRadius } ?? false
        guard rect != motionContentRect || radiusChanged else { return }
        motionContentRect = rect
        if radiusChanged, let notchRadius { notch?.radius = notchRadius }
        layoutStrip(in: rect ?? bounds)
        if notch != nil { motionLayoutChanged?() }
    }

    override func layout() {
        super.layout()
        layoutStrip(in: motionContentRect ?? bounds)
    }

    private func layoutStrip(in area: CGRect) {
        if let morph = notchMorph {
            stripShell.frozenContentRect = morph.nativeContentRect(at: area, padding: stripShell.padding)
            stripShell.alphaValue = morph.shellOpacity(at: area)
            let opacity = morph.contentOpacity(at: area)
            strip.alphaValue = opacity
            buttonPlatesHost?.alphaValue = opacity
            notchHandle.alphaValue = opacity
            toolbar.isHidden = opacity < 0.999 || !controlsVisible
        }
        let offset = Self.controlsClearance
        if orientation.hasSideControls {
            let onLeftEdge = stripShell.notch?.edge == .left
            let shellWidth = Self.sideShellWidth(area.width)
            let clearance = stripShell.notch == nil ? 0 : SideNotchHandle.bottomClearance
            stripShell.frame = CGRect(x: onLeftEdge ? area.minX : area.minX + offset, y: area.minY + clearance,
                                      width: shellWidth, height: max(0, area.height - clearance))
            let upperShoulder = stripShell.notch?.shoulder ?? 0
            let preferredY = area.maxY - upperShoulder - 96
            toolbar.frame = CGRect(x: onLeftEdge ? area.minX + shellWidth + Self.toolbarGap : area.minX,
                                   y: max(stripShell.frame.minY, min(preferredY, area.maxY - 96)),
                                   width: Self.toolbarThickness, height: 96)
            if stripShell.notch != nil {
                notchHandle.shellSize = stripShell.frame.size
                let width = min(area.width, max(SideNotchHandle.size.width, notchHandle.requiredWidth))
                let height = min(area.height, SideNotchHandle.size.height)
                notchHandle.frame = CGRect(x: onLeftEdge ? area.minX : area.maxX - width, y: area.minY,
                                           width: width, height: height)
            }
        } else {
            let shellHeight = Self.horizontalShellHeight(area.height)
            stripShell.frame = CGRect(x: area.minX, y: area.minY, width: area.width, height: shellHeight)
            toolbar.frame = CGRect(x: area.minX, y: area.minY + shellHeight + Self.toolbarGap,
                                   width: area.width, height: Self.toolbarThickness)
        }
        if buttonPlatesHost != nil { updateButtonPlates() }
        for (index, button) in buttons.enumerated() {
            let inset = 7 + CGFloat(index) * 21
            let point = orientation.hasSideControls
                ? CGPoint(x: toolbar.bounds.midX - 7, y: toolbar.bounds.height - inset - 14)
                : CGPoint(x: inset, y: toolbar.bounds.midY - 7)
            button.frame = CGRect(origin: point, size: CGSize(width: 14, height: 14))
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { updateBackground() }
    }

    func refreshHover() {
        guard let window, window.isVisible else { return }
        let mouse = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        if !notchHandle.isHidden { notchHandle.refreshHover(at: mouse) }
        guard windowControls == .hover else { return }
        var controlsRegion = toolbar.frame
        controlsRegion = controlsRegion.insetBy(dx: -Self.toolbarGap, dy: 0)
        let overControls = hovered && (orientation.hasSideControls ? controlsRegion : bounds).contains(mouse)
        let shellHovered: Bool
        if let notch = stripShell.notch {
            shellHovered = notch.path(in: stripShell.bounds).contains(convert(mouse, to: stripShell))
        } else {
            shellHovered = convert(stripShell.bounds, from: stripShell).contains(mouse)
        }
        setHovered(toolbar.isDragging || shellHovered || overControls)
    }

    func setHovered(_ value: Bool) {
        guard hovered != value else { return }
        hovered = value
        updateControlsVisibility()
    }

    private func updateControlsVisibility() {
        let visible = windowControls == .always || (windowControls == .hover && hovered)
        guard controlsVisible != visible else { return }
        controlsVisible = visible
        if visible { toolbar.isHidden = false }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.15
            toolbar.animator().alphaValue = visible ? 1 : 0
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                if let self, !self.controlsVisible { self.toolbar.isHidden = true }
            }
        }
    }
}

@MainActor
final class LabDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    private enum Connection {
        case idle, connecting, streaming, unavailable
    }

    private struct DockLayoutInput: Equatable {
        let screen: CGRect
        let visibleScreen: CGRect
        let dock: CGRect
        let side: SideDock?
        let contentRevision: UInt64
        let preferences: DockZonePreferences
        let allowsOverflow: Bool
        let visible: Bool
    }

    private let mirrorView = DFRMirrorView(frame: .zero)
    private let rightMirror = DFRMirrorView(frame: .zero)
    private let middleMirror = DFRMirrorView(frame: .zero)
    private let dockTracker = DockTracker()
    private let windowMotion = WindowMotion()
    private let dockSizeSettings = DockSizeSettings()
    private var dockSizeWindow: NSPanel?
    private let verticalSizeSettings = VerticalSizeSettings()
    private var verticalSizeWindow: NSPanel?
    private let dashboardState = DashboardState()
    private var dashboardWindow: NSWindow?
    private var notchAutoHideEnabled = UserDefaults.standard.object(forKey: "sideNotchAutoHideEnabled") as? Bool ?? true
    private var verticalSizeAnchor: CGPoint?
    private var sizeItem: NSMenuItem?
    private var dockTimer: Timer?
    private var hoverTimer: Timer?
    private var lastDockLayout: DockLayoutInput?
    private var contentRevision: UInt64 = 0
    private var dockLifted = false
    private var dockZoneTransfer = CompactStripSpan()
    private let statusButton = NSButton()
    private let orientationMenu = NSMenu()
    private let notchEdgeMenu = NSMenu()
    private var notchEdgeItem: NSMenuItem?
    private let controlsMenu = NSMenu()
    private let backgroundMenu = NSMenu()
    private let buttonMaterialMenu = NSMenu()
    private var backgroundItem: NSMenuItem?
    private var dockOverflowItem: NSMenuItem?
    private let castMenu = NSMenu()
    private let usbCast = PassportUSBCast()
    private var panel: LabPanel?
    private var rightPanel: LabPanel?
    private var middlePanel: LabPanel?
    private var stripPanels: [LabPanel] { [panel, rightPanel, middlePanel].compactMap { $0 } }
    private var statusItem: NSStatusItem?
    private var visibilityItem: NSMenuItem?
    private var moveItem: NSMenuItem?
    private var permissionTimer: Timer?
    private var workspaceObservers: [NSObjectProtocol] = []
    private var pendingConnection: DispatchWorkItem?
    private var connection = Connection.idle
    private var screenIsAsleep = false
    private var retriesRemaining = 1
    private var expanded = false
    private var orientation = StripOrientation(rawValue: UserDefaults.standard.integer(forKey: "stripOrientation")) ?? .horizontal
    private var notchEdge = SideNotchEdge(rawValue: UserDefaults.standard.integer(forKey: "sideNotchEdge")) ?? .right
    private var notchVerticalPosition: CGFloat = {
        let saved = UserDefaults.standard.object(forKey: "sideNotchVerticalPosition") as? Double ?? 0.5
        return saved.isFinite ? min(1, max(0, saved)) : 0.5
    }()
    private var notchDrag: (pointerOffset: CGFloat, screen: NSScreen)?
    private var notchVisibility = SideNotchVisibility()
    private var statusMenuOpen = false
    private var currentNotch: SideNotchContour? {
        guard orientation == .sideNotch else { return nil }
        return SideNotchContour(edge: notchEdge, radius: verticalSizeSettings.preferences.notchRadius)
    }
    private var dockOverflowLayout = UserDefaults.standard.object(forKey: "dockOverflowLayout") as? Bool ?? true
    private var windowControls = WindowControls(rawValue: UserDefaults.standard.integer(forKey: "windowControls")) ?? .hover

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.applicationIconImage = LabBrand.icon
        let screen = NSScreen.main?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1200, height: 800)
        let window = makePanel(for: mirrorView, title: "Touch Bar Lab",
                               frame: fittedWindow(on: screen, displayFrame: NSScreen.main?.frame))

        mirrorView.setAccessibilityLabel("系统 Touch Bar")
        mirrorView.compactLayoutChanged = { [weak self] in
            guard let self else { return }
            self.contentRevision &+= 1
            self.resizeForTouchBarContent()
        }
        mirrorView.nativeContentChanged = { [weak self] in
            self?.notchVisibility.contentChanged(at: ProcessInfo.processInfo.systemUptime)
        }
        windowMotion.shouldPause = { [weak self] in self?.mirrorView.isTouchActive == true }

        statusButton.target = self
        statusButton.action = #selector(handleStatusButton)
        statusButton.font = .systemFont(ofSize: 11)
        statusButton.bezelStyle = .accessoryBarAction
        statusButton.translatesAutoresizingMaskIntoConstraints = false
        mirrorView.addSubview(statusButton)
        NSLayoutConstraint.activate([
            statusButton.centerXAnchor.constraint(equalTo: mirrorView.centerXAnchor),
            statusButton.centerYAnchor.constraint(equalTo: mirrorView.centerYAnchor),
        ])

        panel = window
        window.delegate = self
        installStatusMenu()
        installApplicationMenu()
        SoftwareUpdate.shared.start()
        applyLayout()
        window.orderFrontRegardless()
        presentNotchEntrance()
        syncDockWindows()
        syncHoverTimer()
        observeDisplayPower()
        connect()
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refreshPermissionButton()
                self?.refreshVisibleGlass()
                self?.refreshDashboard()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        permissionTimer = timer
        if CommandLine.arguments.contains("--settings") { showDashboard() }
    }

    private func makePanel(for strip: DFRMirrorView, title: String, frame: CGRect) -> LabPanel {
        let window = LabPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                              backing: .buffered, defer: false)
        window.title = title
        window.miniwindowImage = LabBrand.icon
        window.isFloatingPanel = true
        window.becomesKeyOnlyIfNeeded = true
        window.hidesOnDeactivate = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.isMovable = !orientation.isEdgeAttached
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let buttons = [
            windowButton(title: "关闭窗口", tint: .systemRed, action: #selector(closePanel)),
            windowButton(title: "隐藏窗口", tint: .systemYellow, action: #selector(hidePanel)),
            windowButton(title: orientation.usesDock ? "切换为浮动窗口" : "切换窗口大小",
                         tint: .systemGreen, action: #selector(toggleSize)),
        ]
        let content = HoverStripView(strip: strip, buttons: buttons)
        content.notch = currentNotch
        content.motionLayoutChanged = { [weak self] in self?.updateVerticalSizePreview() }
        content.notchHandle.dragBegan = { [weak self] y in self?.beginNotchDrag(at: y) }
        content.notchHandle.dragMoved = { [weak self] y in self?.moveNotchDrag(to: y) }
        content.notchHandle.dragEnded = { [weak self] in self?.endNotchDrag() }
        content.orientation = orientation
        content.buttonMaterial = currentButtonMaterial
        content.background = orientation.preferredBackground
        content.windowControls = windowControls
        window.contentView = content
        return window
    }

    private func applyLayout() {
        guard let panel else { return }
        notchVisibility.reset(at: ProcessInfo.processInfo.systemUptime)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        windowMotion.cancel()
        lastDockLayout = nil
        setDockRowAlignment(false)
        dockZoneTransfer = CompactStripSpan()
        let spacing = orientation == .dockZones ? dockSizeSettings.preferences.buttonSpacing : 0
        mirrorView.dockButtonSpacing = spacing
        rightMirror.dockButtonSpacing = spacing
        mirrorView.scrollsWideDockContent = orientation == .dockZones
        rightMirror.scrollsWideDockContent = orientation == .dockZones
        let docking = orientation.usesDock
        panel.isMovable = !orientation.isEdgeAttached
        if let content = panel.contentView as? HoverStripView {
            content.orientation = orientation
            content.notch = currentNotch
        }
        panel.title = docking ? "Touch Bar Lab · 左侧" :
            orientation == .sideNotch ? "Touch Bar Lab · 侧边刘海" : "Touch Bar Lab"
        mirrorView.setAccessibilityLabel(docking ? "系统 Touch Bar 左半" : "系统 Touch Bar")
        if docking {
            if rightPanel == nil {
                rightPanel = makePanel(for: rightMirror, title: "Touch Bar Lab · 右侧", frame: panel.frame)
                rightMirror.setAccessibilityLabel("系统 Touch Bar 右侧")
                rightMirror.menu = statusItem?.menu
            }
            if middlePanel == nil {
                middlePanel = makePanel(for: middleMirror, title: "Touch Bar Lab · Dock 上方", frame: panel.frame)
                middleMirror.setAccessibilityLabel("系统 Touch Bar 中段")
                middleMirror.menu = statusItem?.menu
            }
            rightPanel?.title = orientation == .dockZones ? "Touch Bar Lab · 快捷区" : "Touch Bar Lab · 右侧"
            rightMirror.setAccessibilityLabel(orientation == .dockZones ? "系统 Touch Bar 快捷区" : "系统 Touch Bar 右侧")
            mirrorView.setDockOverlays([rightMirror, middleMirror])
            positionDockWindows()
        } else {
            dockTimer?.invalidate()
            dockTimer = nil
            dockLifted = false
            mirrorView.setDockOverlays([])
            rightPanel?.orderOut(nil)
            middlePanel?.orderOut(nil)
            panel.alphaValue = 1
            panel.ignoresMouseEvents = false
            if let screen = panel.screen ?? NSScreen.main {
                windowMotion.snap(panel, to: fittedWindow(on: screen.visibleFrame, displayFrame: screen.frame))
            }
        }
        applyButtonMaterial()
        applyBackground(orientation.preferredBackground)
    }

    private var currentButtonMaterial: ButtonPlateMaterial {
        if orientation.usesVerticalStrip { return verticalSizeSettings.preferences.buttonMaterial }
        let rawValue = UserDefaults.standard.string(forKey: orientation.buttonMaterialKey)
        return rawValue.flatMap(ButtonPlateMaterial.init(rawValue:)) ?? .dark
    }

    private func applyButtonMaterial() {
        let material = currentButtonMaterial
        let windows = orientation.usesDock ? stripPanels : [panel].compactMap { $0 }
        for window in windows { (window.contentView as? HoverStripView)?.buttonMaterial = material }
    }

    private func applyBackground(_ background: StripBackground) {
        let windows = orientation.usesDock ? stripPanels : [panel].compactMap { $0 }
        for window in windows {
            (window.contentView as? HoverStripView)?.background = background
        }
    }

    private func refreshVisibleGlass() {
        guard !screenIsAsleep else { return }
        for window in stripPanels where window.isVisible {
            (window.contentView as? HoverStripView)?.refreshGlassAppearance()
        }
    }

    private func setDockRowAlignment(_ paired: Bool) {
        if paired, let panel, let rightPanel {
            windowMotion.alignRow(leader: panel, follower: rightPanel)
        } else {
            windowMotion.clearRowAlignment()
        }
        mirrorView.dockHeightPeer = paired ? rightMirror : nil
        rightMirror.dockHeightPeer = paired ? mirrorView : nil
    }

    private func positionDockWindows() {
        guard !mirrorView.isTouchActive, let panel, let rightPanel, let middlePanel,
              let dock = dockTracker.footprint() else { return }
        let zone = orientation == .dockZones ? dockSizeSettings.preferences : DockZonePreferences()
        let input = DockLayoutInput(screen: dock.screen.frame, visibleScreen: dock.screen.visibleFrame,
                                    dock: dock.bounds, side: dock.side, contentRevision: contentRevision,
                                    preferences: zone, allowsOverflow: dockOverflowLayout, visible: panel.isVisible)
        guard lastDockLayout != input else { return }
        lastDockLayout = input
        let placement = DockPlacement(screen: dock.screen.frame, dock: dock.bounds,
                                      wasLifted: dockLifted, options: zone.placement)
        dockLifted = dock.side == nil && placement.lifted
        let sourceWidth = Int(mirrorView.framePixelWidth)
        let room = dock.side.map { placement.widthBesideSideDock($0) } ?? placement.width
        let scale = zone.percent / 100
        let length = min(HoverStripView.horizontalLength * scale, room)
        let height = HoverStripView.size(forLength: length, orientation: .horizontal).height
        let visibleHeight = HoverStripView.horizontalShellHeight(height)
        let pxScale = max(1, length - HoverStripView.totalPadding) / CGFloat(max(1, sourceWidth))

        func setFrame(_ frame: CGRect, on window: LabPanel) {
            windowMotion.move(window, to: frame)
        }
        func showAuxiliary(_ frame: CGRect?, on window: LabPanel) {
            guard panel.isVisible, let frame else {
                windowMotion.hide(window)
                return
            }
            windowMotion.show(window, at: frame)
        }
        func reserve(_ range: NSRange, for view: DFRMirrorView, in window: LabPanel) {
            // Keep the outgoing texture until its window finishes fading.
            if range.length > 0 || !window.isVisible { view.dockSourceRange = range }
        }
        func width(_ view: DFRMirrorView) -> CGFloat {
            let ratio = CGFloat(view.compactPixelWidth) / CGFloat(max(1, sourceWidth))
            let base = HoverStripView.compactedLength(length, ratio: ratio)
            return min(length, base + CGFloat(view.dockButtonGapCount) * view.dockButtonSpacing)
        }
        func capacity(_ sideWidth: CGFloat) -> UInt {
            UInt(max(0, sideWidth - HoverStripView.totalPadding) / pxScale)
        }
        func sourceRanges(_ split: DockStripSplit) -> (left: NSRange, middle: NSRange, right: NSRange) {
            (NSRange(location: 0, length: split.leftEnd),
             NSRange(location: split.leftEnd, length: split.rightStart - split.leftEnd),
             NSRange(location: split.rightStart, length: sourceWidth - split.rightStart))
        }

        let empty = NSRange(location: 0, length: 0)
        if orientation == .dockZones, sourceWidth > 0 {
            let single = dock.side != nil || placement.lifted
            let closeEnd = Int(mirrorView.dockPickerCloseEnd)
            let split = closeEnd > 0 ? DockStripSplit(leftEnd: closeEnd, rightStart: sourceWidth)
                : mirrorView.dockSplit(forLeftCapacity: single ? .max : capacity(placement.leftWidth),
                                       rightCapacity: single ? .max : capacity(placement.rightWidth))
            let ranges = sourceRanges(split)
            reserve(empty, for: middleMirror, in: middlePanel)
            showAuxiliary(nil, on: middlePanel)

            if single {
                dockZoneTransfer = CompactStripSpan()
                setDockRowAlignment(false)
                mirrorView.setDockRanges(ranges.middle, second: ranges.left, third: ranges.right)
                reserve(empty, for: rightMirror, in: rightPanel)
                showAuxiliary(nil, on: rightPanel)
                panel.title = "Touch Bar Lab · 交互与快捷"
                let barWidth = width(mirrorView)
                let frame = dock.side.map { placement.bottomBesideSideDock($0, width: barWidth, height: height) }
                    ?? placement.above(width: barWidth, height: height)
                setFrame(frame, on: panel)
                updateDockSizePreview(dock, windows: [.init(role: .combined, frame: frame)])
                return
            }

            func sourceSpan(_ range: NSRange) -> CompactStripSpan {
                CompactStripSpan(start: range.location, end: NSMaxRange(range))
            }
            func contentRoom(_ available: CGFloat) -> CGFloat {
                max(0, min(length, available) - HoverStripView.totalPadding)
            }
            dockZoneTransfer = closeEnd > 0 ? CompactStripSpan() : mirrorView.balancedDockTransfer(
                DockStripBalance(interaction: sourceSpan(ranges.middle), leading: sourceSpan(ranges.left),
                                 trailing: sourceSpan(ranges.right), previous: dockZoneTransfer,
                                 scale: pxScale, spacing: zone.buttonSpacing,
                                 left_capacity: contentRoom(placement.leftWidth),
                                 right_capacity: contentRoom(placement.rightWidth), source_height: 0))
            let moved = dockZoneTransfer
            let transfer = NSRange(location: moved.start, length: moved.end - moved.start)
            if mirrorView.compactWidth(inDockRange: ranges.middle) == 0 && transfer.length == 0 {
                setDockRowAlignment(false)
                mirrorView.setDockRanges(ranges.left, second: ranges.right, third: empty)
                reserve(empty, for: rightMirror, in: rightPanel)
                showAuxiliary(nil, on: rightPanel)
                panel.title = "Touch Bar Lab · 快捷区"
                let frame = placement.side(width: width(mirrorView), height: height, left: false, visibleHeight: visibleHeight)
                setFrame(frame, on: panel)
                updateDockSizePreview(dock, windows: [.init(role: .shortcuts, frame: frame)])
            } else {
                mirrorView.setDockRanges(ranges.middle, second: transfer, third: empty)
                if transfer.length == 0 {
                    rightMirror.setDockRanges(ranges.left, second: ranges.right, third: empty)
                } else if moved.start >= ranges.right.location {
                    rightMirror.setDockRanges(ranges.left,
                        second: NSRange(location: ranges.right.location, length: moved.start - ranges.right.location),
                        third: NSRange(location: moved.end, length: NSMaxRange(ranges.right) - moved.end))
                } else {
                    rightMirror.setDockRanges(NSRange(location: ranges.left.location, length: moved.start - ranges.left.location),
                        second: NSRange(location: moved.end, length: NSMaxRange(ranges.left) - moved.end),
                        third: ranges.right)
                }
                let hasShortcuts = rightMirror.compactPixelWidth > 0
                setDockRowAlignment(hasShortcuts)
                panel.title = "Touch Bar Lab · 交互区"
                let interaction = placement.side(width: width(mirrorView), height: height, left: true, visibleHeight: visibleHeight)
                let shortcuts = hasShortcuts ? placement.side(width: width(rightMirror), height: height, left: false,
                                                               visibleHeight: visibleHeight) : nil
                setFrame(interaction, on: panel)
                showAuxiliary(shortcuts, on: rightPanel)
                var windows: [DockSizePreview.Window] = [.init(role: .interaction, frame: interaction)]
                if let shortcuts { windows.append(.init(role: .shortcuts, frame: shortcuts)) }
                updateDockSizePreview(dock, windows: windows)
            }
            return
        }

        if dock.side != nil || sourceWidth == 0 || (dockOverflowLayout && placement.lifted) {
            setDockRowAlignment(false)
            mirrorView.dockSourceRange = NSRange(location: 0, length: sourceWidth)
            reserve(empty, for: rightMirror, in: rightPanel)
            reserve(empty, for: middleMirror, in: middlePanel)
            panel.title = dock.side != nil ? "Touch Bar Lab · 底部" : "Touch Bar Lab · Dock 上方"
            let barWidth = sourceWidth == 0 ? min(245, length) : width(mirrorView)
            let frame = dock.side.map { placement.bottomBesideSideDock($0, width: barWidth, height: height) }
                ?? placement.above(width: barWidth, height: height)
            setFrame(frame, on: panel)
            showAuxiliary(nil, on: rightPanel)
            showAuxiliary(nil, on: middlePanel)
            if orientation == .dockZones {
                updateDockSizePreview(dock, windows: [.init(role: .combined, frame: frame)])
            }
            return
        }

        if !dockOverflowLayout {
            let groups = mirrorView.dockSplit(forLeftCapacity: .max, rightCapacity: .max)
            let separator = groups.leftEnd
            let cut = separator == groups.rightStart && separator > 0 && separator < sourceWidth
                ? separator : sourceWidth / 2
            mirrorView.dockSourceRange = NSRange(location: 0, length: cut)
            rightMirror.dockSourceRange = NSRange(location: cut, length: sourceWidth - cut)
            reserve(empty, for: middleMirror, in: middlePanel)
            setDockRowAlignment(mirrorView.compactPixelWidth > 0 && rightMirror.compactPixelWidth > 0)
            panel.title = "Touch Bar Lab · 左侧"
            if placement.lifted {
                let frames = placement.splitAbove(leftWidth: width(mirrorView), rightWidth: width(rightMirror), height: height)
                setFrame(frames.left, on: panel)
                showAuxiliary(rightMirror.compactPixelWidth > 0 ? frames.right : nil, on: rightPanel)
            } else {
                setFrame(placement.side(width: width(mirrorView), height: height, left: true), on: panel)
                let rightFrame = placement.side(width: width(rightMirror), height: height, left: false)
                showAuxiliary(rightMirror.compactPixelWidth > 0 ? rightFrame : nil, on: rightPanel)
            }
            showAuxiliary(nil, on: middlePanel)
            return
        }

        let split = mirrorView.dockSplit(forLeftCapacity: capacity(placement.leftWidth),
                                         rightCapacity: capacity(placement.rightWidth))
        let (left, middle, right) = sourceRanges(split)
        // Keep the capture owner's status controls in a visible pane even
        // when there is no source content on the left of the Dock.
        let primaryIsLeft = left.length > 0
        let primaryIsMiddle = !primaryIsLeft && middle.length > 0
        mirrorView.dockSourceRange = primaryIsLeft ? left : primaryIsMiddle ? middle : right
        let middleRange = primaryIsLeft ? middle : empty
        let rightRange = primaryIsLeft || primaryIsMiddle ? right : empty
        reserve(middleRange, for: middleMirror, in: middlePanel)
        reserve(rightRange, for: rightMirror, in: rightPanel)
        setDockRowAlignment(primaryIsLeft && rightRange.length > 0 && rightMirror.compactPixelWidth > 0)

        let middleClearance = height - HoverStripView.controlsClearance + 4
        if primaryIsLeft {
            panel.title = "Touch Bar Lab · 左侧"
            setFrame(placement.side(width: width(mirrorView), height: height, left: true), on: panel)
        } else if primaryIsMiddle {
            panel.title = "Touch Bar Lab · Dock 上方"
            setFrame(placement.above(width: width(mirrorView), height: height,
                                     clearance: right.length > 0 ? middleClearance : 0), on: panel)
        } else {
            panel.title = "Touch Bar Lab · 右侧"
            setFrame(placement.side(width: width(mirrorView), height: height, left: false), on: panel)
        }

        showAuxiliary(rightRange.length > 0 && rightMirror.compactPixelWidth > 0
            ? placement.side(width: width(rightMirror), height: height, left: false) : nil, on: rightPanel)
        showAuxiliary(middleRange.length > 0 && middleMirror.compactPixelWidth > 0
            ? placement.above(width: width(middleMirror), height: height, clearance: middleClearance) : nil, on: middlePanel)
    }

    private func resizeForTouchBarContent(animated: Bool = true) {
        guard let panel, panel.isVisible, !screenIsAsleep, notchDrag == nil else { return }
        if orientation.usesDock {
            positionDockWindows()
        } else if orientation != .passport, let screen = panel.screen ?? NSScreen.main {
            let destination = windowMotion.destinationFrame(of: panel)
            let center = verticalSizeAnchor ?? CGPoint(x: destination.midX, y: destination.midY)
            let frame = fittedWindow(on: screen.visibleFrame, displayFrame: screen.frame, centeredAt: center)
            let notchRadius = currentNotch?.radius
            if orientation == .sideNotch, notchVisibility.isHidden || windowMotion.isNotchMorphing(panel) {
                presentNotchVisibility(animated: animated && (!notchVisibility.isHidden || windowMotion.isNotchMorphing(panel)))
                return
            }
            if animated {
                windowMotion.move(panel, to: frame, vertical: orientation.usesVerticalStrip, notchRadius: notchRadius)
            } else {
                windowMotion.snap(panel, to: frame, notchRadius: notchRadius)
            }
            if orientation.usesVerticalStrip { (panel.contentView as? HoverStripView)?.updateButtonPlates() }
            updateVerticalSizePreview()
        }
    }

    func windowDidMove(_ notification: Notification) { updateVerticalSizePreview() }
    func windowDidResize(_ notification: Notification) { updateVerticalSizePreview() }
    func windowDidChangeScreen(_ notification: Notification) { updateVerticalSizePreview() }

    func applicationDidChangeScreenParameters(_ notification: Notification) {
        if orientation == .sideNotch {
            notchDrag = nil
            resizeForTouchBarContent(animated: false)
        }
    }

    private func updateVerticalSizePreview() {
        guard orientation.usesVerticalStrip, verticalSizeWindow?.isVisible == true,
              let panel, let screen = panel.screen ?? NSScreen.main else { return }
        let backing = panel.frame
        let surface = panel.contentView as? HoverStripView
        let frame = surface?.motionContentRect?.offsetBy(dx: backing.minX, dy: backing.minY) ?? backing
        let notch = surface?.notch
        let clearance = notch == nil ? 0 : SideNotchHandle.bottomClearance
        let shellX = frame.minX + (notch?.edge == .left ? 0 : HoverStripView.controlsClearance)
        let shell = CGRect(x: shellX, y: frame.minY + clearance,
                           width: HoverStripView.sideShellWidth(frame.width), height: max(0, frame.height - clearance))
        var padding = verticalSizeSettings.preferences.padding
        padding.height += notch?.shoulder ?? 0
        let content = StripShell.contentRect(in: shell, padding: padding)
        let buttons = content.isEmpty ? [] : mirrorView.verticalButtonRects(for: content.size).map {
            $0.rectValue.offsetBy(dx: content.minX, dy: content.minY)
        }
        verticalSizeSettings.updatePreview(VerticalSizePreview(screen: screen.frame, strip: shell,
                                                               buttons: buttons, expanded: expanded,
                                                               notch: notch))
    }

    private func updateDockSizePreview(_ dock: DockTracker.Footprint, windows: [DockSizePreview.Window]) {
        guard dockSizeWindow?.isVisible == true else { return }
        let backingScale = max(1, dock.screen.backingScaleFactor)
        func align(_ value: CGFloat) -> CGFloat { (value * backingScale).rounded() / backingScale }
        let aligned = windows.map { window in
            let frame = window.frame
            let shell = CGRect(x: align(frame.minX), y: align(frame.minY), width: align(frame.width),
                               height: HoverStripView.horizontalShellHeight(align(frame.height)))
            let mirror = windows.count > 1 && window.role == .shortcuts ? rightMirror : mirrorView
            let content = shell.insetBy(dx: HoverStripView.totalPadding / 2, dy: HoverStripView.totalPadding / 2)
            let keys = content.width > 0 && content.height > 0
                ? mirror.dockButtonRects(for: content.size).map { $0.rectValue.offsetBy(dx: content.minX, dy: content.minY) }
                : []
            return DockSizePreview.Window(role: window.role, frame: shell, keys: keys)
        }
        dockSizeSettings.updatePreview(DockSizePreview(screen: dock.screen.frame, dock: dock.bounds,
                                                       windows: aligned))
    }

    @objc private func showSizePanel() {
        switch orientation {
        case .vertical, .sideNotch: showVerticalSizePanel()
        case .dockZones: showDockSizePanel()
        default: break
        }
    }

    private func makeSizeWindow(title: String) -> NSPanel {
        let window = NSPanel(contentRect: .zero, styleMask: [.titled, .closable, .nonactivatingPanel],
                             backing: .buffered, defer: false)
        window.title = title
        window.isFloatingPanel = true
        window.becomesKeyOnlyIfNeeded = true
        window.hidesOnDeactivate = false
        window.isReleasedWhenClosed = false
        return window
    }

    private func showVerticalSizePanel() {
        showPanel()
        if verticalSizeWindow == nil {
            let isNotch = orientation == .sideNotch
            let window = makeSizeWindow(title: isNotch ? "侧边刘海大小调节" : "竖向 Touch Bar 大小调节")
            let view = NSHostingView(rootView: VerticalSizePanel(
                settings: verticalSizeSettings,
                showsNotchRadius: isNotch,
                apply: { [weak self] value in
                    guard let self else { return }
                    let old = self.verticalSizeSettings.preferences
                    var radiusChange = old
                    radiusChange.notchRadius = value.notchRadius
                    let changesRadiusOnly = value != old && value == radiusChange
                    self.verticalSizeSettings.setPreferences(value)
                    if !changesRadiusOnly {
                        self.applyButtonMaterial()
                        self.expanded = false
                    }
                    self.resizeForTouchBarContent(animated: self.orientation == .sideNotch)
                },
                editingChanged: { [weak self] editing in
                    guard let self else { return }
                    self.verticalSizeAnchor = editing ? self.panel.map {
                        CGPoint(x: $0.frame.midX, y: $0.frame.midY)
                    } : nil
                },
                close: { [weak window] in window?.close() }))
            window.contentView = view
            window.setContentSize(view.fittingSize)
            window.center()
            verticalSizeWindow = window
        }
        if verticalSizeWindow?.isVisible == false { verticalSizeAnchor = nil }
        verticalSizeWindow?.makeKeyAndOrderFront(nil)
        updateVerticalSizePreview()
    }

    private func showDockSizePanel() {
        showPanel()
        if dockSizeWindow == nil {
            let window = makeSizeWindow(title: "Touch Bar 布局调节")
            let view = NSHostingView(rootView: DockSizePanel(
                settings: dockSizeSettings,
                apply: { [weak self] value in
                    guard let self else { return }
                    self.dockSizeSettings.setPreferences(value)
                    let spacing = self.dockSizeSettings.preferences.buttonSpacing
                    self.mirrorView.dockButtonSpacing = spacing
                    self.rightMirror.dockButtonSpacing = spacing
                    self.positionDockWindows()
                },
                close: { [weak window] in window?.close() }))
            window.contentView = view
            window.setContentSize(view.fittingSize)
            window.center()
            dockSizeWindow = window
        }
        dockSizeWindow?.orderFrontRegardless()
        lastDockLayout = nil
        positionDockWindows()
    }

    private func syncDockWindows() {
        let visible = orientation.usesDock && panel?.isVisible == true && !screenIsAsleep
        guard visible else {
            dockTimer?.invalidate()
            dockTimer = nil
            lastDockLayout = nil
            windowMotion.cancel()
            setDockRowAlignment(false)
            rightPanel?.orderOut(nil)
            middlePanel?.orderOut(nil)
            return
        }
        positionDockWindows()
        guard dockTimer == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.positionDockWindows() }
        }
        RunLoop.main.add(timer, forMode: .common)
        dockTimer = timer
    }

    private func syncHoverTimer() {
        guard windowControls == .hover || orientation == .sideNotch,
              panel?.isVisible == true, !screenIsAsleep else {
            hoverTimer?.invalidate()
            hoverTimer = nil
            return
        }
        guard hoverTimer == nil else { return }
        // One pointer sample loop also covers non-key panels that miss tracking-area events.
        let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.updateNotchVisibility()
                for window in self.stripPanels where window.isVisible {
                    if self.orientation == .sideNotch && self.notchVisibility.isHidden { continue }
                    (window.contentView as? HoverStripView)?.refreshHover()
                }
            }
        }
        timer.tolerance = 0.005
        RunLoop.main.add(timer, forMode: .common)
        hoverTimer = timer
    }

    private func updateNotchVisibility() {
        guard orientation == .sideNotch, notchAutoHideEnabled, let panel, panel.isVisible,
              let screen = panel.screen ?? NSScreen.main else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let frame = fittedWindow(on: screen.visibleFrame, displayFrame: screen.frame)
        let mouse = NSEvent.mouseLocation
        let edgeX = notchEdge == .left ? screen.frame.minX : screen.frame.maxX
        let nearEdge = screen.frame.contains(mouse) && abs(mouse.x - edgeX) <= 12 &&
            mouse.y >= frame.minY - 20 && mouse.y <= frame.maxY + 20
        let interacting = frame.contains(mouse) || mirrorView.isTouchActive || notchDrag != nil ||
            verticalSizeWindow?.isVisible == true || dashboardWindow?.isVisible == true || statusMenuOpen
        guard let action = notchVisibility.update(at: now, nearEdge: nearEdge, interacting: interacting) else { return }
        if action == .hide {
            (panel.contentView as? HoverStripView)?.notchHandle.refreshHover(at: nil)
            (panel.contentView as? HoverStripView)?.setHovered(false)
        } else {
            mirrorView.requestInteractiveRefresh()
        }
        presentNotchVisibility()
    }

    private func presentNotchEntrance() {
        guard orientation == .sideNotch else { return }
        presentNotchVisibility(animated: false, concealed: true)
        presentNotchVisibility()
    }

    private func presentNotchVisibility(animated: Bool = true, concealed: Bool? = nil) {
        guard let panel, let screen = panel.screen ?? NSScreen.main, let notch = currentNotch else { return }
        let frame = fittedWindow(on: screen.visibleFrame, displayFrame: screen.frame)
        let geometry = SideNotchMorph(expanded: frame, edge: notchEdge, radius: notch.radius,
                                      controlsClearance: HoverStripView.controlsClearance,
                                      bottomClearance: SideNotchHandle.bottomClearance)
        let hidden = concealed ?? notchVisibility.isHidden
        windowMotion.morphNotch(panel, geometry: geometry, hidden: hidden,
                               display: screen.frame, animated: animated)
        // Keep capture and USB alive, but let the desktop receive clicks while tucked away.
        panel.ignoresMouseEvents = hidden
    }

    private func beginNotchDrag(at pointerY: CGFloat) {
        guard orientation == .sideNotch, let panel, let screen = panel.screen ?? NSScreen.main else { return }
        let backing = panel.frame
        let presented = (panel.contentView as? HoverStripView)?.motionContentRect
            .map { $0.offsetBy(dx: backing.minX, dy: backing.minY) } ?? backing
        windowMotion.snap(panel, to: presented)
        notchDrag = (pointerY - presented.midY, screen)
    }

    private func moveNotchDrag(to pointerY: CGFloat) {
        guard let panel, let drag = notchDrag else { return }
        let frame = notchEdge.frame(on: drag.screen.frame, visible: drag.screen.visibleFrame.insetBy(dx: 18, dy: 16),
                                    size: panel.frame.size, centerY: pointerY - drag.pointerOffset)
        windowMotion.snap(panel, to: frame)
    }

    private func endNotchDrag() {
        guard let panel, let drag = notchDrag else { return }
        notchDrag = nil
        let available = drag.screen.visibleFrame.insetBy(dx: 18, dy: 16)
        let shellCenter = panel.frame.midY + SideNotchHandle.bottomClearance / 2
        let fraction = (shellCenter - available.minY) / max(1, available.height)
        notchVerticalPosition = min(1, max(0, fraction))
        UserDefaults.standard.set(Double(notchVerticalPosition), forKey: "sideNotchVerticalPosition")
        resizeForTouchBarContent()
    }

    private func fittedWindow(on screen: CGRect, displayFrame: CGRect? = nil, centeredAt center: CGPoint? = nil) -> CGRect {
        let available = screen.insetBy(dx: 18, dy: 16)
        if let notch = currentNotch {
            let clearance = SideNotchHandle.bottomClearance
            let ends = 2 * notch.shoulder + clearance
            let size = verticalWindowSize(fitting: CGSize(width: available.width, height: max(1, available.height - ends)))
            let notchSize = CGSize(width: size.width, height: min(available.height, size.height + ends))
            let centerY = available.minY + available.height * notchVerticalPosition - clearance / 2
            return notch.edge.frame(on: displayFrame ?? screen, visible: available, size: notchSize, centerY: centerY)
        }
        let size: CGSize
        if orientation == .vertical {
            size = verticalWindowSize(fitting: available.size)
        } else if orientation == .passport {
            let screen = HoverStripView.passportScreen
            let clearance = HoverStripView.controlsClearance
            let fit = min((available.width - clearance) / screen.width, available.height / screen.height)
            let scale = max(0.1, min(expanded ? 1.5 : 1, fit))
            size = CGSize(width: screen.width * scale + clearance, height: screen.height * scale)
        } else {
            let length = max(1, expanded ? available.width : min(HoverStripView.horizontalLength, available.width))
            let full = HoverStripView.size(forLength: length, orientation: orientation)
            let compact = HoverStripView.compactedLength(length, ratio: mirrorView.compactLengthRatio)
            size = CGSize(width: compact, height: full.height)
        }
        let origin: CGPoint
        if let center {
            origin = CGPoint(x: center.x - size.width / 2, y: center.y - size.height / 2)
        } else if orientation.hasSideControls {
            origin = CGPoint(x: available.maxX - size.width, y: available.midY - size.height / 2)
        } else {
            origin = CGPoint(x: available.midX - size.width / 2, y: screen.minY + 22)
        }
        let x = max(available.minX, min(origin.x, available.maxX - size.width))
        let y = max(available.minY, min(origin.y, available.maxY - size.height))
        return CGRect(origin: CGPoint(x: x, y: y), size: size)
    }

    private func verticalWindowSize(fitting room: CGSize) -> CGSize {
        let preferences = verticalSizeSettings.preferences
        let nominal = expanded ? room.height : min(HoverStripView.verticalLength, room.height) * preferences.percent / 100
        let referenceWidth = max(1, nominal - HoverStripView.totalPadding) * HoverStripView.verticalAspect
        let sideInsets = preferences.horizontalPadding * 2 + HoverStripView.controlsClearance
        let plateScale = preferences.buttonWidthPercent / 100
        let iconScale = preferences.iconPercent / 100
        let widthMultiplier = mirrorView.verticalWidthMultiplier
        let availableWidth = max(1, room.width - sideInsets)
        let barWidth = min(availableWidth, referenceWidth * preferences.widthPercent / 100 * widthMultiplier)
        let basePlateWidth = min(barWidth, referenceWidth * iconScale * widthMultiplier)
        let contentWidth = min(availableWidth, max(barWidth, basePlateWidth * plateScale))
        if let content = panel?.contentView as? HoverStripView {
            content.verticalPadding = preferences.padding
        }
        mirrorView.verticalStyle = DFRVerticalStyle(referenceWidth: referenceWidth, contentWidth: barWidth,
                                                    buttonScale: iconScale, buttonSpacing: preferences.buttonSpacing,
                                                    buttonPlateScale: plateScale, buttonPlateWidthLimit: contentWidth,
                                                    stylesButtonPlates: plateScale != 1 || preferences.buttonMaterial == .liquidGlass)
        let contentHeight = mirrorView.preferredVerticalHeight
        let height = contentHeight > 0 ? ceil(contentHeight + preferences.verticalPadding * 2) : nominal
        return CGSize(width: min(room.width, contentWidth + sideInsets),
                      height: min(room.height, max(76, height)))
    }

    private func installStatusMenu() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.setAccessibilityLabel("Touch Bar Lab")
        item.button?.toolTip = "Touch Bar Lab"

        let menu = NSMenu()
        menu.delegate = self
        let settings = makeMenuItem("设置…", action: #selector(showDashboard))
        settings.keyEquivalent = ","
        menu.addItem(settings)
        menu.addItem(makeMenuItem("检查更新…", action: #selector(checkForSoftwareUpdates)))
        menu.addItem(.separator())
        visibilityItem = makeMenuItem("显示 Touch Bar", action: #selector(toggleVisibility))
        moveItem = makeMenuItem("移动窗口", action: #selector(toggleMoveMode))
        if let visibilityItem { menu.addItem(visibilityItem) }
        if let moveItem { menu.addItem(moveItem) }

        orientationMenu.addItem(makeMenuItem("横向", action: #selector(changeOrientation(_:)),
                                             tag: StripOrientation.horizontal.rawValue))
        orientationMenu.addItem(makeMenuItem("竖向", action: #selector(changeOrientation(_:)),
                                             tag: StripOrientation.vertical.rawValue))
        orientationMenu.addItem(makeMenuItem("侧边刘海", action: #selector(changeOrientation(_:)),
                                             tag: StripOrientation.sideNotch.rawValue))
        orientationMenu.addItem(makeMenuItem("FoloToy 屏幕（240 × 320）", action: #selector(changeOrientation(_:)),
                                             tag: StripOrientation.passport.rawValue))
        orientationMenu.addItem(makeMenuItem("Dock 两侧", action: #selector(changeOrientation(_:)),
                                             tag: StripOrientation.dock.rawValue))
        orientationMenu.addItem(makeMenuItem("左交互 · 右快捷", action: #selector(changeOrientation(_:)),
                                             tag: StripOrientation.dockZones.rawValue))
        let layoutItem = NSMenuItem(title: "布局", action: nil, keyEquivalent: "")
        layoutItem.submenu = orientationMenu
        menu.addItem(layoutItem)
        notchEdgeMenu.addItem(makeMenuItem("贴右侧", action: #selector(changeNotchEdge(_:)),
                                           tag: SideNotchEdge.right.rawValue))
        notchEdgeMenu.addItem(makeMenuItem("贴左侧", action: #selector(changeNotchEdge(_:)),
                                           tag: SideNotchEdge.left.rawValue))
        let edge = NSMenuItem(title: "刘海位置", action: nil, keyEquivalent: "")
        edge.submenu = notchEdgeMenu
        edge.isHidden = orientation != .sideNotch
        notchEdgeItem = edge
        menu.addItem(edge)
        let size = makeMenuItem("大小调节…", action: #selector(showSizePanel))
        size.isHidden = !orientation.hasSizeSettings
        sizeItem = size
        menu.addItem(size)

        controlsMenu.addItem(makeMenuItem("悬停时显示", action: #selector(changeControls(_:)),
                                          tag: WindowControls.hover.rawValue))
        controlsMenu.addItem(makeMenuItem("始终显示", action: #selector(changeControls(_:)),
                                          tag: WindowControls.always.rawValue))
        controlsMenu.addItem(makeMenuItem("隐藏", action: #selector(changeControls(_:)),
                                          tag: WindowControls.hidden.rawValue))
        let lightsItem = NSMenuItem(title: "红黄绿按钮", action: nil, keyEquivalent: "")
        lightsItem.submenu = controlsMenu
        menu.addItem(lightsItem)

        let glassTitle: String
        if #available(macOS 26.0, *) { glassTitle = "液态玻璃（跟随系统）" } else { glassTitle = "石墨色" }
        backgroundMenu.addItem(makeMenuItem(glassTitle, action: #selector(changeBackground(_:)),
                                            tag: StripBackground.liquidGlass.rawValue))
        backgroundMenu.addItem(makeMenuItem("纯黑", action: #selector(changeBackground(_:)),
                                            tag: StripBackground.black.rawValue))
        backgroundMenu.addItem(makeMenuItem("全透明（去黑框）", action: #selector(changeBackground(_:)),
                                            tag: StripBackground.transparent.rawValue))
        let background = NSMenuItem(title: "背景", action: nil, keyEquivalent: "")
        background.submenu = backgroundMenu
        backgroundItem = background
        menu.addItem(background)

        buttonMaterialMenu.addItem(makeMenuItem(ButtonPlateMaterial.dark.title,
                                               action: #selector(changeButtonMaterial(_:))))
        if ButtonPlateMaterial.supportsGlass {
            buttonMaterialMenu.addItem(makeMenuItem(ButtonPlateMaterial.liquidGlass.title,
                                                   action: #selector(changeButtonMaterial(_:)), tag: 1))
        }
        let buttonMaterial = NSMenuItem(title: "按钮底板", action: nil, keyEquivalent: "")
        buttonMaterial.submenu = buttonMaterialMenu
        menu.addItem(buttonMaterial)

        let dockOverflow = makeMenuItem("Dock 中段上移与合并", action: #selector(toggleDockOverflowLayout))
        dockOverflowItem = dockOverflow
        menu.addItem(dockOverflow)

        let castItem = NSMenuItem(title: "USB 投送", action: nil, keyEquivalent: "")
        castItem.submenu = castMenu
        castMenu.delegate = self
        menu.addItem(castItem)

        menu.addItem(.separator())
        menu.addItem(makeMenuItem("退出 Touch Bar Lab", action: #selector(closePanel)))
        item.menu = menu
        mirrorView.menu = menu
        statusItem = item
        updateStatusIcon()
    }

    private func updateStatusIcon() {
        let orientation = self.orientation
        let notchEdge = self.notchEdge
        let image = NSImage(size: CGSize(width: 18, height: 18), flipped: false) { _ in
            let rect: CGRect
            switch orientation {
            case .horizontal: rect = CGRect(x: 1.5, y: 5.5, width: 15, height: 7)
            case .vertical: rect = CGRect(x: 5.5, y: 1.5, width: 7, height: 15)
            case .sideNotch:
                guard let context = NSGraphicsContext.current?.cgContext else { return false }
                context.setFillColor(NSColor.black.cgColor)
                let icon = SideNotchContour(edge: notchEdge, radius: 2.5)
                context.addPath(icon.path(in: CGRect(x: 5, y: 1, width: 8, height: 16)))
                context.fillPath()
                return true
            case .passport: rect = CGRect(x: 3.5, y: 1.5, width: 11, height: 15)
            case .dock, .dockZones:
                NSColor.black.setStroke()
                for (x, width) in [(1.0, 4.0), (6.5, 5.0), (13.0, 4.0)] {
                    let frame = CGRect(x: x, y: 5.5, width: width, height: 7)
                    let block = NSBezierPath(roundedRect: frame, xRadius: 1.4, yRadius: 1.4)
                    block.lineWidth = 1.15
                    block.stroke()
                }
                return true
            }
            NSColor.black.setStroke()
            let outline = NSBezierPath(roundedRect: rect, xRadius: 2, yRadius: 2)
            outline.lineWidth = 1.35
            outline.stroke()
            let marks = NSBezierPath()
            marks.lineWidth = 1.1
            for fraction in [CGFloat(1.0 / 3), CGFloat(2.0 / 3)] {
                if orientation == .horizontal {
                    let x = rect.minX + rect.width * fraction
                    marks.move(to: CGPoint(x: x, y: rect.minY + 2))
                    marks.line(to: CGPoint(x: x, y: rect.maxY - 2))
                } else {
                    let y = rect.minY + rect.height * fraction
                    marks.move(to: CGPoint(x: rect.minX + 2, y: y))
                    marks.line(to: CGPoint(x: rect.maxX - 2, y: y))
                }
            }
            marks.stroke()
            return true
        }
        image.isTemplate = true
        statusItem?.button?.image = image
    }

    private func makeMenuItem(_ title: String, action: Selector, tag: Int = 0) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.tag = tag
        return item
    }

    private func installApplicationMenu() {
        let bar = NSMenu()
        let root = NSMenuItem()
        let app = NSMenu(title: "Touch Bar Lab")
        app.addItem(makeMenuItem("关于 Touch Bar Lab", action: #selector(showAbout)))
        app.addItem(makeMenuItem("检查更新…", action: #selector(checkForSoftwareUpdates)))
        app.addItem(.separator())
        let settings = makeMenuItem("设置…", action: #selector(showDashboard))
        settings.keyEquivalent = ","
        app.addItem(settings)
        app.addItem(.separator())
        let quit = makeMenuItem("退出 Touch Bar Lab", action: #selector(closePanel))
        quit.keyEquivalent = "q"
        app.addItem(quit)
        root.submenu = app
        bar.addItem(root)
        let windowRoot = NSMenuItem(title: "窗口", action: nil, keyEquivalent: "")
        let windows = NSMenu(title: "窗口")
        let close = makeMenuItem("关闭设置窗口", action: #selector(closeDashboard))
        close.keyEquivalent = "w"
        windows.addItem(close)
        windowRoot.submenu = windows
        bar.addItem(windowRoot)
        NSApp.mainMenu = bar
    }

    @objc private func checkForSoftwareUpdates() {
        showAbout()
        SoftwareUpdate.shared.check()
    }

    @objc private func showAbout() {
        UserDefaults.standard.set(DashboardSection.about.rawValue, forKey: "dashboardSection")
        showDashboard()
    }

    @objc private func closeDashboard() { dashboardWindow?.performClose(nil) }

    @objc private func showDashboard() {
        if panel?.isVisible == true { showPanel() }
        if dashboardWindow == nil {
            let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1020, height: 740),
                                  styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
            let name = UserDefaults.standard.string(forKey: "dashboardSection") ?? DashboardSection.overview.rawValue
            let section = DashboardSection(rawValue: name) ?? .overview
            window.title = "\(section.title) · Touch Bar Lab 设置"
            window.miniwindowImage = LabBrand.icon
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.appearance = nil
            window.isOpaque = false
            window.backgroundColor = .clear
            window.contentMinSize = CGSize(width: 850, height: 620)
            window.standardWindowButton(.zoomButton)?.isEnabled = false
            window.isReleasedWhenClosed = false
            window.setFrameAutosaveName("TouchBarLabSettings")
            window.contentView = NSHostingView(rootView: SettingsDashboard(state: dashboardState) { [weak self] in
                self?.performDashboard($0)
            })
            window.center()
            dashboardWindow = window
        }
        dashboardWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        refreshDashboard(scanPorts: true)

    }

    private func refreshDashboard(scanPorts: Bool = false) {
        guard dashboardWindow?.isVisible == true, let panel,
              let screen = panel.screen ?? NSScreen.main else { return }
        var value = dashboardState.value
        value.layout = orientation
        value.background = orientation.preferredBackground
        value.material = currentButtonMaterial
        value.controls = windowControls
        value.edge = notchEdge
        value.position = Double(notchVerticalPosition)
        value.enabled = panel.isVisible
        value.autoHidden = orientation == .sideNotch && notchVisibility.isHidden
        value.autoHide = notchAutoHideEnabled
        value.overflow = dockOverflowLayout
        value.vertical = verticalSizeSettings.preferences
        value.dock = dockSizeSettings.preferences
        value.permissionGranted = !mirrorView.supportsVirtualTouchInput || CGPreflightPostEventAccess()
        switch connection {
        case .streaming: value.connection = "原生画面已连接"
        case .connecting: value.connection = "正在连接原生 Touch Bar…"
        case .idle: value.connection = "Touch Bar 已暂停"
        case .unavailable: value.connection = "原生画面暂不可用，请重新连接"
        }
        value.castActive = usbCast.isActive
        value.castStatus = usbCast.status ?? "未开始投送"
        if scanPorts { value.ports = PassportUSBCast.ports() }
        value.screen = screen.frame
        value.screenName = screen.localizedName
        let dock = dockTracker.footprint()
        value.dockFrame = dock?.screen == screen ? dock?.bounds ?? .zero : .zero
        let windows = orientation.usesDock ? stripPanels.filter { $0.isVisible } : [panel]
        value.windows = windows.map { window in
            let surface = window.contentView as? HoverStripView
            let backing = window.frame
            var frame = surface?.motionContentRect?.offsetBy(dx: backing.minX, dy: backing.minY) ?? backing
            if orientation == .sideNotch {
                frame = fittedWindow(on: screen.visibleFrame, displayFrame: screen.frame)
            }
            if orientation.hasSideControls {
                let clearance = orientation == .sideNotch ? SideNotchHandle.bottomClearance : 0
                return CGRect(x: frame.minX + (orientation == .sideNotch && notchEdge == .left ? 0 : HoverStripView.controlsClearance),
                              y: frame.minY + clearance, width: HoverStripView.sideShellWidth(frame.width),
                              height: max(0, frame.height - clearance))
            }
            return CGRect(x: frame.minX, y: frame.minY, width: frame.width,
                          height: HoverStripView.horizontalShellHeight(frame.height))
        }
        dashboardState.update(value)
    }

    private func performDashboard(_ action: DashboardAction) {
        // Reuse the same setters and preferences as the existing menu and size panels.
        func tagged(_ tag: Int) -> NSMenuItem { let item = NSMenuItem(); item.tag = tag; return item }
        var scanPorts = false
        switch action {
        case .layout(let next): selectLayout(next)
        case .background(let next): changeBackground(tagged(next.rawValue))
        case .material(let next): changeButtonMaterial(tagged(next == .liquidGlass ? 1 : 0))
        case .controls(let next): setControls(next)
        case .edge(let next): changeNotchEdge(tagged(next.rawValue))
        case .position(let next):
            guard next.isFinite else { return }
            showPanel()
            notchVerticalPosition = min(1, max(0, next))
            UserDefaults.standard.set(Double(notchVerticalPosition), forKey: "sideNotchVerticalPosition")
            resizeForTouchBarContent()
        case .visible(let enabled): if enabled { showPanel() } else { hidePanel() }
        case .autoHide(let enabled):
            notchAutoHideEnabled = enabled
            UserDefaults.standard.set(enabled, forKey: "sideNotchAutoHideEnabled")
            if !enabled, orientation == .sideNotch { showPanel() }
        case .overflow(let enabled):
            if dockOverflowLayout != enabled { toggleDockOverflowLayout(NSMenuItem()) }
        case .vertical(let next):
            showPanel()
            verticalSizeSettings.setPreferences(next)
            expanded = false
            applyButtonMaterial()
            resizeForTouchBarContent(animated: orientation == .sideNotch)
        case .dock(let next):
            showPanel()
            dockSizeSettings.setPreferences(next)
            let spacing = dockSizeSettings.preferences.buttonSpacing
            mirrorView.dockButtonSpacing = spacing
            rightMirror.dockButtonSpacing = spacing
            positionDockWindows()
        case .previewMotion:
            showPanel()
            presentNotchEntrance()
        case .toggleSize: showPanel(); toggleSize()
        case .reconnect:
            showPanel()
            retriesRemaining = 1
            connect()
        case .permission:
            if !CGRequestPostEventAccess(),
               let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                NSWorkspace.shared.open(url)
            }
        case .refreshPorts: scanPorts = true
        case .cast(let path):
            let item = NSMenuItem()
            item.representedObject = path
            startCast(item)
        case .stopCast: stopCast()
        case .section(let title):
            dashboardWindow?.title = "\(title) · Touch Bar Lab 设置"
            scanPorts = title == DashboardSection.devices.title
        }
        refreshDashboard(scanPorts: scanPorts)
    }

    func menuWillOpen(_ menu: NSMenu) { statusMenuOpen = true }
    func menuDidClose(_ menu: NSMenu) { statusMenuOpen = false }

    func menuNeedsUpdate(_ menu: NSMenu) {
        if menu === castMenu {
            updateCastMenu()
            return
        }
        let shown = panel?.isVisible == true && !(orientation == .sideNotch && notchVisibility.isHidden)
        visibilityItem?.title = shown ? "隐藏 Touch Bar" : "显示 Touch Bar"
        moveItem?.title = orientation.isEdgeAttached ? "切换为浮动窗口" : "移动窗口"
        moveItem?.toolTip = orientation.usesDock ? "解除 Dock 跟随"
            : orientation == .sideNotch ? "切换为可拖动的竖向窗口"
            : "显示控制栏后拖动把手，也可按住 Option 拖动 Touch Bar"
        moveItem?.state = !orientation.isEdgeAttached && windowControls == .always ? .on : .off
        for item in orientationMenu.items { item.state = item.tag == orientation.rawValue ? .on : .off }
        notchEdgeItem?.isHidden = orientation != .sideNotch
        for item in notchEdgeMenu.items { item.state = item.tag == notchEdge.rawValue ? .on : .off }
        for item in controlsMenu.items { item.state = item.tag == windowControls.rawValue ? .on : .off }
        backgroundItem?.isHidden = orientation.backgroundKey == nil
        sizeItem?.isHidden = !orientation.hasSizeSettings
        dockOverflowItem?.isHidden = orientation != .dock
        dockOverflowItem?.state = dockOverflowLayout ? .on : .off
        let background = orientation.preferredBackground
        for item in backgroundMenu.items { item.state = item.tag == background.rawValue ? .on : .off }
        let usesGlass = currentButtonMaterial == .liquidGlass
        for item in buttonMaterialMenu.items { item.state = (item.tag == 1) == usesGlass ? .on : .off }
    }

    @objc private func changeButtonMaterial(_ item: NSMenuItem) {
        let material: ButtonPlateMaterial = item.tag == 1 ? .liquidGlass : .dark
        if orientation.usesVerticalStrip {
            var preferences = verticalSizeSettings.preferences
            preferences.buttonMaterial = material
            verticalSizeSettings.setPreferences(preferences)
        } else {
            UserDefaults.standard.set(material.rawValue, forKey: orientation.buttonMaterialKey)
        }
        applyButtonMaterial()
        if orientation.usesVerticalStrip { resizeForTouchBarContent(animated: false) }
    }

    @objc private func changeBackground(_ item: NSMenuItem) {
        guard let key = orientation.backgroundKey, let choice = StripBackground(rawValue: item.tag) else { return }
        UserDefaults.standard.set(choice.rawValue, forKey: key)
        applyBackground(choice)
    }

    @objc private func toggleDockOverflowLayout(_ item: NSMenuItem) {
        dockOverflowLayout.toggle()
        UserDefaults.standard.set(dockOverflowLayout, forKey: "dockOverflowLayout")
        item.state = dockOverflowLayout ? .on : .off
        resizeForTouchBarContent()
    }

    private func updateCastMenu() {
        castMenu.removeAllItems()
        if let status = usbCast.status {
            castMenu.addItem(NSMenuItem(title: status, action: nil, keyEquivalent: ""))
        }
        if usbCast.isActive {
            castMenu.addItem(makeMenuItem("停止投送", action: #selector(stopCast)))
            return
        }
        let ports = PassportUSBCast.ports()
        if ports.isEmpty {
            castMenu.addItem(NSMenuItem(title: "未检测到 USB 投送设备", action: nil, keyEquivalent: ""))
        }
        for path in ports {
            let title = "开始投送 · " + URL(fileURLWithPath: path).lastPathComponent
            let item = makeMenuItem(title, action: #selector(startCast(_:)))
            item.representedObject = path
            castMenu.addItem(item)
        }
    }

    @objc private func startCast(_ item: NSMenuItem) {
        guard let path = item.representedObject as? String,
              PassportUSBCast.ports().contains(path) else { return }
        showPanel()
        usbCast.start(port: path, colorFrame: { [weak self] in self?.mirrorView.passportColorCastFrame() },
                      wideFrame: { [weak self] in self?.mirrorView.passportWideCastSnapshot() },
                      wideTouch: { [weak self] phase, point, frame in
                          self?.mirrorView.postWideTouch(phase, at: point, frame: frame)
                      }) {
            [weak self] in self?.mirrorView.passportCastFrame()
        }
    }

    @objc private func stopCast() { usbCast.stop() }

    @objc private func toggleVisibility() {
        if orientation == .sideNotch && notchVisibility.isHidden { showPanel() }
        else if panel?.isVisible == true { hidePanel() }
        else { showPanel() }
    }

    @objc private func toggleMoveMode() {
        if orientation.isEdgeAttached {
            selectLayout(orientation == .sideNotch ? .vertical : .horizontal)
            setControls(.always)
            return
        }
        if windowControls == .always, panel?.isVisible == true {
            setControls(.hover)
        } else {
            setControls(.always)
            showPanel()
        }
    }

    @objc private func changeControls(_ item: NSMenuItem) {
        guard let mode = WindowControls(rawValue: item.tag) else { return }
        setControls(mode)
    }

    private func setControls(_ mode: WindowControls) {
        windowControls = mode
        for window in stripPanels { (window.contentView as? HoverStripView)?.windowControls = mode }
        syncHoverTimer()
        UserDefaults.standard.set(mode.rawValue, forKey: "windowControls")
    }

    @objc private func changeOrientation(_ item: NSMenuItem) {
        if let next = StripOrientation(rawValue: item.tag) { selectLayout(next) }
    }

    @objc private func changeNotchEdge(_ item: NSMenuItem) {
        guard let edge = SideNotchEdge(rawValue: item.tag), edge != notchEdge else { return }
        notchEdge = edge
        UserDefaults.standard.set(edge.rawValue, forKey: "sideNotchEdge")
        (panel?.contentView as? HoverStripView)?.notch = currentNotch
        updateStatusIcon()
        resizeForTouchBarContent(animated: false)
    }

    private func selectLayout(_ next: StripOrientation) {
        guard next != orientation else { return }
        notchDrag = nil
        if next != .dockZones { dockSizeWindow?.orderOut(nil) }
        if !next.usesVerticalStrip {
            verticalSizeAnchor = nil
            verticalSizeWindow?.orderOut(nil)
        }
        if orientation == .sideNotch || next == .sideNotch {
            verticalSizeWindow?.close()
            verticalSizeWindow = nil
            verticalSizeAnchor = nil
        }
        orientation = next
        expanded = false
        UserDefaults.standard.set(next.rawValue, forKey: "stripOrientation")
        applyLayout()
        statusButton.imagePosition = next.usesVerticalStrip ? .imageOnly : .noImage
        updateStatusIcon()
        showPanel()
        presentNotchEntrance()
        syncDockWindows()
        syncHoverTimer()
    }

    private func windowButton(title: String, tint: NSColor, action: Selector) -> NSButton {
        let size = NSSize(width: 14, height: 14)
        let indicator = NSImage(size: size, flipped: false) { rect in
            tint.setFill()
            NSBezierPath(ovalIn: rect.insetBy(dx: 1, dy: 1)).fill()
            return true
        }
        let button = NSButton(image: indicator, target: self, action: action)
        button.isBordered = false
        button.setAccessibilityLabel(title)
        button.toolTip = title
        return button
    }

    @objc private func closePanel() { NSApp.terminate(nil) }

    @objc private func hidePanel() {
        guard let panel else { return }
        notchDrag = nil
        (panel.contentView as? HoverStripView)?.notchHandle.refreshHover(at: nil)
        dockSizeWindow?.orderOut(nil)
        verticalSizeAnchor = nil
        verticalSizeWindow?.orderOut(nil)
        usbCast.stop()
        panel.orderOut(nil)
        syncDockWindows()
        syncHoverTimer()
        for window in stripPanels { (window.contentView as? HoverStripView)?.setHovered(false) }
        stopMirror()
    }

    @objc private func toggleSize() {
        if orientation.usesDock {
            selectLayout(.horizontal)
            return
        }
        guard let panel, let screen = panel.screen ?? NSScreen.main else { return }
        expanded.toggle()
        let destination = windowMotion.destinationFrame(of: panel)
        let center = CGPoint(x: destination.midX, y: destination.midY)
        windowMotion.move(panel, to: fittedWindow(on: screen.visibleFrame, displayFrame: screen.frame, centeredAt: center),
                          vertical: orientation.usesVerticalStrip, notchRadius: currentNotch?.radius)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showPanel()
        showDashboard()
        return false
    }

    private func showPanel() {
        if orientation == .sideNotch {
            let wasHidden = notchVisibility.isHidden
            notchVisibility.reset(at: ProcessInfo.processInfo.systemUptime)
            if wasHidden { presentNotchVisibility() }
        }
        if let panel, !panel.isVisible {
            panel.orderFrontRegardless()
            syncDockWindows()
            syncHoverTimer()
            retriesRemaining = 1
            connect()
        }
    }

    private func connect() {
        pendingConnection?.cancel()
        pendingConnection = nil
        guard panel?.isVisible == true, !screenIsAsleep else { return }
        connection = .connecting
        showStatus("正在连接 Touch Bar…", enabled: false)
        mirrorView.start { [weak self] message, ready in
            guard let self else { return }
            if ready {
                connection = .streaming
                retriesRemaining = 1
                refreshPermissionButton()
            } else if message.hasPrefix("正在") {
                return
            } else if retriesRemaining > 0 {
                retriesRemaining -= 1
                connection = .connecting
                showStatus("正在重连 Touch Bar…", enabled: false)
                scheduleConnection()
            } else {
                connection = .unavailable
                showStatus("重新连接 Touch Bar", enabled: true)
                statusButton.toolTip = message
            }
        }
    }

    private func scheduleConnection() {
        pendingConnection?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.connect() }
        pendingConnection = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    private func stopMirror() {
        pendingConnection?.cancel()
        pendingConnection = nil
        connection = .idle
        mirrorView.stop()
        (panel?.contentView as? HoverStripView)?.updateButtonPlates()
    }

    private func observeDisplayPower() {
        let workspace = NSWorkspace.shared
        let center = workspace.notificationCenter
        workspaceObservers = [
            center.addObserver(forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil,
                               queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    for window in self?.stripPanels ?? [] {
                        (window.contentView as? HoverStripView)?.updateBackground()
                    }
                }
            },
            center.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: workspace,
                               queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.displayPowerChanged(asleep: true) }
            },
            center.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: workspace,
                               queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.displayPowerChanged(asleep: false) }
            },
            center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil,
                               queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.mirrorView.requestInteractiveRefresh() }
            },
        ]
    }

    private func displayPowerChanged(asleep: Bool) {
        screenIsAsleep = asleep
        if !asleep, orientation == .sideNotch {
            notchVisibility.reset(at: ProcessInfo.processInfo.systemUptime)
            presentNotchVisibility(animated: false)
        }
        syncDockWindows()
        syncHoverTimer()
        if asleep {
            panel?.releaseGlassAppearance()
            usbCast.stop()
        } else {
            refreshVisibleGlass()
        }
        stopMirror()
        guard panel?.isVisible == true else { return }
        if asleep {
            showStatus("等待屏幕唤醒…", enabled: false)
        } else {
            retriesRemaining = 1
            showStatus("正在重连 Touch Bar…", enabled: false)
            scheduleConnection()
        }
    }

    private func showStatus(_ title: String, enabled: Bool) {
        statusButton.title = title
        statusButton.image = NSImage(systemSymbolName: title == "启用点击" ? "hand.tap" : "arrow.clockwise",
                                     accessibilityDescription: title)
        statusButton.imagePosition = orientation.usesVerticalStrip ? .imageOnly : .noImage
        statusButton.setAccessibilityLabel(title)
        statusButton.isEnabled = enabled
        statusButton.isHidden = false
        statusButton.toolTip = title
    }

    private func refreshPermissionButton() {
        guard connection == .streaming else { return }
        if mirrorView.supportsVirtualTouchInput && !CGPreflightPostEventAccess() {
            showStatus("启用点击", enabled: true)
        } else {
            statusButton.isHidden = true
        }
    }

    @objc private func handleStatusButton() {
        switch connection {
        case .streaming:
            guard mirrorView.supportsVirtualTouchInput, !CGRequestPostEventAccess() else {
                refreshPermissionButton()
                return
            }
            if let settings = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                NSWorkspace.shared.open(settings)
            }
        case .unavailable:
            retriesRemaining = 1
            connect()
        case .idle, .connecting:
            break
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        SoftwareUpdate.shared.stop()
        if let statusItem { NSStatusBar.system.removeStatusItem(statusItem) }
        permissionTimer?.invalidate()
        dockTimer?.invalidate()
        hoverTimer?.invalidate()
        windowMotion.cancel()
        for window in stripPanels { window.releaseGlassAppearance() }
        usbCast.stop()
        let center = NSWorkspace.shared.notificationCenter
        workspaceObservers.forEach { center.removeObserver($0) }
        pendingConnection?.cancel()
        mirrorView.shutdown()
    }
}

MainActor.assumeIsolated {
    // Opt in before NSApplication initialization so minimized narrow panels use
    // the brand icon instead of an unreadable sliver of their window contents.
    UserDefaults.standard.register(defaults: ["AppleDockIconEnabled": true])
    let application = NSApplication.shared
    let delegate = LabDelegate()
    application.setActivationPolicy(.regular)
    application.delegate = delegate
    withExtendedLifetime(delegate) { application.run() }
}
