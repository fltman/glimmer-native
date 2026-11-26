import CoreGraphics
import Foundation
import GlimmerCore
@testable import GlimmerRender
import Metal
import Testing

/// Rendered styles leave out their tiles that show nothing (`EmptyTileCheck`, `LayerStyleRenderer.leavesOutEmptyTiles`):
/// the same bytes on screen, in an export and in a PSD, with fewer textures kept (2026-11-26).
@Suite struct EmptyStyleTilesTests {
    /// Two small squares at opposite corners of one layer, so its styles' region is mostly empty tiles; every spatial
    /// style, the shadow in Multiply and the glow in Screen as they come, and edges off the tile grid.
    static func document(distance: Double = 20, at second: SIMD2<Int> = SIMD2(789, 613)) -> DocumentState {
        var grid = TileGrid.solid(SIMD4(0.8, 0.2, 0.1, 1), covering: PixelRect(x: 37, y: 61, width: 100, height: 90))
        for (c, t) in TileGrid.solid(SIMD4(0.1, 0.5, 0.3, 1), covering: PixelRect(x: second.x, y: second.y, width: 120, height: 110)).tiles {
            grid[c] = t
        }
        var layer = Layer(name: "Squares", content: .raster(grid))
        var shadow = ShadowEffect(); shadow.distance = distance; shadow.size = 12
        layer.effects.dropShadow = shadow
        layer.effects.outerGlow = GlowEffect()
        var inner = ShadowEffect(); inner.distance = 6; inner.size = 4
        layer.effects.innerShadow = inner
        layer.effects.stroke = StrokeEffect()
        // 1024 × 1024: HostileImageTests measures the whole test process's memory while suites run side by side.
        return DocumentState(width: 1024, height: 1024, layers: [
            Layer(name: "White", content: .fill(.solid(SRGBColor(1, 1, 1)))), layer,
        ])
    }

    static func pixels(_ compositor: DocumentCompositor, _ state: DocumentState) throws -> Data {
        let (buffer, _, _) = try compositor.renderPixels(state)
        return Data(bytes: buffer.contents(), count: buffer.length)
    }

    static func withoutTheCheck<T>(_ body: () throws -> T) rethrows -> T {
        try LayerStyleRenderer.$leavesOutEmptyTiles.withValue(false, operation: body)
    }

    /// One texture tile of these pixels: zero everywhere but `set`.
    static func tile(_ set: [(index: Int, bits: UInt16)]) throws -> Tile {
        var px = [UInt16](repeating: 0, count: TileGeometry.size * TileGeometry.size * 4)
        for s in set { px[s.index] = s.bits }
        let texture = try TileTexture.makeTexture()
        px.withUnsafeBytes { texture.replace(region: MTLRegionMake2D(0, 0, TileGeometry.size, TileGeometry.size), mipmapLevel: 0,
                                             withBytes: $0.baseAddress!, bytesPerRow: TileGeometry.bytesPerRow) }
        return .texture(TileTexture(texture))
    }

    /// Only a tile of zero bits is left out: one bit anywhere keeps it, -0, a denormal, a colour under zero alpha and
    /// NaN included, and the last pixel as well as the first. Solid tiles are not looked at, and a tile put in place
    /// of the checked one since is kept.
    @Test func onlyTilesOfZeroBitsAreLeftOut() throws {
        let ctx = try context()
        let pipelines = try ctx.tilePipelines()
        let last = TileGeometry.size * TileGeometry.size * 4 - 1
        let kept: [(String, [(index: Int, bits: UInt16)])] = [
            ("-0", [(0, 0x8000)]), ("a denormal", [(4, 0x0001)]), ("red under zero alpha", [(0, Float16(0.5).bitPattern)]),
            ("NaN", [(9, 0x7E00)]), ("the last pixel's alpha", [(last, Float16(1).bitPattern)]), ("the first pixel's red", [(0, 0x3C00)]),
        ]
        var grid = TileGrid()
        grid[TileCoord(0, 0)] = try Self.tile([])
        grid[TileCoord(1, 0)] = .solid(.zero)
        for (i, k) in kept.enumerated() { grid[TileCoord(i, 1)] = try Self.tile(k.1) }
        var other = TileGrid()
        other[TileCoord(0, 0)] = try Self.tile([])
        let cb = try #require(ctx.commandQueue.makeCommandBuffer())
        let check = EmptyTileCheck([grid, other], pipelines: pipelines, commandBuffer: cb)
        cb.commit(); cb.waitUntilCompleted()
        other[TileCoord(0, 0)] = try Self.tile([])   // a newer tile in the checked one's place
        let out = check.apply(to: [grid, other])
        #expect(out[0][TileCoord(0, 0)] == nil, "zero bits: left out")
        if case .solid = out[0][TileCoord(1, 0)] {} else { Issue.record("a solid tile stays as it is") }
        for (i, k) in kept.enumerated() {
            let before = try #require(grid[TileCoord(i, 1)]), after = try #require(out[0][TileCoord(i, 1)], "\(k.0): kept")
            #expect(after.pixels().map(\.bitPattern) == before.pixels().map(\.bitPattern), "\(k.0): the same bits")
        }
        #expect(out[1][TileCoord(0, 0)] != nil, "a tile put in place since the check is kept")
    }

