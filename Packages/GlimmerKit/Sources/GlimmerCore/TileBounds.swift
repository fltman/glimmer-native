import Accelerate
import Foundation

/// Where each tile's visible pixels are, remembered by the tile's identity.
///
/// The tight bounds of a layer's content need every pixel's alpha, and reading a 24-megapixel layer through
/// takes seconds. But a step changes few tiles, and a tile that was not changed is the same tile (same
/// identity) as before: only the tiles a step touched are read again.
public final class TileBoundsCache: @unchecked Sendable {
    /// A tile's content inside the tile, as offsets from its origin; nil when nothing in it is visible.
    typealias Local = (minX: Int, minY: Int, maxX: Int, maxY: Int)?
    private var local: [UInt64: Local] = [:]
    private let lock = NSLock()
    private let limit: Int
    /// How many tiles were read through since the cache was made (for tests and measuring).
    public private(set) var tilesRead = 0

    public init(limit: Int = 200_000) { self.limit = limit }

    func bounds(of texture: TileTexture, read: () -> [Float16]) -> Local {
        lock.lock()
        if let hit = local[texture.id] { lock.unlock(); return hit }
        lock.unlock()
        let found = Self.scan(read())
        lock.lock()
        if local.count > limit { local.removeAll() }
        local[texture.id] = found
        tilesRead += 1
        lock.unlock()
        return found
    }

    /// The pixels of one tile (RGBA, Float16) whose alpha is above 0.002, as a local rect; nil when there are none.
    ///
    /// With Accelerate, which runs optimised whatever this build is: a plain loop over the 65 536 pixels in a Debug
    /// build cost about 4 ms a tile, 0.8 s of the agent's answer for each new 4000×3000 layer (2026-11-26; 17 ms in
    /// release). The tile goes to Float in one call, then the largest alpha of each row and of each column decides.
    /// A row or column whose largest value comes back NaN is looked at pixel by pixel, so NaN never counts and never
    /// hides a visible pixel beside it: the same answer as the plain loop, which the tests keep as the reference.
    static func scan(_ pixels: [Float16]) -> Local {
        let s = TileGeometry.size, n = s * s * 4
        precondition(pixels.count == n)
        var floats = [Float](repeating: 0, count: n)
        pixels.withUnsafeBufferPointer { p in
            floats.withUnsafeMutableBufferPointer { f in
                var src = vImage_Buffer(data: UnsafeMutableRawPointer(mutating: p.baseAddress!), height: 1,
                                        width: vImagePixelCount(n), rowBytes: n * MemoryLayout<Float16>.size)
                var dst = vImage_Buffer(data: f.baseAddress!, height: 1, width: vImagePixelCount(n),
                                        rowBytes: n * MemoryLayout<Float>.size)
                _ = vImageConvert_Planar16FtoPlanarF(&src, &dst, vImage_Flags(kvImageNoFlags))
            }
        }
        let threshold: Float = 0.002
        return floats.withUnsafeBufferPointer { f -> Local in
            let base = f.baseAddress!
            // `count` alphas from `start`, `stride` floats apart: is any above the threshold?
            func any(_ start: Int, _ stride: Int) -> Bool {
                var m: Float = 0
                vDSP_maxv(base + start, vDSP_Stride(stride), &m, vDSP_Length(s))
                if m.isNaN { return (0..<s).contains { f[start + $0 * stride] > threshold } }
                return m > threshold
            }
            let row = { (y: Int) in any(y * s * 4 + 3, 4) }, column = { (x: Int) in any(x * 4 + 3, s * 4) }
            guard let minY = (0..<s).first(where: row) else { return nil }
            let maxY = (minY..<s).last(where: row)! + 1
            let minX = (0..<s).first(where: column)!
            let maxX = (minX..<s).last(where: column)! + 1
            return (minX, minY, maxX, maxY)
        }
    }
}

extension TileGrid {
    /// The tight bounds of the pixels that are not transparent (alpha above 0.002), in the grid's own coordinates.
    /// Each texture tile is read through once per identity (`cache`); a solid tile is all or nothing.
    public func contentBounds(cache: TileBoundsCache) -> PixelRect? {
        var minX = Int.max, minY = Int.max, maxX = Int.min, maxY = Int.min
        for (coord, tile) in tiles {
            let origin = coord.rect
            switch tile {
            case .solid(let c):
                guard c.w > 0.002 else { continue }
                minX = Swift.min(minX, origin.x); minY = Swift.min(minY, origin.y)
                maxX = Swift.max(maxX, origin.maxX); maxY = Swift.max(maxY, origin.maxY)
            case .texture(let texture):
                guard let b = cache.bounds(of: texture, read: { tile.pixels() }) else { continue }
                minX = Swift.min(minX, origin.x + b.minX); minY = Swift.min(minY, origin.y + b.minY)
                maxX = Swift.max(maxX, origin.x + b.maxX); maxY = Swift.max(maxY, origin.y + b.maxY)
            }
        }
        guard minX < maxX else { return nil }
        return PixelRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }
}
