// RecentResults.swift
// The last few results of a calculation many views ask for in one redraw, with the input each was made from.

import Foundation

/// Keeps results by the input they came from. The input is compared, never hashed: patches share their arrays, so
/// "the same patch as a moment ago" is answered at once.
final class RecentResults<Input: Equatable, Result>: @unchecked Sendable {
    private let lock = NSLock()
    private let capacity: Int
    private var entries: [(input: Input, result: Result)] = []

    init(capacity: Int) {
        self.capacity = capacity
    }

    func result(for input: Input, _ calculate: () -> Result) -> Result {
        lock.lock()
        let known = entries.first { $0.input == input }?.result
        lock.unlock()
        if let known { return known }
        // Outside the lock: a second thread may do the same work, never wait for it.
        let result = calculate()
        lock.lock()
        entries.insert((input, result), at: 0)
        if entries.count > capacity { entries.removeLast() }
        lock.unlock()
        return result
    }
}