    /// On screen: the same bytes with and without the check, and fewer style textures with it.
    @Test func theCompositeIsTheSameBytes() throws {
        let ctx = try context()
        let state = Self.document()
        let with = try DocumentCompositor(context: ctx)
        let checked = try Self.pixels(with, state)
        let without = try DocumentCompositor(context: ctx)
        let plain = try Self.withoutTheCheck { try Self.pixels(without, state) }
        #expect(checked == plain)
        let a = with.memory["effectsBytes"]!, b = without.memory["effectsBytes"]!
        #expect(a > 0 && a * 2 < b, "the empty tiles' textures are gone: \(a) against \(b) bytes")
        #expect(with.effectsTileContent["effectsEmptyTextures"] == 0)
        #expect(without.effectsTileContent["effectsEmptyTextures"]! > 0)
    }

    /// Export and the PSD save: the same bytes with and without the check (both flatten with a compositor of their own).
    @Test func exportAndThePSDSaveAreTheSameBytes() throws {
        let ctx = try context()
        let state = Self.document()
        func png(_ image: CGImage) -> Data? { image.dataProvider?.data as Data? }
        let flat = try png(ImageExporter.flatten(state, context: ctx))
        let flatPlain = try Self.withoutTheCheck { try png(ImageExporter.flatten(state, context: ctx)) }
        #expect(flat != nil && flat == flatPlain, "export")
        let psd = try PSDExport.data(for: state, depth: 16, context: ctx).data
        let psdPlain = try Self.withoutTheCheck { try PSDExport.data(for: state, depth: 16, context: ctx).data }
        #expect(psd == psdPlain, "PSD save")
    }

    /// A tile left out empty comes back when the style or the layer reaches it again: the next render of the same
    /// compositor draws as one that never left anything out.
    @Test func aStyleOrLayerChangedAfterwardsDrawsAsWithoutTheCheck() throws {
        let ctx = try context()
        let compositor = try DocumentCompositor(context: ctx)
        _ = try Self.pixels(compositor, Self.document())
        for (name, changed) in [("a longer shadow", Self.document(distance: 300)), ("a moved square", Self.document(at: SIMD2(450, 500))),
                                ("back as it was", Self.document())] {
            let after = try Self.pixels(compositor, changed)
            let fresh = try DocumentCompositor(context: ctx)
            #expect(try Self.withoutTheCheck { try Self.pixels(fresh, changed) } == after, "\(name)")
        }
    }

    /// The time of a style slider drag (20 renders, the shadow longer each time) on a 4000×3000 document, with and
    /// without the check, and the style textures kept (run with GLIMMER_BENCH=1; prints, asserts nothing).
    @Test(.enabled(if: ProcessInfo.processInfo.environment["GLIMMER_BENCH"] != nil))
    func benchmarkStyleSliderDrag() throws {
        let ctx = try context()
        func states() -> [DocumentState] {
            (0..<20).map { i in
                var s = Self.document(distance: 20 + Double(i) * 5, at: SIMD2(3600, 2700))
                s = DocumentState(width: 4000, height: 3000, layers: s.layers)
                return s
            }
        }
        // Each warmed up first (pipelines, pools), and taken in turn twice, so neither pays for being first.
        for check in [true, false, true, false] {
            let compositor = try DocumentCompositor(context: ctx)
            let steps = states()
            func render(_ s: DocumentState, revision: Int) {
                let cb = ctx.commandQueue.makeCommandBuffer()!
                compositor.update(s, coords: s.bounds.tileCoords, commandBuffer: cb, revision: revision)
                cb.commit(); cb.waitUntilCompleted()
            }
            let run = {
                render(steps[0], revision: 1)
                let t0 = Date()
                for (i, s) in steps.enumerated().dropFirst() { render(s, revision: i + 1) }
                return Date().timeIntervalSince(t0) / Double(steps.count - 1)
            }
            let seconds = check ? run() : Self.withoutTheCheck(run)
            print("style drag, check \(check ? "on " : "off"): \(String(format: "%.1f", seconds * 1000)) ms a step; style textures \(compositor.memory["effectsBytes"]! >> 20) MiB")
        }
    }
}
