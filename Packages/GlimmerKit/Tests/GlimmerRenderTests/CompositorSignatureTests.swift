import GlimmerCore
@testable import GlimmerRender
import Metal
import Testing

/// A layer's look is hashed once per update, not once per tile (profile 2026-11-25). The tile signatures must still
/// change on every real change, and only then: content, adjustment settings, visibility, opacity, blend mode, mask,
/// fill, and order.
@Suite struct CompositorSignatureTests {
    /// Whether any tile is stale for `state`: an update with no budget renders nothing and says if something waits.
    static func stale(_ compositor: DocumentCompositor, _ state: DocumentState, _ ctx: MetalContext) throws -> Bool {
        let cb = try #require(ctx.commandQueue.makeCommandBuffer())
        let more = compositor.update(state, coords: state.bounds.tileCoords, budget: 0, commandBuffer: cb)
        cb.commit(); cb.waitUntilCompleted()
        return more
    }

    static func render(_ compositor: DocumentCompositor, _ state: DocumentState, _ ctx: MetalContext) throws {
        let cb = try #require(ctx.commandQueue.makeCommandBuffer())
        compositor.update(state, coords: state.bounds.tileCoords, commandBuffer: cb)
        cb.commit(); cb.waitUntilCompleted()
    }

    @Test func everyRealChangeAndOnlyThatMakesTilesStale() throws {
        let ctx = try context()
        let compositor = try DocumentCompositor(context: ctx)
        var adjustment = Adjustment(.brightnessContrast)
        adjustment.numbers["brightness"] = 0.1
        let base = DocumentState(width: 512, height: 512, layers: [
            solidLayer(SIMD4(1, 0, 0, 1), size: 512),
            Layer(name: "Fill", content: .fill(.solid(SRGBColor(0, 0, 1)))),
            Layer(name: "Adjust", content: .adjustment(adjustment)),
        ])
        try Self.render(compositor, base, ctx)
        #expect(try !Self.stale(compositor, base, ctx), "rendered once, nothing is stale")

        // Not a change to the look: the same state again, and a new layer name.
        var renamed = base
        renamed.layers[2].name = "Renamed"
        #expect(try !Self.stale(compositor, renamed, ctx), "a name doesn't touch a pixel")

        // Each real change makes tiles stale; rendering it makes them current again.
        let changes: [(String, (inout DocumentState) -> Void)] = [
            ("adjustment settings", { $0.layers[2].content = .adjustment({ var a = adjustment; a.numbers["brightness"] = 0.4; return a }()) }),
            ("visibility", { $0.layers[1].isVisible = false }),
            ("opacity", { $0.layers[0].opacity = 0.5 }),
            ("blend mode", { $0.layers[1].blendMode = .multiply }),
            ("mask", { $0.layers[1].mask = LayerMask(defaultValue: 0.5) }),
            ("fill colour", { $0.layers[1].content = .fill(.solid(SRGBColor(0, 1, 0))) }),
            ("order", { $0.layers.swapAt(0, 1) }),
            ("content", { $0.layers[0].content = .raster(.solid(SIMD4(0, 1, 0, 1), covering: PixelRect(x: 0, y: 0, width: 512, height: 512))) }),
        ]
        for (what, change) in changes {
            var state = base
            change(&state)
            #expect(try Self.stale(compositor, state, ctx), "\(what) didn't make the tiles stale")
            try Self.render(compositor, state, ctx)
            #expect(try !Self.stale(compositor, state, ctx), "\(what): still stale after rendering it")
            try Self.render(compositor, base, ctx)   // back to the start for the next change
        }
    }

    /// With the document's revision, tiles found current at it aren't hashed again: a pan checks only the tiles
    /// coming into view. A new revision, live overrides or another detail level check everything again.
    @Test func aRevisionSkipsTilesAlreadyFoundCurrent() throws {
        let ctx = try context()
        let compositor = try DocumentCompositor(context: ctx)
        let state = DocumentState(width: 1024, height: 512, layers: [solidLayer(SIMD4(1, 0, 0, 1), size: 1024)])
        let all = state.bounds.tileCoords, left = Array(all.prefix(all.count / 2))
        func pass(_ coords: [TileCoord], revision: Int?, overrides: LayerOverrides = .none, level: Int = 0) throws -> Int {
            let before = compositor.signaturesComputed
            let cb = try #require(ctx.commandQueue.makeCommandBuffer())
            compositor.update(state, overrides: overrides, coords: coords, detailLevel: level, commandBuffer: cb, revision: revision)
            cb.commit(); cb.waitUntilCompleted()
            return compositor.signaturesComputed - before
        }
        #expect(try pass(left, revision: 1) == left.count)
        #expect(try pass(left, revision: 1) == 0, "the same revision: nothing hashed again")
        #expect(try pass(all, revision: 1) == all.count - left.count, "a pan: only the tiles coming into view")
        #expect(try pass(all, revision: 2) == all.count, "a change: everything checked again")
        #expect(try pass(all, revision: nil) == all.count, "no revision given: as before")
        _ = try pass(all, revision: 3)
        #expect(try pass(all, revision: 3, overrides: LayerOverrides(offsets: [state.layers[0].id: SIMD2(4, 0)])) == all.count, "a live preview is never trusted")
        _ = try pass(all, revision: 4)
        #expect(try pass(all, revision: 4, level: 1) == all.count, "another detail level: checked again")
    }
}
