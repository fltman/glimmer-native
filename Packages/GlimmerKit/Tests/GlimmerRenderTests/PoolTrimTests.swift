import Foundation
import GlimmerCore
@testable import GlimmerRender
import Metal
import Testing

/// The canvas's compositor halves its pool of spare tile textures once it has gone 30 s unused, by a one-shot check
/// that is armed only by use (`DocumentCompositor.trimsIdlePool`, 2026-11-26).
@Suite struct PoolTrimTests {
    /// A clock and a one-shot scheduler the test moves by hand.
    final class Clock: @unchecked Sendable {
        var time = 1000.0
        var pending: [(due: Double, body: @Sendable () -> Void)] = []
        /// Runs what has come due by `time`, in order.
        func advance(to t: Double) {
            time = t
            while let i = pending.indices.min(by: { pending[$0].due < pending[$1].due }), pending[i].due <= time {
                let job = pending.remove(at: i)
                job.body()
            }
        }
    }

    static func compositor(_ ctx: MetalContext, _ clock: Clock) throws -> DocumentCompositor {
        let c = try DocumentCompositor(context: ctx)
        c.trimsIdlePool = true
        c.now = { clock.time }
        c.schedule = { after, body in clock.pending.append((clock.time + after, body)) }
        return c
    }

    static let state = DocumentState(width: 1024, height: 1024, layers: [
        Layer(name: "White", content: .fill(.solid(SRGBColor(1, 1, 1)))), solidLayer(SIMD4(0.2, 0.5, 0.8, 1), size: 700),
    ])

    /// Composites every tile, then lets go of all but one: 15 textures in the pool.
    static func fill(_ c: DocumentCompositor, _ ctx: MetalContext, revision: Int) throws {
        let cb = try #require(ctx.commandQueue.makeCommandBuffer())
        c.update(state, coords: state.bounds.tileCoords, commandBuffer: cb, revision: revision)
        cb.commit(); cb.waitUntilCompleted()
        c.purge(outside: PixelRect(x: 0, y: 0, width: 256, height: 256))
    }

    @Test func anUnusedPoolIsHalvedOnceAndNoCheckIsLeft() throws {
        let ctx = try context()
        let clock = Clock()
        let c = try Self.compositor(ctx, clock)
        try Self.fill(c, ctx, revision: 1)
        #expect(c.poolCount == 15)
        #expect(clock.pending.count == 1 && c.poolCheckArmed, "one check, armed by the use")
        clock.advance(to: 1010)
        try Self.fill(c, ctx, revision: 2)   // used again 10 s in: the check comes due at 30 s and is moved on
        clock.advance(to: 1030)
        #expect(c.poolCount == 15 && clock.pending.count == 1, "used 20 s ago: not yet, armed for the rest")
        clock.advance(to: 1040)
        #expect(c.poolCount == 8, "30 s unused: half the spare textures went")
        #expect(clock.pending.isEmpty && !c.poolCheckArmed, "and no check is left")
        clock.advance(to: 5000)
        #expect(c.poolCount == 8, "nothing more happens while it stays unused")
        try Self.fill(c, ctx, revision: 3)
        #expect(clock.pending.count == 1, "the next use arms it again")
    }

    /// The memory report gives how long the pool has gone unused, from the same clock the trim waits on, so a GUI round
    /// can time the trim from the last use and not from what it last did (round 23:34, 2026-11-27).
    @Test func theReportSaysHowLongThePoolHasGoneUnused() throws {
        let ctx = try context()
        let clock = Clock()
        let c = try Self.compositor(ctx, clock)
        #expect(c.memory["poolIdleMs"] == nil, "nothing to say before the pool is used")
        try Self.fill(c, ctx, revision: 1)
        #expect(c.memory["poolIdleMs"] == 0, "\(c.memory)")
        clock.time += 12.5   // moved by hand: what is pending doesn't run
        #expect(c.memory["poolIdleMs"] == 12_500)
    }

    @Test func aTrimmedPoolDrawsTheSameBytes() throws {
        let ctx = try context()
        let c = try Self.compositor(ctx, Clock())
        let before = try MemoryPressureTests.pixels(c, Self.state)
        try Self.fill(c, ctx, revision: 1)
        let freed = c.trimPool()
        #expect(freed > 0)
        #expect(try MemoryPressureTests.pixels(c, Self.state) == before)
    }

    /// A compositor that exports or rasterizes arms nothing.
    @Test func onlyTheCanvasCompositorTrims() throws {
        let ctx = try context()
        let clock = Clock()
        let c = try DocumentCompositor(context: ctx)
        c.now = { clock.time }
        c.schedule = { after, body in clock.pending.append((clock.time + after, body)) }
        try Self.fill(c, ctx, revision: 1)
        #expect(clock.pending.isEmpty && c.poolCount == 15)
    }
}
