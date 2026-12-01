import Foundation
import Testing
@testable import GlimmerCore

/// Lock Transparent Pixels: the rule (TileGrid.keepingAlpha, DocumentState.keepTransparencyLocks) and the flag in a
/// saved document. The app applies the rule where every edit is committed; test-agent-coverage.sh tries each pixel path.
@Suite struct TransparencyLockTests {
    /// One tile, each pixel from `rgba` (premultiplied, as tiles hold them).
    static func grid(_ rgba: (Int, Int) -> SIMD4<Float>) -> TileGrid {
        let n = TileGeometry.size
        var px = [Float16](repeating: 0, count: n * n * 4)
        for y in 0..<n { for x in 0..<n {
            let c = rgba(x, y), i = (y * n + x) * 4
            px[i] = Float16(c.x); px[i + 1] = Float16(c.y); px[i + 2] = Float16(c.z); px[i + 3] = Float16(c.w)
        } }
        var g = TileGrid()
        px.withUnsafeBytes { g[TileCoord(0, 0)] = Tile.make(pixels: $0.baseAddress!, bytesPerRow: TileGeometry.bytesPerRow) }
        return g
    }
    static func pixel(_ g: TileGrid, _ x: Int, _ y: Int) -> SIMD4<Float> {
        guard let t = g[TileCoord(0, 0)] else { return .zero }
        let p = t.pixels(), i = (y * TileGeometry.size + x) * 4
        return SIMD4(Float(p[i]), Float(p[i + 1]), Float(p[i + 2]), Float(p[i + 3]))
    }
    static func near(_ a: SIMD4<Float>, _ b: SIMD4<Float>) -> Bool { (0..<4).allSatisfy { abs(a[$0] - b[$0]) < 0.005 } }

    /// Red on the left half, half-opaque red in one pixel, nothing on the right.
    static let original = grid { x, y in x == 10 && y == 10 ? SIMD4(0.5, 0, 0, 0.5) : x < 128 ? SIMD4(1, 0, 0, 1) : .zero }
    static let paintedBlue = grid { _, _ in SIMD4(0, 0, 1, 1) }

    @Test func paintingChangesTheColourOfWhatIsThereAndNothingElse() {
        let kept = Self.paintedBlue.keepingAlpha(of: Self.original)
        #expect(Self.near(Self.pixel(kept, 50, 50), SIMD4(0, 0, 1, 1)), "blue where it was red")
        #expect(Self.near(Self.pixel(kept, 200, 50), .zero), "transparent where it was transparent")
        #expect(Self.near(Self.pixel(kept, 10, 10), SIMD4(0, 0, 0.5, 0.5)), "blue at the half opacity it had")
    }

    @Test func erasingTakesNothingAwayAndAnUntouchedTileIsTheSameTile() {
        #expect(Self.near(Self.pixel(TileGrid().keepingAlpha(of: Self.original), 50, 50), SIMD4(1, 0, 0, 1)), "the whole tile erased")
        let clear = Self.grid { x, _ in x < 64 ? .zero : SIMD4(1, 0, 0, 1) }
        let kept = clear.keepingAlpha(of: Self.original)
        #expect(Self.near(Self.pixel(kept, 20, 50), SIMD4(1, 0, 0, 1)), "erased pixels come back as they were")
        let same = Self.original.keepingAlpha(of: Self.original)
        #expect(same.isSame(as: Self.original))
        // Paint where there was no tile at all: dropped.
        #expect(Self.paintedBlue.keepingAlpha(of: TileGrid()).tiles.isEmpty)
    }

    /// A box across the edge between tiles (x 200…300 spans 256), painted over four tiles: each tile keeps its own
    /// part, the two tiles the box never reached stay empty, and nothing shifts at the seam.
    @Test func theRuleHoldsAcrossTileEdges() {
        let box = Selection.rectangle(CGRectLike(x0: 200, y0: 40, x1: 300, y1: 80)).tiles   // white, alpha 1, in tiles (0,0) and (1,0)
        let paint = Selection.rectangle(CGRectLike(x0: 0, y0: 0, x1: 512, y1: 512)).tiles     // four tiles, all opaque
        let kept = paint.keepingAlpha(of: box)
        #expect(Set(kept.tiles.keys) == [TileCoord(0, 0), TileCoord(1, 0)])
        func alpha(_ x: Int, _ y: Int) -> Float {
            guard let t = kept[TileCoord(x / 256, y / 256)] else { return 0 }
            return Float(t.pixels()[((y % 256) * 256 + x % 256) * 4 + 3])
        }
        #expect(alpha(255, 60) > 0.99 && alpha(256, 60) > 0.99, "both sides of the seam")
        #expect(alpha(199, 60) < 0.01 && alpha(300, 60) < 0.01, "not past the box")
        #expect(alpha(260, 300) < 0.01, "nothing in the tiles below")
    }

    @Test func onlyLockedPixelLayersThatTheEditChangedKeepTheirAlpha() {
        var locked = Layer(name: "Locked", content: .raster(Self.original)); locked.lockTransparency = true
        let open = Layer(name: "Open", content: .raster(Self.original))
        let before = DocumentState(width: 256, height: 256, layers: [locked, open], activeLayerID: locked.id)
        var after = before
        after.updateLayer(locked.id) { $0.content = .raster(Self.paintedBlue) }
        after.updateLayer(open.id) { $0.content = .raster(Self.paintedBlue) }
        let fresh = Layer(name: "New", content: .raster(Self.paintedBlue))
        var lockedFresh = fresh; lockedFresh.lockTransparency = true
        after.layers.append(lockedFresh)
        after.keepTransparencyLocks(from: before)
        func tiles(_ id: UUID) -> TileGrid { if case .raster(let g) = after.layer(id: id)?.content { g } else { TileGrid() } }
        #expect(Self.near(Self.pixel(tiles(locked.id), 200, 50), .zero), "the locked layer stays transparent on the right")
        #expect(Self.near(Self.pixel(tiles(open.id), 200, 50), SIMD4(0, 0, 1, 1)), "an unlocked layer is painted everywhere")
        #expect(Self.near(Self.pixel(tiles(lockedFresh.id), 200, 50), SIMD4(0, 0, 1, 1)), "a layer the edit made has nothing to keep")
    }

    @Test func theLockIsSavedAndAnOlderFileWithoutItOpensUnlocked() throws {
        var locked = Layer(name: "Locked", content: .raster(Self.original)); locked.lockTransparency = true
        let open = Layer(name: "Open", content: .raster(Self.original))
        let state = DocumentState(width: 256, height: 256, layers: [locked, open], activeLayerID: locked.id)
        let read = try GlimmerPackage.state(from: try GlimmerPackage.fileWrapper(for: state))
        #expect(read.layer(id: locked.id)?.lockTransparency == true)
        #expect(read.layer(id: open.id)?.lockTransparency == false)
        // An older manifest: the key isn't there at all.
        let record = #"{"id": "\#(UUID().uuidString)", "name": "Old", "kind": "raster", "visible": true, "opacity": 1, "blendMode": "normal"}"#
        let old = try JSONDecoder().decode(LayerRecord.self, from: Data(record.utf8))
        #expect(old.lockTransparency == nil)
        let manifest = try GlimmerPackage.fileWrapper(for: DocumentState(width: 256, height: 256, layers: [open], activeLayerID: open.id))
            .fileWrappers?[GlimmerPackage.manifestFilename]?.regularFileContents ?? Data()
        #expect(!manifest.isEmpty && !String(decoding: manifest, as: UTF8.self).contains("lockTransparency"), "an unlocked layer writes no key")
    }
}
