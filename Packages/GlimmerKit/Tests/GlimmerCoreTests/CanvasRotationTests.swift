import Testing
@testable import GlimmerCore

/// Image › Rotate › Arbitrary…: the new canvas size, and the old canvas centred on it.
@Suite struct CanvasRotationTests {
    @Test(arguments: [(0.0, 200, 100), (90.0, 100, 200), (45.0, 213, 213), (-30.0, 224, 187), (180.0, 200, 100), (-90.0, 100, 200)])
    func theCanvasGrowsToHoldTheTurnedImage(degrees: Double, width: Int, height: Int) {
        let r = CanvasRotation(width: 200, height: 100, degrees: degrees)
        #expect(r.width == width && r.height == height, "\(degrees)°: \(r.width) × \(r.height)")
        // The old centre is the new centre, and every old corner is inside the new canvas.
        let centre = r.transform.apply(SIMD2(100, 50))
        #expect(abs(centre.x - Double(r.width) / 2) < 1e-9 && abs(centre.y - Double(r.height) / 2) < 1e-9)
        for p in [SIMD2(0.0, 0.0), SIMD2(200, 0), SIMD2(200, 100), SIMD2(0, 100)] {
            let q = r.transform.apply(p)
            #expect(q.x > -1e-6 && q.y > -1e-6 && q.x < Double(r.width) + 1e-6 && q.y < Double(r.height) + 1e-6, "\(degrees)°: \(p) → \(q)")
        }
    }

    /// A quarter turn clockwise is Image › Rotate 90° Clockwise's own transform: (x, y) → (h − y, x).
    @Test func aQuarterTurnIsRotateRight() {
        let r = CanvasRotation(width: 200, height: 100, degrees: 90)
        #expect(r.transform.apply(SIMD2(10, 20)) == SIMD2(80, 10))
    }
}
