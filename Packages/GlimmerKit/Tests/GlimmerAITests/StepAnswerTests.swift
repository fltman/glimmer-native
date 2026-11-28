import Foundation
import Testing
@testable import GlimmerAI

/// The time limit's two answers, with a job that waits on a continuation released only after the limit: 202 with the
/// job running, then done once released; and in place when the job ends inside it (the coordinator, 2026-11-28: the
/// running path tested here, not in a GUI round).
@Suite struct StepAnswerTests {
    /// A job held until `release` is called.
    final class Held: @unchecked Sendable {
        private var continuation: CheckedContinuation<Void, Never>?
        private var released = false
        private let lock = NSLock()
        func wait() async {
            await withCheckedContinuation { c in
                lock.lock(); defer { lock.unlock() }
                if released { c.resume() } else { continuation = c }
            }
        }
        func release() {
            lock.lock(); released = true; let c = continuation; continuation = nil; lock.unlock()
            c?.resume()
        }
    }

    @Test func aJobThatOutlastsTheLimitIsAnswered202RunningThenEndsDone() async {
        let held = Held()
        let results = Results()
        let job = Task { await held.wait(); results.set() }
        let inTime = await StepAnswer.finishes(job, within: 0.05)
        #expect(!inTime)
        #expect(StepAnswer.choose(atOnce: false, finishedInTime: inTime, hasResults: results.isSet) == .running)
        held.release()
        await job.value
        #expect(results.isSet, "done once released")
    }

    @Test func aJobThatEndsInTimeOrByTheAnswerIsAnsweredInPlace() async {
        let job = Task { }
        let inTime = await StepAnswer.finishes(job, within: 5)
        #expect(inTime && StepAnswer.choose(atOnce: false, finishedInTime: inTime, hasResults: true) == .inPlace)
        // Past the limit, but its results there by the time the answer is made (steps on the main thread): in place.
        #expect(StepAnswer.choose(atOnce: false, finishedInTime: false, hasResults: true) == .inPlace)
        // Paid steps and "async": the job at once.
        #expect(StepAnswer.choose(atOnce: true, finishedInTime: true, hasResults: true) == .running)
    }

    final class Results: @unchecked Sendable {
        private var value = false
        private let lock = NSLock()
        func set() { lock.lock(); value = true; lock.unlock() }
        var isSet: Bool { lock.lock(); defer { lock.unlock() }; return value }
    }
}
