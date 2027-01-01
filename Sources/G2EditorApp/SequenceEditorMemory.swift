// SequenceEditorMemory.swift
// What the Sequence Editor remembers besides the patch: locks, Euclid settings, the scale, the clipboard, the idea
// being tried, and Mute / Solo of the lanes.
// → [[Docs/ui/sequence-editor-redesign]]

import G2Core
import G2EditorCore
import SwiftUI

typealias SequenceTarget = PanelController.SequenceEditorTarget

// MARK: - Window-side memory

/// What the window remembers while the app runs: locked steps and Euclid settings per
/// sequencer, the scale and the pattern clipboard. Not stored in the patch yet (the
/// patch-note line `#g2seq:` is a later step); root, scale and Snap drawing are kept between starts.
@MainActor
@Observable
final class SequenceEditorMemory {
    static let shared = SequenceEditorMemory()

    /// One more Euclid generator added to the first (Euclid tab, layers).
    struct EuclidLayer: Equatable {
        var hits = 3
        var rotation = 0
    }

    struct Euclid: Equatable {
        var hits = 4
        var rotation = 0
        var invert = false
        /// Further generators (up to three): the rhythm is the sum of all of them, then Invert.
        var extra: [EuclidLayer] = []

        static let maxExtra = 3

        /// The steps this setting plays, for `steps` steps.
        func pattern(steps: Int) -> [Bool] {
            var sum = EuclideanRhythm.pattern(hits: hits, steps: steps, rotation: rotation)
            for layer in extra {
                let more = EuclideanRhythm.pattern(hits: min(layer.hits, steps), steps: steps,
                                                   rotation: min(layer.rotation, max(0, steps - 1)))
                sum = zip(sum, more).map { $0 || $1 }
            }
            return sum.map { $0 != invert }
        }
    }

    struct EuclidKey: Hashable {
        let target: SequenceTarget
        let row: Int
    }

    var locks: [SequenceTarget: Set<Int>] = [:]
    /// SeqEvent modules whose Row 2 follows Row 1 (plays where Row 1 rests); window only.
    var linkedRests: Set<SequenceTarget> = []
    /// How the melodies fitted to another one were made, and which of them are made again when that one changes; window only.
    var fits: [FitKey: SequenceFit] = [:]
    var autoFits: Set<FitKey> = []
    /// A drawing stroke under way, and whether it changed a step yet.
    enum Stroke { case still, changed }
    @ObservationIgnored var stroke: Stroke?
    /// What the leader played when the melody was made last.
    @ObservationIgnored var fitHeard: [FitKey: [Int?]] = [:]
    /// The modules the last change took along.
    @ObservationIgnored var fitted: Set<SequenceTarget> = []
    /// Hold: Create leaves these sequencers alone; window only.
    var held: Set<SequenceTarget> = []
    /// The row of a SeqEvent the tools and Create work on (0 or 1).
    var eventRow: [SequenceTarget: Int] = [:]
    /// Which part of a chain is shown and edited, or the whole pattern.
    var scope = SequenceEditing.Scope.part(0)
    /// The part shown changes with the step that plays; an edit switches it off.
    var follows = true
    /// The centre shows every sequencer at once; the tools then work on the ticked rows.
    var showsAll = false
    var ticked: Set<SequenceLaneID> = []

    /// The idea being heard, and the chords that come with it.
    @ObservationIgnored let audition = SequenceAudition()
    var auditionedChords: [SequenceChord?]?
    /// A loop comes with the scale of its mood.
    var auditionedScale: MusicalScale?
    /// How the idea being heard was fitted to another melody, and for which sequencer.
    var auditionedFit: SequenceFitted?
    let create = SequenceCreateSettings()
    /// The chords above the steps, four to every 16 steps, per slot and variation (a pattern is a variation).
    /// `nil` = no chord there.
    var chords: [ChordKey: [SequenceChord?]] = [:]
    /// How the voices of the chords play them; without an entry they hold them.
    var chordStyles: [ChordKey: SequenceVoicing.Style] = [:]
    /// Places in the chord row nothing but the user's own click changes (window only).
    var chordLocks: [ChordKey: Set<Int>] = [:]

    struct ChordKey: Hashable {
        let slot: Int
        let variation: Int
    }

