#if DEBUG
import Foundation

/// How long the canvas's draw() took on the main thread, the last 600 times, in milliseconds (Debug builds; GET and
/// POST /api/v1/debug/draw-times). For the GUI rounds' measurements without a trace recording: the first pan after
/// the pool's trim, a style slider drag, the first picture of a large RAW file (2026-11-26). Recording one draw is
/// one write into a ring made once: nothing is allocated while drawing.
@MainActor final class DrawTimes {
    static let shared = DrawTimes()
    static let kept = 600
    private var ring = [Double](repeating: 0, count: kept)
    private var next = 0
    private(set) var count = 0

    func add(_ ms: Double) {
        ring[next] = ms
        next = (next + 1) % Self.kept
        count = min(count + 1, Self.kept)
    }

    func clear() { next = 0; count = 0 }

    /// Oldest first.
    var ms: [Double] { (0..<count).map { ring[(next - count + $0 + Self.kept) % Self.kept] } }

    var report: [String: Any] {
        let all = ms, sorted = all.sorted()
        let p95 = sorted.isEmpty ? 0 : sorted[min(sorted.count - 1, Int(Double(sorted.count) * 0.95))]
        return ["count": count, "maxMs": sorted.last ?? 0, "p95Ms": p95, "ms": all.map { ($0 * 100).rounded() / 100 }]
    }
}
#endif
