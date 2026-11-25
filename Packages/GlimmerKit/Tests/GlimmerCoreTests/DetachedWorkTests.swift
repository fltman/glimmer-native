import Foundation
import Testing
@testable import GlimmerCore

/// Stop reaches work running off the main actor (Jämmer 7871fba: a stopped job went on at full CPU).
@Suite struct DetachedWorkTests {
    final class Counter: @unchecked Sendable {
        private let lock = NSLock(); private var value = 0
        func bump() { lock.lock(); value += 1; lock.unlock() }
        var count: Int { lock.lock(); defer { lock.unlock() }; return value }
    }

    @Test func cancellingTheCallerStopsTheWork() async throws {
        let rounds = Counter()
        let caller = Task {
            await detachedWork { () -> Bool in
                // A busy loop that only stops when it sees the cancellation, as Heal does.
                while !Task.isCancelled { rounds.bump(); for _ in 0..<10_000 { _ = 0 } }
                return true
            }
        }
        try await Task.sleep(for: .milliseconds(50))
        caller.cancel()
        let stopped = await caller.value
        #expect(stopped)
        let after = rounds.count
        try await Task.sleep(for: .milliseconds(50))
        #expect(rounds.count == after, "the work went on after Stop")
    }

    @Test func aPlainDetachedTaskDoesNotSeeIt() async throws {
        // Why the helper exists: Task.detached alone never sees the caller's cancellation.
        let saw = Counter()
        let caller = Task {
            await Task.detached { () -> Void in
                for _ in 0..<20 { if Task.isCancelled { saw.bump() }; try? await Task.sleep(for: .milliseconds(5)) }
            }.value
        }
        try await Task.sleep(for: .milliseconds(20))
        caller.cancel()
        await caller.value
        #expect(saw.count == 0)
    }
}
