import Foundation
import Testing
@testable import GlimmerCore

/// Stop reaches work running off the main actor (Jämmer 7871fba: a stopped job went on at full CPU).
/// The waits are for events, in cancellable steps, with the suite's time limit as the only bound: a Stop that never
/// reaches the work fails on the limit instead of hanging, and a busy Mac only waits longer.
@Suite(.timeLimit(.minutes(1))) struct DetachedWorkTests {
    final class Counter: @unchecked Sendable {
        private let lock = NSLock(); private var value = 0
        func bump() { lock.lock(); value += 1; lock.unlock() }
        var count: Int { lock.lock(); defer { lock.unlock() }; return value }
    }

    static func waitUntil(_ condition: () -> Bool) async throws {
        while !condition() { try await Task.sleep(for: .milliseconds(2)) }
    }

    @Test func cancellingTheCallerStopsTheWork() async throws {
        let rounds = Counter(), ended = Counter()
        let caller = Task {
            await detachedWork { () -> Bool in
                // A busy loop that only stops when it sees the cancellation, as Heal does.
                while !Task.isCancelled { rounds.bump(); for _ in 0..<10_000 { _ = 0 } }
                ended.bump()
                return true
            }
        }
        // The work is running: then Stop, and wait for the work to end. (Awaiting the caller's value instead
        // would never end if Stop didn't reach the work, and the time limit can't cut that wait short.)
        try await Self.waitUntil { rounds.count > 0 }
        caller.cancel()
        try await Self.waitUntil { ended.count > 0 }
        let stopped = await caller.value
        #expect(stopped)
        // A window, not a wait: rounds after it can only mean the work went on, however busy the Mac is.
        let after = rounds.count
        try await Task.sleep(for: .milliseconds(50))
        #expect(rounds.count == after, "the work went on after Stop")
    }

    @Test func aPlainDetachedTaskDoesNotSeeIt() async throws {
        // Why the helper exists: Task.detached alone never sees the caller's cancellation.
        // The detached work looks only after the caller has been cancelled, so the look always comes after the cancel
        // (it used to look for 100 ms while the cancel came after a 20 ms sleep, which a busy Mac could stretch past it).
        let saw = Counter(), cancelled = Counter()
        let caller = Task {
            await Task.detached { () -> Void in
                while cancelled.count == 0 { try? await Task.sleep(for: .milliseconds(2)) }
                if Task.isCancelled { saw.bump() }
            }.value
        }
        caller.cancel()
        cancelled.bump()
        await caller.value
        #expect(saw.count == 0)
    }
}
