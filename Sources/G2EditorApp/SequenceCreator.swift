// SequenceCreator.swift
// What the Create side of the Sequence Editor makes: the twelve ideas, Euclidean rhythms, rhythms for all rows
// together, chords, curves and orbits. Everything is played as an idea first (`SequenceAudition`) and is worked out
// from the pattern as it was before, so Change % and the locks always mean the pattern Back returns to.
// → [[Docs/ui/sequence-editor-redesign]] "Skąd pomysły"

import G2Core
import G2EditorCore
import SwiftUI

/// What the button of an idea shows.
enum SequenceIdeaPicture {
    case pattern(SequenceEditing)
    case chords([Int])
    case loop(SequenceLoop.Rendered, [SequenceLoop.Part: Color])
}

@MainActor
struct SequenceCreator {
    /// By pattern (its first module); the inner keys are those of `SequenceEditing`.
    typealias Changes = [SequenceTarget: [Int: Int]]

    let context: SequenceSlotContext
    /// The row Create works on; `nil` = only chords are set.
    let lane: SequenceLane?
    /// The melody the chords are chosen for; it stays as it is. → `forChords`
    var leader: SequenceEditing?

    private var memory: SequenceEditorMemory {
        .shared
    }

    private var settings: SequenceCreateSettings {
        memory.create
    }

    private var state: PatchState {
        context.state
    }

    static func chordName(_ chord: SequenceChord, scale: MusicalScale? = nil) -> String {
        let memory = SequenceEditorMemory.shared
        return SequenceHarmony.chordName(chord, scale: scale ?? memory.scale, root: memory.root) { NoteName.pitchClass($0) }
    }

    /// The notes a chord is made of, the root first: "A C E".
    static func chordNotes(_ chord: SequenceChord) -> String {
        let memory = SequenceEditorMemory.shared
        return SequenceHarmony.pitchClasses(of: chord, scale: memory.scale, root: memory.root).map { NoteName.pitchClass($0) }.joined(separator: " ")
    }

    // MARK: Showing an idea

    /// Plays `changes` in place of the idea heard now. An idea that changes nothing is the old pattern.
    func show(_ changes: Changes, chords: [SequenceChord?]? = nil, scale: MusicalScale? = nil, picked: Int? = nil, fitted: SequenceFitted? = nil) {
        var real = changes.reduce(into: Changes()) { result, item in
            guard let editor = context.editor(for: item.key)?.original else { return }
            result.merge(editor.split(editor.linked(item.value))) { $1 }
        }
        // A loop brings the ties along; for any other idea those without a note go.
        for (target, values) in changes {
            guard let editor = context.editor(for: target)?.original else { continue }
            real.merge(editor.touchFollowing(values).filter { real[$0.key] == nil }) { old, _ in old }
        }
        // A KeyQuant on the way would bend the notes back to the old scale.
        if let scale { real.merge(context.quantizerChanges(to: scale.pitchClasses(root: memory.root))) { $1 } }
        settings.rests = nil
        settings.polishReport = nil
        play(real, chords: chords, scale: scale, picked: picked, fitted: fitted)
    }

    /// The same with the parameters of each module worked out already. `fitted` = how it was fitted to another melody.
    func play(_ real: Changes, chords: [SequenceChord?]?, scale: MusicalScale?, picked: Int?, fitted: SequenceFitted? = nil) {
        // The melody this one is fitted to cannot follow it at the same time: both would climb with every idea.
        let real = SequenceAutoFit.following(real, slot: context.slot, chords: chords, besides: fitted?.fit.leader, in: state)
        if real.isEmpty {
            memory.audition.back(in: state)
            memory.auditionedChords = nil
            memory.auditionedScale = nil
            if let chords { memory.setChords(chords, slot: context.slot, in: state) }
            if let scale { memory.setScale(scale, in: state) }
        } else {
            memory.audition.show(real, in: state)
            memory.auditionedChords = chords
            memory.auditionedScale = scale
            memory.redoIdeaWithChords(slot: context.slot, in: state)
        }
        memory.auditionedFit = real.isEmpty ? nil : fitted
        settings.picked = picked
    }

    // MARK: Twelve ideas

    struct Idea: Identifiable {
        var id: Int
        let label: String
        let picture: SequenceIdeaPicture
        let changes: Changes
        var chords: [SequenceChord?]?
        /// A second line under the label.
        var detail: String?
        /// How it was fitted to another melody.
        var fit: SequenceFit?
    }

    func show(_ idea: Idea) {
        let fitted = lane.flatMap { lane in idea.fit.map { SequenceFitted(target: lane.editor.target, fit: $0) } }
        show(idea.changes, chords: idea.chords, picked: idea.id, fitted: fitted)
    }

    var ideas: [Idea] {
        let different = SequenceIdeas.different { index -> Idea? in
            switch settings.mode {
            case .rhythm: rhythmIdea(index)
            case .notes: noteIdea(index)
            case .chords: chordIdea(index)
            case .loop, .motion: nil
            }
        } isIdea: { $0.chords != nil || !$0.changes.values.allSatisfy(\.isEmpty) } areSame: { $0.changes == $1.changes && $0.chords == $1.chords }
        return different.enumerated().map { place, idea in
            var idea = idea
            idea.id = place
            return idea
        }
    }

