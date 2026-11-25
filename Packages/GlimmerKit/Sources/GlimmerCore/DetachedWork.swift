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