    var euclid: [EuclidKey: Euclid] = [:]
    private static let rootKey = "sequenceEditor.root"
    private static let scaleKey = "sequenceEditor.scale"
    private static let snapKey = "sequenceEditor.snapDrawing"
    private static let hintsKey = "sequenceEditor.chordHints"
    private static let favouritesKey = "sequenceEditor.favouriteScales"

    var root = (UserDefaults.standard.object(forKey: rootKey) as? Int).flatMap { (0 ..< 12).contains($0) ? $0 : nil } ?? 9 { // A
        didSet { UserDefaults.standard.set(root, forKey: Self.rootKey) }
    }

    /// The scale of the idea being heard, or the one the pattern has.
    var scale: MusicalScale {
        get { (audition.isActive ? auditionedScale : nil) ?? patternScale }
        set { patternScale = newValue }
    }

    private(set) var patternScale = UserDefaults.standard.string(forKey: scaleKey).flatMap(MusicalScale.init) ?? .chromatic {
        didSet { UserDefaults.standard.set(patternScale.rawValue, forKey: Self.scaleKey) }
    }

    var snapDrawing = UserDefaults.standard.object(forKey: snapKey) as? Bool ?? true {
        didSet { UserDefaults.standard.set(snapDrawing, forKey: Self.snapKey) }
    }

    /// The list of chords says which go well there, and plays the one under the pointer. Off until asked for.
    var chordHints = UserDefaults.standard.bool(forKey: hintsKey) {
        didSet { UserDefaults.standard.set(chordHints, forKey: Self.hintsKey) }
    }

    /// Scales marked with a star in the scale list.
    var favouriteScales = Set((UserDefaults.standard.stringArray(forKey: favouritesKey) ?? []).compactMap(MusicalScale.init)) {
        didSet { UserDefaults.standard.set(favouriteScales.map(\.rawValue).sorted(), forKey: Self.favouritesKey) }
    }

    /// A copied row: its values (nothing on a SeqEvent) and its on/off steps.
    struct Clip {
        let kind: SequencerLayout.Kind
        let values: [Int]
        let gates: [Int]
    }

    var clipboard: Clip?
    var lowNote: [SequenceTarget: Int] = [:]
    /// The G2 connection the playhead reads the playing step from; set by the panel.
    @ObservationIgnored weak var device: DeviceConnection?
    /// Piano roll zoom: rows shown (12, 24 or 36), or 0 = fit the played notes.
    var noteZoom = 24
    /// The user's own patterns (Presets ▸ My patterns), read from the settings folder at start.
    var library = SequenceUserLibrary.load()

    /// Writes the library file; a failed write only means the patterns last until the app quits.
    func saveLibrary() {
        try? library.write()
    }

    /// The loops marked with a star.
    var shelf = SequenceLoopShelf.load() ?? SequenceLoopShelf()

    func toggleFavourite(_ loop: SequenceLoop) {
        if SequenceLoopShelf.load() == nil, let url = SequenceLoopShelf.defaultURL { Self.putAsideDamaged(url) }
        shelf.toggle(loop)
        try? shelf.write()
    }

    /// Rows of chords put aside, and those kept for all patches.
    private(set) var chordShelf = SequenceChordShelf.load() ?? SequenceChordShelf()

    func changeChordShelf(_ change: (inout SequenceChordShelf) -> Void) {
        let old = chordShelf.kept
        change(&chordShelf)
        guard chordShelf.kept != old else { return }
        if SequenceChordShelf.load() == nil, let url = SequenceChordShelf.defaultURL { Self.putAsideDamaged(url) }
        try? chordShelf.write()
    }

    /// A file that cannot be read is put aside, not written over.
    private static func putAsideDamaged(_ url: URL) {
        try? FileManager.default.moveItem(at: url, to: url.deletingPathExtension().appendingPathExtension("damaged-\(Int(Date().timeIntervalSince1970)).json"))
    }

    /// The preset last stepped to with the arrows beside Presets, per sequencer (window only).
    var presetCursor: [SequenceTarget: Int] = [:]
    /// The Rhythm bank pattern last stepped to with its arrows, per sequencer (window only).
    var rhythmCursor: [SequenceTarget: Int] = [:]
    /// The same for World rhythms, by name.
    var worldCursor: [SequenceTarget: WorldRhythm.ID] = [:]

