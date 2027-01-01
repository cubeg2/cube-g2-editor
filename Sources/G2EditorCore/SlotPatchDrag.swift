// SlotPatchDrag.swift
// A patch dragged from the Patches panel onto one of the slot buttons A–D: it loads into
// that slot, whatever the "Opening a Single Patch" option says (like File ▸ Open To).
// The drag pasteboard carries plain text with a prefix of its own, so the patch canvas
// and the other drop targets leave it alone.

import Foundation

public enum SlotPatchDrag: Equatable, Sendable {
    /// A `.pch2` file from the Disk list.
    case file(URL)
    /// A patch in the banks of one G2, by `G2BankEntry.id`. `owner` says which G2: with
    /// several connected, the same id names a different patch on each of them.
    case bankEntry(id: String, owner: String)

    private static let filePrefix = "g2-slot-file:"
    private static let bankPrefix = "g2-slot-bank:"

    public var payload: String {
        switch self {
        case let .file(url): Self.filePrefix + url.path
        case let .bankEntry(id, owner): Self.bankPrefix + owner + "/" + id
        }
    }

    public init?(payload: String) {
        if payload.hasPrefix(Self.filePrefix) {
            self = .file(URL(fileURLWithPath: String(payload.dropFirst(Self.filePrefix.count))))
        } else if payload.hasPrefix(Self.bankPrefix) {
            let parts = payload.dropFirst(Self.bankPrefix.count).split(separator: "/", maxSplits: 1)
            guard parts.count == 2 else { return nil }
            self = .bankEntry(id: String(parts[1]), owner: String(parts[0]))
        } else {
            return nil
        }
    }
}
