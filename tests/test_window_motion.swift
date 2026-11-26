import Foundation

@main
struct WindowMotionTests {
    static func main() {
        let start = CGRect(x: 80, y: 20, width: 180, height: 72)
        let raised = CGRect(x: 320, y: 90, width: 700, height: 78)
        var motion = WindowSpring(frame: start, opacity: 0)
        var frames = 0
        while !motion.step(toward: raised, opacity: 1, elapsed: 1 / 60) {
            precondition(motion.frame.minX > start.minX && motion.frame.minX < raised.minX)
            precondition(motion.opacity > 0 && motion.opacity < 1)
            frames += 1
            precondition(frames < 30)
        }
        precondition(frames >= 10 && motion.frame == raised && motion.opacity == 1)

        motion = WindowSpring(frame: start, opacity: 1)
        for _ in 0..<4 { _ = motion.step(toward: raised, opacity: 1, elapsed: 1 / 60) }
        let midFlight = motion.frame
        let reversed = CGRect(x: 95, y: 25, width: 160, height: 72)
        _ = motion.step(toward: reversed, opacity: 0, elapsed: 1 / 60)
        precondition(abs(motion.frame.minX - midFlight.minX) < 45)
        precondition(motion.opacity > 0 && motion.opacity < 1)
        for _ in 0..<60 { _ = motion.step(toward: reversed, opacity: 0, elapsed: 1 / 60) }
        precondition(motion.frame == reversed && motion.opacity == 0)

        let compact = CGRect(x: 920, y: 400, width: 80, height: 200)
        let expanded = CGRect(x: 900, y: 300, width: 100, height: 400)
        var notch = WindowSpring(frame: compact, opacity: 1, radius: 8)
        for _ in 0..<6 {
            _ = notch.step(toward: expanded, opacity: 1, elapsed: 1 / 60, timing: .notch, radius: 32)
            precondition(abs(notch.frame.maxX - 1000) < 0.0001)
            precondition(notch.radius > 8 && notch.radius < 32)
        }
        let previousRadius = notch.radius
        _ = notch.step(toward: compact, opacity: 1, elapsed: 1 / 240, timing: .notch, radius: 0)
        precondition(notch.radius > previousRadius && notch.radius < 32)
        let reversalEnvelope = notch.reboundBounds(toward: compact, timing: .notch).insetBy(dx: -0.001, dy: -0.001)
        for _ in 0..<60 {
            _ = notch.step(toward: compact, opacity: 1, elapsed: 1 / 60, timing: .notch, radius: 0)
            precondition(reversalEnvelope.contains(notch.frame))
        }
        precondition(notch.frame == compact && notch.radius == 0)

        let envelope = notch.reboundBounds(toward: expanded, timing: .notch).insetBy(dx: -0.001, dy: -0.001)
        var peakHeight = compact.height
        var peakRadius = notch.radius
        for _ in 0..<120 {
            _ = notch.step(toward: expanded, opacity: 1, elapsed: 1 / 120, timing: .notch, radius: 36)
            peakHeight = max(peakHeight, notch.frame.height)
            peakRadius = max(peakRadius, notch.radius)
            precondition(envelope.contains(notch.frame))
        }
        precondition((412...416).contains(peakHeight) && peakRadius > 38)
        precondition(notch.frame == expanded && notch.radius == 36)
        var shortest = expanded.height
        for _ in 0..<120 {
            _ = notch.step(toward: compact, opacity: 1, elapsed: 1 / 120, timing: .notch, radius: 8)
            shortest = min(shortest, notch.frame.height)
            precondition(abs(notch.frame.maxX - 1000) < 0.0001)
        }
        precondition((184...188).contains(shortest) && notch.frame == compact)
    }
}