    /// Mute / Solo of lanes (window only). A muted lane has its gate rows cleared in the patch;
    /// what they held is kept here in `silenced` and put back on unmute.
    var muted: Set<SequenceTarget> = []
    var soloed: Set<SequenceTarget> = []
    var silenced: [SequenceTarget: [Int: Int]] = [:]
    /// The place in the chord row the hints are for (window only).
    var chordPlace = 0
    /// Which of the two chords, where a place holds two.
    var chordHalf = 0
    /// Prob % row: taller faders (window only).
    var probTall = false
    /// Step under the pointer in the step grids, for the line under them; nil when the pointer is elsewhere.
    var hoverStep: Int?

    // MARK: Ideas

    func chords(of slot: Int, variation: Int? = nil, in state: PatchState) -> [SequenceChord?] {
        guard state.slots.indices.contains(slot) else { return Self.noChords }
        return chords[.init(slot: slot, variation: variation ?? state.slots[slot].activeVariation)] ?? Self.noChords
    }

    /// The chords as shown: those of the idea being heard, or the ones the pattern has.
    func shownChords(of slot: Int, in state: PatchState) -> [SequenceChord?] {
        (audition.isActive ? auditionedChords : nil) ?? chords(of: slot, in: state)
    }

    /// The chords of a pattern (the one playing, unless given). ⌘Z takes them back together with the notes.
    func setChords(_ new: [SequenceChord?], slot: Int, variation: Int? = nil, in state: PatchState) {
        guard state.slots.indices.contains(slot) else { return }
        let variation = variation ?? state.slots[slot].activeVariation
        let old = chords[.init(slot: slot, variation: variation)] ?? Self.noChords
        guard old != new else { return }
        chords[.init(slot: slot, variation: variation)] = new
        state.undoManager.registerUndo(withTarget: self) { memory in
            MainActor.assumeIsolated { memory.setChords(old, slot: slot, variation: variation, in: state) }
        }
    }

    private func chordKey(_ slot: Int, _ variation: Int?, in state: PatchState) -> ChordKey {
        .init(slot: slot, variation: variation ?? (state.slots.indices.contains(slot) ? state.slots[slot].activeVariation : 0))
    }

    func chordStyle(of slot: Int, variation: Int? = nil, in state: PatchState) -> SequenceVoicing.Style {
        chordStyles[chordKey(slot, variation, in: state)] ?? .standard
    }

    /// ⌘Z takes it back together with the steps of the voices.
    func setChordStyle(_ new: SequenceVoicing.Style, slot: Int, variation: Int? = nil, in state: PatchState) {
        let key = chordKey(slot, variation, in: state), old = chordStyles[key] ?? .standard
        guard old != new else { return }
        chordStyles[key] = new
        state.undoManager.registerUndo(withTarget: self) { memory in
            MainActor.assumeIsolated { memory.setChordStyle(old, slot: slot, variation: key.variation, in: state) }
        }
    }

    func chordLocks(of slot: Int, in state: PatchState) -> Set<Int> {
        chordLocks[chordKey(slot, nil, in: state)] ?? []
    }

    func toggleChordLock(_ place: Int, slot: Int, in state: PatchState) {
        chordLocks[chordKey(slot, nil, in: state), default: []].formSymmetricDifference([place])
    }

    /// Another scale for the pattern. ⌘Z takes it back together with the notes.
    func setScale(_ new: MusicalScale, in state: PatchState) {
        let old = patternScale
        guard old != new else { return }
        patternScale = new
        state.undoManager.registerUndo(withTarget: self) { memory in
            MainActor.assumeIsolated { memory.setScale(old, in: state) }
        }
    }

    /// The song of the slot, taken back together with its steps.
    func setSong(_ new: SequenceLoopMaker.Song?, in state: PatchState) {
        let old = create.song
        guard old != new else { return }
        create.song = new
        state.undoManager.registerUndo(withTarget: self) { memory in
            MainActor.assumeIsolated { memory.setSong(old, in: state) }
        }
    }

    /// Room for the longest chain.
    static let noChords: [SequenceChord?] = Array(repeating: nil, count: SequenceHarmony.mostChords)

