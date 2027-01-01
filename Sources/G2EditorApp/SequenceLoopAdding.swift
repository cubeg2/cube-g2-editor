// SequenceLoopAdding.swift
// Make a loop: the modules a patch does not have yet — a bass, drums, accent lanes, 16 more steps. Each is one click
// and one ⌘Z; the loop being heard goes on with the new part in it.
// → [[Docs/ui/sequence-editor-redesign]] "Make a loop"

import G2Core
import G2EditorCore
import SwiftUI

extension SequenceLoopMaker {
    enum Addition: String, CaseIterable, Identifiable {
        case bass = "Bass", drums = "Drums", chords = "Chord sound", accents = "Accents", steps = "32 steps"

        var id: String {
            rawValue
        }
    }

    /// What the patch lacks, and why it cannot be added (`nil` = it can).
    var additions: [(addition: Addition, refusal: String?)] {
        let state = context.state, slot = context.slot
        return Addition.allCases.compactMap { addition in
            switch addition {
            case .bass:
                guard let leader, !rows.contains(where: { $0.role == .bass }) else { return nil }
                return (addition, text(state.loopBassRefusal(slot: slot, area: leader.target.area, following: leader.target.moduleID,
                                                             parts: steps / SequencerLayout.steps)))
            case .drums:
                guard let leader, !missingDrums.isEmpty else { return nil }
                return (addition, text(state.loopDrumsRefusal(slot: slot, area: leader.target.area, following: leader.target.moduleID,
                                                              roles: missingDrums)))
            case .chords:
                guard let leader, context.chordVoices.isEmpty else { return nil }
                return (addition, text(state.loopChordsRefusal(slot: slot, area: leader.target.area, following: leader.target.moduleID, parts: chordParts)))
            case .accents:
                guard !unaccented.isEmpty else { return nil }
                let refusals = byArea(unaccented).map { state.loopAccentsRefusal(slot: slot, area: $0.area, sequencerIDs: $0.ids) }
                // In one area no envelope, in the other one some: those get theirs.
                let refusal = refusals.compactMap { $0 }.first { $0 != .noEnvelope } ?? (refusals.contains(nil) ? nil : .noEnvelope)
                // The rest cannot have one, and that does not change: nothing to offer.
                return refusal == .noEnvelope && unaccented.count < noteRows.count ? nil : (addition, text(refusal))
            case .steps:
                guard steps < 32, !short.isEmpty else { return nil }
                return (addition, short.compactMap { $0.partRefusal?.text }.first
                    ?? text(byArea(short).compactMap { state.loopStepsRefusal(slot: slot, area: $0.area, sequencerIDs: $0.ids) }.first))
            }
        }
    }

    static func help(_ addition: Addition) -> String {
        switch addition {
        case .bass: "Adds a note sequencer that walks with this one, and a simple bass sound. One ⌘Z removes it."
        case .drums: "Adds drum steps and the drums this patch lacks: kick, snare, hat. One ⌘Z removes them."
        case .chords: "Plays the chords above the steps: three note sequencers and a soft sound that follow every change of the chords. "
            + "Without chords yet, it finds some that suit your notes. One ⌘Z removes it."
        case .accents: "Some notes get louder and some flow into the next one. Adds a row of bars beside every note sequencer, "
            + "cabled to its envelopes; the patch sounds the same until a loop fills it. One ⌘Z removes it."
        case .steps: "Adds a module to every note sequencer of the loop. The melody gets room for a phrase: "
            + "motif, repeat, change, ending. One ⌘Z removes them."
        }
    }

    private func text(_ refusal: PatchState.TouchRefusal?) -> String? {
        switch refusal {
        case nil: nil
        case .otherSlot: "Select this slot in the top bar first."
        case .noEnvelope: "The note sequencers of this patch open no envelope with a free AM input."
        case .areaFull: "This part of the patch has no room for more modules."
        case .tooHeavy: "Not enough DSP left in this patch."
        }
    }

    /// The sequencer new ones walk with: one that plays in sixteenths, as a loop is written. A SeqCtr has no clock to share.
    private var leader: SequenceEditing? {
        let playing = rows.filter { $0.isFree && $0.role != nil }.map(\.lane.editor)
        let all = playing + context.sequencers.filter { $0.layout.kind != .controlled }
        return all.first { editor in
            context.state.sequencerClock(slot: context.slot, area: editor.target.area, sequencerID: editor.target.moduleID)?.step == .sixteenth
        } ?? all.first
    }

    private var missingDrums: [SequenceLoopRole] {
        SequenceLoopRole.drums.filter { role in !rows.contains { $0.role == role } }
    }

    /// The note sequencers a loop may write.
    private var noteRows: [SequenceEditing] {
        rows.filter { $0.isFree && $0.role.map { SequenceLoopRole.notes.contains($0) } == true }.map(\.lane.editor)
    }

