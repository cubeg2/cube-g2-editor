// SequenceLoopSongMaker.swift
// A song from one loop in the eight variations of the patch, so the variation buttons of the G2 play it. It writes
// steps and nothing else, unless every section should have the sound of the variation playing now.
// → [[Docs/ui/sequence-editor-redesign]] "Make a loop"

import G2Core
import G2EditorCore
import SwiftUI

extension SequenceLoopMaker {
    /// Where a song stands; its sections are the variations in the order of `SequenceLoop.Section`.
    struct Song: Equatable {
        let slot: Int
        let rows: [RowKey]
    }

    /// The song of this patch, if it was made since the app started.
    var hasSong: Bool {
        settings.song.map { $0.slot == context.slot && PatternKey.areRelated($0.rows, rows.map { RowKey($0.lane) }) } == true
    }

    /// Main is the pattern as it is, hand-made changes included; the other sections keep whatever they do not change.
    func makeSong() {
        guard let take = current else { return }
        let state = context.state, slot = context.slot, active = state.slots[slot].activeVariation
        let loop = fitted(take)
        memory.keepIdea(slot: slot, in: state)
        rebuilt().writeSong(loop, slot: slot, active: active)
    }

    private func writeSong(_ loop: SequenceLoop, slot: Int, active: Int) {
        let state = context.state, main = loop.rendered()
        let playing = rows.filter { $0.isFree && $0.role != nil }
        let roles = Set(playing.compactMap(\.role))
        let sections = SequenceLoop.Section.allCases, chords = memory.chords(of: slot, in: state)
        let keepsSounds = settings.songKeepsSounds
        var patch = state.slots[slot]
        let source = patch

        func write(_ changes: SequenceCreator.Changes, _ variation: Int) {
            for (target, values) in changes {
                let locked = source.modules(in: target.area).first { $0.id == target.moduleID }?.variationLockedParameters ?? []
                for (index, value) in values where !locked.contains(index) {
                    patch.setParameter(moduleID: target.moduleID, paramIndex: index, value: value, in: target.area, variation: variation)
                }
            }
        }
        /// Loop and Length of each module: in a chain they decide whether its modules take turns.
        func run(_ editor: SequenceEditing) -> SequenceCreator.Changes {
            let indices = [editor.layout.loopIndex, editor.layout.lengthIndex].compactMap { $0 }
            return editor.parts.reduce(into: [:]) { result, part in
                let values = indices.filter(part.parameters.indices.contains).map { ($0, part.parameters[$0]) }
                result[SequenceTarget(slot: slot, area: editor.target.area, moduleID: part.id)] = Dictionary(uniqueKeysWithValues: values)
            }
        }
        let chained = context.sequencers.filter { isFree($0) && ($0.parts.count > 1 || context.faultyChain(of: $0) != nil) }
        /// The steps of the variation playing now, all of them.
        func copied(_ editor: SequenceEditing) -> SequenceCreator.Changes {
            let whole = editor.whole
            var keys = Set(whole.keys(ofRow: 0) + whole.keys(ofRow: 1))
            if let length = whole.lengthKey { keys.insert(length) }
            return run(whole).merging(whole.split(whole.currentValues(of: keys))) { $0.merging($1) { $1 } }
        }
        for (variation, section) in sections.enumerated() {
            if !keepsSounds, variation != active { patch.copyVariation(from: active, to: variation) }
            let score = loop.score(of: section, for: roles)
            for editor in chained {
                write(run(editor), variation)
            }
            for row in playing {
                guard let role = row.role else { continue }
                let editor = row.lane.editor, lane = context.touch(of: editor)?.lane.flatMap { isFree($0) ? $0 : nil }
                write(copied(editor), variation)
                if let lane { write(copied(lane), variation) }
                if !score.result.isSame(as: main, in: role) {
                    // A difference from the steps just copied.
                    write(editor.split(changes(editor, role: role, score.result)), variation)
                    if lane != nil { write(split(touchChanges(editor, role: role, score.result)), variation) }
                }
                if score.rests.contains(role) {
                    write(silence(editor), variation)
                    if let lane { write(silence(lane), variation) }
                }
            }
            write(creator.chordSound(memory.chordStyle(of: slot, in: state)), variation)
            // Other note rows stand on the same chords everywhere, held to the same scale.
            for editor in context.noteSequencers where !playing.contains(where: { $0.lane.editor.target == editor.target }) && isFree(editor) {
                write(copied(editor), variation)
            }
            for (target, indices) in context.quantizerKeys {
                guard let module = source.modules(in: target.area).first(where: { $0.id == target.moduleID }) else { continue }
                write([target: Dictionary(uniqueKeysWithValues: indices.map { ($0, module.parameters[$0]) })], variation)
            }
        }

        state.undoManager.beginUndoGrouping()
        state.replaceVariations(Array(sections.indices), with: patch, slot: slot, actionName: "Make a Song")
        let style = memory.chordStyle(of: slot, in: state)
        for (variation, section) in sections.enumerated() {
            memory.setChords(chords, slot: slot, variation: variation, in: state)
            memory.setChordStyle(style, slot: slot, variation: variation, in: state)
            settings.keptLoops[key(variation: variation)] = loop.score(of: section, for: roles).loop
        }
        memory.setSong(Song(slot: slot, rows: rows.map { RowKey($0.lane) }), in: state)
        state.selectVariation(0, slot: slot)
        state.undoManager.setActionName("Make a Song")
        state.undoManager.endUndoGrouping()
    }

