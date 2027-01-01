// PatchState+KnobAutoAssign.swift
// Auto Assign, Fill Free Pages i Assign Wizard — przypisanie gałek slotu z focusem
// jednym ruchem, cofane jednym ⌘Z. Wybór parametrów → `G2KnobAutoAssign` (G2Core).

import G2Core

public extension PatchState {
    /// Co zrobiłoby przypisanie z tymi opcjami: ile gałek się zmieni i na ilu stronach.
    struct KnobAutoAssignPreview: Equatable {
        public let changedKnobs: Int
        public let assignedKnobs: Int
        public let usedPages: Int
    }

    /// Przypisania działają na lokalnej mapie slotu; mapa globalna performance'u jest wspólna
    /// dla czterech slotów i ma własne zasady, więc przy niej przyciski gasną.
    var canAutoAssignKnobs: Bool {
        !showsGlobalParameterPages && slots.indices.contains(selectedSlot)
    }

    func knobAutoAssignPreview(_ options: G2KnobAutoAssign.Options) -> KnobAutoAssignPreview? {
        guard canAutoAssignKnobs else { return nil }
        let before = slots[selectedSlot].knobAssignments
        let after = G2KnobAutoAssign.plan(for: slots[selectedSlot], options: options)
        let pages = Set(after.indices.filter { after[$0] != nil }.map { $0 / G2KnobPages.knobsPerPage })
        return KnobAutoAssignPreview(
            changedKnobs: zip(before, after).filter { $0 != $1 }.count,
            assignedKnobs: after.compactMap { $0 }.count,
            usedPages: pages.count
        )
    }

    /// Zwraca liczbę zmienionych gałek (0 = nic do zrobienia).
    @discardableResult
    func autoAssignKnobs(_ options: G2KnobAutoAssign.Options) -> Int {
        guard canAutoAssignKnobs else { return 0 }
        let slot = selectedSlot
        let before = slots[slot].knobAssignments
        let after = G2KnobAutoAssign.plan(for: slots[slot], options: options)
        guard after != before else { return 0 }
        slots[slot].knobAssignments = after
        registerKnobUndo(before, slot: slot, actionName: options.keepExisting ? "Fill Free Pages" : "Auto Assign Knobs")
        publishKnobChanges(from: before, slot: slot)
        return zip(before, after).filter { $0 != $1 }.count
    }

    /// „Clear Selected" w Parameter Overview — zwalnia zaznaczone gałki lokalnej mapy
    /// jednym krokiem ⌘Z. Zwraca liczbę faktycznie zwolnionych.
    @discardableResult
    func clearKnobs(_ indices: Set<Int>) -> Int {
        guard canAutoAssignKnobs else { return 0 }
        let slot = selectedSlot
        let before = slots[slot].knobAssignments
        for index in indices where before.indices.contains(index) {
            slots[slot].knobAssignments[index] = nil
        }
        let cleared = zip(before, slots[slot].knobAssignments).filter { $0 != $1 }.count
        guard cleared > 0 else { return 0 }
        registerKnobUndo(before, slot: slot, actionName: "Clear Knobs")
        publishKnobChanges(from: before, slot: slot)
        return cleared
    }
}
