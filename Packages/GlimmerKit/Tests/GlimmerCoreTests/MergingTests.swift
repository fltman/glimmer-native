import Testing
@testable import GlimmerCore

/// Merge Down, Merge Visible and Flatten Image: which layers go together, and how the merged layer
/// takes their place (the pixels come from the compositor, which renders the group as the layers looked).
@Suite struct MergingTests {
    func raster(_ name: String, visible: Bool = true, blend: BlendMode = .normal) -> Layer {
        Layer(name: name, isVisible: visible, blendMode: blend, content: .raster(TileGrid()))
    }

    func state(_ layers: [Layer], active: Int) -> DocumentState {
        DocumentState(width: 64, height: 64, layers: layers, activeLayerID: layers[active].id)
    }

    @Test func mergeDownTakesTheLayerBelowAndKeepsItsName() throws {
        var s = state([raster("Sky"), raster("Bird"), raster("Text")], active: 1)
        let group = try #require(s.mergeDownGroup())
        #expect(group.children.map(\.name) == ["Sky", "Bird"])
        s.applyMergeDown(TileGrid())
        #expect(s.layers.map(\.name) == ["Sky", "Text"])
        #expect(s.activeLayer?.name == "Sky" && s.activeLayer?.isRaster == true)
    }

    @Test func mergeDownRefusesWhatWouldChangeThePicture() {
        #expect(state([raster("Only")], active: 0).mergeDownGroup() == nil)                       // nothing below
        #expect(state([raster("A"), raster("B", visible: false)], active: 1).mergeDownGroup() == nil)
        #expect(state([raster("A", visible: false), raster("B")], active: 1).mergeDownGroup() == nil)
        #expect(state([raster("A", blend: .multiply), raster("B")], active: 1).mergeDownGroup() == nil)
        let adjustment = Layer(name: "Curves", content: .adjustment(Adjustment(.curves)))
        #expect(state([adjustment, raster("B")], active: 1).mergeDownGroup() == nil)
    }

    @Test func mergeVisibleKeepsHiddenLayersWhereTheyAre() throws {
        var s = state([raster("Back"), raster("Hidden", visible: false), raster("Front")], active: 2)
        let group = try #require(s.visibleLayersGroup())
        #expect(group.children.map(\.name) == ["Back", "Front"])
        s.applyMergeVisible(TileGrid(), name: "Merged")
        #expect(s.layers.map(\.name) == ["Merged", "Hidden"])
        #expect(s.activeLayer?.name == "Merged")
        #expect(state([raster("One"), raster("Off", visible: false)], active: 0).visibleLayersGroup() == nil)
    }

    @Test func flattenLeavesOneLayer() throws {
        var s = state([raster("Back"), raster("Hidden", visible: false), raster("Front")], active: 0)
        #expect(try #require(s.flattenGroup()).children.map(\.name) == ["Back", "Front"])
        s.applyFlatten(TileGrid(), name: "Background")
        #expect(s.layers.map(\.name) == ["Background"])
        #expect(state([raster("Only")], active: 0).flattenGroup() == nil)   // already flat
    }
}
