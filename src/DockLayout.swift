import AppKit
import ApplicationServices
import CoreGraphics

struct DockPlacement {
    let left: CGRect
    let right: CGRect

    static func fit(screen: CGRect, dock: CGRect, limit: CGFloat,
                    barHeight: (CGFloat) -> CGFloat) -> DockPlacement {
        let margin: CGFloat = 10
        let gap: CGFloat = 9
        let usable = screen.insetBy(dx: margin, dy: 0)
        let leftEnd = min(usable.maxX, dock.minX - gap)
        let rightStart = max(usable.minX, dock.maxX + gap)
        let leftWidth = min(limit, leftEnd - usable.minX)
        let rightWidth = min(limit, usable.maxX - rightStart)
        let bottom = screen.minY + 2

        func panel(x: CGFloat, y: CGFloat, width: CGFloat) -> CGRect {
            CGRect(x: x, y: y, width: width, height: barHeight(width)).integral
        }
        if leftWidth >= 90, rightWidth >= 90 {
            return DockPlacement(left: panel(x: leftEnd - leftWidth, y: bottom, width: leftWidth),
                                 right: panel(x: rightStart, y: bottom, width: rightWidth))
        }

        // An unusually wide Dock can consume nearly the whole bottom edge.
        let center = usable.midX
        let width = min(limit, max(1, (usable.width - gap) / 2))
        let y = max(bottom, dock.maxY + gap)
        return DockPlacement(left: panel(x: center - gap / 2 - width, y: y, width: width),
                             right: panel(x: center + gap / 2, y: y, width: width))
    }
}

@MainActor
final class DockTracker {
    private let config = UserDefaults(suiteName: "com.apple.dock")
    private var lastBounds: CGRect?
    private var lastDisplay: CGRect?
    private var dockPID: pid_t?
    private var dockList: AXUIElement?
    private var nextRead: TimeInterval = 0
    private var measured: (screen: NSScreen, bounds: CGRect)?
    private var refreshPIDAt: TimeInterval = 0
    private var refreshPreferencesAt: TimeInterval = 0
    private var baselineWidth: CGFloat = 540
    private var baselineHeight: CGFloat = 54

    func footprint() -> (screen: NSScreen, bounds: CGRect)? {
        let screens = NSScreen.screens
        guard let primary = screens.first else { return nil }
        let now = ProcessInfo.processInfo.systemUptime
        if now < nextRead, let measured { return measured }
        nextRead = now + 1.0 / 20
        if now >= refreshPIDAt {
            let pid = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first?.processIdentifier
            if pid != dockPID { dockList = nil }
            dockPID = pid
            refreshPIDAt = now + 2
        }

        if let dockPID {
            let list = dockAccessibilityBounds(pid: dockPID)
                .flatMap { self.footprint(from: $0, screens: screens) }
            let mouse = NSEvent.mouseLocation
            let nearDock = screens.contains {
                abs(mouse.y - $0.frame.minY) < 90 && mouse.x >= $0.frame.minX && mouse.x <= $0.frame.maxX
            }
            // While the pointer is nearby, also track the Dock's animated window,
            // which can extend past the accessibility list during magnification.
            let window = (list == nil || nearDock) ? dockWindowBounds(pid: dockPID, screens: screens) : nil
            if let result = list ?? window {
                let bounds = window.flatMap { $0.screen.frame == result.screen.frame ? $0.bounds : nil }
                let rect = bounds.map { result.bounds.union($0) } ?? result.bounds
                let hidden = rect.maxY <= result.screen.frame.minY
                lastBounds = rect
                lastDisplay = result.screen.frame
                let anchor = hidden ? CGRect(x: rect.minX, y: result.screen.frame.minY, width: rect.width, height: 0) : rect
                let footprint = (screen: result.screen, bounds: anchor)
                measured = footprint
                return footprint
            }
        }
        measured = nil

        if let lastDisplay, let lastBounds, let screen = screens.first(where: { $0.frame == lastDisplay }) {
            // Retain the last horizontal footprint while the Dock is offscreen.
            return (screen, CGRect(x: lastBounds.minX, y: screen.frame.minY,
                                   width: lastBounds.width, height: 0))
        }

        let screen = screens.max(by: { bottomInset($0) < bottomInset($1) }) ?? primary
        if now >= refreshPreferencesAt {
            let tile = config?.double(forKey: "tilesize") ?? 0
            baselineHeight = (tile > 0 ? tile : 48) + 16
            let apps = config?.array(forKey: "persistent-apps")?.count ?? 11
            let folders = config?.array(forKey: "persistent-others")?.count ?? 2
            baselineWidth = CGFloat(apps + folders + 5) * (baselineHeight - 11) + 24
            refreshPreferencesAt = now + 2
        }
        let width = min(screen.frame.width * 0.88, baselineWidth)
        let height = bottomInset(screen) > 8 ? baselineHeight : 0
        return (screen, CGRect(x: screen.frame.midX - width / 2, y: screen.frame.minY,
                               width: width, height: height))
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

    private func dockWindowBounds(pid: pid_t, screens: [NSScreen]) -> (screen: NSScreen, bounds: CGRect)? {
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
        return windows.compactMap { window -> (screen: NSScreen, bounds: CGRect)? in
            guard (window[kCGWindowOwnerPID as String] as? pid_t) == pid,
                  (window[kCGWindowAlpha as String] as? Double ?? 1) > 0.01,
                  let value = window[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: value),
                  let result = footprint(from: rect, screens: screens),
                  result.bounds.intersection(result.screen.frame).height >= 8 else { return nil }
            return result
        }.max(by: { $0.bounds.width < $1.bounds.width })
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
}
