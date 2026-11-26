import Foundation
import GlimmerCore
@testable import GlimmerRender
import Metal
import Testing

/// `DocumentCompositor.rasterize` renders straight into the new layer tiles (profile 2026-11-26). It must give
/// the very pixels the old path gave (a composite texture per tile, its mip levels, a copy of level 0), for
/// Pattern Fill, Rasterize Layer and Merge Group, and make no textures of its own that grow with the document.
@Suite struct RasterizeTests {
    /// The old path, kept here as the reference: render into the compositor's cache, then copy level 0 out.
    static func oldRasterize(_ layer: Layer, bounds: PixelRect, blendSpace: BlendSpace, context: MetalContext) throws -> TileGrid {
        var solo = layer
        solo.isVisible = true
        solo.opacity = 1
        solo.blendMode = layer.isGroup && layer.blendMode == .passThrough ? .passThrough : .normal
        solo.mask = nil
        solo.isClipped = false
        solo.effects = LayerEffects()
        let state = DocumentState(width: max(1, bounds.maxX), height: max(1, bounds.maxY), blendSpace: blendSpace, layers: [solo])
        let compositor = try DocumentCompositor(context: context)
        let coords = bounds.tileCoords
        var grid = TileGrid()
        for batch in stride(from: 0, to: coords.count, by: 64) {
            let slice = Array(coords[batch..<min(batch + 64, coords.count)])
            let cb = try #require(context.commandQueue.makeCommandBuffer())
            compositor.update(state, coords: slice, commandBuffer: cb)
            let blit = try #require(cb.makeBlitCommandEncoder())
            for coord in slice {
                guard let source = compositor.texture(at: coord) else { continue }
                let tile = try TileTexture.makeTexture(device: context.device)
                blit.copy(from: source, sourceSlice: 0, sourceLevel: 0, to: tile, destinationSlice: 0,
                          destinationLevel: 0, sliceCount: 1, levelCount: 1)
                grid[coord] = .texture(TileTexture(tile))
            }
            blit.endEncoding()
            cb.commit()
            cb.waitUntilCompleted()
        }
        return grid
    }

    static func bytes(_ tile: Tile) -> [UInt8] {
        switch tile {
        case .solid(let c):
            return withUnsafeBytes(of: SIMD4<Float16>(Float16(c.x), Float16(c.y), Float16(c.z), Float16(c.w))) { Array($0) }
        case .texture(let t):
            var out = [UInt8](repeating: 0, count: TileGeometry.byteCount)
            out.withUnsafeMutableBytes {
                t.texture.getBytes($0.baseAddress!, bytesPerRow: TileGeometry.bytesPerRow,
                                   from: MTLRegionMake2D(0, 0, TileGeometry.size, TileGeometry.size), mipmapLevel: 0)
            }
            return out
        }
    }

    /// Both paths, tile by tile: the same tiles, and the same bytes in each.
    static func expectSame(_ layer: Layer, bounds: PixelRect, blendSpace: BlendSpace = .linear, _ what: String) throws {
        let ctx = try context()
        let old = try oldRasterize(layer, bounds: bounds, blendSpace: blendSpace, context: ctx)
        let new = try DocumentCompositor.rasterize(layer, bounds: bounds, blendSpace: blendSpace, context: ctx)
        let coords = bounds.tileCoords
        #expect(coords.filter { old[$0] != nil } == coords.filter { new[$0] != nil }, "\(what): other tiles")
        #expect(coords.contains { old[$0] != nil }, "\(what): nothing rendered, so nothing compared")
        for coord in coords {
            guard let a = old[coord], let b = new[coord] else { continue }
            #expect(bytes(a) == bytes(b), "\(what): tile \(coord.x),\(coord.y) differs")
        }
    }

    /// A pixel layer with content in two tiles, one of them outside the canvas (x < 0).
    static func pixels() -> Layer {
        var grid = TileGrid()
        grid[TileCoord(0, 0)] = textureTile(SIMD4(0.6, 0.1, 0.1, 0.8))
        grid[TileCoord(-1, 1)] = textureTile(SIMD4(0.1, 0.5, 0.2, 1))
        return Layer(name: "Pixels", content: .raster(grid))
    }

    @Test func patternFillIsTheSame() throws {
        // As EditorSession.fillWithPattern builds it: the pixels and a masked pattern in a group, over their extent.
        let pattern = Layer(name: "Pattern", mask: LayerMask(defaultValue: 0.7),
                            content: .fill(.pattern(PatternFill(kind: .dots, scale: 24, foreground: SRGBColor(0.2, 0.3, 0.9), background: SRGBColor(1, 1, 1)))))
        let both = Layer(name: "Fill", content: .group(LayerGroup(children: [Self.pixels(), pattern])))
        try Self.expectSame(both, bounds: PixelRect(x: -256, y: 0, width: 768, height: 512), "pattern fill")
        try Self.expectSame(both, bounds: PixelRect(x: -256, y: 0, width: 768, height: 512), blendSpace: .gamma, "pattern fill, gamma")
    }

