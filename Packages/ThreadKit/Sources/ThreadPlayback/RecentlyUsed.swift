import Foundation

/// Things kept until together they cost more than `budget`, the one used
/// longest ago going first. What was used in this pass or the one before it
/// always stays, however much that is: a moment that needs more than the
/// budget holds would otherwise be read again for ever.
public struct RecentlyUsed<Key: Hashable, Value> {
    private struct Entry {
        var value: Value
        var cost: Int
        var used: Int
    }

    public let budget: Int
    public private(set) var cost = 0
    private var entries: [Key: Entry] = [:]
    private var pass = 0

    public init(budget: Int) { self.budget = budget }

    public var count: Int { entries.count }

    /// Another pass (a picture drawn) begins.
    public mutating func begin() { pass += 1 }

    /// What is kept for `key`, which counts as using it.
    public mutating func use(_ key: Key) -> Value? {
        entries[key]?.used = pass
        return entries[key]?.value
    }

    public mutating func keep(_ value: Value, for key: Key, cost: Int) {
        self.cost += cost - (entries[key]?.cost ?? 0)
        entries[key] = Entry(value: value, cost: cost, used: pass)
        while self.cost > budget, let oldest = entries.min(by: { $0.value.used < $1.value.used }), oldest.value.used < pass - 1 {
            self.cost -= oldest.value.cost
            entries[oldest.key] = nil
        }
    }

    public mutating func removeAll() {
        entries = [:]
        cost = 0
    }
}
