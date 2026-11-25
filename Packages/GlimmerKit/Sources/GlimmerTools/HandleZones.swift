import simd

/// Where a point is relative to a box with handles (Free Transform, Crop): one answer used both by
/// what a press does and by the pointer shown before it (SIBLINGS.md, "Komfort": the pointer says
/// what will happen), so the two can't disagree.
public enum HandleZone: Equatable, Sendable {
    /// A corner handle: 0 top-left, 1 top-right, 2 bottom-right, 3 bottom-left (before rotation).
    case corner(Int)
    /// Anywhere along an edge, not only at its middle: 0 top, 1 right, 2 bottom, 3 left.
    case edge(Int)
    case inside
    /// Outside a transform box: a press turns it. A transform is never applied by a press,
    /// however far out (it used to be, beyond about 32 points, which a slightly wide grab hit).
    case rotate
    /// Outside, where a press grabs nothing of the box (Crop draws a new one there).
    case outside
}

/// Which way a resize pointer points, on screen (y down).
public enum ResizeDirection: Equatable, Sendable {
    case horizontal, vertical
    /// ↖↘ (top-left to bottom-right)
    case diagonalDown
    /// ↗↙
    case diagonalUp
}

public enum HandleZones {
    /// The zone of `p` for a box with `corners` (tl, tr, br, bl; any rotation or a convex quad),
    /// handles within `tolerance` (document units). `outsideRotates`: a transform box in
    /// scale-and-rotate mode turns when pressed outside; otherwise outside grabs nothing.
    /// `reach`: where the handles are grabbed, when not where the box is. A corner on or past the window's
    /// edge is moved just inside it, because a press there is the window's (macOS resizes the window from
    /// its edge, and the press never reaches the app: Jämmer 140ae92). Nil: the corners themselves.
    public static func zone(of p: SIMD2<Double>, corners: [SIMD2<Double>], tolerance: Double, outsideRotates: Bool,
                            reach: ((SIMD2<Double>) -> SIMD2<Double>)? = nil) -> HandleZone {
        guard corners.count == 4 else { return .outside }
        let handles = reach.map { corners.map($0) } ?? corners
        // A small box keeps its middle for moving (COMFORT.md 75): with handles grabbing within `tolerance`
        // of every edge, a box under three tolerances across had no middle left, and a press there resized it.
        let short = min(simd_distance(corners[0], corners[1]), simd_distance(corners[1], corners[2]))
        if short < 3 * tolerance, contains(p, corners) {
            let nearestEdge = (0..<4).map { distance(p, toSegment: corners[$0], corners[($0 + 1) % 4]) }.min() ?? 0
            if nearestEdge >= short / 4 { return .inside }
        }
        if let i = handles.firstIndex(where: { simd_distance($0, p) < tolerance }) { return .corner(i) }
        var best: (index: Int, distance: Double)?
        for i in 0..<4 {
            let d = distance(p, toSegment: handles[i], handles[(i + 1) % 4])
            if d < tolerance, d < (best?.distance ?? .infinity) { best = (i, d) }
        }
        if let best { return .edge(best.index) }
        if contains(p, corners) { return .inside }
        return outsideRotates ? .rotate : .outside
    }

    /// The pointer for a corner or an edge, from where the handle lies relative to the box's centre,
    /// so a rotated box gets the pointer that matches the handle as it is drawn.
    public static func resizeDirection(for zone: HandleZone, corners: [SIMD2<Double>]) -> ResizeDirection? {
        guard corners.count == 4 else { return nil }
        let centre = corners.reduce(SIMD2<Double>.zero, +) / 4
        let handle: SIMD2<Double>
        switch zone {
        case .corner(let i): handle = corners[i]
        case .edge(let i): handle = (corners[i] + corners[(i + 1) % 4]) / 2
        default: return nil
        }
        let v = handle - centre
        guard simd_length(v) > 0 else { return nil }
        // The angle of the handle's direction, folded to 0..<180 (a resize pointer points both ways).
        var a = atan2(v.y, v.x) * 180 / .pi
        if a < 0 { a += 180 }
        if a >= 180 { a -= 180 }
        switch a {
        case ..<22.5, 157.5...: return .horizontal
        case 22.5..<67.5: return .diagonalDown      // y down: right and down
        case 67.5..<112.5: return .vertical
        default: return .diagonalUp
        }
    }

    static func distance(_ p: SIMD2<Double>, toSegment a: SIMD2<Double>, _ b: SIMD2<Double>) -> Double {
        let ab = b - a
        let len2 = simd_length_squared(ab)
        guard len2 > 0 else { return simd_distance(p, a) }
        let t = min(max(simd_dot(p - a, ab) / len2, 0), 1)
        return simd_distance(p, a + t * ab)
    }

    static func contains(_ p: SIMD2<Double>, _ c: [SIMD2<Double>]) -> Bool {
        var sign = 0.0
        for i in 0..<4 {
            let a = c[i], b = c[(i + 1) % 4]
            let cross = (b.x - a.x) * (p.y - a.y) - (b.y - a.y) * (p.x - a.x)
            if cross != 0 {
                if sign == 0 { sign = cross } else if (cross > 0) != (sign > 0) { return false }
            }
        }
        return true
    }
}
