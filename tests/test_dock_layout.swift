import CoreGraphics

@main
struct DockLayoutTests {
    static func main() {
        let screen = CGRect(x: -1600, y: 200, width: 1600, height: 1000)
        let dock = CGRect(x: -1200, y: 200, width: 800, height: 52)
        let normal = DockPlacement(screen: screen, dock: dock, wasLifted: false)
        precondition(!normal.lifted)
        precondition(normal.side(width: 200, height: 76, left: true).maxX == dock.minX - 9)
        precondition(normal.side(width: 200, height: 76, left: false).minX == dock.maxX + 9)
        let middle = normal.above(width: 600, height: 76, clearance: 48)
        precondition(middle.midX == dock.midX && middle.minY == dock.maxY + 9)

        let interaction = normal.side(width: 900, height: 76, left: true)
        let shortcut = normal.side(width: 76, height: 76, left: false)
        precondition(interaction.width == normal.leftWidth && shortcut.width == 76)
        precondition(interaction.minY == shortcut.minY && interaction.height == shortcut.height)

        let wide = CGRect(x: -1480, y: 200, width: 1360, height: 75)
        let lifted = DockPlacement(screen: screen, dock: wide, wasLifted: false)
        precondition(lifted.lifted)
        let unified = lifted.above(width: 1101, height: 76)
        precondition(unified.width == 1101 && unified.minY == wide.maxY + 9)
        let split = lifted.splitAbove(leftWidth: 562, rightWidth: 510, height: 76)
        precondition(split.left.minY == unified.minY && split.right.minY == unified.minY)
        precondition(split.right.minX - split.left.maxX == 9)
        precondition(split.left.width == 562 && split.right.width == 510)

        let threshold = CGRect(x: -1440, y: 200, width: 1280, height: 65)
        precondition(!DockPlacement(screen: screen, dock: threshold, wasLifted: false).lifted)
        precondition(DockPlacement(screen: screen, dock: threshold, wasLifted: true).lifted)
        precondition(!DockPlacement(screen: screen, dock: dock, wasLifted: true).lifted)

        let leftDock = CGRect(x: screen.minX, y: screen.minY + 80, width: 50, height: 850)
        let vertical = DockPlacement(screen: screen, dock: leftDock, wasLifted: false)
        let bottom = vertical.bottomBesideSideDock(.left, width: 1101, height: 76)
        precondition(bottom.width == 1101 && bottom.minY == screen.minY + 2)
        precondition(bottom.minX >= leftDock.maxX + 9 && bottom.maxX <= screen.maxX - 10)
        let maximum = vertical.bottomBesideSideDock(.left, width: screen.width, height: 76)
        precondition(maximum.minX == leftDock.maxX + 9 && maximum.maxX == screen.maxX - 10)

        let rightDock = CGRect(x: screen.maxX - 50, y: screen.minY + 80, width: 50, height: 850)
        let mirrored = DockPlacement(screen: screen, dock: rightDock, wasLifted: false)
        let fromRight = mirrored.bottomBesideSideDock(.right, width: 1101, height: 76)
        precondition(fromRight.width == 1101 && fromRight.minY == bottom.minY)
        precondition(fromRight.maxX <= rightDock.minX - 9 && fromRight.minX >= screen.minX + 10)
        let fullFromRight = mirrored.bottomBesideSideDock(.right, width: screen.width, height: 76)
        precondition(fullFromRight.minX == screen.minX + 10 && fullFromRight.maxX == rightDock.minX - 9)

        var options = DockPlacement.Options()
        options.dockGap = 18
        options.sideMargin = 24
        options.bottomMargin = 7
        options.horizontal = .outerEdge
        options.vertical = .dockTop
        let adjusted = DockPlacement(screen: screen, dock: dock, wasLifted: false, options: options)
        let leftBar = adjusted.side(width: 180, height: 76, left: true, visibleHeight: 44)
        let rightBar = adjusted.side(width: 180, height: 76, left: false, visibleHeight: 44)
        precondition(leftBar.minX == screen.minX + 24 && rightBar.maxX == screen.maxX - 24)
        precondition(leftBar.minY == dock.maxY - 44 + 7 && rightBar.minY == leftBar.minY)
        precondition(adjusted.above(width: 450, height: 76).minY == dock.maxY + 18)
        options.horizontal = .nearDock
        let near = DockPlacement(screen: screen, dock: dock, wasLifted: false, options: options)
        precondition(near.side(width: 180, height: 76, left: true).maxX == dock.minX - 18)
        precondition(near.side(width: 180, height: 76, left: false).minX == dock.maxX + 18)
        let nearSide = DockPlacement(screen: screen, dock: leftDock, wasLifted: false, options: options)
        precondition(nearSide.bottomBesideSideDock(.left, width: 180, height: 76).minX == leftDock.maxX + 18)
    }
}
