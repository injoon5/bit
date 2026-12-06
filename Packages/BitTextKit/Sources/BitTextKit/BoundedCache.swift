import Foundation

/// A dictionary with a size limit that drops the least recently used entry when full,
/// never everything at once (a full clear left every image on screen as a skeleton).
/// Not thread-safe: callers hold their own lock.
nonisolated struct BoundedCache<Key: Hashable, Value> {
    let limit: Int
    private var values: [Key: Value] = [:]
    private var order: [Key] = []

    init(limit: Int) { self.limit = limit }

    var count: Int { values.count }

    /// The value, marked as just used.
    mutating func get(_ key: Key) -> Value? {
        guard let v = values[key] else { return nil }
        touch(key)
        return v
    }

    mutating func set(_ key: Key, _ value: Value) {
        if values.updateValue(value, forKey: key) != nil { touch(key); return }
        order.append(key)
        while values.count > limit, !order.isEmpty { values[order.removeFirst()] = nil }
    }

    /// Drops the entries whose key matches.
    mutating func removeAll(where shouldRemove: (Key) -> Bool) {
        values = values.filter { !shouldRemove($0.key) }
        order.removeAll(where: shouldRemove)
    }

    mutating func removeAll() {
        values.removeAll()
        order.removeAll()
    }

    private mutating func touch(_ key: Key) {
        if let i = order.lastIndex(of: key), i != order.count - 1 { order.remove(at: i); order.append(key) }
    }
}
