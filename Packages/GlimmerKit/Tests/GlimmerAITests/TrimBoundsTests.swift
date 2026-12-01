import Testing
@testable import GlimmerAI
import GlimmerCore

/// Image › Trim Transparent Edges cuts the canvas to what isn't transparent (RGBAImage.opaqueBounds).
@Suite struct TrimBoundsTests {
    @Test func theBoundsHoldEveryPixelThatIsNotTransparent() {
        var image = RGBAImage(width: 10, height: 8, fill: .zero)
        func paint(_ x: Int, _ y: Int, alpha: Float) { image.pixels[(y * 10 + x) * 4 + 3] = alpha }
        paint(2, 3, alpha: 1)
        paint(7, 5, alpha: 0.2)
        #expect(image.opaqueBounds == PixelRect(x: 2, y: 3, width: 6, height: 3))
        // Less than half an 8-bit step is transparent, as it would be in a PNG.
        paint(9, 0, alpha: 0.001)
        #expect(image.opaqueBounds == PixelRect(x: 2, y: 3, width: 6, height: 3))
        #expect(RGBAImage(width: 4, height: 4, fill: .zero).opaqueBounds == nil)
        #expect(RGBAImage(width: 4, height: 4, fill: SIMD4(1, 1, 1, 1)).opaqueBounds == PixelRect(x: 0, y: 0, width: 4, height: 4))
    }
}
