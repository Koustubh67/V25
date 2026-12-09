import Foundation

/// A small thread-safe memo: computes a value once per key and keeps it.
/// For pure lookups that views repeat on every render (series kinds, team-name → nation).
/// Starts over if it ever holds `limit` entries, so a long session can't grow it without bound.
final class MemoCache<Key: Hashable, Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [Key: Value] = [:]
    private let limit: Int

    init(limit: Int = 2_000) {
        self.limit = limit
    }

    func value(for key: Key, compute: () -> Value) -> Value {
        if let hit = lock.withLock({ storage[key] }) { return hit }
        // Computed outside the lock; two threads may both compute a miss, which is harmless for pure functions.
        let value = compute()
        lock.withLock {
            if storage.count >= limit { storage.removeAll(keepingCapacity: true) }
            storage[key] = value
        }
        return value
    }
}
