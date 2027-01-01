// SequenceAutoFit.swift
// Create ▸ Notes ▸ Fit to another ▸ Auto-fit: when the melody that leads changes, the one fitted to it is made again the
// same way, in the same ⌘Z. Only changes made in the Sequence Editor count.
// → [[Docs/ui/sequence-editor-redesign]] "Auto-fit"

import G2Core
import G2EditorCore
import SwiftUI

/// How a second melody was made, so that it can be made again.
struct SequenceFit: Equatable {
    var leader: SequenceTarget
    var style: SequenceCompanion.Style
    var height: SequenceCompanion.Height
    /// The 16 steps it is for; `nil` = all of them.
    var part: Int?
    var seed: Int
    /// Its number before the ideas that are alike are left out.
    var idea: Int

    /// Made the same way, whichever of the ideas it is.
    func isLike(_ other: SequenceFit) -> Bool {
        (leader, style, height) == (other.leader, other.style, other.height) && part == other.part
    }

    struct Melody {
        /// The steps it was made for.
        let editor: SequenceEditing
        let changes: [Int: Int]
        let low: Int, high: Int
    }

    @MainActor
    func melody(for follower: SequenceEditing, beside leader: SequenceEditing, chords: [SequenceChord?]) -> Melody? {
        let memory = SequenceEditorMemory.shared, editor = follower.showing(part.map { .part($0) } ?? .whole)
        // Turned so that it starts with the step that sounds together with the first one shown.
        let played = leader.playedNotes, line = played.indices.map { played[($0 + editor.firstStep) % played.count] }
        let companion = SequenceCompanion(leader: line, chords: chords, scale: memory.scale, root: memory.root, steps: editor.length, firstStep: editor.firstStep)
        var generator = SequenceSeed(seed, idea: idea)
        // New ideas moves on through the ways to do it, too.
        guard let made = companion.line(style, steps: editor.length, height: height, idea: idea + (seed - 1) * SequenceIdeas.count, using: &generator)
        else { return nil }
        let notes = made.notes + editor.values.dropFirst(editor.length), gates = made.gates.map { $0 ? 1 : 0 } + editor.gates.dropFirst(editor.length)
        let heard = zip(made.notes, made.gates).filter(\.1).map(\.0)
        return Melody(editor: editor, changes: editor.changes(row: 0, notes).merging(editor.changes(row: 1, gates)) { $1 },
                      low: heard.min() ?? 60, high: heard.max() ?? 60)
    }
}

/// A fitted melody and the sequencer that plays it.
struct SequenceFitted {
    let target: SequenceTarget
    let fit: SequenceFit
}

extension SequenceEditing {
    /// What the steps shown play, `nil` = a rest.
    var playedNotes: [Int?] {
        zip(values, gates).prefix(length).map { $1 != 0 ? $0 : nil }
    }
}

// MARK: - What is remembered

extension SequenceEditorMemory {
    /// A fitted melody belongs to its sequencer, in one variation of one patch.
    struct FitKey: Hashable {
        let target: SequenceTarget
        let variation: Int
        /// Another patch in the slot may have a module with the same number.
        let patch: Int
    }

    func fitKey(_ target: SequenceTarget, variation: Int? = nil, in state: PatchState) -> FitKey? {
        guard state.slots.indices.contains(target.slot) else { return nil }
        return .init(target: target, variation: variation ?? state.slots[target.slot].activeVariation, patch: state.patchGenerations[target.slot])
    }

    /// The melody `target` follows by itself.
    func autoFit(of target: SequenceTarget, in state: PatchState) -> SequenceFit? {
        fitKey(target, in: state).flatMap { autoFits.contains($0) ? fits[$0] : nil }
    }

    /// ⌘Z takes it back together with the notes.
    func setFits(_ newFits: [FitKey: SequenceFit], auto newAuto: Set<FitKey>, in state: PatchState) {
        let (oldFits, oldAuto) = (fits, autoFits)
        guard oldFits != newFits || oldAuto != newAuto else { return }
        (fits, autoFits) = (newFits, newAuto)
        state.undoManager.registerUndo(withTarget: self) { memory in
            MainActor.assumeIsolated { memory.setFits(oldFits, auto: oldAuto, in: state) }
        }
    }

