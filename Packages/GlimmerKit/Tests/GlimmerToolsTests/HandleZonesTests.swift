import Testing
import simd
@testable import GlimmerTools

/// The zones of a box with handles, which decide both what a press does and the pointer shown before it
/// (SIBLINGS.md, "Komfort": the pointer says what will happen).
@Suite struct HandleZonesTests {
    /// A 200 × 100 box at (100, 100), unrotated: tl, tr, br, bl.
    let box: [SIMD2<Double>] = [SIMD2(100, 100), SIMD2(300, 100), SIMD2(300, 200), SIMD2(100, 200)]

    @Test func cornersEdgesAndInside() {
        #expect(HandleZones.zone(of: SIMD2(102, 99), corners: box, tolerance: 8, outsideRotates: true) == .corner(0))
        #expect(HandleZones.zone(of: SIMD2(300, 205), corners: box, tolerance: 8, outsideRotates: true) == .corner(2))
        // Anywhere along an edge, not only at its middle.
        #expect(HandleZones.zone(of: SIMD2(130, 103), corners: box, tolerance: 8, outsideRotates: true) == .edge(0))
        #expect(HandleZones.zone(of: SIMD2(296, 180), corners: box, tolerance: 8, outsideRotates: true) == .edge(1))
        #expect(HandleZones.zone(of: SIMD2(200, 150), corners: box, tolerance: 8, outsideRotates: true) == .inside)
    }

    /// A press outside a transform box turns it, however far out; nothing outside applies the transform.
    @Test func farOutsideATransformBoxRotatesAndNeverApplies() {
        for p in [SIMD2<Double>(80, 80), SIMD2(60, 150), SIMD2(-500, -500), SIMD2(5000, 5000), SIMD2(200, 400)] {
            #expect(HandleZones.zone(of: p, corners: box, tolerance: 8, outsideRotates: true) == .rotate)
        }
        // Once distorted (or for Crop), outside grabs nothing at all: still never "apply".
        #expect(HandleZones.zone(of: SIMD2(-500, -500), corners: box, tolerance: 8, outsideRotates: false) == .outside)
    }

    @Test func thePointerFollowsTheHandleAsDrawn() {
        #expect(HandleZones.resizeDirection(for: .corner(0), corners: box) == .diagonalDown)   // ↖ top-left
        #expect(HandleZones.resizeDirection(for: .corner(1), corners: box) == .diagonalUp)     // ↗ top-right
        #expect(HandleZones.resizeDirection(for: .edge(0), corners: box) == .vertical)
        #expect(HandleZones.resizeDirection(for: .edge(1), corners: box) == .horizontal)
        #expect(HandleZones.resizeDirection(for: .inside, corners: box) == nil)
        // Turned a quarter: the top edge is now on the right, and its pointer turns with it.
        let c = SIMD2<Double>(200, 150)
        let turned = box.map { p -> SIMD2<Double> in let v = p - c; return c + SIMD2(-v.y, v.x) }
        #expect(HandleZones.resizeDirection(for: .edge(0), corners: turned) == .horizontal)
        #expect(HandleZones.resizeDirection(for: .edge(1), corners: turned) == .vertical)
    }

    @Test func aDistortedQuadStillHasItsZones() {
        let quad: [SIMD2<Double>] = [SIMD2(100, 100), SIMD2(320, 80), SIMD2(300, 220), SIMD2(90, 200)]
        #expect(HandleZones.zone(of: SIMD2(318, 82), corners: quad, tolerance: 8, outsideRotates: false) == .corner(1))
        #expect(HandleZones.zone(of: SIMD2(200, 150), corners: quad, tolerance: 8, outsideRotates: false) == .inside)
        #expect(HandleZones.zone(of: SIMD2(400, 400), corners: quad, tolerance: 8, outsideRotates: false) == .outside)
    }

    /// A corner on or past the window's edge is grabbed where it is drawn, just inside (Jämmer 140ae92:
    /// a press on the edge resized the window and never reached the app).
    @Test func handlesPastTheEdgeAreGrabbedInside() {
        let box: [SIMD2<Double>] = [SIMD2(-50, -50), SIMD2(200, -50), SIMD2(200, 100), SIMD2(-50, 100)]
        let reach = { (p: SIMD2<Double>) in SIMD2(min(max(p.x, 12), 300), min(max(p.y, 12), 300)) }
        #expect(HandleZones.zone(of: SIMD2(13, 13), corners: box, tolerance: 6, outsideRotates: true, reach: reach) == .corner(0))
        #expect(HandleZones.zone(of: SIMD2(13, 13), corners: box, tolerance: 6, outsideRotates: true) == .inside)
        #expect(HandleZones.zone(of: SIMD2(100, 13), corners: box, tolerance: 6, outsideRotates: true, reach: reach) == .edge(0))
        #expect(HandleZones.zone(of: SIMD2(100, 60), corners: box, tolerance: 6, outsideRotates: true, reach: reach) == .inside)
    }

    /// COMFORT.md 75: the middle of a small box moves it; its corners still resize.
    @Test func aSmallBoxKeepsItsMiddle() {
        let box: [SIMD2<Double>] = [SIMD2(0, 0), SIMD2(12, 0), SIMD2(12, 12), SIMD2(0, 12)]
        #expect(HandleZones.zone(of: SIMD2(6, 6), corners: box, tolerance: 8, outsideRotates: true) == .inside)
        #expect(HandleZones.zone(of: SIMD2(0.5, 0.5), corners: box, tolerance: 8, outsideRotates: true) == .corner(0))
        let large: [SIMD2<Double>] = [SIMD2(0, 0), SIMD2(200, 0), SIMD2(200, 100), SIMD2(0, 100)]
        #expect(HandleZones.zone(of: SIMD2(100, 4), corners: large, tolerance: 8, outsideRotates: true) == .edge(0))
    }
}
