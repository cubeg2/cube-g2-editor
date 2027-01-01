// PatchState+SequencerCard.swift
// The right-click menu of a sequencer in the Sequence Editor: another name, or the whole sequencer out. One ⌘Z each.
// → [[Docs/ui/sequence-editor-redesign]] "Prawy klik"

import Foundation
import G2Core

public extension PatchState {
    /// Names a sequencer (the first module of a chain). Its accent lane is found by that name, so it goes along.
    func renameSequencer(slot: Int, area: PatchArea, sequencerID: Int, to name: String) {
        let id = sequencerParts(slot: slot, area: area, sequencerID: sequencerID)[0]
        guard let module = chainModule(id, slot: slot, area: area), module.label != G2ModuleName.sanitized(name) else { return }
        let lane = namedAccentLane(of: module, slot: slot, area: area)
        undoManager.beginUndoGrouping()
        defer {
            undoManager.setActionName("Rename Sequencer")
            undoManager.endUndoGrouping()
        }
        renameModule(moduleID: id, label: name, area: area, slot: slot)
        if let lane { renameModule(moduleID: lane, label: Self.accentLabel(sequencerName: G2ModuleName.sanitized(name)), area: area, slot: slot) }
    }

    /// The accent lane with the name of this sequencer. Two sequencers of one name share it, so neither may take it along.
    private func namedAccentLane(of module: G2Module, slot: Int, area: PatchArea) -> Int? {
        let name = module.label.isEmpty ? ModuleDatabase.module(id: module.typeID)?.shortName ?? "" : module.label
        let isOnly = !slots[slot].modules(in: area).contains { $0.id != module.id && $0.label == name && SequencerLayout.isSequencer(typeID: $0.typeID) }
        return isOnly ? accentLaneID(slot: slot, area: area, label: Self.accentLabel(sequencerName: name)) : nil
    }

    /// Deletes a sequencer: all modules of its chain, and what works for it alone (its step probability, its accent
    /// lane, a KeyQuant behind it). The clock stays. Returns the modules deleted.
    @discardableResult
    func deleteSequencer(slot: Int, area: PatchArea, sequencerID: Int) -> Set<Int> {
        guard slot == selectedSlot, chainModule(sequencerID, slot: slot, area: area) != nil else { return [] }
        var gone = Set(sequencerParts(slot: slot, area: area, sequencerID: sequencerID))
        if let lane = sequencerTouch(slot: slot, area: area, sequencerID: sequencerID)?.lane {
            gone.formUnion(sequencerParts(slot: slot, area: area, sequencerID: lane))
        }
        // One that is cabled nowhere yet; by hand it may drive something that should go on.
        if let first = chainModule(sequencerParts(slot: slot, area: area, sequencerID: sequencerID)[0], slot: slot, area: area),
           let lane = namedAccentLane(of: first, slot: slot, area: area),
           case let parts = sequencerParts(slot: slot, area: area, sequencerID: lane),
           !slots[slot].cables(in: area).contains(where: { $0.sourceIsOutput && parts.contains($0.fromModule) && !parts.contains($0.toModule) })
        { gone.formUnion(parts) }
        let modules = Dictionary(slots[slot].modules(in: area).map { ($0.id, $0) }) { first, _ in first }
        let edges = G2SignalGraph(patch: slots[slot], area: area).edges
        func input(_ typeID: Int, _ name: String) -> Int? {
            ModuleDatabase.module(id: typeID)?.inputs.firstIndex { $0.name == name }
        }
        for (typeID, name) in [(Self.chanceTriggerTypeID, "Clk"), (KeyQuantizer.typeID, "In")] {
            for edge in edges where gone.contains(edge.fromModule) && modules[edge.toModule]?.typeID == typeID && edge.toInput == input(typeID, name) {
                gone.insert(edge.toModule)
            }
        }
        // The bars of the step probability had nothing else to do.
        for edge in edges where gone.contains(edge.toModule) && edge.toInput == input(Self.chanceTriggerTypeID, "Prob")
            && modules[edge.toModule]?.typeID == Self.chanceTriggerTypeID && modules[edge.fromModule]?.typeID == Self.chanceLevelTypeID
            && !edges.contains(where: { $0.fromModule == edge.fromModule && !gone.contains($0.toModule) })
        {
            gone.formUnion(sequencerParts(slot: slot, area: area, sequencerID: edge.fromModule))
        }
        // ⌘Z brings it back standing at step 1 in the middle of the others, so they all start together then.
        let first = sequencerParts(slot: slot, area: area, sequencerID: sequencerID)[0]
        asOneStructureChange("Delete Sequencer", slot: slot, area: area, pattern: first) {
            // The clock often goes to the next sequencer through the inputs of this one: that one gets it straight.
            for id in gone {
                let count = modules[id].flatMap { ModuleDatabase.module(id: $0.typeID)?.inputs.count } ?? 0
                for input in 0 ..< count {
                    disconnect(id, input: input, slot: slot, area: area)
                }
            }
            deleteModules(moduleIDs: gone, area: area)
        }
        return gone
    }
}