    /// The part after `part` got a copy of its notes, so it gets its chords too — unless another sequencer has
    /// chords there already.
    func repeatChords(ofPart part: Int, slot: Int, in state: PatchState) {
        let count = SequenceHarmony.chordCount
        let old = part * count ..< (part + 1) * count, new = (part + 1) * count ..< (part + 2) * count
        for (key, chords) in chords where key.slot == slot {
            guard chords.indices.contains(new.upperBound - 1), chords[new].allSatisfy({ $0 == nil }) else { continue }
            var next = chords
            next.replaceSubrange(new, with: chords[old])
            setChords(next, slot: slot, variation: key.variation, in: state)
        }
    }

    /// A part was taken out: the chords after it move up.
    func removeChords(ofPart part: Int, slot: Int, in state: PatchState) {
        let count = SequenceHarmony.chordCount, gone = part * count ..< (part + 1) * count
        for (key, chords) in chords where key.slot == slot && chords.indices.contains(gone.upperBound - 1) {
            var next = chords
            next.removeSubrange(gone)
            setChords(next + Array(repeating: nil, count: count), slot: slot, variation: key.variation, in: state)
        }
    }

    /// What is remembered of each module, taken back together with its steps.
    func setPartMemory(silenced newSilenced: [SequenceTarget: [Int: Int]], locks newLocks: [SequenceTarget: Set<Int>], in state: PatchState) {
        let old = (silenced, locks)
        guard old != (newSilenced, newLocks) else { return }
        (silenced, locks) = (newSilenced, newLocks)
        state.undoManager.registerUndo(withTarget: self) { memory in
            MainActor.assumeIsolated { memory.setPartMemory(silenced: old.0, locks: old.1, in: state) }
        }
    }

    /// Mute, Solo and the locks with the steps they hold: what ⌘Z has to bring back together with the patch.
    struct Heard {
        fileprivate let muted: Set<SequenceTarget>, soloed: Set<SequenceTarget>
        fileprivate let silenced: [SequenceTarget: [Int: Int]], locks: [SequenceTarget: Set<Int>]
    }

    var heard: Heard {
        Heard(muted: muted, soloed: soloed, silenced: silenced, locks: locks)
    }

    func restoreOnUndo(_ old: Heard, in state: PatchState) {
        state.undoManager.registerUndo(withTarget: self) { memory in
            MainActor.assumeIsolated {
                let now = memory.heard
                (memory.muted, memory.soloed, memory.silenced, memory.locks) = (old.muted, old.soloed, old.silenced, old.locks)
                memory.restoreOnUndo(now, in: state)
            }
        }
    }

    /// What is heard now becomes the pattern. `variation` is the one the idea was tried in, when it is no longer
    /// the active one.
    func keepIdea(slot: Int, variation: Int? = nil, in state: PatchState) {
        guard audition.isActive, state.slots.indices.contains(slot) else { return }
        let key = ChordKey(slot: slot, variation: variation ?? state.slots[slot].activeVariation)
        if let loop = create.loopNow?.loop, let key = create.loopNowKey { create.keptLoops[key] = loop }
        let oldChords = chords[key] ?? Self.noChords, oldScale = patternScale
        let oldFits = (fits, autoFits), newFits = fitsAfterKeeping(slot: slot, variation: key.variation, in: state)
        (fits, autoFits) = newFits
        if let auditionedChords { chords[key] = auditionedChords }
        if let auditionedScale { patternScale = auditionedScale }
        // The chords and the scale belong to the undo entry of the idea, not to one of their own.
        let undone: () -> Void = { [weak self, auditionedChords, auditionedScale] in
            MainActor.assumeIsolated {
                if auditionedChords != nil { self?.setChords(oldChords, slot: key.slot, variation: key.variation, in: state) }
                if auditionedScale != nil { self?.setScale(oldScale, in: state) }
                self?.setFits(oldFits.0, auto: oldFits.1, in: state)
            }
        }
        audition.keep(in: state, undone: undone)
        forgetIdea()
    }

