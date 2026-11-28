import CoreGraphics

@main
struct SideNotchTests {
    static func main() {
        let display = CGRect(x: -1440, y: 100, width: 1440, height: 900)
        let visible = CGRect(x: -1370, y: 100, width: 1370, height: 872)
        let size = CGSize(width: 90, height: 462)
        let rightFrame = SideNotchEdge.right.frame(on: display, visible: visible, size: size)
        let leftFrame = SideNotchEdge.left.frame(on: display, visible: visible, size: size)
        precondition(rightFrame.maxX == display.maxX && leftFrame.minX == display.minX)
        precondition(rightFrame.midY == visible.midY && leftFrame.midY == visible.midY)
        let draggedUp = SideNotchEdge.right.frame(on: display, visible: visible, size: size, centerY: visible.maxY + 200)
        let draggedDown = SideNotchEdge.right.frame(on: display, visible: visible, size: size, centerY: visible.minY - 200)
        let center: CGFloat = 580
        let dragged = SideNotchEdge.left.frame(on: display, visible: visible, size: size, centerY: center)
        precondition(draggedUp.maxY == visible.maxY && draggedDown.minY == visible.minY)
        precondition(draggedUp.maxX == display.maxX && draggedDown.maxX == display.maxX)
        precondition(dragged.midY == center && dragged.minX == display.minX)

        let bounds = CGRect(x: 7, y: 13, width: 52, height: size.height)
        let right = SideNotchContour(edge: .right).path(in: bounds)
        let left = SideNotchContour(edge: .left).path(in: bounds)
        precondition(right.boundingBoxOfPath == bounds && left.boundingBoxOfPath == bounds)
        precondition(right.contains(CGPoint(x: bounds.midX, y: bounds.midY)))
        precondition(!right.contains(CGPoint(x: bounds.minX + 2, y: bounds.minY + 8)))
        precondition(right.contains(CGPoint(x: bounds.maxX - 1, y: bounds.minY + 15)))
        for x in [2.0, 9, 20, 33, 49] {
            for y in [8.0, 15, 30, 90, 200] {
                let point = CGPoint(x: bounds.minX + x, y: bounds.minY + y)
                let mirror = CGPoint(x: bounds.maxX - x, y: bounds.minY + y)
                let upsideDown = CGPoint(x: point.x, y: bounds.maxY - y)
                precondition(right.contains(point) == left.contains(mirror))
                precondition(right.contains(point) == right.contains(upsideDown))
            }
        }
        let small = SideNotchContour(edge: .right, radius: 8)
        let large = SideNotchContour(edge: .right, radius: 40)
        let square = SideNotchContour(edge: .right, radius: 0).path(in: bounds)
        let atShoulder = CGPoint(x: bounds.midX, y: bounds.minY + 12)
        precondition(small.path(in: bounds).contains(atShoulder))
        precondition(!large.path(in: bounds).contains(atShoulder))
        precondition(square.contains(CGPoint(x: bounds.minX + 1, y: bounds.minY + 1)))
        let short = CGRect(x: 0, y: 0, width: 16, height: 22)
        precondition(large.path(in: short).boundingBoxOfPath == short)

        let start = SideNotchContour.quarterTurn(at: 0)
        let finish = SideNotchContour.quarterTurn(at: 1)
        precondition(start.point == .zero && start.tangent == CGVector(dx: 0, dy: 1))
        precondition(finish.point == CGPoint(x: 1, y: 1) && finish.tangent == CGVector(dx: 1, dy: 0))
        let t: CGFloat = 1 / 128
        let near = SideNotchContour.quarterTurn(at: t)
        let twice = SideNotchContour.quarterTurn(at: 2 * t)
        precondition(twice.point.x / near.point.x > 15.8) // Fourth-order approach to the edge.
        precondition(near.tangent.dx / near.tangent.dy < 0.00001)

        // Concentric handle geometry: shares the lower notch corner center and stays outside the contour.
        let shellSize = CGSize(width: 58, height: 400)
        let clearance: CGFloat = 20
        let handleBounds = CGRect(x: 0, y: 0, width: 64, height: 64)
        let defaultContour = SideNotchContour(edge: .right)
        let defaultHandle = defaultContour.handleGeometry(shellSize: shellSize, bottomClearance: clearance)
        let (_, defaultReach, defaultRise) = defaultContour.cornerDimensions(in: shellSize)
        precondition(defaultHandle.turnLeftInset == defaultReach)
        precondition(defaultHandle.leftInset == defaultReach)
        precondition(defaultHandle.bottomY == clearance)
        precondition(abs((defaultHandle.topY - clearance) - (defaultRise - 6.5)) < 0.001)
        let defaultPath = defaultHandle.path(in: handleBounds, edge: .right)
        let leftPath = defaultHandle.path(in: handleBounds, edge: .left)
        precondition(abs(defaultPath.boundingBoxOfPath.maxX - (handleBounds.maxX - 6.5)) < 0.001)
        precondition(abs(leftPath.boundingBoxOfPath.minX - (handleBounds.minX + 6.5)) < 0.001)
        precondition(abs(defaultPath.boundingBoxOfPath.width - leftPath.boundingBoxOfPath.width) < 0.001)
        precondition(abs(defaultPath.boundingBoxOfPath.height - leftPath.boundingBoxOfPath.height) < 0.001)
        let rightTrigger = defaultHandle.triggerRect(in: handleBounds, edge: .right)
        let leftTrigger = defaultHandle.triggerRect(in: handleBounds, edge: .left)
        precondition(abs(rightTrigger.maxX - handleBounds.maxX) < 0.001)
        precondition(abs(leftTrigger.minX - handleBounds.minX) < 0.001)
        precondition(rightTrigger.contains(CGPoint(x: handleBounds.maxX - 10, y: clearance + 6)))
        precondition(!rightTrigger.contains(CGPoint(x: handleBounds.maxX - 10, y: clearance + defaultContour.shoulder + 8)))

        let shellRect = CGRect(x: handleBounds.maxX - shellSize.width, y: clearance,
                               width: shellSize.width, height: shellSize.height)
        for radius in [0.0, 4.0, 8.0, 12.0, 18.0, 28.0, 40.0] {
            let contour = SideNotchContour(edge: .right, radius: radius)
            let notchPath = contour.path(in: shellRect)
            let g = contour.handleGeometry(shellSize: shellSize, bottomClearance: clearance)
            precondition(g.topY <= g.flatNotchBottomY - 6.5 + 0.001)
            let handleSample = CGPoint(x: handleBounds.maxX - (g.rightInset + g.horizontalRadius * 0.15625),
                                       y: g.bottomY + g.verticalRadius * 0.84375)
            precondition(!notchPath.contains(handleSample))
            precondition(!notchPath.contains(CGPoint(x: handleBounds.maxX - g.leftInset, y: g.topY)))
            precondition(!notchPath.contains(CGPoint(x: handleBounds.maxX - g.rightInset, y: g.bottomY)))
        }
    }
}
