import Foundation

/// Wakes sleeping pollers early (pull to refresh, "My teams" changed).
@MainActor
final class RefreshSignal {
    private var generation = 0

    func fire() {
        generation += 1
    }

    /// Sleeps for `seconds`, returning early when `fire()` is called or the task is cancelled.
    func wait(_ seconds: TimeInterval) async {
        let start = generation
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline, !Task.isCancelled, generation == start {
            try? await Task.sleep(for: .milliseconds(500))
        }
    }
}

enum FeedPolling {
    static let retryInterval: TimeInterval = 30

    /// Yields `load()` now and again after `interval(value)` (`nil` = stop).
    /// A failure before the first value ends the stream with the error (the view model retries). Later failures keep the
    /// last value on screen and retry, unless `recover` turns the error into a value to show instead.
    @MainActor
    static func stream<T>(
        signal: RefreshSignal,
        load: @escaping @MainActor () async throws -> T,
        interval: @escaping @MainActor (T) -> TimeInterval?,
        recover: (@MainActor (Error) -> T?)? = nil
    ) -> AsyncThrowingStream<T, Error> {
        AsyncThrowingStream { continuation in
            let task = Task { @MainActor in
                var delivered = false
                while !Task.isCancelled {
                    var next: TimeInterval? = retryInterval
                    do {
                        let value = try await load()
                        continuation.yield(value)
                        delivered = true
                        next = interval(value)
                    } catch {
                        if error is CancellationError { break }
                        if let value = recover?(error) {
                            continuation.yield(value)
                            delivered = true
                        } else if !delivered {
                            continuation.finish(throwing: error)
                            return
                        }
                    }
                    guard let next else { break }
                    await signal.wait(next)
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
