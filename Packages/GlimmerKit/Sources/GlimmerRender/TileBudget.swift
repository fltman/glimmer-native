import Foundation

/// One limit, shared by every open canvas, on the composite tiles kept out of view. A canvas kept every tile it had
/// shown, so a pan across an 8000×6000 document at 100 % held all 768 of them, about 540 MB, and each further
/// document as much again (2026-11-26). Tiles in view and a ring around them are never evicted (`DocumentCompositor
/// .keep`); beyond those, the least recently shown tiles of all canvases go first once the total passes the limit,
/// and are composited again, the same, when they come back into view.
///
/// Used by the canvases, which all draw on the main thread.
public final class TileBudget: @unchecked Sendable {
    /// The app's budget: a sixteenth of the Mac's memory, at most 1 GB (1 GB on 16 GB).
    public static let shared = TileBudget(limit: limit(physicalMemory: ProcessInfo.processInfo.physicalMemory))

    public static func limit(physicalMemory: UInt64) -> Int {
        Int(min(physicalMemory / 16, 1 << 30))
    }

    /// The most bytes of tiles out of view, across all canvases.
    public let limit: Int

    private struct Member { weak var compositor: DocumentCompositor? }
    private var members: [Member] = []
    private var clock = 0

    public init(limit: Int) {
        self.limit = limit
    }

    func register(_ compositor: DocumentCompositor) {
        members.removeAll { $0.compositor == nil }
        members.append(Member(compositor: compositor))
    }

    /// The next moment, for "last asked for".
    func tick() -> Int {
        clock += 1
        return clock
    }

    /// Bytes of tiles out of view, across all canvases.
    var evictableBytes: Int { members.reduce(0) { $0 + ($1.compositor?.evictableBytes ?? 0) } }

    /// Evicts the least recently asked-for tiles out of view, across all canvases, until they are within `limit`.
    func enforce() {
        members.removeAll { $0.compositor == nil }
        let compositors = members.compactMap(\.compositor)
        var total = compositors.reduce(0) { $0 + $1.evictableBytes }
        guard total > limit else { return }
        let oldestFirst = compositors
            .flatMap { c in c.evictable().map { (compositor: c, coord: $0.coord, lastUse: $0.lastUse, bytes: $0.bytes) } }
            .sorted { $0.lastUse < $1.lastUse }
        for tile in oldestFirst {
            guard total > limit else { break }
            tile.compositor.evict(tile.coord)
            total -= tile.bytes
        }
    }
}