    private func idea(_ index: Int, label: String, editor: SequenceEditing, changes: [Int: Int]) -> Idea {
        Idea(id: index, label: label, picture: .pattern(editor.applying(changes)), changes: [editor.target: changes])
    }

    private func rhythmIdea(_ index: Int) -> Idea? {
        guard let editor = lane?.editor.original else { return nil }
        var generator = SequenceSeed(settings.seed, idea: index)
        let hits = editor.gates.prefix(editor.length).filter { $0 != 0 }.count
        let steps = SequenceIdeas.rhythm(current: editor.gates, length: editor.length, hits: hits, change: settings.change,
                                         idea: index, using: &generator)
        let changes = editor.changes(row: editor.gateRow, steps)
        let played = SequencePattern.respectingLocks(steps, old: editor.gates, locked: editor.locks)
            .prefix(editor.length).filter { $0 != 0 }.count
        return idea(index, label: played == 1 ? "1 step plays" : "\(played) steps play", editor: editor, changes: changes)
    }

    /// Where the melodies start: the key note at or under the lowest note of the pattern, so ideas made from ideas
    /// do not drift.
    private func base(of editor: SequenceEditing) -> Int {
        let low = editor.values.prefix(editor.length).min() ?? 57
        let base = low - ((low - memory.root) % 12 + 12) % 12
        return base < 0 ? base + 12 : base
    }

    private func material(base: Int, _ editor: SequenceEditing) -> SequenceIdeas.Material {
        .init(range: base ... min(127, base + settings.range), scale: memory.scale, root: memory.root,
              chords: memory.chords(of: context.slot, in: state), firstStep: editor.firstStep)
    }

    /// The drawn line, one value for every step. The first idea is the line itself, the others wander around it.
    private func shapeLine(idea: Int, count: Int) -> [Double] {
        var generator = SequenceSeed(settings.seed, idea: idea)
        let line = settings.shapeLine
        return (0 ..< count).map { (step: Int) -> Double in
            let point = (2 * step + 1) * line.count / (2 * max(1, count)), value = line[min(line.count - 1, point)]
            return idea == 0 ? value : value + Double.random(in: -0.22 ... 0.22, using: &generator)
        }
    }

    /// The line is being drawn: the first idea plays along.
    func showShape() {
        guard let idea = noteIdea(0) else { return }
        show(idea.changes, picked: 0)
    }

    private func noteIdea(_ index: Int) -> Idea? {
        guard let editor = lane?.editor.original, editor.layout.kind == .note else { return nil }
        if fitting.isOn { return companionIdea(index) }
        var generator = SequenceSeed(settings.seed, idea: index)
        let base = base(of: editor)
        var material = material(base: base, editor)
        if settings.noteStyle == .shape { material.line = shapeLine(idea: index, count: editor.length) }
        // The first set goes through the paces one by one, the later ones mix them.
        let paces = ArpeggioPace.allCases
        let own = settings.seed == 1 && index < SequenceIdeas.count ? [paces[index / 4 % paces.count]]
            : (0 ..< SequenceHarmony.chordCount).map { _ in paces.randomElement(using: &generator) ?? .plain }
        let notes = settings.noteStyle == .arpeggio
            ? SequenceIdeas.arpeggio(current: editor.values, length: editor.length, material: material,
                                     chord: arpeggioChord(base: base, editor: editor), direction: settings.arpDirection,
                                     octaves: settings.arpOctaves, start: index + settings.seed - 1,
                                     paces: own, using: &generator)
            : SequenceIdeas.notes(settings.noteStyle, current: editor.values, length: editor.length, material: material,
                                  change: settings.noteStyle == .shape ? 100 : settings.change, using: &generator)
        let changes = editor.changes(row: 0, notes)
        let played = zip(notes, editor.gates).prefix(editor.length).filter { $0.1 != 0 }.map(\.0)
        let label = "\(NoteName.name(played.min() ?? base)) – \(NoteName.name(played.max() ?? base))"
        return idea(index, label: label, editor: editor, changes: changes)
    }

    /// The notes of the chosen chord; `nil` = the chord above each step.
    private func arpeggioChord(base: Int, editor: SequenceEditing) -> [Int]? {
        switch settings.arpChord {
        case nil: nil
        case let .type(type): SequenceArpeggio.notes(of: type, root: base)
        case let .scaleDegree(degree, seventh):
            SequenceArpeggio.scaleChord(degree: min(degree, SequenceArpeggio.degreeCount(of: memory.scale) - 1), seventh: seventh,
                                        scale: memory.scale, root: memory.root, base: base)
        case .pattern: Array(editor.values.prefix(editor.length))
        }
    }

    private func chordIdea(_ index: Int) -> Idea? {
        guard !context.noteSequencers.isEmpty else { return nil }
        var generator = SequenceSeed(settings.seed, idea: index)
        let shown = SequenceHarmony.randomChords(journey: settings.journey, tension: settings.tension, scale: memory.scale,
                                                 count: chordSpan.count, using: &generator)
        let coloured = SequenceHarmony.coloured(shown, boldness: settings.boldness, strict: isStrict, scale: memory.scale, root: memory.root,
                                                using: &generator)
        let chords = chords(with: coloured)
        let names = chords[chordSpan].map { $0.map { Self.chordName($0) } ?? "–" }
        return Idea(id: index, label: names.joined(separator: " "), picture: .chords(chords[chordSpan].map { $0?.plainDegree(in: memory.scale) ?? 0 }),
                    changes: following(chords), chords: chords)
    }