    /// An idea undone while it was only being tried comes back with Redo: its chords and its scale come with the notes.
    func redoIdeaWithChords(slot: Int, in state: PatchState) {
        guard state.slots.indices.contains(slot) else { return }
        let variation = state.slots[slot].activeVariation
        audition.onUndo { [weak self, auditionedChords, auditionedScale] in
            MainActor.assumeIsolated {
                guard let self else { return }
                // They were never those of the pattern, so nothing changes now: this is for Redo.
                if auditionedChords != nil || auditionedScale != nil {
                    state.undoManager.registerUndo(withTarget: self) { memory in
                        MainActor.assumeIsolated {
                            if let auditionedChords { memory.setChords(auditionedChords, slot: slot, variation: variation, in: state) }
                            if let auditionedScale { memory.setScale(auditionedScale, in: state) }
                        }
                    }
                }
                self.auditionedChords = nil
                self.auditionedScale = nil
            }
        }
    }

    /// The pattern from before the ideas comes back.
    func dropIdea(in state: PatchState) {
        audition.back(in: state)
        forgetIdea()
    }

    private func forgetIdea() {
        auditionedChords = nil
        auditionedScale = nil
        auditionedFit = nil
        fitted = []
        create.loopNow = nil
        create.picked = nil
        create.rests = nil
        create.polishReport = nil
        create.lengths = nil
        create.kit = nil
    }
}

/// Mute / Solo for the lanes of one clock group: a lane that must be silent has its gate rows
/// (both rows on SeqEvent, the trigger / on row elsewhere) cleared, the old steps are remembered
/// and written back when it may play again. One toggle = one ⌘Z. The values of the lane stay.
@MainActor
enum SequenceMixer {
    static func refresh(state: PatchState, slot: Int, area: PatchArea, ids: [Int]) {
        guard state.slots.indices.contains(slot) else { return }
        let memory = SequenceEditorMemory.shared
        let modules = Dictionary(state.slots[slot].modules(in: area).map { ($0.id, $0) },
                                 uniquingKeysWith: { first, _ in first })
        func target(_ id: Int) -> SequenceTarget {
            .init(slot: slot, area: area, moduleID: id)
        }
        // A chain is muted as one: its first module stands for all.
        let patterns = ids.map { state.sequencerParts(slot: slot, area: area, sequencerID: $0) }.reduce(into: [[Int]]()) {
            if !$0.contains($1) { $0.append($1) }
        }
        // The ties of an accent lane open the gate too, so they are silent together with their sequencer.
        let holders = patterns.reduce(into: [Int: SequenceTarget]()) { result, parts in
            if let touch = state.sequencerTouch(slot: slot, area: area, sequencerID: parts[0]), touch.ties, let lane = touch.lane {
                result[state.sequencerParts(slot: slot, area: area, sequencerID: lane)[0]] = target(parts[0])
            }
        }
        let anySolo = patterns.contains { memory.soloed.contains(target($0[0])) }
        var changes: [SequenceTarget: [Int: Int]] = [:]
        for parts in patterns {
            let first = target(parts[0]), holder = holders[parts[0]]
            let isAlone = memory.soloed.contains(first) || holder.map(memory.soloed.contains) == true
            let silent = memory.muted.contains(first) || holder.map(memory.muted.contains) == true || (anySolo && !isAlone)
            for id in parts {
                guard let module = modules[id], let layout = SequencerLayout(typeID: module.typeID) else { continue }
                if silent {
                    let indices = (layout.kind == .event ? [0, 1] : [1]).flatMap { layout.indices(ofRow: $0) }
                        .filter(module.parameters.indices.contains)
                    if memory.silenced[target(id)] == nil {
                        memory.silenced[target(id)] = Dictionary(uniqueKeysWithValues: indices.map { ($0, module.parameters[$0]) })
                    }
                    changes[target(id)] = Dictionary(uniqueKeysWithValues: indices.map { ($0, 0) })
                } else if let saved = memory.silenced.removeValue(forKey: target(id)) {
                    changes[target(id)] = saved
                }
            }
        }
        state.setParameters(changes)
        // What changed while a melody was silent is made up for.
        SequenceAutoFit.catchUp(slot: slot, in: state)
    }
}

/// What the controls of the Create side are set to (window only).
@MainActor
@Observable
final class SequenceCreateSettings {
    enum Mode: String, CaseIterable, Identifiable {
        case loop = "Loop", rhythm = "Rhythm", notes = "Notes", chords = "Chords", motion = "Motion"
        var id: String {
            rawValue
        }
    }

    enum Motion: String, CaseIterable, Identifiable {
        case orbit = "Orbit", curve = "Curve", humanize = "Humanize", accent = "Accent"
        var id: String {
            rawValue
        }
    }

