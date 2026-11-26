import Foundation
import GlimmerCore
import Testing

/// `Tile.content` says what a tile's pixels amount to by the rules `Tile.make` uses: nothing to show (every alpha
/// zero), one colour throughout, or varied (2026-11-26; for the memory report, and for keeping such tiles as solid
/// tiles or none).
@Suite struct TileContentTests {
    static func tile(_ pixel: (Int) -> SIMD4<Float16>) -> [Float16] {
        let n = TileGeometry.size * TileGeometry.size
        var p = [Float16](repeating: 0, count: n * 4)
        for i in 0..<n { let v = pixel(i); p[i * 4] = v.x; p[i * 4 + 1] = v.y; p[i * 4 + 2] = v.z; p[i * 4 + 3] = v.w }
        return p
    }

    /// What `make` makes of the same pixels, in the same terms.
    static func made(_ p: [Float16]) -> Tile.Content {
        switch p.withUnsafeBytes({ Tile.make(pixels: $0.baseAddress!, bytesPerRow: TileGeometry.bytesPerRow) }) {
        case nil: .empty
        case .solid(let c)?: .uniform(c)
        case .texture?: .varied
        }
    }

    @Test func itAgreesWithMake() {
        let last = TileGeometry.size * TileGeometry.size - 1
        let cases: [(String, [Float16], Tile.Content)] = [
            ("all zero", Self.tile { _ in .zero }, .empty),
            ("colour but no alpha", Self.tile { _ in SIMD4(0.5, 0.2, 0.1, 0) }, .empty),
            ("negative zero alpha here and there", Self.tile { i in SIMD4(0, 0, 0, i % 3 == 0 ? -0.0 : 0) }, .empty),
            ("one colour", Self.tile { _ in SIMD4(0.6035, 0.1, 0.01, 1) }, .uniform(SIMD4(Float(Float16(0.6035)), Float(Float16(0.1)), Float(Float16(0.01)), 1))),
            ("one colour, half see-through", Self.tile { _ in SIMD4(0.3, 0.3, 0.3, 0.5) }, .uniform(SIMD4(Float(Float16(0.3)), Float(Float16(0.3)), Float(Float16(0.3)), 0.5))),
            ("one pixel differs at the very end", Self.tile { i in i == last ? SIMD4(1, 0, 0, 1) : SIMD4(0, 0, 1, 1) }, .varied),
            ("one pixel shows at the very end", Self.tile { i in i == last ? SIMD4(0, 0, 0, 0.001) : .zero }, .varied),
            ("only the colour differs", Self.tile { i in SIMD4(i == 4000 ? 0.5 : 0.4, 0, 0, 1) }, .varied),
            ("NaN alpha shows", Self.tile { i in SIMD4(0, 0, 0, i == 77 ? .nan : 0) }, .varied),
        ]
        for (name, pixels, expected) in cases {
            #expect(Tile.content(of: pixels) == expected, "\(name)")
            #expect(Tile.content(of: pixels) == Self.made(pixels), "\(name): as make has it")
        }
    }
}