    // MARK: Chords

    /// The chords above the steps shown: Create changes those and leaves the others.
    private var chordSpan: Range<Int> {
        lane?.editor.chordSpan.clamped(to: 0 ..< SequenceEditorMemory.noChords.count) ?? 0 ..< SequenceHarmony.chordCount
    }

    private func chords(with shown: [SequenceChord?]) -> [SequenceChord?] {
        var chords = memory.chords(of: context.slot, in: state)
        chords.replaceSubrange(chordSpan, with: shown)
        return keepingLocked(chords)
    }

    /// The chords under a padlock stay those of the pattern.
    private func keepingLocked(_ new: [SequenceChord?]) -> [SequenceChord?] {
        let old = memory.chords(of: context.slot, in: state), locks = memory.chordLocks(of: context.slot, in: state)
        return new.enumerated().map { locks.contains($0.offset) && old[$0.offset] != nil ? old[$0.offset] : $0.element }
    }

    /// The G2 bends every note to the scale (Keep in key), so chords from outside it make no sense.
    private var isStrict: Bool {
        context.keptNotes != nil
    }

    /// Note sequencers that start again while the longest one still plays under chords of its own, so they do not
    /// follow those.
    var shortUnderChords: [SequenceEditing] {
        let chords = memory.shownChords(of: context.slot, in: state)
        let longest = context.noteSequencers.map(\.steps).max() ?? 0
        // The other voices of the chords grow together with the first one.
        let others = Set(context.chordVoices.filter { $0.steps < longest }.dropFirst().map(\.target))
        return context.noteSequencers.filter { !others.contains($0.target) }.filter { editor in
            let own = max(1, editor.steps / SequenceHarmony.stepsPerChord), all = longest / SequenceHarmony.stepsPerChord
            return editor.steps < longest && (own ..< all).contains { chords.indices.contains($0) && chords[$0] != chords[$0 % own] }
        }
    }

    /// As many modules as the longest note sequencer has. One ⌘Z.
    func lengthen(_ editor: SequenceEditing) {
        lengthen(context.withTheirVoices([editor]), toParts: context.noteSequencers.map(\.parts.count).max() ?? 1)
    }

    /// Adds modules until every one of `editors` has `parts` of them. One ⌘Z.
    func lengthen(_ editors: [SequenceEditing], toParts parts: Int) {
        state.undoManager.beginUndoGrouping()
        defer {
            state.undoManager.setActionName("Make Longer")
            state.undoManager.endUndoGrouping()
        }
        for editor in editors {
            for _ in editor.parts.count ..< max(parts, editor.parts.count) {
                // Read again: the pattern has one part more than a moment ago.
                let now = SequenceSlotContext(state: state, slot: context.slot, current: nil).editor(for: editor.target)
                guard now?.addPart() == true else { return }
            }
        }
    }

    /// The notes of every note sequencer that is not on Hold, moved onto `chords`.
    private func following(_ chords: [SequenceChord?]) -> Changes {
        following(chords, from: memory.chords(of: context.slot, in: state), of: { $0.original })
    }

    /// `heard` = which notes to start from: those of the pattern, or of the idea being heard.
    func following(_ chords: [SequenceChord?], from old: [SequenceChord?], of heard: (SequenceEditing) -> SequenceEditing) -> Changes {
        let moved = context.lineSequencers.filter { !memory.held.contains($0.target) && $0.target != leader?.target }.reduce(
            into: voiceChanges(chords, scale: memory.scale, root: memory.root, of: heard)
        ) { result, item in
            let editor = heard(item)
            let played = editor.values.prefix(editor.length)
            let middle = ((played.min() ?? 60) + (played.max() ?? 60)) / 2
            let notes = SequenceHarmony.fitted(editor.values, to: chords, from: old, scale: memory.scale, root: memory.root,
                                               middle: middle)
            result[editor.target] = editor.changes(row: 0, notes)
        }
        return SequenceAutoFit.overChords(moved, chords: chords, in: context, of: heard)
    }

    /// What the voices of the chords (+ Chord sound) have to play over `chords`. Those on Hold stay, muted ones keep silent.
    func voiceChanges(_ chords: [SequenceChord?], scale: MusicalScale, root: Int,
                      of heard: (SequenceEditing) -> SequenceEditing) -> Changes
    {
        context.chordVoices.enumerated().reduce(into: [:]) { result, item in
            guard !memory.held.contains(item.element.target) else { return }
            let editor = heard(item.element)
            let lines = SequenceVoicing.lines(for: chords, steps: editor.steps, scale: scale, root: root,
                                              style: memory.chordStyle(of: context.slot, in: state))
            var changes = editor.changes(row: 0, lines.notes[item.offset])
            if memory.silenced[editor.target] == nil { changes.merge(editor.changes(row: 1, lines.gates.map { $0 ? 1 : 0 })) { $1 } }
            result[editor.target] = changes
        }
    }

