import CoreGraphics

/// Geometry of one page. Drawing and hit testing both use it, so they cannot disagree.
struct GridMetrics: Equatable {
    var rect: CGRect
    var cols: Int
    var rows: Int

    var capacity: Int { cols * rows }
    var cell: CGSize { CGSize(width: rect.width / CGFloat(cols), height: rect.height / CGFloat(rows)) }
    var iconSize: CGFloat { max(32, min(cell.width * 0.62, cell.height - 44, 112)) }

    func frame(_ i: Int) -> CGRect {
        CGRect(x: rect.minX + CGFloat(i % cols) * cell.width,
               y: rect.minY + CGFloat(i / cols) * cell.height,
               width: cell.width, height: cell.height)
    }

    func iconFrame(_ i: Int) -> CGRect {
        let f = frame(i), s = iconSize
        return CGRect(x: f.midX - s / 2, y: f.midY - s / 2 - 12, width: s, height: s)
    }

    func badgeFrame(_ i: Int) -> CGRect {
        let f = iconFrame(i)
        return CGRect(x: f.minX - 10, y: f.minY - 10, width: 28, height: 28)
    }

    struct Hit: Equatable {
        var index: Int
        var fraction: CGFloat
        var onIcon: Bool
        var onBadge: Bool
    }

    func hit(_ p: CGPoint) -> Hit? {
        guard rect.contains(p) else { return nil }
        let c = min(Int((p.x - rect.minX) / cell.width), cols - 1)
        let r = min(Int((p.y - rect.minY) / cell.height), rows - 1)
        let i = r * cols + c
        let f = frame(i)
        // The label below the icon is clickable too.
        let icon = iconFrame(i)
        let target = CGRect(x: icon.minX, y: icon.minY, width: icon.width, height: icon.height + 28)
        return Hit(index: i, fraction: (p.x - f.minX) / f.width,
                   onIcon: target.contains(p), onBadge: badgeFrame(i).contains(p))
    }
}
