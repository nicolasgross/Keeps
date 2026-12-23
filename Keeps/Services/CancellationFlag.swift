import Foundation

/// Thread-safe cancellation flag used to stop synchronous work (such as a
/// Photos change block or file copies) when its Swift task is cancelled.
nonisolated final class CancellationFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    func cancel() {
        lock.withLock { cancelled = true }
    }

    var isCancelled: Bool {
        lock.withLock { cancelled }
    }
}