    /// Reads the chords of every pattern back from their voices where the row above the steps says something else: in a
    /// patch opened from a file, or after another one in the same slot.
    func readChordsFromVoices() {
        let voices = context.chordVoices
        guard let first = voices.first, state.slots.indices.contains(context.slot) else { return }
        let modules = Dictionary(state.slots[context.slot].modules(in: first.target.area).map { ($0.id, $0) }) { $1 }
        for variation in 0 ..< G2Patch.initVariation {
            func row(_ number: Int, of voice: SequenceEditing) -> [Int] {
                voice.parts.flatMap { part in
                    voice.layout.indices(ofRow: number).map { index in
                        let values = modules[part.id]?.parameterVariations ?? []
                        return values.indices.contains(variation) && values[variation].indices.contains(index) ? values[variation][index] : 0
                    }
                }
            }
            let notes = voices.map { row(0, of: $0) }, gates = row(1, of: first).map { $0 != 0 }
            let old = memory.chords(of: context.slot, variation: variation, in: state)
            // Without a single step on they are muted, or have nothing to play in this pattern.
            guard gates.contains(true), Set(notes.map(\.count)).count == 1 else { continue }
            func lines(_ style: SequenceVoicing.Style) -> SequenceVoicing.Lines {
                SequenceVoicing.lines(for: old, steps: gates.count, scale: memory.scale, root: memory.root, style: style)
            }
            let seen = SequenceVoicing.Lines(notes: notes, gates: gates), known = lines(memory.chordStyle(of: context.slot, variation: variation, in: state))
            guard known != seen else { continue }
            let key = SequenceEditorMemory.ChordKey(slot: context.slot, variation: variation)
            if let read = SequenceVoicing.read(seen, scale: memory.scale, root: memory.root) {
                memory.chordStyles[key] = read.style
                // The same chords by the names they have here.
                if lines(read.style) != seen { memory.chords[key] = padded(read.chords, to: old.count) }
            } else if known.notes != notes {
                memory.chordStyles[key] = nil
                memory.chords[key] = padded(SequenceVoicing.chords(in: seen, scale: memory.scale, root: memory.root), to: old.count)
            }
        }
    }

    private func padded(_ chords: [SequenceChord?], to count: Int) -> [SequenceChord?] {
        chords.prefix(count) + Array(repeating: nil, count: max(0, count - chords.count))
    }

    // MARK: How the chords are played

    var chordStyle: SequenceVoicing.Style {
        memory.chordStyle(of: context.slot, in: state)
    }

    /// Why the way the chords are played cannot change now.
    var chordStyleRefusal: String? {
        let voices = context.chordVoices.map(\.target)
        if voices.contains(where: memory.held.contains) { return "A voice of the chords is on Hold" }
        return voices.contains { memory.silenced[$0] != nil } ? "The voices of the chords are muted" : nil
    }

    /// What makes the rhythm heard: the envelope of + Chord sound and how its sequencers open it. Nothing when the user
    /// has set the envelope another way.
    func chordSound(_ style: SequenceVoicing.Style) -> Changes {
        guard let first = context.chordVoices.first,
              let envelope = state.slots[context.slot].modules(in: first.target.area).first(where: { $0.label == SequenceVoicing.Sound.envelopeLabel }) else { return [:] }
        let names = ModuleDatabase.module(id: envelope.typeID)?.paramNames ?? []
        func indexed(_ sound: SequenceVoicing.Sound) -> [Int: Int] {
            Dictionary(uniqueKeysWithValues: sound.envelope.compactMap { name, value in names.firstIndex(of: name).map { ($0, value) } })
        }
        let isOurs = SequenceVoicing.Sound.all.contains { sound in
            !indexed(sound).isEmpty && indexed(sound).allSatisfy { envelope.parameters.indices.contains($0.key) && envelope.parameters[$0.key] == $0.value }
        }
        guard isOurs, let mode = ModuleDatabase.module(id: first.module.typeID)?.paramNames.firstIndex(of: "TG") else { return [:] }
        let sound = SequenceVoicing.Sound.of(style.rhythm)
        var changes = [SequenceTarget(slot: context.slot, area: first.target.area, moduleID: envelope.id): indexed(sound)]
        for part in context.chordVoices.flatMap(\.parts) {
            changes[SequenceTarget(slot: context.slot, area: first.target.area, moduleID: part.id)] = [mode: sound.isGate ? 1 : 0]
        }
        return changes
    }