    /// Note sequencers of the loop without an accent lane that is cabled.
    private var unaccented: [SequenceEditing] {
        noteRows.filter { context.touch(of: $0)?.cables.lane == nil }
    }

    /// The note sequencers that keep the loop at 16 steps, and the voices of the chords with them.
    private var short: [SequenceEditing] {
        let rows = noteRows.filter { $0.steps % 32 != 0 }
        return rows.isEmpty ? [] : rows + context.chordVoices.filter { $0.steps % 32 != 0 && !memory.held.contains($0.target) }
    }

    /// As many modules for each voice as the longest pattern over the chords has.
    private var chordParts: Int {
        context.lineSequencers.map(\.parts.count).max() ?? steps / SequencerLayout.steps
    }

    private func byArea(_ editors: [SequenceEditing]) -> [(area: PatchArea, ids: [Int])] {
        [PatchArea.voice, .fx].compactMap { area in
            let ids = editors.filter { $0.target.area == area }.map(\.target.moduleID)
            return ids.isEmpty ? nil : (area, ids)
        }
    }

    // MARK: Adding

    /// + Chord sound from the chord row. Where they do not fit, Create ▸ Chords opens: its button says why.
    func hearChords() {
        guard let chords = additions.first(where: { $0.addition == .chords }) else { return }
        if chords.refusal == nil { add(.chords) } else { SequenceEditorMemory.shared.create.mode = .chords }
    }

    func add(_ addition: Addition) {
        let state = context.state, slot = context.slot
        switch addition {
        case .bass:
            guard let leader else { return }
            change(part: .bass) {
                state.addLoopBass(slot: slot, area: leader.target.area, following: leader.target.moduleID, parts: steps / SequencerLayout.steps)
            }
        case .drums:
            guard let leader else { return }
            let roles = missingDrums
            change(part: .drums) { state.addLoopDrums(slot: slot, area: leader.target.area, following: leader.target.moduleID, roles: roles) }
        case .chords:
            guard let leader else { return }
            let parts = chordParts
            change(part: nil) {
                asOneStep("Add Chords") {
                    let creator = rebuilt().creator
                    if memory.chords(of: slot, in: state).allSatisfy({ $0 == nil }) {
                        memory.setChords(creator.chordsUnderMelody(), slot: slot, in: state)
                    }
                    let lines = (0 ..< G2Patch.initVariation).map { variation -> SequenceVoicing.Lines? in
                        let chords = memory.chords(of: slot, variation: variation, in: state)
                        // A new sound holds the chords, however the one before it played them.
                        memory.setChordStyle(.standard, slot: slot, variation: variation, in: state)
                        return chords.allSatisfy { $0 == nil } ? nil
                            : SequenceVoicing.lines(for: chords, steps: parts * SequencerLayout.steps, scale: memory.scale, root: memory.root)
                    }
                    state.addLoopChords(slot: slot, area: leader.target.area, following: leader.target.moduleID, parts: parts, lines: lines)
                }
            }
        case .accents:
            let editors = unaccented
            change(part: nil) {
                asOneStep("Add Accents") {
                    for editor in editors {
                        state.addTouchLane(slot: slot, area: editor.target.area, sequencerID: editor.target.moduleID,
                                           label: PatchState.accentLabel(sequencerName: context.name(editor)))
                    }
                }
            }
        case .steps:
            let editors = short
            change(part: nil) {
                asOneStep("Make Longer") {
                    for editor in editors {
                        creator.lengthen([editor], toParts: editor.parts.count + 1)
                    }
                }
            }
        }
    }

    private func asOneStep(_ name: String, _ action: () -> Void) {
        let undo = context.state.undoManager
        undo.beginUndoGrouping()
        action()
        undo.setActionName(name)
        undo.endUndoGrouping()
    }

    /// Adds modules while no idea is being tried, then plays the loop from before again. A new part gets notes at once:
    /// from the loop being heard, or made for the pattern as it is.
    private func change(part: SequenceLoop.Part?, _ action: () -> Void) {
        let wasHeard = now, picked = settings.picked, start = context.state.slots[context.slot]
        memory.dropIdea(in: context.state)
        action()
        let maker = rebuilt()
        // It plays now, so the user need not ask for it; on Hold it would stay silent.
        let isAdded = context.state.slots[context.slot] != start
        if let part, isAdded || wasHeard == nil {
            settings.loopHeld.remove(part)
            for index in settings.loopTakes.indices {
                settings.loopTakes[index].parts.insert(part)
            }
        }
        // The modules and the loop played on them are two steps: Back takes away only the loop.
        if var wasHeard {
            context.state.startNewUndoStep()
            if let part { wasHeard.parts.insert(part) }
            maker.show(wasHeard, picked: picked)
        } else if let part, maker.canRenew(part) {
            context.state.startNewUndoStep()
            maker.renew(.part(part))
        }
    }
}
