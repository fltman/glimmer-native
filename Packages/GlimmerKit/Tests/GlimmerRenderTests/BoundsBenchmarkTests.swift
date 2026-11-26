import Foundation
import GlimmerCore
import GlimmerRender
import Testing

/// What the agent's answer pays for a layer's content bounds after a Pattern Fill: every tile of a new 4000×3000
/// layer read back and scanned (`TileGrid.contentBounds`). In the Debug app that was about 0.87 s of each step's
/// 0.9 s (2026-11-26). Run with GLIMMER_BENCH=1, in Debug and with `-c release`; prints, asserts nothing.
@Suite struct BoundsBenchmarkTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["GLIMMER_BENCH"] != nil))
    func benchmarkContentBounds() throws {
        let ctx = try context()
        let pattern = Layer(name: "Pattern", content: .fill(.pattern(PatternFill(kind: .dots, scale: 48))))
        let both = Layer(name: "Fill", content: .group(LayerGroup(children: [Layer(name: "Pixels", content: .raster(TileGrid())), pattern])))
        let grid = try DocumentCompositor.rasterize(both, bounds: PixelRect(x: 0, y: 0, width: 4000, height: 3000), blendSpace: .linear, context: ctx)
        func ms(_ run: () -> Void) -> Double {
            let t0 = ContinuousClock.now
            run()
            let d = ContinuousClock.now - t0
            return Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1e15
        }
        #if DEBUG
        let build = "debug"
        #else
        let build = "release"
        #endif
        for round in 1...3 {
            var bounds: PixelRect?
            let readOnly = ms { for (_, tile) in grid.tiles { _ = tile.pixels() } }
            let cold = ms { bounds = grid.contentBounds(cache: TileBoundsCache()) }
            print("contentBounds 4000×3000 \(build) round \(round): read back \(String(format: "%.1f", readOnly)) ms, read and scan \(String(format: "%.1f", cold)) ms, \(grid.count) tiles, \(bounds.map { "\($0.width)×\($0.height)" } ?? "empty")")
        }
    }
}