    /// The notes were changed by hand: making them again would undo that, so it follows no longer.
    func endFit(of target: SequenceTarget, in state: PatchState) {
        guard let key = fitKey(target, in: state), fits[key] != nil else { return }
        setFits(fits.filter { $0.key != key }, auto: autoFits.subtracting([key]), in: state)
    }

    /// Two melodies cannot follow each other: once `key` is fitted, the leaders before it do not follow it.
    func withoutCircle(_ auto: Set<FitKey>, _ fits: [FitKey: SequenceFit], for key: FitKey) -> Set<FitKey> {
        var auto = auto, next = key, seen: Set<FitKey> = []
        while next == key || auto.contains(next), seen.insert(next).inserted, let leader = fits[next]?.leader {
            let before = FitKey(target: leader, variation: key.variation, patch: key.patch)
            if auto.contains(before), fits[before]?.leader == key.target {
                auto.remove(before)
                break
            }
            next = before
        }
        return auto
    }

    /// What an idea being kept means for the fitted melodies: a new way to make one, or the end of it when its notes come
    /// from something else. Chords move the notes of all sequencers and end nothing.
    func fitsAfterKeeping(slot: Int, variation: Int, in state: PatchState) -> (fits: [FitKey: SequenceFit], auto: Set<FitKey>) {
        var newFits = fits, newAuto = autoFits
        if let auditionedFit, let key = fitKey(auditionedFit.target, variation: variation, in: state) {
            newFits[key] = auditionedFit.fit
            newAuto = withoutCircle(newAuto, newFits, for: key)
        }
        guard auditionedFit == nil, auditionedChords == nil else { return (newFits, newAuto) }
        let written = Set(audition.shown.filter { !$0.value.isEmpty }.keys)
        let context = SequenceSlotContext(state: state, slot: slot, current: nil)
        func isWritten(_ target: SequenceTarget) -> Bool {
            context.editor(for: target).map { !written.isDisjoint(with: $0.partTargets) } ?? false
        }
        for (key, fit) in fits where key.target.slot == slot && key.variation == variation && isWritten(key.target) && !isWritten(fit.leader) {
            newFits[key] = nil
            newAuto.remove(key)
        }
        return (newFits, newAuto)
    }
}

// MARK: - Following

@MainActor
enum SequenceAutoFit {
    typealias Changes = [SequenceTarget: [Int: Int]]

    /// `changes` of the modules with what the melodies that follow them play then. One that is changed itself, is on Hold
    /// or silent stays as it is, and so does `leader` with those it follows.
    static func following(_ changes: Changes, slot: Int, chords: [SequenceChord?]? = nil, besides leader: SequenceTarget? = nil,
                          in state: PatchState) -> Changes
    {
        let memory = SequenceEditorMemory.shared
        memory.fitted = []
        guard !changes.isEmpty, state.slots.indices.contains(slot) else { return changes }
        var waiting = memory.autoFits.filter { memory.fitKey($0.target, in: state) == $0 && $0.target.slot == slot }
        var next = leader
        while let key = waiting.first(where: { $0.target == next }) {
            waiting.remove(key)
            next = memory.fits[key]?.leader
        }
        guard !waiting.isEmpty else { return changes }
        let context = SequenceSlotContext(state: state, slot: slot, current: nil), chords = chords ?? memory.chords(of: slot, in: state)
        var result = changes
        func leads(_ key: SequenceEditorMemory.FitKey) -> Bool {
            guard let leader = memory.fits[key].flatMap({ context.editor(for: $0.leader) }) else { return false }
            return leader.partTargets.contains { result[$0] != nil }
        }
        // One that follows may lead another one.
        while let key = waiting.first(where: leads) {
            waiting.remove(key)
            guard let fit = memory.fits[key], let leader = context.editor(for: fit.leader)?.original, let follower = context.editor(for: key.target)?.original,
                  isFree(follower, beside: leader), !follower.partTargets.contains(where: { changes[$0] != nil }) else { continue }
            let new = leader.applying(leader.joined(result))
            guard new.playedNotes != leader.playedNotes, let made = fit.melody(for: follower, beside: new, chords: chords) else { continue }
            let own = follower.split(made.changes).merging(follower.touchFollowing(made.changes)) { $1 }
            result.merge(own) { $0.merging($1) { $1 } }
            memory.fitted.formUnion(own.keys)
            memory.fitHeard[key] = new.playedNotes
        }
        return result
    }