    /// Written at once, not an idea; one that is being tried goes on in the new way.
    func setChordStyle(_ style: SequenceVoicing.Style) {
        guard chordStyleRefusal == nil, style != chordStyle else { return }
        let idea = memory.audition.shown, picked = settings.picked, isTrying = memory.audition.isActive
        let ideaChords = memory.auditionedChords, ideaScale = memory.auditionedScale, fitted = memory.auditionedFit
        if isTrying { memory.audition.back(in: state) }
        let scale = memory.patternScale, chords = memory.chords(of: context.slot, in: state)
        state.startNewUndoStep()
        state.beginParameterGesture()
        memory.setChordStyle(style, slot: context.slot, in: state)
        let creator = SequenceCreator(context: SequenceSlotContext(state: state, slot: context.slot, current: lane?.editor.target), lane: nil)
        if chords.contains(where: { $0 != nil }) {
            for (target, changes) in creator.voiceChanges(chords, scale: scale, root: memory.root, of: { $0 }) {
                if let editor = creator.context.editor(for: target) { state.setParameters(editor.split(changes)) }
            }
        }
        state.setParameters(creator.chordSound(style))
        state.endParameterGesture()
        guard isTrying else { return }
        // The voices play the chords of the idea, all else in it stays.
        let after = SequenceCreator(context: SequenceSlotContext(state: state, slot: context.slot, current: nil), lane: nil)
        let modules = Set(after.context.chordVoices.flatMap { voice in voice.parts.indices.map(voice.partTarget) })
        var real = idea.filter { !modules.contains($0.key) }
        for (target, changes) in after.voiceChanges(ideaChords ?? chords, scale: ideaScale ?? scale, root: memory.root, of: { $0 }) {
            if let editor = after.context.editor(for: target) { real.merge(editor.split(changes)) { $1 } }
        }
        state.startNewUndoStep()
        play(real, chords: ideaChords, scale: ideaScale, picked: picked, fitted: fitted)
    }

    /// The chords mean other notes in another key or scale, so their voices move.
    func revoice() {
        // Voices whose chords have no names here stay as they are.
        guard memory.chords(of: context.slot, in: state).contains(where: { $0 != nil }) else { return }
        let changes = voiceChanges(memory.chords(of: context.slot, in: state), scale: memory.scale, root: memory.root) { $0.original }
        state.setParameters(changes.reduce(into: Changes()) { result, item in
            if let editor = context.editor(for: item.key) { result.merge(editor.split(item.value)) { $1 } }
        })
    }

    /// Chords that suit what the other sequencers play, one for every four steps of the longest of them.
    func chordsUnderMelody() -> [SequenceChord?] {
        var chords = memory.chords(of: context.slot, in: state)
        let lines = context.lineSequencers.map(\.original)
        let steps = min(lines.map(\.total).max() ?? SequencerLayout.steps, chords.count * SequenceHarmony.stepsPerChord)
        let found = SequenceHarmony.chords(under: lines.map { editor in
            zip(editor.values, editor.gates).prefix(editor.length).map { $1 != 0 ? $0 : nil }
        }, steps: steps, scale: memory.scale, root: memory.root)
        chords.replaceSubrange(0 ..< found.count, with: found.map(Optional.some))
        return keepingLocked(chords)
    }

    /// Chords for the melody as it is: its notes stay.
    func showChordsUnderMelody() {
        let chords = chordsUnderMelody()
        settings.progression = nil
        show(voiceChanges(chords, scale: memory.scale, root: memory.root) { $0.original }, chords: chords)
    }

    /// The places above the longest pattern that lines play.
    private var chordPlaces: Int {
        let steps = context.lineSequencers.map(\.total).max() ?? SequencerLayout.steps
        return min(SequenceEditorMemory.noChords.count, max(1, steps / SequenceHarmony.stepsPerChord))
    }

    /// Whether there is a chord to go on from.
    var canContinueChords: Bool {
        chordPlaces > 1 && memory.chords(of: context.slot, in: state).prefix(chordPlaces).contains { $0 != nil }
    }

    /// The chords that are missing, made to suit those chosen; with none missing, all but the first anew. Every click is
    /// another try.
    func continueChords() {
        settings.seed += 1
        settings.progression = nil
        var chords = memory.chords(of: context.slot, in: state), random = SequenceSeed(settings.seed)
        let places = Array(chords.prefix(chordPlaces))
        let new = SequenceHarmony.continued(places, under: leaderLine, locked: memory.chordLocks(of: context.slot, in: state), boldness: settings.boldness,
                                            strict: isStrict, scale: memory.scale, root: memory.root, using: &random)
        chords.replaceSubrange(0 ..< new.count, with: new)
        show(following(chords), chords: chords)
    }

    func show(_ progression: SequenceHarmony.Progression) {
        settings.progression = progression.id
        // Spread over all the chords shown: twice as long over 32 steps.
        let degrees = progression.degrees(in: memory.scale), count = chordSpan.count
        let chords = chords(with: (0 ..< count).map { .degree(degrees[$0 * degrees.count / count]) })
        show(following(chords), chords: chords)
    }

    // MARK: Rows to try

    /// The chords heard now, above the steps shown.
    var heardRow: [SequenceChord?] {
        Array(memory.shownChords(of: context.slot, in: state)[chordSpan])
    }

    func show(_ row: SequenceChordShelf.Row) {
        settings.progression = nil
        let chords = chords(with: row.spread(over: chordSpan.count))
        show(following(chords), chords: chords)
    }

    // MARK: One place

    /// The chord that leads best from `chord` on to the next one of the row.
    func passingChord(from chord: SequenceChord, at position: Int, in chords: [SequenceChord?]) -> SequenceChord? {
        let count = max(chordPlaces, position + 1)
        let next = (1 ..< max(2, count)).lazy.compactMap { chords[(position + $0) % count] }.first
        return SequenceHarmony.passingChords(from: chord, to: next, boldness: settings.boldness, strict: isStrict, scale: memory.scale,
                                             root: memory.root).first
    }

