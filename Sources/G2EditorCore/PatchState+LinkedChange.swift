// PatchState+LinkedChange.swift
// One knob or switch set in several modules at once: ⌘ + drag on a selected module, and
// „Same Value in Selected Modules” in the menu of a control.

import G2Core

public extension G2Patch {
    /// The modules a linked change of `moduleID` reaches: the selected ones of the same type,
    /// itself included. A module outside the selection changes alone.
    func linkedModules(to moduleID: Int, selected: Set<Int>, in area: PatchArea) -> Set<Int> {
        let modules = modules(in: area)
        guard selected.contains(moduleID), let source = modules.first(where: { $0.id == moduleID })
        else { return [moduleID] }
        return Set(modules.filter { $0.typeID == source.typeID && selected.contains($0.id) }.map(\.id))
    }
}

public extension PatchState {
    /// The same parameter set to the same value in several modules; one ⌘Z takes it back.
    func setParameter(moduleIDs: Set<Int>, paramIndex: Int, value: Int, area: PatchArea) {
        asOneChange {
            for id in moduleIDs.sorted() {
                setParameter(moduleID: id, paramIndex: paramIndex, value: value, area: area)
            }
        }
    }

    /// As above, for a mode (waveform, range…).
    func setMode(moduleIDs: Set<Int>, modeIndex: Int, value: Int, area: PatchArea) {
        asOneChange {
            for id in moduleIDs.sorted() {
                setMode(moduleID: id, modeIndex: modeIndex, value: value, area: area)
            }
        }
    }

    /// Inside a drag the changes join its undo step, otherwise they make one of their own.
    private func asOneChange(_ changes: () -> Void) {
        let alreadyInGesture = gestureActive
        if !alreadyInGesture { beginParameterGesture() }
        changes()
        if !alreadyInGesture { endParameterGesture() }
    }
}
