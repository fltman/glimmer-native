import GlimmerCore
import Metal

/// Finds, on the GPU, the texture tiles of rendered styles that show nothing, so they can be left out: a tile whose
/// every pixel has every bit zero draws exactly as no tile, which is the grids' own "nothing here" (a missing tile is
/// skipped by every path that draws one). Compared as bits, so -0, a denormal or a colour under zero alpha keeps its
/// texture. In a 4000×3000 test document with 12 styled layers, 262 of the 390 style textures were empty, 142 MB
/// (2026-11-26); none was one colour, so only empty tiles are looked for.
struct EmptyTileCheck {
    private let entries: [(grid: Int, coord: TileCoord, texture: TileTexture)]
    private let flags: MTLBuffer?

    /// Encodes the check of `grids`' texture tiles into `commandBuffer`, after the work that makes them. Read it with
    /// `apply` once that command buffer has completed.
    init(_ grids: [TileGrid], pipelines: TilePipelines, commandBuffer: MTLCommandBuffer) {
        var entries: [(grid: Int, coord: TileCoord, texture: TileTexture)] = []
        for (i, grid) in grids.enumerated() {
            for (coord, tile) in grid.tiles { if case .texture(let t) = tile { entries.append((i, coord, t)) } }
        }
        self.entries = entries
        guard !entries.isEmpty,
              let flags = pipelines.context.device.makeBuffer(length: entries.count * 4, options: .storageModeShared),
              let e = commandBuffer.makeComputeCommandEncoder() else { self.flags = nil; return }
        memset(flags.contents(), 0, flags.length)
        e.label = "Empty tile check"
        e.setComputePipelineState(pipelines.tileCheck)
        let s = TileGeometry.size
        for (i, entry) in entries.enumerated() {
            e.setTexture(entry.texture.texture, index: 0)
            e.setBuffer(flags, offset: i * 4, index: 0)
            e.dispatchThreads(MTLSize(width: s, height: s, depth: 1), threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
        }
        e.endEncoding()
        self.flags = flags
    }

    /// `grids` with the tiles found empty left out. Only after the command buffer has completed. A tile is left out
    /// only while its grid still holds the very texture that was checked, so a tile put in its place since is kept.
    func apply(to grids: [TileGrid]) -> [TileGrid] {
        guard let flags else { return grids }
        var out = grids
        let shows = flags.contents().bindMemory(to: UInt32.self, capacity: entries.count)
        for (i, entry) in entries.enumerated() where shows[i] == 0 {
            guard entry.grid < out.count, case .texture(let t) = out[entry.grid][entry.coord], t.id == entry.texture.id else { continue }
            out[entry.grid][entry.coord] = nil
        }
        return out
    }
}
