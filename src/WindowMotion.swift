import AppKit
import QuartzCore

struct WindowSpring {
    private var position: SIMD4<Double>
    private var velocity = SIMD4<Double>.zero
    private(set) var opacity: Double

    init(frame: CGRect, opacity: Double) {
        position = Self.vector(frame)
        self.opacity = opacity
    }

    var frame: CGRect {
        CGRect(x: position.x, y: position.y, width: max(1, position.z), height: max(1, position.w))
    }

    // Critical damping in closed form. Retargeting keeps both the current
    // position and velocity, even if the next Dock sample arrives mid-flight.
    mutating func step(toward frame: CGRect, opacity targetOpacity: Double, elapsed: TimeInterval, rate: Double = 32) -> Bool {
        let target = Self.vector(frame)
        let offset = position - target
        let slope = velocity + rate * offset
        let decay = exp(-rate * elapsed)
        position = target + (offset + slope * elapsed) * decay
        velocity = (velocity - rate * slope * elapsed) * decay
        opacity += (targetOpacity - opacity) * (1 - exp(-26 * elapsed))

        let remaining = position - target
        let finished = (0..<4).allSatisfy { abs(remaining[$0]) < 0.3 && abs(velocity[$0]) < 6 }
            && abs(opacity - targetOpacity) < 0.012
        if finished { self = WindowSpring(frame: frame, opacity: targetOpacity) }
        return finished
    }

    private static func vector(_ frame: CGRect) -> SIMD4<Double> {
        SIMD4(Double(frame.minX), Double(frame.minY), Double(frame.width), Double(frame.height))
    }
}

@MainActor
protocol WindowMotionViewport: AnyObject {
    var motionContentRect: CGRect? { get }
    func presentMotionContent(in rect: CGRect?)
}

@MainActor
final class WindowMotion: NSObject {
    private struct ResizeMeasurement {
        let direction: String
        var first: TimeInterval?
        var last: TimeInterval?
        var frames = 0
        var longestInterval: TimeInterval = 0

        mutating func recordFrame(at time: TimeInterval) {
            if first == nil { first = time }
            if let last { longestInterval = max(longestInterval, time - last) }
            last = time
            frames += 1
        }

        func report() {
            guard let first, let last, frames > 1, last > first else { return }
            let line = String(format: "TouchBarPerf vertical %@ visual-fps=%.1f frames=%d longest-ms=%.1f elapsed-ms=%.1f\n",
                              direction, Double(frames - 1) / (last - first), frames,
                              longestInterval * 1000, (last - first) * 1000)
            FileHandle.standardError.write(Data(line.utf8))
        }
    }

    private struct Transition {
        let window: NSWindow
        var spring: WindowSpring
        var target: CGRect
        var hiding: Bool
        var rate: Double
        var measurement: ResizeMeasurement?
        var viewport: CGRect?
    }

    var shouldPause: () -> Bool = { false }
    private var transitions = [ObjectIdentifier: Transition]()
    private var alignedRow: (leader: NSWindow, follower: NSWindow)?
    private var stopClock: (() -> Void)?
    private var previousTime: TimeInterval?
    private let logPerformance = ProcessInfo.processInfo.environment["TOUCH_BAR_LAB_PERF_LOG"] == "1"
    private var firstTick: TimeInterval?
    private var tickCount = 0

    func alignRow(leader: NSWindow, follower: NSWindow) {
        guard alignedRow?.leader !== leader || alignedRow?.follower !== follower else { return }
        alignedRow = (leader, follower)
        alignVisibleFollower()
    }

    func clearRowAlignment() { alignedRow = nil }

    func destinationFrame(of window: NSWindow) -> CGRect {
        transitions[ObjectIdentifier(window)]?.target ?? window.frame
    }

    func snap(_ window: NSWindow, to frame: CGRect) {
        let transition = transitions.removeValue(forKey: ObjectIdentifier(window))
        apply(frame, opacity: 1, to: window)
        if transition?.viewport != nil { (window.contentView as? WindowMotionViewport)?.presentMotionContent(in: nil) }
        if alignedRow?.leader === window { alignVisibleFollower() }
        if transitions.isEmpty { stop() }
    }