    /// `moved` = the notes of every sequencer over other `chords`, by pattern. A melody that follows another one is made
    /// again there, over the new chords, instead of moving on its own.
    static func overChords(_ moved: Changes, chords: [SequenceChord?], in context: SequenceSlotContext, of heard: (SequenceEditing) -> SequenceEditing) -> Changes {
        let memory = SequenceEditorMemory.shared
        var result = moved, waiting = moved.keys.filter { memory.autoFit(of: $0, in: context.state) != nil }
        // The leader first: it may follow another one itself.
        while let index = waiting.firstIndex(where: { target in
            memory.autoFit(of: target, in: context.state).map { !waiting.contains($0.leader) } == true
        }) {
            let target = waiting.remove(at: index)
            guard let fit = memory.autoFit(of: target, in: context.state), let leader = context.editor(for: fit.leader).map(heard),
                  let follower = context.editor(for: target).map(heard), isFree(follower, beside: leader),
                  let made = fit.melody(for: follower, beside: leader.applying(result[leader.target] ?? [:]), chords: chords) else { continue }
            result[target] = made.changes
        }
        return result
    }

    private static func isFree(_ follower: SequenceEditing, beside leader: SequenceEditing) -> Bool {
        let memory = SequenceEditorMemory.shared
        return !memory.held.contains(follower.target) && memory.silenced[follower.target] == nil && memory.silenced[leader.target] == nil
    }

    /// Makes the melodies again whose leader changed while they could not follow, or `key` in any case.
    static func catchUp(slot: Int, always key: SequenceEditorMemory.FitKey? = nil, in state: PatchState) {
        let memory = SequenceEditorMemory.shared
        for next in memory.autoFits where next.target.slot == slot && memory.fitKey(next.target, in: state) == next {
            let context = SequenceSlotContext(state: state, slot: slot, current: nil)
            guard let fit = memory.fits[next], let leader = context.editor(for: fit.leader), let follower = context.editor(for: next.target),
                  isFree(follower, beside: leader), next == key || memory.fitHeard[next] != leader.playedNotes,
                  let made = fit.melody(for: follower, beside: leader, chords: memory.chords(of: slot, in: state)) else { continue }
            memory.fitHeard[next] = leader.playedNotes
            state.setParameters(following(follower.split(made.changes).merging(follower.touchFollowing(made.changes)) { $1 }, slot: slot, in: state))
        }
    }
}

extension SequenceCreator {
    /// The button: on = the melody is fitted now, and again whenever the other one changes.
    func setAutoFit(_ isOn: Bool) {
        guard let target = lane?.editor.target, let wanted = fit(0) else { return }
        let memory = SequenceEditorMemory.shared, state = context.state
        // The idea being heard is the one meant.
        if memory.audition.isActive { memory.keepIdea(slot: target.slot, in: state) }
        guard let key = memory.fitKey(target, in: state) else { return }
        guard isOn else { return memory.setFits(memory.fits, auto: memory.autoFits.subtracting([key]), in: state) }
        state.undoManager.beginUndoGrouping()
        var fits = memory.fits
        if fits[key]?.isLike(wanted) != true { fits[key] = wanted }
        memory.setFits(fits, auto: memory.withoutCircle(memory.autoFits.union([key]), fits, for: key), in: state)
        SequenceAutoFit.catchUp(slot: target.slot, always: key, in: state)
        state.undoManager.setActionName("Auto-fit")
        state.undoManager.endUndoGrouping()
    }
}
