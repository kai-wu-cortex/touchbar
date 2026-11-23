import AppKit
import ApplicationServices
import CoreGraphics

enum SideDock: String, Sendable {
    case left, right
}

enum DockHorizontalAlignment: String, CaseIterable, Codable {
    case automatic, nearDock, centered, outerEdge
}

enum DockVerticalAlignment: String, CaseIterable, Codable {
    case screenBottom, dockBottom, dockCenter, dockTop
}

struct DockPlacement {
    struct Options: Codable, Equatable {
        var horizontal = DockHorizontalAlignment.automatic
        var vertical = DockVerticalAlignment.screenBottom
        var dockGap: Double = 9
        var sideMargin: Double = 10
        var bottomMargin: Double = 2
    }

    private let usable: CGRect
    private let dock: CGRect
    private let leftEnd: CGFloat
    private let rightStart: CGFloat
    private let options: Options
    let lifted: Bool

    var width: CGFloat { usable.width }
    var leftWidth: CGFloat { max(0, leftEnd - usable.minX) }
    var rightWidth: CGFloat { max(0, usable.maxX - rightStart) }

    init(screen: CGRect, dock: CGRect, wasLifted: Bool, options: Options = Options()) {
        usable = screen.insetBy(dx: min(options.sideMargin, max(0, (screen.width - 1) / 2)), dy: 0)
        self.dock = dock
        self.options = options
        leftEnd = min(usable.maxX, floor(dock.minX - options.dockGap))
        rightStart = max(usable.minX, ceil(dock.maxX + options.dockGap))
        let minSide: CGFloat = wasLifted ? 108 : 90
        let maxDockFraction = wasLifted ? 0.78 : 0.82
        lifted = leftEnd - usable.minX < minSide || usable.maxX - rightStart < minSide ||
                 dock.width >= usable.width * maxDockFraction
    }

    func side(width: CGFloat, height: CGFloat, left: Bool, visibleHeight: CGFloat? = nil) -> CGRect {
        let w = min(width, left ? leftWidth : rightWidth)
        let start = left ? usable.minX : rightStart
        let room = left ? leftWidth : rightWidth
        let x = alignedX(start: start, room: room, width: w, dockAtEnd: left, automatic: .nearDock)
        let shownHeight = visibleHeight ?? height
        let base: CGFloat
        if dock.height <= 0 {
            base = usable.minY
        } else {
            switch options.vertical {
            case .screenBottom: base = usable.minY
            case .dockBottom: base = dock.minY
            case .dockCenter: base = dock.midY - shownHeight / 2
            case .dockTop: base = dock.maxY - shownHeight
            }
        }
        return CGRect(x: x, y: boundedY(base + options.bottomMargin, height: height), width: w, height: height)
    }

    func widthBesideSideDock(_ side: SideDock) -> CGFloat {
        side == .left ? rightWidth : leftWidth
    }

    func bottomBesideSideDock(_ side: SideDock, width: CGFloat, height: CGFloat) -> CGRect {
        let room = widthBesideSideDock(side)
        let w = min(width, room)
        let start = side == .left ? rightStart : usable.minX
        let x = alignedX(start: start, room: room, width: w, dockAtEnd: side == .right, automatic: .centered)
        return CGRect(x: x, y: boundedY(usable.minY + options.bottomMargin, height: height), width: w, height: height)
    }

    func above(width: CGFloat, height: CGFloat, clearance: CGFloat = 0) -> CGRect {
        let w = min(width, usable.width)
        let center = options.horizontal == .centered ? usable.midX : dock.midX
        let x = options.horizontal == .outerEdge ? (dock.midX <= usable.midX ? usable.minX : usable.maxX - w)
            : min(usable.maxX - w, max(usable.minX, floor(center - w / 2)))
        let y = ceil(max(usable.minY + options.bottomMargin + clearance, dock.maxY + options.dockGap))
        return CGRect(x: x, y: boundedY(y, height: height), width: w, height: height)
    }

    func splitAbove(leftWidth: CGFloat, rightWidth: CGFloat, height: CGFloat) -> (left: CGRect, right: CGRect) {
        let half = max(1, (usable.width - options.dockGap) / 2)
        let left = min(half, leftWidth)
        let right = min(half, rightWidth)
        let row = above(width: left + options.dockGap + right, height: height)
        return (CGRect(x: row.minX, y: row.minY, width: left, height: height),
                CGRect(x: row.maxX - right, y: row.minY, width: right, height: height))
    }