    @Test func rasterizeLayerIsTheSame() throws {
        let gradient = Layer(name: "Gradient", opacity: 0.5, blendMode: .multiply,
                             content: .fill(.gradient(GradientFill(style: .radial, start: SIMD2(200, 200), end: SIMD2(500, 300)))))
        try Self.expectSame(gradient, bounds: PixelRect(x: 0, y: 0, width: 512, height: 512), "gradient fill")
        var pixels = Self.pixels()
        pixels.opacity = 0.4
        try Self.expectSame(pixels, bounds: PixelRect(x: -256, y: 0, width: 768, height: 512), "pixel layer")
    }

    @Test func mergeGroupIsTheSame() throws {
        var adjustment = Adjustment(.brightnessContrast)
        adjustment.numbers["brightness"] = 0.3
        let inner = Layer(name: "Inner", opacity: 0.5, blendMode: .passThrough, content: .group(LayerGroup(children: [
            solidLayer(SIMD4(0, 0.4, 0.8, 1), size: 300, opacity: 0.7, mode: .screen),
            Layer(name: "Adjust", content: .adjustment(adjustment)),
        ])))
        let children = [
            Self.pixels(),
            Layer(name: "Clipped", isClipped: true, content: .fill(.solid(SRGBColor(0, 1, 0)))),
            inner,
            Layer(name: "Masked", blendMode: .overlay, mask: LayerMask(defaultValue: 0.3),
                  content: .fill(.pattern(PatternFill(kind: .stripes, scale: 16)))),
        ]
        for mode in [BlendMode.passThrough, .normal] {
            let group = Layer(name: "Group", opacity: 0.6, blendMode: mode, content: .group(LayerGroup(children: children)))
            try Self.expectSame(group, bounds: PixelRect(x: -256, y: 0, width: 768, height: 512), "merge group (\(mode))")
        }
    }

    /// The textures rasterize makes of its own stay the same in number whatever the document's size: only the result
    /// grows with it. The old path kept a mipmapped composite texture per tile until the end.
    @Test func ownTexturesDoNotGrowWithTheDocument() throws {
        let ctx = try context()
        let pattern = Layer(name: "Pattern", content: .fill(.pattern(PatternFill(kind: .checkerboard, scale: 32))))
        let nested = Layer(name: "Fill", content: .group(LayerGroup(children: [
            Self.pixels(),
            Layer(name: "Inner", content: .group(LayerGroup(children: [pattern]))),
        ])))
        func made(_ side: Int) throws -> (textures: Int, cached: Int, tiles: Int) {
            let compositor = try DocumentCompositor(context: ctx)
            let grid = DocumentCompositor.rasterize(nested, bounds: PixelRect(x: 0, y: 0, width: side, height: side),
                                                    blendSpace: .linear, using: compositor, batch: 4)
            return (compositor.texturesMade, compositor.cachedTileCount, grid.count)
        }
        let small = try made(512), large = try made(2048)   // 4 tiles in one batch; 64 tiles in 16 batches
        #expect(small.tiles == 4 && large.tiles == 64)
        #expect(small.cached == 0 && large.cached == 0, "no composite tiles kept")
        #expect(large.textures == small.textures, "own textures grew with the document: \(small.textures) → \(large.textures)")
        #expect(large.textures <= 2, "one scratch texture per group level, here two: made \(large.textures)")
    }

    /// Pattern Fill over 4000×3000, the old path against the new (run with GLIMMER_BENCH=1; prints, asserts nothing).
    @Test(.enabled(if: ProcessInfo.processInfo.environment["GLIMMER_BENCH"] != nil))
    func benchmarkPatternFill() throws {
        let ctx = try context()
        let pattern = Layer(name: "Pattern", content: .fill(.pattern(PatternFill(kind: .dots, scale: 48))))
        let both = Layer(name: "Fill", content: .group(LayerGroup(children: [Layer(name: "Pixels", content: .raster(TileGrid())), pattern])))
        let bounds = PixelRect(x: 0, y: 0, width: 4000, height: 3000)
        func time(_ run: () throws -> TileGrid) rethrows -> (ms: Double, tiles: Int) {
            let t0 = ContinuousClock.now
            let grid = try run()
            let d = ContinuousClock.now - t0
            return (Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1e15, grid.count)
        }
        _ = try Self.oldRasterize(both, bounds: PixelRect(x: 0, y: 0, width: 512, height: 512), blendSpace: .linear, context: ctx)   // warm up
        for round in 1...3 {
            let old = try time { try Self.oldRasterize(both, bounds: bounds, blendSpace: .linear, context: ctx) }
            let new = try time { try DocumentCompositor.rasterize(both, bounds: bounds, blendSpace: .linear, context: ctx) }
            print("rasterize 4000×3000 round \(round): old \(String(format: "%.1f", old.ms)) ms, new \(String(format: "%.1f", new.ms)) ms, \(new.tiles) tiles")
        }
    }
}
