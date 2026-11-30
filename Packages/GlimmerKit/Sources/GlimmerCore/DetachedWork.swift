import Foundation

/// Work off the main actor that stops when the task awaiting it is cancelled. A plain `Task.detached`
/// never inherits cancellation: `Task.isCancelled` inside it stays false, so a stopped Heal or batch
/// went on at full CPU until it was done (found in Jämmer, 7871fba; COMFORT.md). This cancels the
/// detached task with its caller, and the work's own `Task.isCancelled` checks then see it.
public func detachedWork<T: Sendable>(priority: TaskPriority = .userInitiated,
                               _ body: @escaping @Sendable () async throws -> T) async throws -> T {
    let task = Task.detached(priority: priority, operation: body)
    return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
}

/// The same, for work that doesn't throw.
public func detachedWork<T: Sendable>(priority: TaskPriority = .userInitiated,
                               _ body: @escaping @Sendable () async -> T) async -> T {
    let task = Task.detached(priority: priority, operation: body)
    return await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
}

/// Image work off the main actor: `detachedWork` (it stops with its caller) in an autorelease pool of its own. Core
/// Graphics, ImageIO, Vision and Core ML hand back autoreleased objects, pictures among them, and the threads Swift runs
/// this on (its cooperative pool) don't drain a pool between jobs, so what they made stayed until a thread happened to
/// drain: after an 8K document's exports, about 1.2 GB (2026-11-30). Every Task.detached in App/ goes through here, or
/// says why not (ComfortRules: imageWorkIsPooled).
public func imageWork<T: Sendable>(priority: TaskPriority = .userInitiated,
                                   _ body: @escaping @Sendable () throws -> T) async throws -> T {
    try await detachedWork(priority: priority) { try autoreleasepool { try body() } }
}

/// The same, for work that doesn't throw.
public func imageWork<T: Sendable>(priority: TaskPriority = .userInitiated,
                                   _ body: @escaping @Sendable () -> T) async -> T {
    await detachedWork(priority: priority) { autoreleasepool { body() } }
}