    private func isFree(_ editor: SequenceEditing) -> Bool {
        !memory.held.contains(editor.target) && memory.silenced[editor.target] == nil
    }

    /// Every step off; the notes stay, so a sound that still rings keeps its pitch.
    private func silence(_ editor: SequenceEditing) -> SequenceCreator.Changes {
        editor.split(Dictionary(uniqueKeysWithValues: editor.keys(ofRow: editor.gateRow).map { ($0, 0) }))
    }

    private func split(_ changes: SequenceCreator.Changes) -> SequenceCreator.Changes {
        changes.reduce(into: [:]) { result, item in
            guard let editor = context.editor(for: item.key) else { return }
            result.merge(editor.split(item.value)) { $1 }
        }
    }

    func play(_ section: SequenceLoop.Section) {
        guard let variation = SequenceLoop.Section.allCases.firstIndex(of: section) else { return }
        memory.dropIdea(in: context.state)
        context.state.selectVariation(variation, slot: context.slot)
    }

    var section: SequenceLoop.Section? {
        let variation = context.state.slots[context.slot].activeVariation
        return hasSong && SequenceLoop.Section.allCases.indices.contains(variation) ? SequenceLoop.Section.allCases[variation] : nil
    }

    // MARK: Favourites

    /// The loop as a star keeps it: with its chords when they are not its own mood's.
    private func starred(_ take: SequenceLoopTake) -> SequenceLoop {
        fitted(withHeldParts(take))
    }

    func isFavourite(_ take: SequenceLoopTake) -> Bool {
        memory.shelf.favourite(like: starred(take)) != nil
    }

    func toggleFavourite(_ take: SequenceLoopTake) {
        memory.toggleFavourite(starred(take))
    }

    private func take(_ favourite: SequenceLoopFavourite) -> SequenceLoopTake {
        SequenceLoopTake(loop: favourite.loop, parts: available, bringsChords: favourite.loop.givenChords != nil)
    }

    func play(_ favourite: SequenceLoopFavourite) {
        show(take(favourite), picked: nil)
    }

    func isHeard(_ favourite: SequenceLoopFavourite) -> Bool {
        now.map { memory.shelf.favourite(like: starred($0))?.id == favourite.id } == true
    }

    func idea(_ favourite: SequenceLoopFavourite) -> SequenceCreator.Idea {
        let loop = favourite.loop
        return idea(withHeldParts(take(favourite)), id: 0,
                    detail: [loop[.drums].style?.rawValue, loop[.melody].mood.rawValue].compactMap { $0 }.joined(separator: " · "))
    }
}
