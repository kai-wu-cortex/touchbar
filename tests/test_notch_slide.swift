import AppKit

@MainActor
private final class TestSurface: NSView, WindowMotionViewport {
    var motionContentRect: CGRect?
    var motionNotchRadius: Double? = 18
    func presentMotionContent(in rect: CGRect?, notchRadius: Double?) {
        motionContentRect = rect
        if let notchRadius { motionNotchRadius = notchRadius }
    }
}

@main
struct NotchSlideTests {
    @MainActor
    static func main() {
        _ = NSApplication.shared
        let viewport = CGRect(x: 300, y: 200, width: 120, height: 360)
        let window = NSPanel(contentRect: viewport, styleMask: [.borderless, .nonactivatingPanel],
                             backing: .buffered, defer: false)
        let surface = TestSurface(frame: CGRect(origin: .zero, size: viewport.size))
        window.contentView = surface
        let motion = WindowMotion()
        func settle() {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.9))
        }
        for direction: CGFloat in [-1, 1] {
            let hidden = viewport.offsetBy(dx: direction * viewport.width, dy: 0)
            motion.slide(window, inside: viewport, to: hidden, notchRadius: 18)
            settle()
            precondition(window.frame == viewport, "Sliding must not move backing onto another monitor")
            precondition(surface.motionContentRect == hidden.offsetBy(dx: -viewport.minX, dy: -viewport.minY))
            motion.slide(window, inside: viewport, to: viewport, notchRadius: 18)
            settle()
            precondition(window.frame == viewport)
            precondition(surface.motionContentRect == CGRect(origin: .zero, size: viewport.size))
            // Reduced motion takes the same clipped path without an animation.
            motion.slide(window, inside: viewport, to: hidden, notchRadius: 18, animated: false)
            precondition(window.frame == viewport)
            // Changing layout while hidden must remove the persistent content offset.
            motion.snap(window, to: viewport)
            precondition(surface.motionContentRect == nil)
        }
        print("Notch slide viewport tests passed")
    }
}
