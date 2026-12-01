import Foundation

/// Lock Transparent Pixels (Photoshop's), as one rule at the place every edit is committed: a locked pixel layer keeps
/// the alpha it had before the edit, so painting, fills, filters, AI edits and agents' steps change only the colour of
/// the pixels that are there. Edits that move pixels (Move, Free Transform, crop, rotate, flip, merge) are left out by
/// their caller, since moving a locked layer is allowed.
extension TileGrid {
    /// These pixels with the alpha of `original`: where a pixel was transparent it stays so; where it was there, its
    /// colour is the new one at the old opacity; where the edit took a pixel away (erasing), the old one stays. Tiles
    /// the edit didn't touch (the same tile in both) are kept as they are.
    public func keepingAlpha(of original: TileGrid) -> TileGrid {
        var result = TileGrid()
        var work: [(TileCoord, Tile, Tile)] = []
        for (coord, old) in original.tiles {
            guard let new = self[coord] else { result[coord] = old; continue }   // erased away: put back
            if new.isSame(as: old) { result[coord] = old; continue }
            work.append((coord, old, new))
        }
        // Each changed tile on its own core: a fill over a whole 8K layer touches about a thousand of them.
        let made = UnsafeMutableBufferPointer<Tile?>.allocate(capacity: work.count)
        made.initialize(repeating: nil)
        defer { made.deallocate() }
        DispatchQueue.concurrentPerform(iterations: work.count) { k in
            made[k] = Self.keptTile(old: work[k].1, new: work[k].2)
        }
        for (k, item) in work.enumerated() { result[item.0] = made[k] }
        return result   // tiles that were transparent before stay transparent: what was painted there is dropped
    }

    /// One tile of `keepingAlpha`.
    static func keptTile(old: Tile, new: Tile) -> Tile? {
        autoreleasepool {
            let o = old.pixels(), n = new.pixels()
            var out = [Float16](repeating: 0, count: o.count)
            for i in stride(from: 0, to: o.count, by: 4) {
                let oa = Float(o[i + 3])
                guard oa > 0 else { continue }
                let na = Float(n[i + 3])
                if na > 0 {
                    let k = oa / na   // premultiplied: the new colour, at the old opacity
                    out[i] = Float16(Float(n[i]) * k); out[i + 1] = Float16(Float(n[i + 1]) * k); out[i + 2] = Float16(Float(n[i + 2]) * k)
                } else {
                    out[i] = o[i]; out[i + 1] = o[i + 1]; out[i + 2] = o[i + 2]
                }
                out[i + 3] = o[i + 3]
            }
            return out.withUnsafeBytes { Tile.make(pixels: $0.baseAddress!, bytesPerRow: TileGeometry.bytesPerRow) }
        }
    }
}

extension Tile {
    /// The same tile (one texture, or one solid colour), not merely equal pixels.
    func isSame(as other: Tile) -> Bool {
        switch (self, other) {
        case (.solid(let a), .solid(let b)): a == b
        case (.texture(let a), .texture(let b)): a.id == b.id
        default: false
        }
    }
}

extension TileGrid {
    /// Whether two grids hold the same tiles at the same places (identity, not pixels): a cheap "did this edit touch it".
    func isSame(as other: TileGrid) -> Bool {
        tiles.count == other.tiles.count && tiles.allSatisfy { coord, tile in other.tiles[coord].map(tile.isSame) ?? false }
    }
}

extension DocumentState {
    /// After an edit: every locked pixel layer whose pixels it changed gets back the alpha it had in `before`. A layer
    /// that wasn't pixels before (text made pixels by this edit) or is new has nothing to keep.
    public mutating func keepTransparencyLocks(from before: DocumentState) {
        for layer in allLayers where layer.lockTransparency {
            guard case .raster(let now) = layer.content, let old = before.layer(id: layer.id), case .raster(let was) = old.content,
                  !now.isSame(as: was) else { continue }
            let kept = now.keepingAlpha(of: was)
            updateLayer(layer.id) { $0.content = .raster(kept) }
        }
    }
}
