import AppKit
import QuartzCore

struct WindowSpring {
    struct Timing {
        static let regular = Self(rate: 32)
        static let vertical = Self(rate: 44)
        static let notch = Self(rate: 22, damping: 0.65)
        static let islandOpen = Self(rate: 20, damping: 0.74)
        static let islandClose = Self(rate: 25, damping: 0.9)

        let decayRate: Double
        let frequency: Double

        private init(rate: Double, damping: Double = 1) {
            decayRate = rate * damping
            frequency = rate * sqrt(1 - damping * damping)
        }
    }

    private var position: SIMD8<Double>
    private var velocity = SIMD8<Double>.zero
    private(set) var opacity: Double

    init(frame: CGRect, opacity: Double, radius: Double = 0) {
        position = Self.vector(frame, radius: radius)
        self.opacity = opacity
    }

    var frame: CGRect {
        CGRect(x: position[0], y: position[1], width: max(1, position[2]), height: max(1, position[3]))
    }

    var radius: Double { max(0, position[4]) }

    // Closed-form damping keeps position and velocity continuous on retarget.
    mutating func step(toward frame: CGRect, opacity targetOpacity: Double, elapsed: TimeInterval,
                       timing: Timing = .regular, radius targetRadius: Double = 0) -> Bool {
        let target = Self.vector(frame, radius: targetRadius)
        let offset = position - target
        let rate = timing.decayRate
        let frequency = timing.frequency
        let decay = exp(-rate * elapsed)
        let slope = velocity + rate * offset
        if frequency > 0 {
            let angle = frequency * elapsed
            let sine = sin(angle)
            let cosine = cos(angle)
            let decayingOffset = offset * cosine + (slope / frequency) * sine
            position = target + decayingOffset * decay
            velocity = (slope * cosine - offset * (frequency * sine) - decayingOffset * rate) * decay
        } else {
            position = target + (offset + slope * elapsed) * decay
            velocity = (velocity - rate * slope * elapsed) * decay
        }
        opacity += (targetOpacity - opacity) * (1 - exp(-26 * elapsed))

        let remaining = position - target
        let finished = (0..<5).allSatisfy { abs(remaining[$0]) < 0.3 && abs(velocity[$0]) < 6 }
            && abs(opacity - targetOpacity) < 0.012
        if finished { self = WindowSpring(frame: frame, opacity: targetOpacity, radius: targetRadius) }
        return finished
    }

    func reboundBounds(toward target: CGRect, timing: Timing) -> CGRect {
        guard timing.frequency > 0 else { return frame.union(target) }
        // The first two turning points bound the remaining, decaying trajectory.
        // Plan the backing area once so the overshoot never gets clipped.
        func limits(_ position: Double, _ speed: Double, _ destination: CGFloat) -> ClosedRange<CGFloat> {
            let offset = position - destination
            let rate = timing.decayRate
            let frequency = timing.frequency
            let sineTerm = (speed + rate * offset) / frequency
            let velocitySineTerm = -frequency * offset - rate * sineTerm
            let root = atan2(-speed, velocitySineTerm).truncatingRemainder(dividingBy: .pi)
            let first = root < 0 ? root + .pi : root
            func projected(at phase: Double) -> CGFloat {
                destination + exp(-rate * phase / frequency) * (offset * cos(phase) + sineTerm * sin(phase))
            }
            let a = projected(at: first)
            let b = projected(at: first + .pi)
            return min(position, destination, a, b)...max(position, destination, a, b)
        }
        let left = limits(position[0], velocity[0], target.minX).lowerBound
        let bottom = limits(position[1], velocity[1], target.minY).lowerBound
        let right = limits(position[0] + position[2], velocity[0] + velocity[2], target.maxX).upperBound
        let top = limits(position[1] + position[3], velocity[1] + velocity[3], target.maxY).upperBound
        return CGRect(x: left, y: bottom, width: right - left, height: top - bottom)
    }

    private static func vector(_ frame: CGRect, radius: Double) -> SIMD8<Double> {
        SIMD8(Double(frame.minX), Double(frame.minY), Double(frame.width), Double(frame.height), radius, 0, 0, 0)
    }
}

