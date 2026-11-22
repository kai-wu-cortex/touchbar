import AppKit
import CoreGraphics
import SwiftUI

enum StripOrientation: Int {
    case horizontal, vertical, passport, dock

    var hasSideControls: Bool { self == .vertical || self == .passport }

    var presentation: DFRMirrorPresentation {
        switch self {
        case .horizontal: .horizontal
        case .vertical: .vertical
        case .passport: .passport
        case .dock: .dockLeft
        }
    }
}

enum DockBackground: Int {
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

@available(macOS 26.0, *)
private struct DockNotchGlass: View {
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        Color.clear
            .glassEffect(.clear, in: shape)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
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
    private let padding: CGFloat

    init(strip: DFRMirrorView, padding: CGFloat) {
        self.strip = strip
        self.padding = padding
        super.init(frame: .zero)
        addSubview(strip)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        layer?.cornerRadius = 14
        layer?.cornerCurve = .continuous
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        strip.frame = bounds.insetBy(dx: min(padding, bounds.width / 2),
                                     dy: min(padding, bounds.height / 2))
    }
}

final class HoverStripView: NSView {
    private static let toolbarThickness: CGFloat = 28
    private static let toolbarBackground = NSColor(white: 0.14, alpha: 1).cgColor
    private static let toolbarGap: CGFloat = 4
    private static let padding: CGFloat = 8
    private static let barAspect: CGFloat = 60.0 / 2170
    static let controlsClearance = toolbarThickness + toolbarGap
    static let horizontalLength: CGFloat = 1085 + 2 * padding
    static let verticalLength: CGFloat = 880
    static let passportScreen = CGSize(width: 240, height: 320)

    private let strip: DFRMirrorView
    private let buttons: [NSButton]
    private let stripShell: StripShell
    private var nativeGlass: NSView?
    private let toolbar = WindowDragBar()
    private var hoverTimer: Timer?
    private var hovered = false
    private var controlsVisible = false
    var orientation = StripOrientation.horizontal {
        didSet {
            strip.presentation = orientation.presentation
            toolbar.orientation = orientation
            updateBackground()
            needsLayout = true
        }
    }
    var dockBackground = DockBackground.liquidGlass {
        didSet { updateBackground() }
    }
    var windowControls = WindowControls.hover {
        didSet { updateControlsVisibility() }
    }

    init(strip: DFRMirrorView, buttons: [NSButton]) {
        self.strip = strip
        self.buttons = buttons
        self.stripShell = StripShell(strip: strip, padding: Self.padding)
        super.init(frame: .zero)
        addSubview(stripShell)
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
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    static func size(forLength length: CGFloat, orientation: StripOrientation) -> CGSize {
        let aspect = orientation == .dock ? barAspect * 2 : barAspect
        let thickness = max(0, length - 2 * padding) * aspect + 2 * padding + controlsClearance
        return orientation == .vertical ? CGSize(width: thickness, height: length)
                                        : CGSize(width: length, height: thickness)
    }

    static func compactedLength(_ length: CGFloat, ratio: CGFloat) -> CGFloat {
        let content = max(0, length - 2 * padding)
        // Keep room for the existing window controls when only one key is visible.
        return min(length, max(76, ceil(content * ratio + 2 * padding)))
    }

    func updateBackground() {
        let background = orientation == .dock ? dockBackground : .black
        let glassEnabled = background == .liquidGlass && !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if #available(macOS 26.0, *), glassEnabled {
            if nativeGlass == nil {
                let host = NSHostingView(rootView: DockNotchGlass())
                host.safeAreaRegions = []
                host.frame = stripShell.bounds
                host.autoresizingMask = [.width, .height]
                stripShell.addSubview(host, positioned: .below, relativeTo: strip)
                nativeGlass = host
            }
            nativeGlass?.isHidden = false
            stripShell.layer?.backgroundColor = NSColor.clear.cgColor
        } else {
            nativeGlass?.isHidden = true
            let color: NSColor
            switch background {
            case .liquidGlass: color = NSColor(srgbRed: 0.16, green: 0.18, blue: 0.21, alpha: 1)
            case .black: color = .black
            case .transparent: color = .clear
            }
            stripShell.layer?.backgroundColor = color.cgColor
        }
        toolbar.layer?.backgroundColor = background == .transparent ? NSColor.clear.cgColor : Self.toolbarBackground
        strip.removesBlackBackground = background != .black
        refreshGlassAppearance()
        CATransaction.commit()
        needsLayout = true
    }