    /// Splits a place into its chord and one that leads on to the next, or makes it whole again.
    func togglePassingChord(at position: Int) {
        let chords = memory.chords(of: context.slot, in: state)
        guard chords.indices.contains(position), let chord = chords[position] else { return }
        if chord.isPair {
            setChord(chord.first, at: position)
        } else if let passing = passingChord(from: chord, at: position, in: chords) {
            setChord(.joined(chord, passing), at: position)
            memory.chordHalf = 1
        }
    }

    /// A chord chosen above the steps: written at once, not an idea. `half` = only the first or the second of two there.
    func setChord(_ new: SequenceChord?, at position: Int, half: Int) {
        let chords = memory.chords(of: context.slot, in: state)
        guard chords.indices.contains(position) else { return }
        setChord(chords[position]?.replacing(half: half, with: new) ?? new, at: position)
    }

    func setChord(_ chord: SequenceChord?, at position: Int) {
        var chords = memory.chords(of: context.slot, in: state)
        guard chords.indices.contains(position), chords[position] != chord else { return }
        chords[position] = chord
        state.beginParameterGesture()
        for (target, changes) in following(chords) {
            context.editor(for: target)?.writeForChords(changes)
        }
        state.endParameterGesture()
        memory.setChords(chords, slot: context.slot, in: state)
    }

    // MARK: One rhythm

    /// What the steps heard now are. A remembered setting counts only while it still produces exactly these steps
    /// (Invert cannot be read back from the steps alone); otherwise the rhythm is recognised, or it is a free one.
    func rhythm(of lane: SequenceLane) -> (euclid: SequenceEditorMemory.Euclid, isEuclidean: Bool) {
        let gates = lane.editor.gates.prefix(lane.editor.length).map { $0 != 0 }
        if let remembered = memory.euclid[key(lane)], remembered.pattern(steps: gates.count) == gates { return (remembered, true) }
        if let found = EuclideanRhythm.recognize(gates) { return (.init(hits: found.hits, rotation: found.rotation), true) }
        return (.init(hits: gates.filter { $0 }.count), false)
    }

    private func key(_ lane: SequenceLane) -> SequenceEditorMemory.EuclidKey {
        .init(target: lane.editor.target, row: lane.editor.gateRow)
    }

    func show(_ new: SequenceEditorMemory.Euclid, steps: Int? = nil) {
        guard let lane else { return }
        let editor = lane.editor.original
        let steps = steps ?? lane.editor.length
        var euclid = new
        euclid.hits = min(euclid.hits, steps)
        euclid.rotation = min(euclid.rotation, max(0, steps - 1))
        memory.euclid[key(lane)] = euclid
        show([editor.target: changes(editor, pattern: euclid.pattern(steps: steps), length: steps)])
    }

    /// Why a rhythm of the world cannot go into this row; a SeqCtr always plays 16 steps.
    func canPlay(_ rhythm: WorldRhythm) -> Bool {
        lane.map { $0.editor.layout.lengthIndex != nil || rhythm.steps.count == SequencerLayout.steps } ?? false
    }

    func show(_ rhythm: WorldRhythm) {
        guard let editor = lane?.editor.original else { return }
        memory.worldCursor[editor.target] = rhythm.id
        show([editor.target: changes(editor, pattern: rhythm.steps, length: rhythm.steps.count)])
    }

    func showRhythmBank(_ index: Int) {
        guard let editor = lane?.editor.original else { return }
        memory.rhythmCursor[editor.target] = index
        show([editor.target: editor.changes(row: editor.gateRow, editor.filled(SequenceRhythmBank.flags(at: index)))])
    }

    /// Row 2 plays where Row 1 rests, now and after every later change of Row 1.
    func toggleRests() {
        guard let editor = lane?.editor else { return }
        if memory.linkedRests.contains(editor.target) {
            memory.linkedRests.remove(editor.target)
            return
        }
        editor.write(editor.restsOfFirstRow())
        memory.linkedRests.insert(editor.target)
    }

    /// Every step that plays gets a new note of the scale; rests keep theirs.
    func showFilledNotes() {
        guard let editor = lane?.editor.original, editor.layout.kind == .note else { return }
        settings.seed += 1
        var generator = SequenceSeed(settings.seed)
        let base = base(of: editor)
        let pool = memory.scale.notes(in: base ... min(127, base + settings.range), root: memory.root)
        let notes = editor.values.enumerated().map { step, value in
            step < editor.length && editor.gates[step] != 0 ? pool.randomElement(using: &generator) ?? value : value
        }
        show([editor.target: editor.changes(row: 0, notes)])
    }

    /// `pattern` as the on/off steps of a row. A single sequencer takes over its length; a chain keeps its own and
    /// plays the pattern over and over.
    private func changes(_ editor: SequenceEditing, pattern: [Bool], length: Int) -> [Int: Int] {
        guard !pattern.isEmpty else { return [:] }
        if editor.isChain { return editor.changes(row: editor.gateRow, editor.filled(pattern.map { $0 ? 1 : 0 })) }
        var changes = editor.changes(row: editor.gateRow, editor.columns.indices.map { $0 < pattern.count && pattern[$0] ? 1 : 0 })
        if let key = editor.lengthKey, length != editor.length { changes[key] = length - 1 }
        return changes
    }