@MainActor
protocol WindowMotionViewport: AnyObject {
    var motionContentRect: CGRect? { get }
    var motionNotchRadius: Double? { get }
    func presentMotionContent(in rect: CGRect?, notchRadius: Double?)
    func prepareNotchMorph(_ morph: SideNotchMorph?)
}

extension WindowMotionViewport {
    func prepareNotchMorph(_ morph: SideNotchMorph?) {}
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
        var notchRadius: Double?
        var hiding: Bool
        var timing: WindowSpring.Timing
        var measurement: ResizeMeasurement?
        var viewport: CGRect?
        var fixedViewport: Bool = false
        var morph: SideNotchMorph?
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

    func snap(_ window: NSWindow, to frame: CGRect, notchRadius: Double? = nil) {
        let transition = transitions.removeValue(forKey: ObjectIdentifier(window))
        (window.contentView as? WindowMotionViewport)?.prepareNotchMorph(nil)
        apply(frame, opacity: 1, to: window)
        if transition?.viewport != nil || notchRadius != nil ||
            (window.contentView as? WindowMotionViewport)?.motionContentRect != nil {
            (window.contentView as? WindowMotionViewport)?.presentMotionContent(in: nil, notchRadius: notchRadius)
        }
        if alignedRow?.leader === window { alignVisibleFollower() }
        if transitions.isEmpty { stop() }
    }

