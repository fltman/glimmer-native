import Foundation

/// Merge Down, Merge Visible and Flatten Image: which layers go together, as a temporary group the
/// compositor rasterizes (GlimmerRender's `DocumentCompositor.rasterize`), and how the result takes
/// their place. The group is isolated and normal, with the layers as they are, so the merged pixels
/// look as the layers did over transparency. Kept apart from the rendering so it can be tested.
public extension DocumentState {
    /// The active layer and the sibling just below it, as the group to rasterize, when Merge Down can
    /// merge them without changing the picture: both visible, the one below neither an adjustment
    /// (it would lose what it adjusts) nor clipped, and blending normally (the merged layer blends
    /// normally). Nil when it can't.
    func mergeDownGroup() -> Layer? {
        guard let path = path(of: activeLayerID), let i = path.last, i > 0,
              let active = layer(at: path) else { return nil }
        let siblings = children(of: Array(path.dropLast()))
        let below = siblings[i - 1]
        guard active.isVisible, below.isVisible, !below.isAdjustment, !below.isClipped,
              below.blendMode == .normal || below.blendMode == .passThrough else { return nil }
        return Layer(name: below.name, blendMode: .normal, content: .group(LayerGroup(children: [below, active])))
    }

    /// Puts the merged pixels in place of the active layer and the one below it, under the lower one's name.
    mutating func applyMergeDown(_ tiles: TileGrid) {
        guard let path = path(of: activeLayerID), let i = path.last, i > 0 else { return }
        let parent = Array(path.dropLast())
        let below = children(of: parent)[i - 1]
        let merged = Layer(name: below.name, content: .raster(tiles))
        modifyChildren(of: parent) { $0.replaceSubrange((i - 1)...i, with: [merged]) }
        activeLayerID = merged.id
    }

    /// The visible top-level layers as one group, when there are at least two.
    func visibleLayersGroup() -> Layer? {
        let visible = layers.filter(\.isVisible)
        guard visible.count >= 2 else { return nil }
        return Layer(name: "Merged", blendMode: .normal, content: .group(LayerGroup(children: visible)))
    }

    /// Merge Visible: the visible top-level layers become one layer where the lowest of them was;
    /// hidden layers stay as they are.
    mutating func applyMergeVisible(_ tiles: TileGrid, name: String) {
        guard let lowest = layers.firstIndex(where: \.isVisible) else { return }
        let merged = Layer(name: name, content: .raster(tiles))
        var kept: [Layer] = []
        for (i, layer) in layers.enumerated() {
            if i == lowest { kept.append(merged) }
            if !layer.isVisible { kept.append(layer) }
        }
        layers = kept
        activeLayerID = merged.id
    }

    /// Every visible layer as one group, for Flatten Image (one layer is enough).
    func flattenGroup() -> Layer? {
        let visible = layers.filter(\.isVisible)
        guard !visible.isEmpty, layers.count > 1 || layers.first?.isRaster == false else { return nil }
        return Layer(name: "Background", blendMode: .normal, content: .group(LayerGroup(children: visible)))
    }

    /// Flatten Image: one layer with the picture; hidden layers are discarded (one undo step brings them back).
    mutating func applyFlatten(_ tiles: TileGrid, name: String) {
        let merged = Layer(name: name, content: .raster(tiles))
        layers = [merged]
        activeLayerID = merged.id
    }
}