    func move(_ window: NSWindow, to requestedFrame: CGRect, vertical: Bool = false) {
        let key = ObjectIdentifier(window)
        let frame = pixelAligned(requestedFrame, for: window)
        if window.ignoresMouseEvents { window.ignoresMouseEvents = false }
        guard window.isVisible, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            snap(window, to: frame)
            return
        }
        if transitions[key] == nil, frame == window.frame, window.alphaValue == 1 { return }
        retarget(window, to: frame, hiding: false, vertical: vertical)
    }

    func show(_ window: NSWindow, at frame: CGRect) {
        if !window.isVisible {
            let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            apply(reduceMotion ? frame : frame.offsetBy(dx: 0, dy: -5), opacity: reduceMotion ? 1 : 0, to: window)
            window.orderFrontRegardless()
        }
        move(window, to: frame)
    }

    func hide(_ window: NSWindow) {
        let key = ObjectIdentifier(window)
        guard window.isVisible else { return }
        if let transition = transitions[key], transition.viewport != nil {
            snap(window, to: transition.spring.frame)
        }
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            transitions.removeValue(forKey: key)
            finishHiding(window)
            return
        }
        guard transitions[key]?.hiding != true else { return }
        window.ignoresMouseEvents = true
        retarget(window, to: window.frame.offsetBy(dx: 0, dy: -5), hiding: true)
    }

    func cancel() {
        stop()
        clearRowAlignment()
        for transition in transitions.values {
            if transition.hiding { finishHiding(transition.window) }
            else {
                if transition.viewport != nil {
                    apply(transition.spring.frame, opacity: 1, to: transition.window)
                    (transition.window.contentView as? WindowMotionViewport)?.presentMotionContent(in: nil)
                }
                transition.window.alphaValue = 1
            }
        }
        transitions.removeAll()
    }

    private func retarget(_ window: NSWindow, to frame: CGRect, hiding: Bool, vertical: Bool = false) {
        let key = ObjectIdentifier(window)
        let prior = transitions[key]
        if prior?.target == frame && prior?.hiding == hiding { return }
        let shown = prior?.spring.frame ?? window.frame
        let spring = prior?.spring ?? WindowSpring(frame: shown, opacity: Double(window.alphaValue))
        var measurement = prior?.measurement
        if logPerformance, vertical, abs(frame.height - shown.height) > 1 {
            let direction = frame.height > shown.height ? "grow" : "shrink"
            if measurement?.direction != direction { measurement = ResizeMeasurement(direction: direction) }
        }
        var viewport: CGRect?
        if vertical, let surface = window.contentView as? WindowMotionViewport,
           prior?.viewport != nil || shown.size != frame.size {
            // Keep the WindowServer backing store at one size during the spring.
            // Only the strip inside it moves until the destination is reached.
            let canvas = pixelAligned(window.frame.union(shown).union(frame), for: window)
            viewport = canvas
            surface.presentMotionContent(in: shown.offsetBy(dx: -canvas.minX, dy: -canvas.minY))
            apply(canvas, opacity: spring.opacity, to: window)
        }
        transitions[key] = Transition(window: window, spring: spring, target: frame, hiding: hiding,
                                      rate: vertical ? 44 : 32, measurement: measurement, viewport: viewport)
        if stopClock == nil { start(on: window.screen ?? NSScreen.main) }
    }

    private func start(on screen: NSScreen?) {
        if #available(macOS 14.0, *), let screen {
            let link = screen.displayLink(target: self, selector: #selector(displayTick(_:)))
            let refresh = Float(min(60, max(1, screen.maximumFramesPerSecond)))
            link.preferredFrameRateRange = CAFrameRateRange(minimum: refresh, maximum: refresh, preferred: refresh)
            link.add(to: .main, forMode: .common)
            stopClock = { link.invalidate() }
        } else {
            let timer = Timer(timeInterval: 1 / 60, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.tick(at: CACurrentMediaTime()) }
            }
            RunLoop.main.add(timer, forMode: .common)
            stopClock = { timer.invalidate() }
        }
    }

    @available(macOS 14.0, *)
    @objc private func displayTick(_ link: CADisplayLink) { tick(at: link.timestamp) }

    private func tick(at timestamp: TimeInterval) {
        let elapsed = min(0.05, max(0, timestamp - (previousTime ?? timestamp - 1 / 60)))
        previousTime = timestamp
        guard !shouldPause() else { return }
        if logPerformance {
            if firstTick == nil { firstTick = timestamp }
            tickCount += 1
        }
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        // The follower reads the leader's presented Y and height from this
        // same tick, including when only the leader has an active spring.
        let leaderKey = alignedRow.map { ObjectIdentifier($0.leader) }
        if let leaderKey { advance(leaderKey, elapsed: elapsed, reduceMotion: reduceMotion) }
        for key in Array(transitions.keys) where key != leaderKey {
            advance(key, elapsed: elapsed, reduceMotion: reduceMotion)
        }
        alignVisibleFollower()
        if transitions.isEmpty { stop() }
    }

    private func advance(_ key: ObjectIdentifier, elapsed: TimeInterval, reduceMotion: Bool) {
        guard var transition = transitions[key] else { return }
        let opacity: Double = transition.hiding ? 0 : 1
        let finished = reduceMotion || transition.spring.step(toward: transition.target, opacity: opacity,
                                                              elapsed: elapsed, rate: transition.rate)
        let frame = finished ? transition.target : transition.spring.frame
        if finished && transition.hiding {
            finishHiding(transition.window)
        } else {
            let window = transition.window
            let changed: Bool
            if let viewport = transition.viewport, let surface = window.contentView as? WindowMotionViewport {
                let local = pixelAligned(frame.offsetBy(dx: -viewport.minX, dy: -viewport.minY), for: window)
                changed = surface.motionContentRect != local
                if changed { surface.presentMotionContent(in: local) }
                if finished {
                    apply(transition.target, opacity: opacity, to: window)
                    surface.presentMotionContent(in: nil)
                }
            } else {
                changed = apply(frame, opacity: finished ? opacity : transition.spring.opacity, to: window)
            }
            if changed { transition.measurement?.recordFrame(at: CACurrentMediaTime()) }
        }
        if finished {
            transitions.removeValue(forKey: key)
            transition.measurement?.report()
        } else {
            transitions[key] = transition
        }
    }

    private func alignVisibleFollower() {
        guard let follower = alignedRow?.follower, follower.isVisible else { return }
        apply(follower.frame, opacity: Double(follower.alphaValue), to: follower)
    }

    @discardableResult
    private func apply(_ frame: CGRect, opacity: Double, to window: NSWindow) -> Bool {
        // AppKit schedules layout for the resized content view; avoid a
        // synchronous redraw for every moving window at each refresh.
        var visible = pixelAligned(frame, for: window)
        if let alignedRow, window === alignedRow.follower {
            visible.origin.y = alignedRow.leader.frame.minY
            visible.size.height = alignedRow.leader.frame.height
        }
        let changed = window.frame != visible
        if changed { window.setFrame(visible, display: false) }
        if window.alphaValue != opacity { window.alphaValue = opacity }
        return changed
    }

    private func pixelAligned(_ frame: CGRect, for window: NSWindow) -> CGRect {
        let scale = max(1, window.backingScaleFactor)
        func align(_ value: CGFloat) -> CGFloat { (value * scale).rounded() / scale }
        return CGRect(x: align(frame.minX), y: align(frame.minY),
                      width: align(frame.width), height: align(frame.height))
    }

    private func finishHiding(_ window: NSWindow) {
        window.orderOut(nil)
        window.alphaValue = 1
        window.ignoresMouseEvents = false
    }

    private func stop() {
        if let firstTick, let previousTime, previousTime > firstTick, tickCount > 2 {
            let rate = Double(tickCount - 1) / (previousTime - firstTick)
            NSLog("TouchBarPerf motion ticks=%.1f count=%d", rate, tickCount)
        }
        firstTick = nil
        tickCount = 0
        stopClock?()
        stopClock = nil
        previousTime = nil
    }
}
