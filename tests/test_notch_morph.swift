import AppKit

@MainActor
private final class MorphSurface: NSView, WindowMotionViewport {
    var motionContentRect: CGRect?
    var motionNotchRadius: Double? = 18
    var morph: SideNotchMorph?
    func prepareNotchMorph(_ morph: SideNotchMorph?) { self.morph = morph }
    func presentMotionContent(in rect: CGRect?, notchRadius: Double?) {
        motionContentRect = rect
        if let notchRadius { motionNotchRadius = notchRadius }
    }
}

@main
struct NotchMorphTests {
    @MainActor static func main() {
        _ = NSApplication.shared
        let display = CGRect(x: 0, y: 0, width: 1200, height: 900)
        for edge in [SideNotchEdge.left, .right] {
            let expanded = CGRect(x: edge == .left ? 0 : 1080, y: 200, width: 120, height: 500)
            let morph = SideNotchMorph(expanded: expanded, edge: edge, radius: 18,
                                      controlsClearance: 32, bottomClearance: 20)
            precondition(morph.collapsed.midY == expanded.midY)
            precondition(morph.shellOpacity(at: morph.collapsed) == 0)
            precondition(morph.contentOpacity(at: morph.collapsed) == 0)
            precondition(morph.contentOpacity(at: expanded) == 1)
            let padding = CGSize(width: 8, height: 8)
            let fullContent = morph.nativeContentRect(at: expanded, padding: padding)
            var spring = WindowSpring(frame: morph.collapsed, opacity: 1, radius: morph.collapsedRadius)
            var peakHeight = expanded.height
            for _ in 0..<90 {
                _ = spring.step(toward: expanded, opacity: 1, elapsed: 1 / 120,
                                timing: .islandOpen, radius: 18)
                let frame = spring.frame
                peakHeight = max(peakHeight, frame.height)
                precondition(abs(frame.midY - expanded.midY) < 0.001)
                precondition(abs((edge == .left ? frame.minX : frame.maxX) -
                                 (edge == .left ? expanded.minX : expanded.maxX)) < 0.001)
                let content = morph.nativeContentRect(at: frame, padding: padding)
                precondition(content.size == fullContent.size, "Native controls must not squash")
                if morph.progress(at: frame) < 0.58 { precondition(morph.contentOpacity(at: frame) == 0) }
            }
            precondition(peakHeight > expanded.height && peakHeight < expanded.height * 1.05)
            precondition(spring.frame == expanded)

            let window = NSPanel(contentRect: expanded, styleMask: [.borderless, .nonactivatingPanel],
                                 backing: .buffered, defer: false)
            let surface = MorphSurface(frame: CGRect(origin: .zero, size: expanded.size))
            window.contentView = surface
            let motion = WindowMotion()
            motion.morphNotch(window, geometry: morph, hidden: true, display: display, animated: false)
            let backing = window.frame
            precondition(display.contains(backing))
            precondition(surface.morph?.shellOpacity(at: surface.motionContentRect!) == 0)
            motion.morphNotch(window, geometry: morph, hidden: false, display: display)
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
            let mid = surface.motionContentRect!
            motion.morphNotch(window, geometry: morph, hidden: true, display: display)
            precondition(surface.motionContentRect == mid, "Reversing must preserve the presented frame")
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.85))
            precondition(window.frame == backing)
            precondition(surface.morph?.shellOpacity(at: surface.motionContentRect!) == 0)
            motion.morphNotch(window, geometry: morph, hidden: false, display: display)
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.9))
            precondition(window.frame == backing)
            precondition(surface.morph?.contentOpacity(at: surface.motionContentRect!) == 1)
            motion.snap(window, to: expanded)
            precondition(surface.morph == nil && surface.motionContentRect == nil)
        }
        print("Notch morph geometry, reversal, clipping and content-size tests passed")
    }
}