    // MARK: All rhythms together

    /// The rows on the clock of the sequencer being edited whose steps are heard. Those on Hold are left out of the
    /// changes, but they count when the rhythms meet.
    var togetherLanes: [SequenceLane] {
        guard let lane else { return [] }
        let target = lane.editor.target
        let group = Set(context.clockGroup(of: target))
        return context.sequencers
            .filter { $0.target.area == target.area && group.contains($0.module.id) && context.stepsAreHeard($0) }
            .flatMap { context.lanes(of: $0) }
    }

    private var freeLanes: [SequenceLane] {
        togetherLanes.filter { !memory.held.contains($0.editor.target) }
    }

    /// Sets of lengths, longest first. Coprime lengths take long to come round, ratios soon, phasing drifts slowly
    /// apart, halves nest inside each other.
    static let lengthSets: [(name: String, lengths: [Int])] = [
        ("All 16", [16]),
        ("Coprime (16, 15, 13, 11…)", [16, 15, 13, 11, 7, 5, 3]),
        ("Ratio 4:3:2 (16, 12, 8, 4…)", [16, 12, 8, 4, 2]),
        ("Phasing (16, 15, 14, 13…)", [16, 15, 14, 13, 12, 11, 10]),
        ("Halves (16, 8, 4, 2)", [16, 8, 4, 2]),
    ] + [32, 48, 60, 96, 120].map { target in
        ("Repeat after \(target) steps", (2 ... 16).filter { target % $0 == 0 }.reversed())
    }

    /// The length each sequencer gets from the chosen set; its own one without a set.
    private func lengths(of lanes: [SequenceLane]) -> [SequenceTarget: Int] {
        let set = Self.lengthSets.first { $0.name == settings.lengths }?.lengths
        var result: [SequenceTarget: Int] = [:]
        var position = 0
        for lane in lanes where result[lane.editor.target] == nil {
            let editor = lane.editor.original
            // Only the last module of a chain could change, so a chain keeps its length.
            if let set, editor.layout.lengthIndex != nil, !editor.isChain {
                result[editor.target] = set[min(position, set.count - 1)]
                position += 1
            } else {
                result[editor.target] = editor.length
            }
        }
        return result
    }

    /// `patterns[i]` goes into `lanes[i]`, with the lengths, as one idea.
    private func showTogether(_ lanes: [SequenceLane], lengths: [SequenceTarget: Int], patterns: [[Bool]]) {
        var all: Changes = [:]
        for (lane, pattern) in zip(lanes, patterns) {
            let editor = lane.editor.original
            let changes = changes(editor, pattern: pattern, length: lengths[editor.target] ?? editor.length)
            all[editor.target, default: [:]].merge(changes) { $1 }
        }
        show(all)
    }

    /// New lengths; every row keeps about the same share of hits.
    func showLengths(_ name: String) {
        settings.lengths = name
        let lanes = freeLanes
        let lengths = lengths(of: lanes)
        showTogether(lanes, lengths: lengths, patterns: lanes.map { lane in
            let editor = lane.editor.original
            let old = editor.length, new = lengths[editor.target] ?? old
            let gates = editor.gates.prefix(old).map { $0 != 0 }
            guard new != old else { return gates }
            let hits = gates.filter { $0 }.count
            let scaled = Int((Double(hits * new) / Double(max(1, old))).rounded())
            return EuclideanRhythm.pattern(hits: min(new, max(hits > 0 ? 1 : 0, scaled)), steps: new)
        })
    }

    /// One rhythm for all rows, each keeping its length.
    func showShared() {
        let lanes = freeLanes
        guard !lanes.isEmpty else { return }
        let lengths = lengths(of: lanes)
        let steps = lanes.map { lengths[$0.editor.target] ?? SequencerLayout.steps }
        let longest = steps.max() ?? SequencerLayout.steps
        let hits = settings.sharedHits, offset = settings.sharedOffset
        let patterns: [[Bool]]
        switch settings.shared {
        case .same, .canon:
            patterns = steps.enumerated().map { index, count in
                let rotation = settings.shared == .canon ? offset * index % count : 0
                memory.euclid[key(lanes[index])] = .init(hits: min(hits, count), rotation: rotation)
                return EuclideanRhythm.pattern(hits: min(hits, count), steps: count, rotation: rotation)
            }
        case .spread:
            let base = EuclideanRhythm.pattern(hits: min(hits, longest), steps: longest, rotation: offset % longest)
            let played = base.indices.filter { base[$0] }
            patterns = steps.enumerated().map { index, count in
                (0 ..< count).map { step in played.firstIndex(of: step).map { $0 % lanes.count == index } ?? false }
            }
        case .interlock:
            let dealt = EuclidGroup.interlock(hits: min(hits, longest), steps: longest, rotation: offset % longest, lanes: lanes.count)
            patterns = steps.enumerated().map { Array(dealt[$0].prefix($1)) }
        }
        showTogether(lanes, lengths: lengths, patterns: patterns)
    }

