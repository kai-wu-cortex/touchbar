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

    func cornerDimensions(in size: CGSize) -> (end: CGFloat, reach: CGFloat, rise: CGFloat) {
        let end = min(shoulder, size.height / 2)
        guard end > 0 else { return (0, 0, 0) }
        let reach = min(end * 0.625, size.width / 2)
        return (end, reach, end / 2)
    }

    // CGPath accepts cubic curves. Hermite interpolation preserves tangent
    // directions while approximating the analytic G3 turn at subpixel scale.
    static func addQuarterTurn(to path: CGMutablePath, map: (CGFloat, CGFloat) -> CGPoint) {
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

    struct HandleGeometry: Equatable {
        let leftInset: CGFloat
        let rightInset: CGFloat
        let turnLeftInset: CGFloat
        let bottomY: CGFloat
        let topY: CGFloat
        let flatNotchBottomY: CGFloat
        let triggerMaxY: CGFloat
        let triggerWidth: CGFloat

        var horizontalRadius: CGFloat { max(0, turnLeftInset - rightInset) }
        var verticalRadius: CGFloat { max(0, topY - bottomY) }

        func triggerRect(in bounds: CGRect, edge: SideNotchEdge) -> CGRect {
            let minY = min(bottomY, flatNotchBottomY) - 6
            let x = edge == .right ? bounds.maxX - triggerWidth : bounds.minX
            return CGRect(x: x, y: minY, width: triggerWidth, height: max(1, triggerMaxY - minY))
        }

        func path(in bounds: CGRect, edge: SideNotchEdge) -> CGPath {
            let path = CGMutablePath()
            func point(_ inset: CGFloat, _ y: CGFloat) -> CGPoint {
                CGPoint(x: edge == .right ? bounds.maxX - inset : bounds.minX + inset, y: y)
            }
            path.move(to: point(rightInset, bottomY))
            if horizontalRadius > 0 || verticalRadius > 0 {
                SideNotchContour.addQuarterTurn(to: path) { x, y in
                    point(rightInset + horizontalRadius * x, bottomY + verticalRadius * y)
                }
            }
            if leftInset > turnLeftInset || (horizontalRadius == 0 && verticalRadius == 0) {
                path.addLine(to: point(leftInset, topY))
            }
            return path
        }
    }

    func handleGeometry(shellSize: CGSize, bottomClearance: CGFloat, gap: CGFloat = 6.5,
                        minSpan: CGFloat = 15) -> HandleGeometry {
        let (_, reach, rise) = cornerDimensions(in: shellSize)
        let topY = bottomClearance + rise - gap
        let bottomY = min(bottomClearance, topY)
        let horizontalRadius = max(0, reach - gap)
        let turnLeftInset = gap + horizontalRadius
        let maxLeftInset = shellSize.width > 0 ? max(turnLeftInset, shellSize.width - gap) : turnLeftInset + minSpan
        let leftInset = min(maxLeftInset, max(turnLeftInset, gap + minSpan))
        let triggerMaxY = bottomClearance + max(4, rise + 4)
        let triggerWidth = max(shellSize.width, leftInset + 8)
        return HandleGeometry(leftInset: leftInset, rightInset: gap, turnLeftInset: turnLeftInset,
                              bottomY: bottomY, topY: topY, flatNotchBottomY: bottomClearance + rise,
                              triggerMaxY: triggerMaxY, triggerWidth: triggerWidth)
    }

    func path(in rect: CGRect) -> CGPath {
        let path = CGMutablePath()
        guard !rect.isEmpty else { return path }
        let (end, reach, rise) = cornerDimensions(in: rect.size)
        guard end > 0 else { return CGPath(rect: rect, transform: nil) }
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: edge == .right ? rect.maxX - x : rect.minX + x, y: rect.minY + y)
        }
        let width = rect.width
        let height = rect.height
        path.move(to: point(0, 0))
        Self.addQuarterTurn(to: path) { x, y in point(reach * x, rise * y) }
        path.addLine(to: point(width - reach, rise))
        Self.addQuarterTurn(to: path) { x, y in point(width - reach + reach * y, rise + rise * x) }
        path.addLine(to: point(width, height - end))
        Self.addQuarterTurn(to: path) { x, y in point(width - reach * x, height - end + rise * y) }
        path.addLine(to: point(reach, height - rise))
        Self.addQuarterTurn(to: path) { x, y in point(reach - reach * y, height - rise + rise * x) }
        path.closeSubpath()
        return path
    }
}
