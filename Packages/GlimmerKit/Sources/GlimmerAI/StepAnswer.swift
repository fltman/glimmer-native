import Foundation

/// How a request of steps is answered against its time limit (2026-11-26, 2be0708): in place when its job has ended
/// by the time the answer is made, otherwise 202 with the job, running. Never 202 with the job done, never an answer
/// that hangs. Here, apart from the app's router, so the package's tests can run it with a job that waits.
public enum StepAnswer: Equatable, Sendable {
    /// The results, as a request inside the limit gets them.
    case inPlace
    /// 202 with the job, which is still running.
    case running

    /// `atOnce`: paid steps and "async" requests are answered with their job at once. `finishedInTime`: whether the
    /// job ended within the limit. `hasResults`: whether its results are there now, as the answer is made.
    public static func choose(atOnce: Bool, finishedInTime: Bool, hasResults: Bool) -> StepAnswer {
        atOnce || (!finishedInTime && !hasResults) ? .running : .inPlace
    }

    /// Whether `task` ends within `seconds` (it runs on either way). Answered at whichever comes first, the job's end
    /// or the limit: not with a task group, which waits for all its children before it returns, and so waited for the
    /// job itself (found by StepAnswerTests, 2026-11-28: past the limit the answer always came only when the job was
    /// done, which is what the GUI rounds saw as 202 "done" and then 200).
    public static func finishes(_ task: Task<Void, Never>?, within seconds: Double) async -> Bool {
        guard let task else { return true }
        let first = First()
        return await withCheckedContinuation { continuation in
            first.set(continuation)
            Task { await task.value; first.resume(true) }
            Task { try? await Task.sleep(for: .seconds(seconds)); first.resume(false) }
        }
    }

    /// A continuation resumed once, by whichever of its two racers comes first.
    private final class First: @unchecked Sendable {
        private var continuation: CheckedContinuation<Bool, Never>?
        private var answer: Bool?
        private let lock = NSLock()
        func set(_ c: CheckedContinuation<Bool, Never>) {
            lock.lock()
            if let answer { lock.unlock(); c.resume(returning: answer); return }
            continuation = c
            lock.unlock()
        }
        func resume(_ value: Bool) {
            lock.lock()
            guard answer == nil else { lock.unlock(); return }
            answer = value
            let c = continuation
            continuation = nil
            lock.unlock()
            c?.resume(returning: value)
        }
    }
}