    func refreshGlassAppearance() {
        let showingGlass = nativeGlass?.isHidden == false
        if let glass = nativeGlass, showingGlass {
            glass.wantsLayer = true
            glass.layer?.isOpaque = false
            glass.layer?.masksToBounds = false
            glass.layer?.backgroundColor = NSColor.clear.cgColor
        }
        (window as? LabPanel)?.usesActiveGlass = showingGlass
    }

    override func layout() {
        super.layout()
        let offset = Self.controlsClearance
        if orientation.hasSideControls {
            stripShell.frame = CGRect(x: offset, y: 0, width: max(0, bounds.width - offset), height: bounds.height)
            toolbar.frame = CGRect(x: 0, y: max(0, bounds.height - 96), width: Self.toolbarThickness, height: 96)
        } else {
            let shellHeight = max(0, bounds.height - offset)
            stripShell.frame = CGRect(x: 0, y: 0, width: bounds.width, height: shellHeight)
            toolbar.frame = CGRect(x: 0, y: shellHeight + Self.toolbarGap,
                                   width: bounds.width, height: Self.toolbarThickness)
        }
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
        hoverTimer?.invalidate()
        hoverTimer = nil
        guard window != nil else { return }
        refreshGlassAppearance()
        // A non-key, transparent panel can miss tracking-area enter events.
        // Sample the pointer position without installing a global event monitor.
        let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshHover() }
        }
        RunLoop.main.add(timer, forMode: .common)
        hoverTimer = timer
    }

    private func refreshHover() {
        guard windowControls == .hover, let window, window.isVisible else { return }
        let mouse = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        var controlsRegion = toolbar.frame
        controlsRegion.size.width += Self.toolbarGap
        let overControls = hovered && (orientation.hasSideControls ? controlsRegion : bounds).contains(mouse)
        let shellRect = convert(stripShell.bounds, from: stripShell)
        setHovered(toolbar.isDragging || shellRect.contains(mouse) || overControls)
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
final class LabDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private enum Connection {
        case idle, connecting, streaming, unavailable
    }

    private let mirrorView = DFRMirrorView(frame: .zero)
    private let rightMirror = DFRMirrorView(frame: .zero)
    private let dockTracker = DockTracker()
    private var dockTimer: Timer?
    private let statusButton = NSButton()
    private let orientationMenu = NSMenu()
    private let controlsMenu = NSMenu()
    private let backgroundMenu = NSMenu()
    private var backgroundItem: NSMenuItem?
    private let castMenu = NSMenu()
    private let usbCast = PassportUSBCast()
    private var panel: LabPanel?
    private var rightPanel: LabPanel?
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
    private var dockBackground = DockBackground(rawValue: UserDefaults.standard.integer(forKey: "dockBackground")) ?? .liquidGlass
    private var windowControls = WindowControls(rawValue: UserDefaults.standard.integer(forKey: "windowControls")) ?? .hover

    func applicationDidFinishLaunching(_ notification: Notification) {
        let screen = NSScreen.main?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1200, height: 800)
        let window = makePanel(for: mirrorView, title: "Touch Bar Lab", frame: fittedWindow(on: screen))

        mirrorView.setAccessibilityLabel("系统 Touch Bar")
        mirrorView.compactLayoutChanged = { [weak self] in self?.resizeForTouchBarContent() }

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
        installStatusMenu()
        applyLayout()
        window.orderFrontRegardless()
        syncDockWindows()
        observeDisplayPower()
        connect()
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refreshPermissionButton()
                self?.refreshVisibleGlass()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        permissionTimer = timer
    }

    private func makePanel(for strip: DFRMirrorView, title: String, frame: CGRect) -> LabPanel {
        let window = LabPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                              backing: .buffered, defer: false)
        window.title = title
        window.isFloatingPanel = true
        window.becomesKeyOnlyIfNeeded = true
        window.hidesOnDeactivate = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.isMovable = orientation != .dock
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.appearance = orientation == .dock ? nil : NSAppearance(named: .darkAqua)
        let buttons = [
            windowButton(title: "关闭窗口", tint: .systemRed, action: #selector(closePanel)),
            windowButton(title: "隐藏窗口", tint: .systemYellow, action: #selector(hidePanel)),
            windowButton(title: orientation == .dock ? "切换为浮动窗口" : "切换窗口大小",
                         tint: .systemGreen, action: #selector(toggleSize)),
        ]
        let content = HoverStripView(strip: strip, buttons: buttons)
        content.dockBackground = dockBackground
        content.orientation = orientation
        content.windowControls = windowControls
        window.contentView = content
        return window
    }

    private func applyLayout() {
        guard let panel else { return }
        let docking = orientation == .dock
        panel.isMovable = !docking
        panel.appearance = docking ? nil : NSAppearance(named: .darkAqua)
        (panel.contentView as? HoverStripView)?.orientation = orientation
        panel.title = docking ? "Touch Bar Lab · 左侧" : "Touch Bar Lab"
        mirrorView.setAccessibilityLabel(docking ? "系统 Touch Bar 左半" : "系统 Touch Bar")
        if docking {
            if rightPanel == nil {
                rightPanel = makePanel(for: rightMirror, title: "Touch Bar Lab · 右侧", frame: panel.frame)
                rightMirror.setAccessibilityLabel("系统 Touch Bar 右半")
                rightMirror.menu = statusItem?.menu
            }
            mirrorView.setDockPartner(rightMirror)
            positionDockWindows()
        } else {
            dockTimer?.invalidate()
            dockTimer = nil
            mirrorView.setDockPartner(nil)
            rightPanel?.orderOut(nil)
            panel.alphaValue = 1
            panel.ignoresMouseEvents = false
            if let screen = panel.screen ?? NSScreen.main {
                panel.setFrame(fittedWindow(on: screen.visibleFrame), display: true)
            }
        }
    }

    private func refreshVisibleGlass() {
        guard !screenIsAsleep, orientation == .dock else { return }
        for window in [panel, rightPanel].compactMap({ $0 }) where window.isVisible {
            (window.contentView as? HoverStripView)?.refreshGlassAppearance()
        }
    }

    private func positionDockWindows() {
        guard !mirrorView.isTouchActive, !rightMirror.isTouchActive,
              let panel, let rightPanel, let dock = dockTracker.footprint() else { return }
        let frames = DockPlacement.fit(screen: dock.screen.frame, dock: dock.bounds,
                                       limit: HoverStripView.horizontalLength / 2) { width in
            HoverStripView.size(forLength: width, orientation: .dock).height
        }
        func apply(_ original: CGRect, to window: LabPanel, ratio: CGFloat, left: Bool) {
            let width = HoverStripView.compactedLength(original.width, ratio: ratio)
            let frame = CGRect(x: left ? original.maxX - width : original.minX, y: original.minY,
                               width: width, height: original.height)
            if window.frame != frame { window.setFrame(frame, display: true) }
            let empty = ratio == 0
            window.alphaValue = empty ? 0 : 1
            window.ignoresMouseEvents = empty
        }
        apply(frames.left, to: panel, ratio: mirrorView.compactLengthRatio, left: true)
        apply(frames.right, to: rightPanel, ratio: rightMirror.compactLengthRatio, left: false)
    }

    private func resizeForTouchBarContent() {
        guard let panel, panel.isVisible, !screenIsAsleep else { return }
        if orientation == .dock {
            positionDockWindows()
        } else if orientation != .passport, let screen = panel.screen ?? NSScreen.main {
            let center = CGPoint(x: panel.frame.midX, y: panel.frame.midY)
            let frame = fittedWindow(on: screen.visibleFrame, centeredAt: center)
            if panel.frame != frame { panel.setFrame(frame, display: true) }
        }
    }

    private func syncDockWindows() {
        let visible = orientation == .dock && panel?.isVisible == true && !screenIsAsleep
        guard visible else {
            dockTimer?.invalidate()
            dockTimer = nil
            rightPanel?.orderOut(nil)
            return
        }
        positionDockWindows()
        if rightPanel?.isVisible == false { rightPanel?.orderFrontRegardless() }
        guard dockTimer == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 20, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.positionDockWindows() }
        }
        RunLoop.main.add(timer, forMode: .common)
        dockTimer = timer
    }

    private func fittedWindow(on screen: CGRect, centeredAt center: CGPoint? = nil) -> CGRect {
        let available = screen.insetBy(dx: 18, dy: 16)
        let vertical = orientation == .vertical
        let availableLength = vertical ? available.height : available.width
        let compactLength = vertical ? HoverStripView.verticalLength : HoverStripView.horizontalLength
        let length = max(1, expanded ? availableLength : min(compactLength, availableLength))
        let size: CGSize
        if orientation == .passport {
            let screen = HoverStripView.passportScreen
            let clearance = HoverStripView.controlsClearance
            let fit = min((available.width - clearance) / screen.width, available.height / screen.height)
            let scale = max(0.1, min(expanded ? 1.5 : 1, fit))
            size = CGSize(width: screen.width * scale + clearance, height: screen.height * scale)
        } else {
            let full = HoverStripView.size(forLength: length, orientation: orientation)
            let compact = HoverStripView.compactedLength(length, ratio: mirrorView.compactLengthRatio)
            size = vertical ? CGSize(width: full.width, height: compact) : CGSize(width: compact, height: full.height)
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

    private func installStatusMenu() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.setAccessibilityLabel("Touch Bar Lab")
        item.button?.toolTip = "Touch Bar Lab"

        let menu = NSMenu()
        menu.delegate = self
        visibilityItem = makeMenuItem("显示 Touch Bar", action: #selector(toggleVisibility))
        moveItem = makeMenuItem("移动窗口", action: #selector(toggleMoveMode))
        if let visibilityItem { menu.addItem(visibilityItem) }
        if let moveItem { menu.addItem(moveItem) }

        orientationMenu.addItem(makeMenuItem("横向", action: #selector(changeOrientation(_:)),
                                             tag: StripOrientation.horizontal.rawValue))
        orientationMenu.addItem(makeMenuItem("竖向（旋转 90°）", action: #selector(changeOrientation(_:)),
                                             tag: StripOrientation.vertical.rawValue))
        orientationMenu.addItem(makeMenuItem("FoloToy 屏幕（240 × 320）", action: #selector(changeOrientation(_:)),
                                             tag: StripOrientation.passport.rawValue))
        orientationMenu.addItem(makeMenuItem("Dock 两侧", action: #selector(changeOrientation(_:)),
                                             tag: StripOrientation.dock.rawValue))
        let layoutItem = NSMenuItem(title: "布局", action: nil, keyEquivalent: "")
        layoutItem.submenu = orientationMenu
        menu.addItem(layoutItem)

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
        backgroundMenu.addItem(makeMenuItem(glassTitle, action: #selector(changeDockBackground(_:)),
                                            tag: DockBackground.liquidGlass.rawValue))
        backgroundMenu.addItem(makeMenuItem("纯黑", action: #selector(changeDockBackground(_:)),
                                            tag: DockBackground.black.rawValue))
        backgroundMenu.addItem(makeMenuItem("全透明", action: #selector(changeDockBackground(_:)),
                                            tag: DockBackground.transparent.rawValue))
        let background = NSMenuItem(title: "Dock 背景", action: nil, keyEquivalent: "")
        background.submenu = backgroundMenu
        backgroundItem = background
        menu.addItem(background)

        let castItem = NSMenuItem(title: "投送到 FoloToy", action: nil, keyEquivalent: "")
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
        let image = NSImage(size: CGSize(width: 18, height: 18), flipped: false) { _ in
            let rect: CGRect
            switch orientation {
            case .horizontal: rect = CGRect(x: 1.5, y: 5.5, width: 15, height: 7)
            case .vertical: rect = CGRect(x: 5.5, y: 1.5, width: 7, height: 15)
            case .passport: rect = CGRect(x: 3.5, y: 1.5, width: 11, height: 15)
            case .dock:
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

    func menuNeedsUpdate(_ menu: NSMenu) {
        if menu === castMenu {
            updateCastMenu()
            return
        }
        visibilityItem?.title = panel?.isVisible == true ? "隐藏 Touch Bar" : "显示 Touch Bar"
        moveItem?.title = orientation == .dock ? "切换为浮动窗口" : "移动窗口"
        moveItem?.toolTip = orientation == .dock ? "解除 Dock 跟随"
            : "显示控制栏后拖动把手，也可按住 Option 拖动 Touch Bar"
        moveItem?.state = orientation != .dock && windowControls == .always ? .on : .off
        for item in orientationMenu.items { item.state = item.tag == orientation.rawValue ? .on : .off }
        for item in controlsMenu.items { item.state = item.tag == windowControls.rawValue ? .on : .off }
        backgroundItem?.isHidden = orientation != .dock
        for item in backgroundMenu.items { item.state = item.tag == dockBackground.rawValue ? .on : .off }
    }

    @objc private func changeDockBackground(_ item: NSMenuItem) {
        guard let choice = DockBackground(rawValue: item.tag) else { return }
        dockBackground = choice
        UserDefaults.standard.set(choice.rawValue, forKey: "dockBackground")
        (panel?.contentView as? HoverStripView)?.dockBackground = choice
        (rightPanel?.contentView as? HoverStripView)?.dockBackground = choice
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
            castMenu.addItem(NSMenuItem(title: "未检测到 USB Passport", action: nil, keyEquivalent: ""))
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
        usbCast.start(port: path, colorFrame: { [weak self] in self?.mirrorView.passportColorCastFrame() }) {
            [weak self] in self?.mirrorView.passportCastFrame()
        }
    }

    @objc private func stopCast() { usbCast.stop() }

    @objc private func toggleVisibility() {
        if panel?.isVisible == true { hidePanel() } else { showPanel() }
    }

    @objc private func toggleMoveMode() {
        if orientation == .dock {
            selectLayout(.horizontal)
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
        (panel?.contentView as? HoverStripView)?.windowControls = mode
        (rightPanel?.contentView as? HoverStripView)?.windowControls = mode
        UserDefaults.standard.set(mode.rawValue, forKey: "windowControls")
    }

    @objc private func changeOrientation(_ item: NSMenuItem) {
        if let next = StripOrientation(rawValue: item.tag) { selectLayout(next) }
    }

    private func selectLayout(_ next: StripOrientation) {
        guard next != orientation else { return }
        orientation = next
        expanded = false
        UserDefaults.standard.set(next.rawValue, forKey: "stripOrientation")
        applyLayout()
        statusButton.imagePosition = next == .vertical ? .imageOnly : .noImage
        updateStatusIcon()
        showPanel()
        syncDockWindows()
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
        usbCast.stop()
        panel.orderOut(nil)
        syncDockWindows()
        (rightPanel?.contentView as? HoverStripView)?.setHovered(false)
        (panel.contentView as? HoverStripView)?.setHovered(false)
        stopMirror()
    }

    @objc private func toggleSize() {
        if orientation == .dock {
            selectLayout(.horizontal)
            return
        }
        guard let panel, let screen = panel.screen ?? NSScreen.main else { return }
        expanded.toggle()
        let center = CGPoint(x: panel.frame.midX, y: panel.frame.midY)
        panel.setFrame(fittedWindow(on: screen.visibleFrame, centeredAt: center), display: true, animate: true)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showPanel()
        return false
    }

    private func showPanel() {
        if let panel, !panel.isVisible {
            panel.orderFrontRegardless()
            syncDockWindows()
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
    }

    private func observeDisplayPower() {
        let workspace = NSWorkspace.shared
        let center = workspace.notificationCenter
        workspaceObservers = [
            center.addObserver(forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil,
                               queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    (self?.panel?.contentView as? HoverStripView)?.updateBackground()
                    (self?.rightPanel?.contentView as? HoverStripView)?.updateBackground()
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
        ]
    }

    private func displayPowerChanged(asleep: Bool) {
        screenIsAsleep = asleep
        syncDockWindows()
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
        statusButton.imagePosition = orientation == .vertical ? .imageOnly : .noImage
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
        if let statusItem { NSStatusBar.system.removeStatusItem(statusItem) }
        permissionTimer?.invalidate()
        dockTimer?.invalidate()
        panel?.releaseGlassAppearance()
        rightPanel?.releaseGlassAppearance()
        usbCast.stop()
        let center = NSWorkspace.shared.notificationCenter
        workspaceObservers.forEach { center.removeObserver($0) }
        stopMirror()
    }
}

MainActor.assumeIsolated {
    let application = NSApplication.shared
    let delegate = LabDelegate()
    application.setActivationPolicy(.accessory)
    application.delegate = delegate
    withExtendedLifetime(delegate) { application.run() }
}