    /// The parts of a kit go to the rows in the order of the list, each with the steps of its part. Both rows of a
    /// SeqEvent share one Length, so its second row follows the first.
    func show(_ kit: EuclidKit) {
        settings.kit = kit.name
        settings.lengths = nil
        let lanes = Array(freeLanes.prefix(kit.parts.count))
        var lengths: [SequenceTarget: Int] = [:]
        let patterns = zip(lanes, kit.parts).map { lane, part -> [Bool] in
            let target = lane.editor.target
            let steps = lengths[target] ?? (lane.editor.layout.lengthIndex == nil || lane.editor.isChain ? SequencerLayout.steps : part.steps)
            lengths[target] = steps
            memory.euclid[key(lane)] = part.places == nil ? .init(hits: min(part.hits, steps), rotation: part.rotation % steps) : nil
            return part.pattern(steps: steps)
        }
        showTogether(lanes, lengths: lengths, patterns: patterns)
    }

    func showRandomTogether() {
        settings.seed += 1
        let lanes = freeLanes
        let lengths = lengths(of: lanes)
        var generator = SequenceSeed(settings.seed)
        showTogether(lanes, lengths: lengths, patterns: EuclidGroup.randomLanes(
            steps: lanes.map { lengths[$0.editor.target] ?? SequencerLayout.steps }, using: &generator
        ))
    }

    /// The longest row of all: how many hits a shared rhythm can have.
    var longest: Int {
        togetherLanes.map(\.editor.length).max() ?? SequencerLayout.steps
    }

    /// How many rows hit on each step until all of them start over (32 steps at most, or the longest row), and after how many steps
    /// the whole rhythm repeats.
    var meeting: (counts: [Int], repeats: Int) {
        let rows = togetherLanes.map { lane in lane.editor.gates.prefix(lane.editor.length).map { $0 != 0 } }
        func divisor(_ a: Int, _ b: Int) -> Int {
            b == 0 ? a : divisor(b, a % b)
        }
        let repeats = rows.map(\.count).filter { $0 > 0 }.reduce(1) { $0 / divisor($0, $1) * $1 }
        return (EuclidGroup.meetingCounts(lanes: rows, span: EuclidGroup.span(ofLengths: rows.map(\.count))), repeats)
    }

    // MARK: Motion

    private func isValue(_ editor: SequenceEditing) -> Bool {
        editor.layout.kind == .value || editor.layout.kind == .controlled
    }

    /// Left–right and up–down of the orbit: the sequencer being edited and the next value sequencer.
    var orbitPair: (x: SequenceEditing, y: SequenceEditing?)? {
        guard let lane, isValue(lane.editor) else { return nil }
        let others = context.valueSequencers.filter { $0.target != lane.editor.target }.map { $0.showing(lane.editor.scope) }
        return (lane.editor, others.first { $0.target == settings.orbitY } ?? others.first)
    }

    /// The orbit over `steps` steps; those of the sequencer being edited unless given.
    func orbit(steps: Int? = nil) -> (x: [Int], y: [Int]) {
        SequenceIdeas.orbit(width: settings.orbitWidth, height: settings.orbitHeight, turns: settings.orbitTurns,
                            start: settings.orbitStart, count: steps ?? lane?.editor.steps ?? SequencerLayout.steps)
    }

    func showOrbit() {
        guard let pair = orbitPair else { return }
        var all: Changes = [:]
        let editor = pair.x.original
        if !memory.held.contains(editor.target) {
            all[editor.target] = editor.changes(row: 0, orbit(steps: editor.steps).x)
        }
        if let editor = pair.y?.original, !memory.held.contains(editor.target) {
            all[editor.target] = editor.changes(row: 0, orbit(steps: editor.steps).y)
        }
        show(all)
    }

    func showCurve() {
        guard let editor = lane?.editor.original, isValue(editor) else { return }
        var generator = SequenceSeed(settings.seed)
        let values = settings.curveShape.values(count: editor.steps, length: editor.length, cycles: settings.curveCycles, phase: settings.curvePhase,
                                                low: settings.curveLow, high: settings.curveHigh, using: &generator)
        show([editor.target: editor.changes(row: 0, values)])
    }

    /// Nudges the values of the steps that play; another click, another nudge of the same old values.
    func showHumanized() {
        guard let editor = lane?.editor.original, isValue(editor) else { return }
        settings.seed += 1
        var generator = SequenceSeed(settings.seed)
        let values = SequenceHumanize.jittered(editor.values, playing: editor.gates.map { $0 != 0 }, length: editor.length,
                                               amount: settings.humanize, using: &generator)
        show([editor.target: editor.changes(row: 0, values)])
    }

    /// The bars of an accent lane: every n-th hit of its sequencer loud, the rest soft.
    func showAccent() {
        guard let lane, let pair = context.accentPair(lane.editor) else { return }
        let source = pair.source, accent = pair.accent.original
        let rows = (source.layout.kind == .event ? [0, 1] : [1]).map { source.row($0) }
        var hit = 0
        let bars = (0 ..< accent.steps).map { step -> Int in
            guard step < source.length, rows.contains(where: { $0[step] != 0 }) else { return Self.softAccent }
            hit += 1
            return (hit - 1) % settings.accentEvery == 0 ? 127 : Self.softAccent
        }
        show([accent.target: accent.changes(row: 0, bars)])
    }

    private static let softAccent = 70
}
