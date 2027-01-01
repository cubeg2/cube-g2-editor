// PatchState+Touch.swift
// "Add accents" of Make a loop: gives note sequencers an accent lane that is cabled at once — the bars to the AM inputs of
// the envelopes, the on/off steps to the sequencer's Trig input. It starts with full bars and no ties, in every
// variation, so the patch sounds as before.
// What the cables mean → SequencerTouch.swift

import Foundation
import G2Core

public extension PatchState {
    enum TouchRefusal: Equatable, Sendable {
        case otherSlot
        /// The sequencer opens no envelope, or their AM inputs are all taken.
        case noEnvelope
        case areaFull, tooHeavy
    }

    /// The accent lane of a note sequencer, as its cables have it.
    func sequencerTouch(slot: Int, area: PatchArea, sequencerID: Int) -> SequencerTouch? {
        guard slots.indices.contains(slot) else { return nil }
        let modules = Dictionary(slots[slot].modules(in: area).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return SequencerTouch(parts: sequencerParts(slot: slot, area: area, sequencerID: sequencerID), modules: modules,
                              edges: G2SignalGraph(patch: slots[slot], area: area).edges)
    }

    /// Why a sequencer cannot get a cabled accent lane; `nil` = it can.
    func touchRefusal(slot: Int, area: PatchArea, sequencerID: Int) -> TouchRefusal? {
        guard slot == selectedSlot, slots.indices.contains(slot) else { return .otherSlot }
        guard let touch = sequencerTouch(slot: slot, area: area, sequencerID: sequencerID),
              touch.envelopes.contains(where: { $0.feeder == nil }) else { return .noEnvelope }
        let types = sequencerParts(slot: slot, area: area, sequencerID: sequencerID).map { _ in Self.chanceLevelTypeID }
        return partRefusal(types, slot: slot, area: area)
    }

    /// Adds the lane, as long as the sequencer, and cables it. An accent lane that stands there without a cable is used.
    /// One ⌘Z takes it back. Returns the number of its first module.
    @discardableResult
    func addTouchLane(slot: Int, area: PatchArea, sequencerID: Int, label: String) -> Int? {
        guard touchRefusal(slot: slot, area: area, sequencerID: sequencerID) == nil,
              let touch = sequencerTouch(slot: slot, area: area, sequencerID: sequencerID),
              let layout = SequencerLayout(typeID: Self.chanceLevelTypeID),
              let def = ModuleDatabase.module(id: Self.chanceLevelTypeID),
              let value = def.outputs.firstIndex(where: { $0.name == "Val" }), let trigger = def.outputs.firstIndex(where: { $0.name == "Trig" }),
              let gateMode = def.paramNames.firstIndex(of: "TG"),
              let tie = ModuleDatabase.module(id: Self.noteSequencerTypeID)?.inputs.firstIndex(where: { $0.name == "Trig" })
        else { return nil }
        let parts = sequencerParts(slot: slot, area: area, sequencerID: sequencerID)
        guard let first = chainModule(parts[0], slot: slot, area: area) else { return nil }
        var added: Int?
        asOneStructureChange("Add Accents", slot: slot, area: area, pattern: parts[0]) {
            ensureRestart(slot: slot, area: area, sequencerID: parts[0])
            let unused = accentLaneID(slot: slot, area: area, label: label).flatMap { id in
                slots[slot].cables(in: area).contains { $0.fromModule == id && $0.sourceIsOutput } ? nil : id
            }
            let bars = Dictionary(uniqueKeysWithValues: layout.indices(ofRow: 0).map { ($0, SequenceLoop.Touch.loud) })
            guard let lane = unused ?? placeFollower(typeID: Self.chanceLevelTypeID, of: parts[0], slot: slot, area: area, label: label,
                                                     values: bars, at: freePlace(below: first, for: Self.chanceLevelTypeID, slot: slot, area: area))
            else { return }
            added = lane
            while sequencerParts(slot: slot, area: area, sequencerID: lane).count < parts.count {
                guard addSequencerPart(slot: slot, area: area, sequencerID: lane) != nil else { break }
            }
            let laneParts = sequencerParts(slot: slot, area: area, sequencerID: lane)
            // No ties yet, and a tie lasts the whole step.
            let steps = Dictionary(uniqueKeysWithValues: layout.indices(ofRow: 1).map { ($0, 0) }).merging([gateMode: 1]) { $1 }
            for id in laneParts {
                writeEverywhere(slot: slot, area: area, moduleID: id, values: steps)
            }
            let last = laneParts[laneParts.count - 1]
            for envelope in touch.envelopes where envelope.feeder == nil {
                connect(Source(module: last, output: value, color: .blue), to: envelope.module, input: envelope.strength, slot: slot, area: area)
            }
            if touch.tieInputIsFree, touch.isDirect {
                connect(Source(module: last, output: trigger, color: .yellow), to: parts[0], input: tie, slot: slot, area: area)
            }
        }
        return added
    }
}

public extension PatchState {
    /// What the accent lane has to change with the steps of its sequencer: ties whose note is gone would play one by
    /// themselves, and a lane as long as the sequencer stays as long.
    /// `gates` = the steps that play now, `played` = how many there were before. `parameters` = the values of a lane
    /// module to start from. Returns module → parameter → value.
    func touchFollowing(slot: Int, area: PatchArea, sequencerID: Int, gates: [Bool], played: Int,
                        parameters: (G2Module) -> [Int] = { $0.parameters }) -> [Int: [Int: Int]]
    {
        guard let touch = sequencerTouch(slot: slot, area: area, sequencerID: sequencerID), let lane = touch.lane, !gates.isEmpty,
              let layout = SequencerLayout(typeID: Self.chanceLevelTypeID), let lengthIndex = layout.lengthIndex else { return [:] }
        let parts = sequencerParts(slot: slot, area: area, sequencerID: lane).compactMap { chainModule($0, slot: slot, area: area) }
        var lengths = parts.map { layout.length(in: parameters($0)) }
        var result: [Int: [Int: Int]] = [:]
        let earlier = (parts.count - 1) * SequencerLayout.steps, last = gates.count - earlier
        if gates.count != played, lengths.reduce(0, +) == played, (1 ... SequencerLayout.steps).contains(last) {
            lengths[parts.count - 1] = last
            result[parts[parts.count - 1].id, default: [:]][lengthIndex] = last - 1
        }
        guard touch.ties else { return result }
        let row = layout.indices(ofRow: 1), places = zip(parts, lengths).flatMap { part, length in row.prefix(length).map { (part, $0) } }
        let ties = places.map { parameters($0.0)[$0.1] != 0 }
        guard ties.contains(true) else { return result }
        // Rows of different lengths meet in every combination before they start together again.
        let meeting = Self.leastCommonMultiple(gates.count, ties.count)
        let valid = SequenceTies.valid(ties, gates: (0 ..< meeting).map { gates[$0 % gates.count] })
        for (place, (old, new)) in zip(places, zip(ties, valid)) where old != new {
            result[place.0.id, default: [:]][place.1] = 0
        }
        return result
    }

