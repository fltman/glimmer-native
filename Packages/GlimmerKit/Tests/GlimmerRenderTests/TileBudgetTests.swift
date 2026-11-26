import Foundation
import GlimmerCore
@testable import GlimmerRender
import Metal
import Testing

/// The canvases' shared limit on composite tiles out of view (`TileBudget`). A pan across an 8000×6000 document at
/// 100 % kept all 768 tiles; here the same pan at 2048×2048 (64 tiles) with a budget of ten tiles, the same ratio
/// as about 1 GB against a whole large document.
@Suite struct TileBudgetTests {
    @Test func limitIsASixteenthUpTo1GB() {
        let gb: UInt64 = 1 << 30
        #expect(TileBudget.limit(physicalMemory: 8 * gb) == 512 << 20)
        #expect(TileBudget.limit(physicalMemory: 16 * gb) == 1 << 30)
        #expect(TileBudget.limit(physicalMemory: 64 * gb) == 1 << 30, "never more than 1 GB")
    }

    static let side = 2048
    static func document(_ color: SIMD4<Float>) -> DocumentState {
        DocumentState(width: side, height: side, layers: [
            Layer(name: "Fill", content: .fill(.pattern(PatternFill(kind: .dots, scale: 40)))),
            solidLayer(color, size: 1500, opacity: 0.5),
        ])
    }

    /// A 2×2-tile view at each step of a pan across the whole document, row by row.
    static let views: [[TileCoord]] = (0..<7).flatMap { y in (0..<7).map { x in
        [TileCoord(x, y), TileCoord(x + 1, y), TileCoord(x, y + 1), TileCoord(x + 1, y + 1)]
    } }

    /// What a canvas does each frame: update the tiles in view, then keep them and a ring around them.
    static func show(_ view: [TileCoord], _ state: DocumentState, _ compositor: DocumentCompositor, _ ctx: MetalContext) throws {
        let cb = try #require(ctx.commandQueue.makeCommandBuffer())
        compositor.update(state, coords: view, commandBuffer: cb, revision: 1)
        cb.commit(); cb.waitUntilCompleted()
        compositor.keep(DocumentCompositor.withRing(view))
    }

    /// Level 0 of a composite tile, read back.
    static func bytes(_ texture: MTLTexture, _ ctx: MetalContext) throws -> Data {
        let buffer = try #require(ctx.device.makeBuffer(length: TileGeometry.byteCount, options: .storageModeShared))
        let cb = try #require(ctx.commandQueue.makeCommandBuffer()), blit = try #require(cb.makeBlitCommandEncoder())
        blit.copy(from: texture, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(),
                  sourceSize: MTLSize(width: TileGeometry.size, height: TileGeometry.size, depth: 1),
                  to: buffer, destinationOffset: 0, destinationBytesPerRow: TileGeometry.bytesPerRow, destinationBytesPerImage: TileGeometry.byteCount)
        blit.endEncoding(); cb.commit(); cb.waitUntilCompleted()
        return Data(bytes: buffer.contents(), count: buffer.length)
    }

    /// The size one composite tile takes, measured.
    static func tileBytes(_ ctx: MetalContext) throws -> Int {
        let probe = try DocumentCompositor(context: ctx)
        let state = document(SIMD4(1, 0, 0, 1))
        let cb = try #require(ctx.commandQueue.makeCommandBuffer())
        probe.update(state, coords: [TileCoord(0, 0)], commandBuffer: cb)
        cb.commit(); cb.waitUntilCompleted()
        return probe.heldBytes
    }

    @Test func aPanStaysWithinTheBudgetNeverEvictsWhatIsInViewAndDrawsTheSameBack() throws {
        let ctx = try context()
        let budget = TileBudget(limit: 10 * (try Self.tileBytes(ctx)))
        let compositor = try DocumentCompositor(context: ctx, budget: budget)
        let state = Self.document(SIMD4(0.9, 0.2, 0.1, 1))
        var first: [TileCoord: Data] = [:]
        for view in Self.views {
            try Self.show(view, state, compositor, ctx)
            #expect(budget.evictableBytes <= budget.limit, "out of view: \(budget.evictableBytes) of \(budget.limit) bytes")
            for coord in view {
                let texture = try #require(compositor.texture(at: coord), "a tile in view was evicted")
                if first[coord] == nil { first[coord] = try Self.bytes(texture, ctx) }
            }
        }
        #expect(compositor.cachedTileCount < 64, "the pan didn't keep the whole document")
        // Back to the start: the tiles evicted on the way are composited again, the very same.
        for view in Self.views.prefix(3) {
            try Self.show(view, state, compositor, ctx)
            for coord in view {
                let texture = try #require(compositor.texture(at: coord))
                #expect(try Self.bytes(texture, ctx) == first[coord], "tile \(coord.x),\(coord.y) differs after coming back")
            }
        }
    }

    /// One budget for all open documents: the least recently shown tiles go first, whichever document they are in,
    /// and each document's view stays.
    @Test func documentsShareOneBudgetOldestFirst() throws {
        let ctx = try context()
        let tile = try Self.tileBytes(ctx)
        let budget = TileBudget(limit: 10 * tile)
        let a = try DocumentCompositor(context: ctx, budget: budget), b = try DocumentCompositor(context: ctx, budget: budget)
        let stateA = Self.document(SIMD4(0.9, 0.2, 0.1, 1)), stateB = Self.document(SIMD4(0.1, 0.2, 0.9, 1))
        for view in Self.views.prefix(7) { try Self.show(view, stateA, a, ctx) }   // A pans along its first row
        let aBefore = a.evictableBytes
        for view in Self.views.prefix(7) { try Self.show(view, stateB, b, ctx) }   // then B does
        #expect(budget.evictableBytes <= budget.limit)
        #expect(a.evictableBytes < aBefore, "A's older tiles went first")
        #expect(b.evictableBytes > 0, "B's recent tiles stay while A has older ones")
        let viewA = Self.views[6], viewB = Self.views[6]
        #expect(viewA.allSatisfy { a.texture(at: $0) != nil } && viewB.allSatisfy { b.texture(at: $0) != nil }, "each document's view stays")
    }

    /// The size of one composite tile, measured, and what a whole 8000×6000 document of them comes to (run with
    /// GLIMMER_BENCH=1; prints, asserts nothing).
    @Test(.enabled(if: ProcessInfo.processInfo.environment["GLIMMER_BENCH"] != nil))
    func benchmarkTileSize() throws {
        let bytes = try Self.tileBytes(try context())
        let tiles = (8000 / TileGeometry.size + (8000 % TileGeometry.size > 0 ? 1 : 0)) * (6000 / TileGeometry.size + (6000 % TileGeometry.size > 0 ? 1 : 0))
        print("one composite tile: \(bytes) bytes; 8000×6000, \(tiles) tiles: \((bytes * tiles) >> 20) MiB")
    }
}
