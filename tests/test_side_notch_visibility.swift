import Foundation

@main
struct SideNotchVisibilityTests {
    static func main() {
        var visibility = SideNotchVisibility()
        visibility.reset(at: 100)
        precondition(visibility.update(at: 109.99, nearEdge: false, interacting: false) == nil)
        precondition(visibility.update(at: 110, nearEdge: false, interacting: false) == .hide)
        // New native content must not flash the hidden notch back onto the desktop.
        visibility.contentChanged(at: 111)
        precondition(visibility.update(at: 112, nearEdge: false, interacting: false) == nil)
        precondition(visibility.isHidden)
        precondition(visibility.update(at: 113, nearEdge: true, interacting: false) == nil)
        precondition(visibility.update(at: 113.49, nearEdge: true, interacting: false) == nil)
        // Leaving the edge cancels the dwell; two brief visits cannot add up.
        precondition(visibility.update(at: 113.5, nearEdge: false, interacting: false) == nil)
        precondition(visibility.update(at: 114, nearEdge: true, interacting: false) == nil)
        precondition(visibility.update(at: 114.49, nearEdge: true, interacting: false) == nil)
        precondition(visibility.update(at: 114.5, nearEdge: true, interacting: false) == .reveal)
        precondition(!visibility.isHidden)
        precondition(visibility.update(at: 124.49, nearEdge: false, interacting: false) == nil)
        precondition(visibility.update(at: 124.5, nearEdge: false, interacting: false) == .hide)

        visibility.reset(at: 200)
        visibility.contentChanged(at: 209)
        precondition(visibility.update(at: 210, nearEdge: false, interacting: false) == nil)
        // Holding a slider, hovering, dragging, or editing settings prevents hiding.
        precondition(visibility.update(at: 220, nearEdge: false, interacting: true) == nil)
        precondition(visibility.update(at: 229.99, nearEdge: false, interacting: false) == nil)
        precondition(visibility.update(at: 230, nearEdge: false, interacting: false) == .hide)
        visibility.reset(at: 300) // Layout changes, manual reveal, and waking reset the deadline.
        precondition(!visibility.isHidden)
        precondition(visibility.update(at: 309, nearEdge: true, interacting: false) == nil)
        print("Side notch visibility tests passed")
    }
}
