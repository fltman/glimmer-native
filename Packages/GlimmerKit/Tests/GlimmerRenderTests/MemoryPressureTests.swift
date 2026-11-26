import Foundation
import GlimmerCore
@testable import GlimmerRender
import Metal
import Testing

/// Under memory pressure the canvas's compositor gives back what it can rebuild (`DocumentCompositor.shed`,
/// App/MemoryPressure.swift). What it keeps shrinks, and the document draws exactly as before.
@Suite struct MemoryPressureTests {
    /// A document with things the compositor keeps beside its tiles: a layer with a drop shadow and a blurred smart object.
    static func document() -> DocumentState {
        var shadowed = solidLayer(SIMD4(0.8, 0.2, 0.1, 1), size: 600)
        var shadow = ShadowEffect(); shadow.distance = 20; shadow.size = 10
        shadowed.effects.dropShadow = shadow
        let source = TileGrid.solid(SIMD4(0.1, 0.4, 0.9, 1), covering: PixelRect(x: 0, y: 0, width: 400, height: 400))
        var smart = SmartObject(source: source, width: 400, height: 400, transform: GlimmerCore.AffineTransform(tx: 500, ty: 500))
        smart.filters = [SmartFilter(FilterSettings(.gaussianBlur, ["radius": 6]))]
        return DocumentState(width: 1024, height: 1024, layers: [
            Layer(name: "White", content: .fill(.solid(SRGBColor(1, 1, 1)))), shadowed, Layer(name: "Smart", content: .smart(smart)),
        ])
    }

    static func pixels(_ compositor: DocumentCompositor, _ state: DocumentState) throws -> Data {
        let (buffer, _, _) = try compositor.renderPixels(state)
        return Data(bytes: buffer.contents(), count: buffer.length)
    }

    @Test func shedKeepsWhatIsAskedAndDrawsTheSame() throws {
        let ctx = try context()
        let state = Self.document()
        let compositor = try DocumentCompositor(context: ctx)
        let before = try Self.pixels(compositor, state)
        #expect(compositor.cachedTileCount == 16)
        let held = compositor.heldBytes
        let keep: Set = [TileCoord(0, 0), TileCoord(1, 1)]
        let freed = compositor.shed(keeping: keep, liveLayers: Set(state.allLayers.map(\.id)))
        #expect(compositor.cachedTileCount == 2, "only the tiles asked for stay")
        #expect(freed > 0 && compositor.heldBytes == held - freed)
        #expect(compositor.sideCacheCount > 0, "what is kept for live layers stays")
        #expect(try Self.pixels(compositor, state) == before, "drawn again, the same bytes")
    }

    /// A tile dropped after it was found current at a revision is composited again at that same revision: the
    /// canvas passes its document revision, and a dropped tile must never count as current.
    @Test func aDroppedTileIsNotCurrentAtTheSameRevision() throws {
        let ctx = try context()
        let state = Self.document()
        let compositor = try DocumentCompositor(context: ctx)
        let coords = state.bounds.tileCoords
        func update() throws {
            let cb = try #require(ctx.commandQueue.makeCommandBuffer())
            compositor.update(state, coords: coords, commandBuffer: cb, revision: 7)
            cb.commit(); cb.waitUntilCompleted()
        }
        try update()
        compositor.shed(keeping: [], liveLayers: Set(state.allLayers.map(\.id)))
        #expect(compositor.cachedTileCount == 0 && compositor.heldBytes == 0)
        try update()
        #expect(coords.allSatisfy { compositor.texture(at: $0) != nil }, "every tile is back")
    }

    /// The Debug build's memory report (`memory`, GET /api/v1/debug/memory) adds up to what the compositor holds,
    /// and what shed gives back counts the side caches too (they were left out: a warning reported 68 MB while the
    /// footprint fell 150 MB, 2026-11-26).
    @Test func theMemoryReportAddsUpAndWhatGoesCountsTheSideCaches() throws {
        let ctx = try context()
        let state = Self.document()
        let compositor = try DocumentCompositor(context: ctx)
        _ = try Self.pixels(compositor, state)
        let m = compositor.memory
        #expect(m["compositeTiles"] == 16)
        #expect(m["compositeBytes"]! + m["poolBytes"]! + m["scratchBytes"]! == compositor.heldBytes)
        let side = compositor.sideCacheBytes
        #expect(side > 0, "the shadow and the blurred smart object")
        #expect(m["effectsBytes"]! + m["smartObjectsBytes"]! + m["featheredMasksBytes"]! + m["textBytes"]! == side)
        #expect(m["effectsBytes"]! > 0 && m["smartObjectsBytes"]! > 0)
        let held = compositor.heldBytes
        let freed = compositor.shed(keeping: [], liveLayers: [])
        #expect(freed == held + side, "everything given back is counted")
        #expect(compositor.memory.values.allSatisfy { $0 == 0 })
    }

    @Test func whatIsKeptForLayersThatAreGoneGoes() throws {
        let ctx = try context()
        let state = Self.document()
        let compositor = try DocumentCompositor(context: ctx)
        let before = try Self.pixels(compositor, state)
        #expect(compositor.sideCacheCount >= 2, "the shadow and the smart object are kept")
        compositor.shed(keeping: Set(state.bounds.tileCoords), liveLayers: [])
        #expect(compositor.sideCacheCount == 0)
        #expect(compositor.cachedTileCount == 16, "the tiles asked for stay")
        #expect(try Self.pixels(compositor, state) == before, "rebuilt, the same bytes")
    }
}
