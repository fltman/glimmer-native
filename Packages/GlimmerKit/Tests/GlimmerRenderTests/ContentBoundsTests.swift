import Foundation
@testable import GlimmerCore
import GlimmerRender
import Metal
import Testing

/// A layer's content bounds, as the agent's answer gives them (2026-11-26): the scan is Accelerate's and finds what
/// the plain loop found; a fill stops at the canvas's edge and is solid tiles inside it, the same pixels, read for
/// nothing; and the bounds say when they reach past the canvas (`overflowsCanvas`).
@Suite struct ContentBoundsTests {
    /// The plain loop the scan replaced, kept as the reference.
    static func reference(_ p: [Float16]) -> PixelRect? {
        let s = TileGeometry.size
        var minX = Int.max, minY = Int.max, maxX = Int.min, maxY = Int.min
        for y in 0..<s {
            // In Float, as the scan and the rest of Glimmer compare: in Float16, 0.002 rounds to a neighbour, and a pixel
            // of exactly that value counted for one and not the other ("random 5" failed so, 2026-12-01).
            for x in 0..<s where Float(p[y * s * 4 + x * 4 + 3]) > 0.002 {
                minX = min(minX, x); maxX = max(maxX, x + 1); minY = min(minY, y); maxY = y + 1
            }
        }
        return minX < maxX ? PixelRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY) : nil
    }

    static func scanned(_ p: [Float16]) -> PixelRect? {
        TileBoundsCache.scan(p).map { PixelRect(x: $0.minX, y: $0.minY, width: $0.maxX - $0.minX, height: $0.maxY - $0.minY) }
    }

    /// A tile whose alpha is `alpha(x, y)`; colour channels hold values that must not count.
    static func tile(_ alpha: (Int, Int) -> Float16) -> [Float16] {
        let s = TileGeometry.size
        var p = [Float16](repeating: 0, count: s * s * 4)
        for y in 0..<s { for x in 0..<s {
            let i = (y * s + x) * 4
            p[i] = 1; p[i + 1] = 0.5; p[i + 2] = 0.9   // colour is never alpha
            p[i + 3] = alpha(x, y)
        } }
        return p
    }

    @Test func theScanFindsWhatThePlainLoopFound() {
        let s = TileGeometry.size
        // Seeded and said in every message, so a failing random case can be run again exactly.
        let seed = UInt64.random(in: 1...UInt64.max)
        var rng = SplitMix64(seed: seed)
        var cases: [(String, [Float16])] = [
            ("empty", Self.tile { _, _ in 0 }),
            ("full", Self.tile { _, _ in 1 }),
            ("just under the threshold everywhere", Self.tile { _, _ in 0.0019 }),
            // The Float16 values nearest 0.002, on either side: the case "random 5" happened on.
            ("the threshold's Float16 neighbours", Self.tile { x, y in y == 9 ? (x == 4 ? Float16(0.002).nextDown : (x == 8 ? Float16(0.002) : (x == 12 ? Float16(0.002).nextUp : 0))) : 0 }),
            ("one pixel top left", Self.tile { x, y in x == 0 && y == 0 ? 1 : 0 }),
            ("one pixel bottom right", Self.tile { x, y in x == s - 1 && y == s - 1 ? 1 : 0 }),
            ("one pixel top right and one bottom left", Self.tile { x, y in (x == s - 1 && y == 0) || (x == 0 && y == s - 1) ? 0.5 : 0 }),
            ("a block in the middle", Self.tile { x, y in (90..<131).contains(x) && (7..<200).contains(y) ? 0.3 : 0 }),
            ("negative alpha", Self.tile { x, _ in x < 100 ? -1 : 0 }),
            ("infinity counts", Self.tile { x, y in x == 17 && y == 230 ? .infinity : 0 }),
            // NaN never counts, and never hides a visible pixel in the same row or column.
            ("NaN beside a visible pixel", Self.tile { x, y in y == 40 ? (x == 3 ? .nan : (x == 200 ? 0.8 : 0)) : (x == 200 && y == 90 ? .nan : 0) }),
            ("NaN only", Self.tile { x, y in (x + y) % 7 == 0 ? .nan : 0 }),
        ]
        for n in 0..<6 {   // sparse random pixels with random alpha around the threshold
            let picks = Set((0..<(1 + n * 9)).map { _ in Int.random(in: 0..<(s * s), using: &rng) })
            cases.append(("random \(n)", Self.tile { x, y in picks.contains(y * s + x) ? Float16(Float.random(in: 0...0.004, using: &rng)) : 0 }))
        }
        for (name, pixels) in cases {
            #expect(Self.scanned(pixels) == Self.reference(pixels), "\(name), seed \(seed)")
        }
    }

    /// Fill without a selection stops at the canvas's edge: what a paint clipped to the canvas gives, with the tiles
    /// wholly inside as solid tiles (the same bytes), the edge tiles painted only up to the edge, and what was past the
    /// edge before left as it was. At full strength the bounds then read only the tiles that aren't solid.
    @Test func aFillStopsAtTheCanvasEdgeAndIsSolidInside() throws {
        let ctx = try context()
        let ops = try PixelOps(context: ctx)
        let s = TileGeometry.size
        let canvas = PixelRect(x: 0, y: 0, width: 700, height: 500)   // 3×2 tiles: two whole, four at the edge
        var start = TileGrid()
        start[TileCoord(0, 0)] = textureTile(SIMD4(0.2, 0.3, 0.4, 0.5))   // something there already
        start[TileCoord(2, 1)] = textureTile(SIMD4(0.1, 0.6, 0.1, 1))     // at the edge: its part past the edge stays
        start[TileCoord(5, 5)] = textureTile(SIMD4(0.1, 0.1, 0.1, 1))     // far past the canvas: stays
        let color = SRGBColor(0.8, 0.35, 0.1)
        let clip = Selection.rectangle(CGRectLike(x0: 0, y0: 0, x1: Double(canvas.width), y1: Double(canvas.height)))
        for opacity: Float in [1, 0.5] {
            let reference = try ops.run(.paint, on: start, selection: clip, coords: canvas.tileCoords, color: SIMD4(color.linear, 1), opacity: opacity)
            let filled = try ops.fill(start, color: color.linear, opacity: opacity, selection: nil, canvas: canvas)
            #expect(Set(filled.tiles.keys) == Set(reference.tiles.keys))
            for (coord, tile) in reference.tiles {
                #expect(filled[coord]!.pixels() == tile.pixels(), "tile \(coord.x),\(coord.y) at opacity \(opacity)")
            }
            // Past the edge: nothing new. The tile right of the canvas keeps its own pixels; below, it stays empty.
            let edge = filled[TileCoord(2, 0)]!.pixels()
            #expect(edge[(10 * s + (700 - 512)) * 4 + 3] == 0, "nothing painted past the right edge")
            #expect(edge[(10 * s + (699 - 512)) * 4 + 3] > 0.99 || opacity < 1, "painted up to it")
            let kept = filled[TileCoord(2, 1)]!.pixels(), before = start[TileCoord(2, 1)]!.pixels()
            let past = ((500 - 256 + 3) * s + 250) * 4
            #expect(Array(kept[past..<(past + 4)]) == Array(before[past..<(past + 4)]), "the person's pixels past the edge stay")
            #expect(filled.contentBounds(cache: TileBoundsCache())!.overflows(canvas), "the far tile is still there")
            if opacity == 1 {
                if case .solid = filled[TileCoord(0, 0)]! {} else { Issue.record("a tile wholly inside should be solid") }
                if case .solid = filled[TileCoord(1, 0)]! {} else { Issue.record("a tile wholly inside should be solid") }
            }
        }
        // On an empty layer the bounds are the canvas, nothing past it, and only the edge tiles are read.
        let cache = TileBoundsCache()
        let fresh = try ops.fill(TileGrid(), color: color.linear, selection: nil, canvas: canvas)
        let bounds = try #require(fresh.contentBounds(cache: cache))
        #expect(bounds == canvas && !bounds.overflows(canvas))
        #expect(cache.tilesRead == 4)
    }

    /// A layer moved partly off the canvas: its bounds stay whole (the rectangle transform_layer works in) and say
    /// they reach past the canvas.
    @Test func boundsSayWhenTheyReachPastTheCanvas() throws {
        let ctx = try context()
        let canvas = PixelRect(x: 0, y: 0, width: 1000, height: 800)
        // A 300×156 block at (100, 100) across two tiles, then moved by (-250, -150), as the Move tool would.
        let s = TileGeometry.size
        let block = Self.tile { x, y in (100..<256).contains(x) && (100..<256).contains(y) ? 1 : 0 }
        let right = Self.tile { x, y in y >= 100 && x < 144 ? 1 : 0 }   // the block's right part, x 256..<400
        var grid = TileGrid()
        for (coord, pixels) in [(TileCoord(0, 0), block), (TileCoord(1, 0), right)] {
            let texture = try TileTexture.makeTexture()
            pixels.withUnsafeBytes { texture.replace(region: MTLRegionMake2D(0, 0, s, s), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: TileGeometry.bytesPerRow) }
            grid[coord] = .texture(TileTexture(texture))
        }
        let before = try #require(grid.contentBounds(cache: TileBoundsCache()))
        #expect(before == PixelRect(x: 100, y: 100, width: 300, height: 156))
        #expect(!before.overflows(canvas))
        let moved = try FilterEngine(context: ctx).shifted(grid, by: SIMD2(-250, -150), region: PixelRect(x: -512, y: -512, width: 1536, height: 1024))
        let bounds = try #require(moved.contentBounds(cache: TileBoundsCache()))
        #expect(bounds == PixelRect(x: -150, y: -50, width: 300, height: 156), "whole, not cut to the canvas")
        #expect(bounds.overflows(canvas))
        #expect(PixelRect(x: 900, y: 700, width: 101, height: 10).overflows(canvas), "one pixel past the right edge")
        #expect(!PixelRect(x: 900, y: 700, width: 100, height: 100).overflows(canvas), "up to the corner exactly")
        #expect(!PixelRect(x: -5, y: -5, width: 0, height: 0).overflows(canvas), "an empty rect never")
    }
}

/// A small seeded generator, so a random case that fails can be replayed from its seed.
struct SplitMix64: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