    private func alignedX(start: CGFloat, room: CGFloat, width: CGFloat, dockAtEnd: Bool,
                          automatic: DockHorizontalAlignment) -> CGFloat {
        let alignment = options.horizontal == .automatic ? automatic : options.horizontal
        let remaining = max(0, room - width)
        switch alignment {
        case .automatic, .nearDock: return dockAtEnd ? start + remaining : start
        case .centered: return start + floor(remaining / 2)
        case .outerEdge: return dockAtEnd ? start : start + remaining
        }
    }

    private func boundedY(_ y: CGFloat, height: CGFloat) -> CGFloat {
        max(usable.minY, min(y, usable.maxY - height))
    }
}

private final class DockSampler: @unchecked Sendable {
    struct Sample: Sendable {
        let side: SideDock?
        let list: CGRect?
        let windows: [CGRect]
        let baselineWidth: CGFloat
        let baselineHeight: CGFloat
    }

    private let config = UserDefaults(suiteName: "com.apple.dock")
    private var dockPID: pid_t?
    private var dockList: AXUIElement?
    private var dockSide: SideDock?
    private var nextOrientationRead: TimeInterval = 0
    private var refreshPIDAt: TimeInterval = 0
    private var refreshPreferencesAt: TimeInterval = 0
    private var baselineWidth: CGFloat = 540
    private var baselineHeight: CGFloat = 54

    // Called only on DockTracker's serial worker queue.
    func read(nearDock: Bool) -> Sample {
        let now = ProcessInfo.processInfo.systemUptime
        if now >= nextOrientationRead {
            let domain = "com.apple.dock" as CFString
            CFPreferencesAppSynchronize(domain)
            dockSide = (CFPreferencesCopyAppValue("orientation" as CFString, domain) as? String)
                .flatMap(SideDock.init(rawValue:))
            nextOrientationRead = now + 1
        }
        if now >= refreshPreferencesAt {
            let tile = config?.double(forKey: "tilesize") ?? 0
            baselineHeight = (tile > 0 ? tile : 48) + 16
            let apps = config?.array(forKey: "persistent-apps")?.count ?? 11
            let folders = config?.array(forKey: "persistent-others")?.count ?? 2
            baselineWidth = CGFloat(apps + folders + 5) * (baselineHeight - 11) + 24
            refreshPreferencesAt = now + 2
        }

        var list: CGRect?
        var windows: [CGRect] = []
        if dockSide == nil {
            if now >= refreshPIDAt {
                let pid = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first?.processIdentifier
                if pid != dockPID { dockList = nil }
                dockPID = pid
                refreshPIDAt = now + 2
            }
            if let dockPID {
                list = dockAccessibilityBounds(pid: dockPID)
                // The window can extend farther than the Dock's AX list during magnification.
                if list == nil || nearDock { windows = dockWindowBounds(pid: dockPID) }
            }
        }
        return Sample(side: dockSide, list: list, windows: windows,
                      baselineWidth: baselineWidth, baselineHeight: baselineHeight)
    }

    private func dockAccessibilityBounds(pid: pid_t) -> CGRect? {
        guard AXIsProcessTrusted() else { return nil }
        if dockList == nil {
            let dock = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(dock, 0.04)
            var children: CFTypeRef?
            if AXUIElementCopyAttributeValue(dock, kAXChildrenAttribute as CFString, &children) == .success {
                dockList = (children as? [AXUIElement])?.first { element in
                    var role: CFTypeRef?
                    return AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &role) == .success
                        && (role as? String) == kAXListRole
                }
            }
            if let dockList { AXUIElementSetMessagingTimeout(dockList, 0.04) }
        }
        guard let dockList else { return nil }

        let keys = [kAXPositionAttribute, kAXSizeAttribute] as CFArray
        var values: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(dockList, keys, [], &values) == .success,
              let values = values as? [CFTypeRef], values.count == 2,
              values.allSatisfy({ CFGetTypeID($0) == AXValueGetTypeID() }) else {
            self.dockList = nil
            return nil
        }
        var origin = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(values[0] as! AXValue, .cgPoint, &origin),
              AXValueGetValue(values[1] as! AXValue, .cgSize, &size) else { return nil }
        return CGRect(origin: origin, size: size)
    }

    private func dockWindowBounds(pid: pid_t) -> [CGRect] {
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
        return windows.compactMap { window in
            guard (window[kCGWindowOwnerPID as String] as? pid_t) == pid,
                  (window[kCGWindowAlpha as String] as? Double ?? 1) > 0.01,
                  let value = window[kCGWindowBounds as String] as? NSDictionary else { return nil }
            return CGRect(dictionaryRepresentation: value)
        }
    }
}

@MainActor
final class DockTracker {
    typealias Footprint = (screen: NSScreen, bounds: CGRect, side: SideDock?)

