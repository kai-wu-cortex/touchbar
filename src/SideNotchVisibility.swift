import Foundation

/// Monotonic-time policy; hiding never stops native capture or USB delivery.
struct SideNotchVisibility {
    enum Action { case hide, reveal }
    private(set) var isHidden = false
    private var lastActivity: TimeInterval = 0
    private var dwellStarted: TimeInterval?

    mutating func reset(at now: TimeInterval) {
        isHidden = false
        lastActivity = now
        dwellStarted = nil
    }

    mutating func contentChanged(at now: TimeInterval) {
        lastActivity = now
    }

    mutating func update(at now: TimeInterval, nearEdge: Bool, interacting: Bool) -> Action? {
        if isHidden {
            guard nearEdge else { dwellStarted = nil; return nil }
            if dwellStarted == nil { dwellStarted = now }
            if now - (dwellStarted ?? now) >= 0.5 {
                reset(at: now)
                return .reveal
            }
        } else {
            if interacting { lastActivity = now }
            if now - lastActivity >= 10 {
                isHidden = true
                dwellStarted = nil
                return .hide
            }
        }
        return nil
    }
}
