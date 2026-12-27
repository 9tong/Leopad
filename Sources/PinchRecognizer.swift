import CoreGraphics
import Foundation

/// Turns raw multi-finger positions into "pinch in" / "spread out". Fires once per gesture.
struct PinchRecognizer {
    enum Event { case pinchIn, spreadOut }

    var minFingers = 4
    // A light pinch or spread counts only while the hand stays in place, so four-finger swipes don't trigger it.
    var lightIn: CGFloat = 0.84, lightOut: CGFloat = 1.15
    var steady: CGFloat = 0.2
    // A clear one always counts.
    var inRatio: CGFloat = 0.78, outRatio: CGFloat = 1.3

    private var fingers = 0
    private var startSpread: CGFloat = 0
    /// Progress so far. It survives a finger joining, leaving or briefly dropping out mid-gesture.
    private var ratio: CGFloat = 1
    private var startCenter = CGPoint.zero
    private var moved = CGVector.zero
    private var fired = false
    private(set) var maxFingers = 0
    private(set) var minRatio: CGFloat = 1
    private(set) var maxRatio: CGFloat = 1
    private(set) var maxTravel: CGFloat = 0

    init() {}

    mutating func feed(_ points: [CGPoint]) -> Event? {
        guard points.count >= minFingers else {
            fingers = 0
            // Wait for a real lift before arming again; fingers rarely leave at the same moment.
            if points.count <= 1 { fired = false; ratio = 1; moved = .zero; maxTravel = 0; maxFingers = 0; minRatio = 1; maxRatio = 1 }
            return nil
        }
        maxFingers = max(maxFingers, points.count)
        let spread = Self.spread(points), center = Self.center(points)
        if points.count != fingers {
            fingers = points.count
            startSpread = spread / ratio
            startCenter = CGPoint(x: center.x - moved.dx, y: center.y - moved.dy)
            return nil
        }
        guard startSpread > 0.01 else { return nil }
        ratio = spread / startSpread
        moved = CGVector(dx: center.x - startCenter.x, dy: center.y - startCenter.y)
        let travel = hypot(moved.dx, moved.dy), light = travel < steady
        maxTravel = max(maxTravel, travel)
        minRatio = min(minRatio, ratio); maxRatio = max(maxRatio, ratio)
        guard !fired else { return nil }
        if ratio < (light ? lightIn : inRatio) { fired = true; return .pinchIn }
        if ratio > (light ? lightOut : outRatio) { fired = true; return .spreadOut }
        return nil
    }

    static func spread(_ pts: [CGPoint]) -> CGFloat {
        let c = center(pts)
        return pts.map { hypot($0.x - c.x, $0.y - c.y) }.reduce(0, +) / CGFloat(pts.count)
    }

    static func center(_ pts: [CGPoint]) -> CGPoint {
        let n = CGFloat(pts.count)
        return CGPoint(x: pts.map(\.x).reduce(0, +) / n, y: pts.map(\.y).reduce(0, +) / n)
    }
}
