import CoreGraphics

/// Shared geometry for the edge-anchored island transition. Native controls
/// retain their expanded size while the surrounding silhouette changes shape.
struct SideNotchMorph {
    let expanded: CGRect
    let edge: SideNotchEdge
    let radius: CGFloat
    let controlsClearance: CGFloat
    let bottomClearance: CGFloat

    var collapsed: CGRect {
        let width = controlsClearance + min(6, max(1, expanded.width - controlsClearance))
        let height = min(48, max(1, expanded.height - bottomClearance)) + bottomClearance
        return CGRect(x: edge == .right ? expanded.maxX - width : expanded.minX,
                      y: expanded.midY - height / 2, width: width, height: height)
    }

    var collapsedRadius: CGFloat { min(radius, 6) }

    func shell(in area: CGRect) -> CGRect {
        CGRect(x: area.minX + (edge == .right ? controlsClearance : 0),
               y: area.minY + bottomClearance,
               width: max(1, area.width - controlsClearance),
               height: max(1, area.height - bottomClearance))
    }

    func progress(at frame: CGRect) -> CGFloat {
        min(1, max(0, (frame.height - collapsed.height) / max(1, expanded.height - collapsed.height)))
    }

    func nativeContentRect(at frame: CGRect, padding: CGSize) -> CGRect {
        let original = shell(in: expanded)
        let current = shell(in: frame)
        return original.insetBy(dx: min(padding.width, original.width / 2),
                                dy: min(padding.height + 2 * radius, original.height / 2))
            .offsetBy(dx: -current.minX, dy: -current.minY)
    }

    static func smooth(_ value: CGFloat, from start: CGFloat, to end: CGFloat) -> CGFloat {
        let t = min(1, max(0, (value - start) / (end - start)))
        return t * t * (3 - 2 * t)
    }

    func shellOpacity(at frame: CGRect) -> CGFloat {
        Self.smooth(progress(at: frame), from: 0, to: 0.14)
    }

    func contentOpacity(at frame: CGRect) -> CGFloat {
        Self.smooth(progress(at: frame), from: 0.58, to: 0.96)
    }

    func offsetBy(dx: CGFloat, dy: CGFloat) -> Self {
        Self(expanded: expanded.offsetBy(dx: dx, dy: dy), edge: edge, radius: radius,
             controlsClearance: controlsClearance, bottomClearance: bottomClearance)
    }
}
