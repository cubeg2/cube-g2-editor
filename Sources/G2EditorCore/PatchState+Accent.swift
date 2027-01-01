// PatchState+Accent.swift
// "Add lane ▸ Accent" of the Sequence Editor: one more SeqLev that walks through the steps together
// with a sequencer (same clock, reset, Length and Loop). Its bars say how strong each step is;
// what they control (a VCA level, a filter, velocity…) is up to the patch — the lane's Val output is
// left unconnected, so the patch sounds exactly as before until you cable it.
// The Euclid tab can fill the bars: every n-th hit loud, the rest soft.
// → [[Docs/roadmap]] "Rzędy (lanes)"

import Foundation
import G2Core

public extension PatchState {
    /// Name of the Accent lane of a sequencer: the lane belongs to the module of that name.
    static func accentLabel(sequencerName: String) -> String {
        // As the patch keeps it: a longer one was cut there and the lane no longer found (#276).
        G2ModuleName.sanitized("Accent \(sequencerName)")
    }

    /// The SeqLev that is the Accent lane called `label` in an area.
    func accentLaneID(slot: Int, area: PatchArea, label: String) -> Int? {
        guard slots.indices.contains(slot) else { return nil }
        return slots[slot].modules(in: area).first { $0.typeID == Self.chanceLevelTypeID && $0.label == label }?.id
    }

    /// Whether one more SeqLev still fits the area (cycles and memory within 100 %).
    func accentLaneFits(slot: Int, area: PatchArea) -> Bool {
        sequencerFits(typeID: Self.chanceLevelTypeID, slot: slot, area: area)
    }

    /// Adds the Accent lane of sequencer `sequencerID`: a SeqLev with the sequencer's clock, reset,
    /// Length and Loop, bars at full. One ⌘Z takes it back. Returns the new module's number.
    @discardableResult
    func addAccentLane(slot: Int, area: PatchArea, sequencerID: Int, label: String) -> Int? {
        addFollower(typeID: Self.chanceLevelTypeID, of: sequencerID, slot: slot, area: area, label: label,
                    values: Dictionary(uniqueKeysWithValues: (0 ..< SequencerLayout.steps).map { ($0, 127) }),
                    actionName: "Add Accent Lane")
    }

    /// SeqEvent: two rows of drum steps that share one Length.
    static let drumSequencerTypeID = 144

    func drumRowsFit(slot: Int, area: PatchArea) -> Bool {
        sequencerFits(typeID: Self.drumSequencerTypeID, slot: slot, area: area)
    }

    /// Adds two empty drum rows (a SeqEvent) that walk with sequencer `sequencerID`: its clock, reset, Length and
    /// Loop. Their outputs are cabled by hand. One ⌘Z takes them back. Returns the new module's number.
    @discardableResult
    func addDrumRows(slot: Int, area: PatchArea, sequencerID: Int) -> Int? {
        addFollower(typeID: Self.drumSequencerTypeID, of: sequencerID, slot: slot, area: area, label: nil,
                    values: Dictionary(uniqueKeysWithValues: (0 ..< 2 * SequencerLayout.steps).map { ($0, 0) }),
                    actionName: "Add Drum Rows")
    }

    private func sequencerFits(typeID: Int, slot: Int, area: PatchArea) -> Bool {
        guard slots.indices.contains(slot) else { return false }
        let load = G2PatchLoad.estimate(area: area, patch: slots[slot]).adding(typeID: typeID)
        return load.cyclesPercent <= 100 && load.memoryPercent <= 100
    }

    private func addFollower(typeID: Int, of sequencerID: Int, slot: Int, area: PatchArea, label: String?,
                             values: [Int: Int], actionName: String) -> Int?
    {
        guard slot == selectedSlot, sequencerFits(typeID: typeID, slot: slot, area: area) else { return nil }
        undoManager.beginUndoGrouping()
        defer {
            undoManager.setActionName(actionName)
            undoManager.endUndoGrouping()
        }
        return placeFollower(typeID: typeID, of: sequencerID, slot: slot, area: area, label: label, values: values)
    }
}

extension PatchState {
    /// One more sequencer that walks through the steps together with `sequencerID`: the same clock, reset, Length and
    /// Loop. `place` = where it stands on the patch; the caller makes the undo step.
    func placeFollower(typeID: Int, of sequencerID: Int, slot: Int, area: PatchArea, label: String?, values: [Int: Int],
                       at place: (column: Int, row: Int)? = nil) -> Int?
    {
        func input(_ typeID: Int, _ name: String) -> Int? {
            ModuleDatabase.module(id: typeID)?.inputs.firstIndex { $0.name == name }
        }
        // Of a chain it follows the first module: that one has the clock and the restart.
        let sequencerID = sequencerParts(slot: slot, area: area, sequencerID: sequencerID)[0]
        guard slots.indices.contains(slot),
              let sequencer = slots[slot].modules(in: area).first(where: { $0.id == sequencerID }),
              let layout = SequencerLayout(typeID: sequencer.typeID),
              let followerLayout = SequencerLayout(typeID: typeID),
              let clockIn = input(sequencer.typeID, "Clk"), let resetIn = input(sequencer.typeID, "Rst"),
              let followerClock = input(typeID, "Clk"), let followerReset = input(typeID, "Rst")
        else { return nil }

        let cables = slots[slot].cables(in: area)
        guard let newID = addModule(typeID: typeID, area: area, column: place?.column, row: place?.row) else { return nil }
        if let label { renameModule(moduleID: newID, label: label, area: area, slot: slot) }
        var written = values
        for (from, to) in [(layout.loopIndex, followerLayout.loopIndex), (layout.lengthIndex, followerLayout.lengthIndex)] {
            if let from, let to, sequencer.parameters.indices.contains(from) { written[to] = sequencer.parameters[from] }
        }
        // Modules of a chain stand in 1-Cycle, but the pattern goes round.
        if let loop = followerLayout.loopIndex, sequencerPatternLoops(slot: slot, area: area, sequencerID: sequencerID) {
            written[loop] = 1
        }
        writeEverywhere(slot: slot, area: area, moduleID: newID, values: written)
        // A restart from Link of a sequencer of the new one's type would read as a chain of the two; Run starts it then.
        let link = SequencerChain.Jacks(typeID: typeID)?.link
        func wouldChain(_ cable: G2Cable) -> Bool {
            cable.toConnector == resetIn && cable.sourceIsOutput && cable.fromConnector == link
                && chainModule(cable.fromModule, slot: slot, area: area)?.typeID == typeID
        }
        for cable in cables where cable.toModule == sequencerID && (cable.toConnector == clockIn || cable.toConnector == resetIn)
            && !wouldChain(cable)
        {
            addCable(G2Cable(fromModule: cable.fromModule, fromConnector: cable.fromConnector, toModule: newID,
                             toConnector: cable.toConnector == clockIn ? followerClock : followerReset,
                             color: cable.color, area: area, sourceIsOutput: cable.sourceIsOutput), slot: slot)
        }
        if cables.contains(where: { $0.toModule == sequencerID && wouldChain($0) }) {
            ensureRestart(slot: slot, area: area, sequencerID: newID)
        }
        return newID
    }
}