    private let reader = DockSampler()
    private let readQueue = DispatchQueue(label: "local.phosphor.DockGeometry", qos: .userInitiated)
    private var sample: DockSampler.Sample?
    private var reading = false
    private var nextRead: TimeInterval = 0
    private var lastBounds: CGRect?
    private var lastDisplay: CGRect?

    func footprint() -> Footprint? {
        let screens = NSScreen.screens
        guard let primary = screens.first else { return nil }
        requestSample(screens: screens)

        if let side = sample?.side {
            let screen = screens.filter { sideInset($0, side: side) > 0 }
                .max { sideInset($0, side: side) < sideInset($1, side: side) } ?? primary
            let inset = sideInset(screen, side: side)
            let x = side == .left ? screen.frame.minX : screen.frame.maxX - inset
            return (screen, CGRect(x: x, y: screen.frame.minY, width: inset, height: screen.frame.height), side)
        }

        if let sample {
            let list = sample.list.flatMap { footprint(from: $0, screens: screens) }
            let window = sample.windows.compactMap { footprint(from: $0, screens: screens) }
                .filter { $0.bounds.intersection($0.screen.frame).height >= 8 }
                .max { $0.bounds.width < $1.bounds.width }
            if let result = list ?? window {
                let bounds = window.flatMap { $0.screen.frame == result.screen.frame ? $0.bounds : nil }
                let rect = bounds.map { result.bounds.union($0) } ?? result.bounds
                let hidden = rect.maxY <= result.screen.frame.minY
                lastBounds = rect
                lastDisplay = result.screen.frame
                let anchor = hidden ? CGRect(x: rect.minX, y: result.screen.frame.minY, width: rect.width, height: 0) : rect
                return (result.screen, anchor, nil)
            }
        }

        if let lastDisplay, let lastBounds, let screen = screens.first(where: { $0.frame == lastDisplay }) {
            // Retain the last horizontal footprint while the Dock is offscreen.
            return (screen, CGRect(x: lastBounds.minX, y: screen.frame.minY,
                                   width: lastBounds.width, height: 0), nil)
        }

        let screen = screens.max(by: { bottomInset($0) < bottomInset($1) }) ?? primary
        let width = min(screen.frame.width * 0.88, sample?.baselineWidth ?? 540)
        let height = bottomInset(screen) > 8 ? (sample?.baselineHeight ?? 54) : 0
        return (screen, CGRect(x: screen.frame.midX - width / 2, y: screen.frame.minY,
                               width: width, height: height), nil)
    }

    private func requestSample(screens: [NSScreen]) {
        let now = ProcessInfo.processInfo.systemUptime
        guard !reading, now >= nextRead else { return }
        reading = true
        let mouse = NSEvent.mouseLocation
        let nearDock = screens.contains {
            abs(mouse.y - $0.frame.minY) < 90 && mouse.x >= $0.frame.minX && mouse.x <= $0.frame.maxX
        }
        let listOutsideScreens = sample?.list.map { footprint(from: $0, screens: screens) == nil } ?? false
        nextRead = now + (nearDock || sample == nil ? 1.0 / 30 : 0.15)
        readQueue.async { [reader, weak self] in
            let result = reader.read(nearDock: nearDock || listOutsideScreens)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                if self.sample?.side != result.side {
                    self.lastBounds = nil
                    self.lastDisplay = nil
                }
                self.sample = result
                self.reading = false
            }
        }
    }

    private func footprint(from quartz: CGRect, screens: [NSScreen]) -> (screen: NSScreen, bounds: CGRect)? {
        guard let primary = screens.first, quartz.width >= 60, quartz.height >= 12, quartz.height <= 200,
              quartz.width > quartz.height else { return nil }
        let rect = CGRect(x: quartz.minX, y: primary.frame.maxY - quartz.maxY,
                          width: quartz.width, height: quartz.height)
        let screen = screens.filter {
            rect.midX >= $0.frame.minX && rect.midX <= $0.frame.maxX &&
            (rect.width / $0.frame.width) <= 1.05 &&
            abs(rect.minY - $0.frame.minY) <= 90
        }.min {
            abs(rect.minY - $0.frame.minY) < abs(rect.minY - $1.frame.minY)
        }
        return screen.map { ($0, rect) }
    }

    private func bottomInset(_ screen: NSScreen) -> CGFloat {
        max(0, screen.visibleFrame.minY - screen.frame.minY)
    }

    private func sideInset(_ screen: NSScreen, side: SideDock) -> CGFloat {
        let inset = side == .left ? screen.visibleFrame.minX - screen.frame.minX
                                  : screen.frame.maxX - screen.visibleFrame.maxX
        return max(0, inset)
    }
}
