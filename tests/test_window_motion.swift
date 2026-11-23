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
    }
}
