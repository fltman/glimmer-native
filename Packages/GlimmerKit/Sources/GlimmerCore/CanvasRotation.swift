import Foundation

/// Image › Rotate › Arbitrary… (Photoshop's Image Rotation › Arbitrary): the whole image turned by an angle about the
/// canvas centre, on a canvas that grows to hold all of it. Positive degrees turn clockwise on screen (y runs down).
public struct CanvasRotation: Equatable, Sendable {
    public let width: Int
    public let height: Int
    /// From the old canvas to the new one: the old centre lands on the new centre.
    public let transform: AffineTransform

    public init(width w: Int, height h: Int, degrees: Double) {
        let r = degrees * .pi / 180
        // Exact quarter turns stay exact (cos 90° is 6e-17, not 0).
        func clean(_ v: Double) -> Double { abs(v) < 1e-12 ? 0 : abs(abs(v) - 1) < 1e-12 ? (v > 0 ? 1 : -1) : v }
        let c = clean(cos(r)), s = clean(sin(r))
        let nw = abs(Double(w) * c) + abs(Double(h) * s), nh = abs(Double(w) * s) + abs(Double(h) * c)
        // Up to the next whole pixel, but a size that is whole within rounding stays as it is.
        func whole(_ v: Double) -> Int { max(1, Int((v - 1e-6).rounded(.up))) }
        width = whole(nw); height = whole(nh)
        let cx = Double(w) / 2, cy = Double(h) / 2, ncx = Double(width) / 2, ncy = Double(height) / 2
        transform = AffineTransform(a: c, b: s, c: -s, d: c, tx: ncx - c * cx + s * cy, ty: ncy - s * cx - c * cy)
    }
}