    func move(_ window: NSWindow, to requestedFrame: CGRect, vertical: Bool = false, notchRadius: Double? = nil) {
        (window.contentView as? WindowMotionViewport)?.prepareNotchMorph(nil)
        let key = ObjectIdentifier(window)
        let frame = pixelAligned(requestedFrame, for: window)
        if window.ignoresMouseEvents { window.ignoresMouseEvents = false }
        guard window.isVisible, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            snap(window, to: frame, notchRadius: notchRadius)
            return
        }
        let shownRadius = (window.contentView as? WindowMotionViewport)?.motionNotchRadius
        if transitions[key] == nil, frame == window.frame, window.alphaValue == 1,
           notchRadius == nil || shownRadius == notchRadius { return }
        retarget(window, to: frame, hiding: false, vertical: vertical, notchRadius: notchRadius)
    }

    /// Slide the full-size native strip inside a stationary, clipped window.
    /// No offscreen window placement, adjacent-monitor spill, or button rescaling.
    func slide(_ window: NSWindow, inside viewport: CGRect, to frame: CGRect,
               notchRadius: Double, animated: Bool = true) {
        guard let surface = window.contentView as? WindowMotionViewport else { return }
        if !animated || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            transitions.removeValue(forKey: ObjectIdentifier(window))
            apply(viewport, opacity: 1, to: window)
            surface.presentMotionContent(in: frame.offsetBy(dx: -viewport.minX, dy: -viewport.minY),
                                         notchRadius: notchRadius)
            if transitions.isEmpty { stop() }
        } else {
            retarget(window, to: frame, hiding: false, vertical: true,
                     notchRadius: notchRadius, fixedViewport: viewport)
        }
    }

    func isNotchMorphing(_ window: NSWindow) -> Bool {
        transitions[ObjectIdentifier(window)]?.morph != nil
    }

    func morphNotch(_ window: NSWindow, geometry: SideNotchMorph, hidden: Bool,
                    display: CGRect, animated: Bool = true) {
        guard let surface = window.contentView as? WindowMotionViewport else { return }
        let target = hidden ? geometry.collapsed : geometry.expanded
        let radius = hidden ? geometry.collapsedRadius : geometry.radius
        // Reserve the rebound once; clip at the physical display edge.
        let viewport = pixelAligned(geometry.expanded.insetBy(dx: -16, dy: -geometry.expanded.height * 0.08)
            .intersection(display), for: window)
        if !animated || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            transitions.removeValue(forKey: ObjectIdentifier(window))
            apply(viewport, opacity: 1, to: window)
            surface.prepareNotchMorph(geometry.offsetBy(dx: -viewport.minX, dy: -viewport.minY))
            surface.presentMotionContent(in: target.offsetBy(dx: -viewport.minX, dy: -viewport.minY),
                                         notchRadius: radius)
            if transitions.isEmpty { stop() }
        } else {
            retarget(window, to: target, hiding: false, vertical: true, notchRadius: radius,
                     fixedViewport: viewport, morph: geometry,
                     timing: hidden ? .islandClose : .islandOpen)
        }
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
            (transition.window.contentView as? WindowMotionViewport)?.prepareNotchMorph(nil)
            if transition.hiding { finishHiding(transition.window) }
            else {
                if transition.viewport != nil {
                    let frame = transition.notchRadius != nil ? transition.target : transition.spring.frame
                    apply(frame, opacity: 1, to: transition.window)
                    (transition.window.contentView as? WindowMotionViewport)?
                        .presentMotionContent(in: nil, notchRadius: transition.notchRadius)
                }
                transition.window.alphaValue = 1
            }
        }
        transitions.removeAll()
    }

    private func retarget(_ window: NSWindow, to frame: CGRect, hiding: Bool, vertical: Bool = false,
                          notchRadius: Double? = nil, fixedViewport: CGRect? = nil,
                          morph: SideNotchMorph? = nil, timing requestedTiming: WindowSpring.Timing? = nil) {
        let key = ObjectIdentifier(window)
        let prior = transitions[key]
        if prior?.target == frame && prior?.hiding == hiding && prior?.notchRadius == notchRadius { return }
        let surface = window.contentView as? WindowMotionViewport
        let shown = prior?.spring.frame ?? surface?.motionContentRect?.offsetBy(dx: window.frame.minX, dy: window.frame.minY) ?? window.frame
        let spring = prior?.spring ?? WindowSpring(frame: shown, opacity: Double(window.alphaValue),
                                                   radius: surface?.motionNotchRadius ?? 0)
        let timing: WindowSpring.Timing = requestedTiming ?? (notchRadius != nil ? .notch : vertical ? .vertical : .regular)
        var measurement = prior?.measurement
        if logPerformance, vertical, abs(frame.height - shown.height) > 1 {
            let direction = frame.height > shown.height ? "grow" : "shrink"
            if measurement?.direction != direction { measurement = ResizeMeasurement(direction: direction) }
        }
        var viewport: CGRect?
        if vertical, let surface, prior?.viewport != nil || shown.size != frame.size || notchRadius != nil {
            // Keep the WindowServer backing store at one size during the spring.
            // Only the strip inside it moves until the destination is reached.
            let envelope = spring.reboundBounds(toward: frame, timing: timing)
            let canvas = pixelAligned(fixedViewport ?? window.frame.union(envelope), for: window)
            viewport = canvas
            apply(canvas, opacity: spring.opacity, to: window)
            surface.prepareNotchMorph(morph?.offsetBy(dx: -canvas.minX, dy: -canvas.minY))
            surface.presentMotionContent(in: pixelAligned(shown.offsetBy(dx: -canvas.minX, dy: -canvas.minY), for: window),
                                         notchRadius: nil)
        }
        transitions[key] = Transition(window: window, spring: spring, target: frame, notchRadius: notchRadius,
                                      hiding: hiding, timing: timing,
                                      measurement: measurement, viewport: viewport, fixedViewport: fixedViewport != nil,
                                      morph: morph)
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
                                                              elapsed: elapsed, timing: transition.timing,
                                                              radius: transition.notchRadius ?? 0)
        let frame = finished ? transition.target : transition.spring.frame
        if finished && transition.hiding {
            finishHiding(transition.window)
        } else {
            let window = transition.window
            let changed: Bool
            if let viewport = transition.viewport, let surface = window.contentView as? WindowMotionViewport {
                let local = pixelAligned(frame.offsetBy(dx: -viewport.minX, dy: -viewport.minY), for: window)
                let radius = transition.notchRadius.map { finished ? $0 : transition.spring.radius }
                changed = surface.motionContentRect != local || (radius != nil && surface.motionNotchRadius != radius)
                if finished && !transition.fixedViewport {
                    apply(transition.target, opacity: opacity, to: window)
                    surface.presentMotionContent(in: nil, notchRadius: radius)
                } else if changed {
                    surface.presentMotionContent(in: local, notchRadius: radius)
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
        let x = align(frame.minX)
        let y = align(frame.minY)
        return CGRect(x: x, y: y, width: align(frame.maxX) - x, height: align(frame.maxY) - y)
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
