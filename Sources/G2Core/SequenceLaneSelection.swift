// SequenceLaneSelection.swift
// Which rows the tools work on in the Sequence Editor's All view: a click chooses one row and makes it the active one,
// ⇧- or ⌘-click adds a row to it or takes it out again. The active row stays until another one is clicked.
// → [[Docs/ui/sequence-editor-redesign]]

import Foundation

public struct SequenceLaneSelection<ID: Hashable>: Equatable {
    /// The active row; always one of `selected`.
    public private(set) var active: ID
    public private(set) var selected: Set<ID>

    /// `selected` counts only together with the active row: another one may have been chosen elsewhere since.
    public init(active: ID, selected: Set<ID> = []) {
        self.active = active
        self.selected = selected.contains(active) ? selected : [active]
    }

    /// A click on row `id`. `order` is every row as the window shows them.
    public mutating func click(_ id: ID, adding: Bool, order: [ID]) {
        guard adding else {
            self = Self(active: id)
            return
        }
        guard selected.contains(id) else {
            selected.insert(id)
            return
        }
        // One row always stays. Without the active one, the first of the others takes over.
        guard selected.count > 1 else { return }
        selected.remove(id)
        if active == id, let next = order.first(where: selected.contains) { active = next }
    }
}

extension SequenceLaneSelection: Sendable where ID: Sendable {}