    /// How one rhythm is shared out among all the rows.
    enum Shared: String, CaseIterable, Identifiable {
        case same = "Same on all", canon = "Canon (shifted)", spread = "Spread (dealt out)", interlock = "Interlock (fills gaps)"
        var id: String {
            rawValue
        }
    }

    var mode = Mode.loop
    /// The set of ideas; New ideas moves on to the next one.
    var seed = 1
    /// The idea being heard.
    var picked: Int?
    var change = 45

    // Loop
    /// `nil` = the mood gives the rhythm too.
    var loopStyle: SequenceLoopStyle?
    var loopMood = SequenceHarmony.Mood.dark
    /// Parts a new loop leaves as they are heard now.
    var loopHeld: Set<SequenceLoop.Part> = []
    /// The six on offer, and the pattern they were made for.
    var loopTakes: [SequenceLoopTake] = []
    var loopTakesKey: SequenceLoopMaker.PatternKey?
    /// The one being heard, and where.
    var loopNow: SequenceLoopTake?
    var loopNowKey: SequenceLoopMaker.PatternKey?
    /// The last loop kept in a pattern, so one part of it can still be made anew.
    var keptLoops: [SequenceLoopMaker.PatternKey: SequenceLoop] = [:]
    /// What the rows play: chosen by the user, or as the first loop found them, because the notes of a loop would
    /// change the guess. `nil` = nothing.
    var loopRoles: [SequenceLoopMaker.RowKey: SequenceLoopRole?] = [:]

    /// Which patterns hold a song, and what it was made of.
    var song: SequenceLoopMaker.Song?
    var songKeepsSounds = true
    /// Loop side: the list of who plays what, and all favourites instead of the newest.
    var showsRoles = false
    var showsAllFavourites = false

    // Rhythm
    var together = false
    var layer = 0
    var shared = Shared.same
    var sharedHits = 5
    var sharedOffset = 2
    var lengths: String?
    var kit: String?

    // Notes
    var noteStyle = SequenceNoteStyle.walk
    var range = 12
    /// `nil` = the chord above each step.
    var arpChord: ArpeggioChord?
    var arpDirection = ArpeggioDirection.up
    var arpOctaves = 1

    /// The line of Shape, 0…1 from left to right.
    var shapeLine = SequenceShape.arch.line(count: SequenceCreateSettings.shapePoints)
    static let shapePoints = 64
    /// What Polish mended last.
    var polishReport: String?
    /// The Rests slider, while the idea it made is heard.
    var rests: Rests?

    struct Rests {
        let target: SequenceTarget
        let scope: SequenceEditing.Scope
        /// The steps that played before the slider was touched, and whether they were an idea already.
        let gates: [Bool]
        let hadIdea: Bool
        var percent: Int
    }

    // Chords
    var mood: SequenceHarmony.Mood? = .dark
    var journey = SequenceHarmony.Mood.dark.journey
    var tension = SequenceHarmony.Mood.dark.tension
    var progression: String?
    /// Safe – Bold: how far from the plain chords of the scale the ideas and Fill the rest may go.
    var boldness = 20
    var showsAllChordRows = false

    /// Fit to another sequencer: every one has its own choice, kept by patch (`SequenceCreator.fitting`).
    var fittings: [SequenceEditorMemory.FitKey: Fitting] = [:]

    struct Fitting: Equatable {
        /// Off = On its own.
        var isOn = false
        /// The one that leads; `nil` = the busiest of the others.
        var leader: SequenceTarget?
        var style = SequenceCompanion.Style.harmony
        var height = SequenceCompanion.Height.lower
        /// Which 16 steps of a chain the second melody is made for; `nil` = all of them.
        var part: Int?
    }

    /// Motion
    var motion = Motion.orbit
    /// Up–down of the orbit; left–right is the sequencer being edited.
    var orbitY: SequenceTarget?
    var orbitWidth = 48
    var orbitHeight = 40
    var orbitTurns = 1
    var orbitStart = 0
    var curveShape = SequenceCurve.sine
    var curveCycles = 1
    var curvePhase = 0
    var curveLow = 0
    var curveHigh = 100
    /// Humanize: the largest nudge, in percent of the range.
    var humanize = 10
    var accentEvery = 2
}
