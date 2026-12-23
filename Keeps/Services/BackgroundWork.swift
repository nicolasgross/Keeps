import Foundation

/// Runs blocking work off the caller's actor. Unlike a bare `Task.detached`,
/// cancelling the caller also cancels the work, which can then stop early by
/// checking `Task.isCancelled`.
nonisolated func runInBackground<T: Sendable>(
    priority: TaskPriority,
    _ work: @escaping @Sendable () -> T
) async -> T {
    let task = Task.detached(priority: priority) { work() }
    return await withTaskCancellationHandler {
        await task.value
    } onCancel: {
        task.cancel()
    }
}