    private static func leastCommonMultiple(_ a: Int, _ b: Int) -> Int {
        var (x, y) = (a, b)
        while y != 0 {
            (x, y) = (y, x % y)
        }
        return a / x * b
    }
}

extension PatchState {
    /// Whether these modules still fit an area.
    func partRefusal(_ types: [Int], slot: Int, area: PatchArea) -> TouchRefusal? {
        if refusal(ofModules: types, in: area) != nil { return .areaFull }
        let load = types.reduce(G2PatchLoad.estimate(area: area, patch: slots[slot])) { $0.adding(typeID: $1) }
        return load.cyclesPercent <= 100 && load.memoryPercent <= 100 ? nil : .tooHeavy
    }

    /// A sequencer added while the clock runs has to start together with the one it follows. Without a reset the clock's
    /// Active output becomes one, as in a chain: Run starts at step 1.
    func ensureRestart(slot: Int, area: PatchArea, sequencerID: Int) {
        guard let first = chainModule(sequencerID, slot: slot, area: area), let jacks = SequencerChain.Jacks(typeID: first.typeID),
              feeder(of: sequencerID, input: jacks.reset, slot: slot, area: area) == nil,
              let clock = sequencerClock(slot: slot, area: area, sequencerID: sequencerID)?.clockID,
              let active = ModuleDatabase.module(id: Self.clockGeneratorTypeID)?.outputs.firstIndex(where: { $0.name == "ClkActive" }) else { return }
        connect(Source(module: clock, output: active, color: .yellow), to: sequencerID, input: jacks.reset, slot: slot, area: area)
    }
}
