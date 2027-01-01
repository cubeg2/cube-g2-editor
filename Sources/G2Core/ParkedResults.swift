// ParkedResults.swift
// Results that are not needed now and may be needed again, e.g. the module images of a slot that is not shown.

/// Keeps a few results of every ID, and all of them together below a number of bytes. The oldest ones leave first.
public struct ParkedResults<ID: Hashable, Value> {
    private struct Item {
        let value: Value
        let bytes: Int
        let stamp: Int
    }

    private let perID: Int
    private let byteLimit: Int
    private var items: [ID: [Item]] = [:]
    private var stamp = 0
    public private(set) var bytes = 0

    public init(perID: Int, byteLimit: Int) {
        self.perID = perID
        self.byteLimit = byteLimit
    }

    public var count: Int {
        items.values.reduce(0) { $0 + $1.count }
    }

    public mutating func add(_ value: Value, id: ID, bytes size: Int) {
        stamp += 1
        items[id, default: []].append(Item(value: value, bytes: size, stamp: stamp))
        bytes += size
        if items[id, default: []].count > perID { removeFirst(of: id) }
        while bytes > byteLimit, let oldest = items.min(by: { ($0.value.first?.stamp ?? .max) < ($1.value.first?.stamp ?? .max) })?.key {
            removeFirst(of: oldest)
        }
    }

    /// The newest matching result; it is no longer kept here.
    public mutating func take(id: ID, where matches: (Value) -> Bool) -> Value? {
        guard let index = items[id]?.lastIndex(where: { matches($0.value) }) else { return nil }
        return remove(at: index, of: id)
    }

    public mutating func removeAll() {
        items.removeAll()
        bytes = 0
    }

    private mutating func removeFirst(of id: ID) {
        _ = remove(at: 0, of: id)
    }

    private mutating func remove(at index: Int, of id: ID) -> Value? {
        guard let item = items[id]?.remove(at: index) else { return nil }
        if items[id]?.isEmpty == true { items[id] = nil }
        bytes -= item.bytes
        return item.value
    }
}
