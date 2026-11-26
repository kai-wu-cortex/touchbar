import CoreGraphics

enum SideNotchEdge: Int {
    case right, left

    func frame(on display: CGRect, visible: CGRect, size: CGSize, centerY: CGFloat? = nil) -> CGRect {
        let x = self == .right ? display.maxX - size.width : display.minX
        let y = max(visible.minY, min((centerY ?? visible.midY) - size.height / 2, visible.maxY - size.height))
        return CGRect(x: x, y: y, width: size.width, height: size.height)
    }
}

struct SideNotchContour: Equatable {
    static let radiusRange = 0.0...40.0
    static let defaultRadius = 18.0

    var edge: SideNotchEdge
    var radius = Self.defaultRadius

    var shoulder: CGFloat { radius * 2 }

    // Normal displacement is fourth-order at each straight edge. With a
    // nonzero tangent speed this gives zero curvature and curvature slope.
    static func quarterTurn(at t: CGFloat) -> (point: CGPoint, tangent: CGVector) {
        func displacement(_ u: CGFloat) -> CGFloat {
            let square = u * u
            return square * square * (4 - 3 * u)
        }
        func speed(_ u: CGFloat) -> CGFloat { u * u * u * (16 - 15 * u) }
        return (CGPoint(x: displacement(t), y: 1 - displacement(1 - t)),
                CGVector(dx: speed(t), dy: speed(1 - t)))
    }

    func path(in rect: CGRect) -> CGPath {
        let path = CGMutablePath()
        guard !rect.isEmpty else { return path }
        let end = min(shoulder, rect.height / 2)
        guard end > 0 else { return CGPath(rect: rect, transform: nil) }
        let reach = min(end * 0.625, rect.width / 2)
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: edge == .right ? rect.maxX - x : rect.minX + x, y: rect.minY + y)
        }
        // CGPath accepts cubic curves. Hermite interpolation preserves tangent
        // directions while approximating the analytic G3 turn at subpixel scale.
        func turn(_ map: (CGFloat, CGFloat) -> CGPoint) {
            let step: CGFloat = 1 / 16
            let controlScale = step / 3
            var start = Self.quarterTurn(at: 0)
            for index in 1...16 {
                let finish = Self.quarterTurn(at: CGFloat(index) * step)
                // Keep the first and last cubic inside the shoulder even where
                // a tiny Hermite control overshoot would cross the screen edge.
                path.addCurve(to: map(finish.point.x, finish.point.y),
                              control1: map(min(1, start.point.x + start.tangent.dx * controlScale),
                                            min(1, start.point.y + start.tangent.dy * controlScale)),
                              control2: map(max(0, finish.point.x - finish.tangent.dx * controlScale),
                                            max(0, finish.point.y - finish.tangent.dy * controlScale)))
                start = finish
            }
        }
        let width = rect.width
        let height = rect.height
        let rise = end / 2
        path.move(to: point(0, 0))
        turn { x, y in point(reach * x, rise * y) }
        path.addLine(to: point(width - reach, rise))
        turn { x, y in point(width - reach + reach * y, rise + rise * x) }
        path.addLine(to: point(width, height - end))
        turn { x, y in point(width - reach * x, height - end + rise * y) }
        path.addLine(to: point(reach, height - rise))
        turn { x, y in point(reach - reach * y, height - rise + rise * x) }
        path.closeSubpath()
        return path
    }
}
