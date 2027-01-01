// SequenceLoopMaker.swift
// Make a loop in the patch: which row plays which part, the six loops on offer, and what has to be written so the G2
// plays one. A loop is an idea like any other (`SequenceAudition`): Keep, Back, one ⌘Z.
// → [[Docs/ui/sequence-editor-redesign]] "Make a loop"

import G2Core
import G2EditorCore
import SwiftUI

/// One loop on offer.
struct SequenceLoopTake: Equatable {
    var loop: SequenceLoop
    /// The parts it writes; the others stay as the pattern has them.
    var parts: Set<SequenceLoop.Part>
    /// What is new in it, when it was made from another one.
    var news: SequenceLoop.Renewal?
    /// The chords in the loop are its own, not those a pattern had when it was made.
    var bringsChords = false
}

/// Built once per redraw: the rows and their parts are read from the cables.
@MainActor
struct SequenceLoopMaker {
    /// A row by its name too: module numbers come back in every patch.
    struct RowKey: Hashable {
        let id: SequenceLaneID
        let name: String

        init(_ lane: SequenceLane) {
            id = lane.id
            name = lane.name
        }
    }

    /// The pattern a loop belongs to: a variation of one patch.
    struct PatternKey: Hashable {
        let slot: Int
        let variation: Int
        let rows: [RowKey]

        /// The same patch, though a row may have been added to it since.
        func isRelated(to other: PatternKey) -> Bool {
            slot == other.slot && variation == other.variation && Self.areRelated(rows, other.rows)
        }

        static func areRelated(_ rows: [RowKey], _ others: [RowKey]) -> Bool {
            let rows = Set(rows), others = Set(others)
            return !rows.isEmpty && !others.isEmpty && (rows.isSubset(of: others) || others.isSubset(of: rows))
        }
    }

    struct Row: Identifiable {
        let lane: SequenceLane
        let role: SequenceLoopRole?
        /// On Hold, or muted: a loop leaves it alone.
        let isFree: Bool

        var id: SequenceLaneID {
            lane.id
        }
    }

    let creator: SequenceCreator
    let rows: [Row]
    /// Steps of the loop: 32 when every note sequencer that plays a part holds them, else 16.
    let steps: Int
    let bassBase: Int
    let melodyBase: Int

    var context: SequenceSlotContext {
        creator.context
    }

    var memory: SequenceEditorMemory {
        .shared
    }

    var settings: SequenceCreateSettings {
        memory.create
    }

    func key(variation: Int? = nil) -> PatternKey {
        .init(slot: context.slot, variation: variation ?? context.state.slots[context.slot].activeVariation, rows: rows.map { RowKey($0.lane) })
    }

    init(creator: SequenceCreator) {
        self.creator = creator
        let memory = SequenceEditorMemory.shared
        // A drum row without a cable drives nothing.
        // The voices of the chords follow the chords, not a part.
        let voices = Set(creator.context.chordVoices.map(\.target))
        let lanes = creator.context.lanes.filter { !voices.contains($0.editor.target) }.filter { $0.editor.layout.kind == .note || ($0.editor.layout.kind == .event && !$0.targets.isEmpty) }
        let chosen = lanes.indices.reduce(into: [Int: SequenceLoopRole?]()) { result, index in
            if let role = memory.create.loopRoles[RowKey(lanes[index])] { result.updateValue(role, forKey: index) }
        }
        let averages = lanes.map { lane in lane.editor.layout.kind == .note ? Self.average(lane.editor.original) : nil }
        let roles = SequenceLoopRole.guessed(for: zip(lanes, averages).map { lane, average in
            .init(words: ([lane.name] + lane.targets).joined(separator: " "), averageNote: average)
        }, chosen: chosen)
        let rows = zip(lanes, roles).map { lane, role in
            let target = lane.editor.target
            return Row(lane: lane, role: role, isFree: !memory.held.contains(target) && memory.silenced[target] == nil)
        }
        self.rows = rows
        let playing = rows.filter { $0.isFree && $0.role != nil }
        let notes = playing.filter { $0.lane.editor.layout.kind == .note }
        steps = !playing.isEmpty && (notes.isEmpty ? playing : notes).allSatisfy { $0.lane.editor.steps % 32 == 0 } ? 32 : SequencerLayout.steps
        func average(_ role: SequenceLoopRole) -> Int? {
            roles.firstIndex(of: role).flatMap { averages[$0] }
        }
        bassBase = SequenceLoop.bassBase(for: average(.bass) ?? 38, root: memory.root)
        melodyBase = SequenceLoop.melodyBase(for: average(.melody) ?? 71, root: memory.root)
    }

    /// The middle of the notes that play, or of all when none does.
    private static func average(_ editor: SequenceEditing) -> Int {
        let played = zip(editor.values, editor.gates).prefix(editor.length).filter { $0.1 != 0 }.map(\.0)
        let notes = played.isEmpty ? editor.values : played
        return notes.isEmpty ? 60 : notes.reduce(0, +) / notes.count
    }

    // MARK: What there is to play

    func rows(_ part: SequenceLoop.Part) -> [Row] {
        rows.filter { $0.isFree && $0.role?.part == part }
    }

    var available: Set<SequenceLoop.Part> {
        Set(SequenceLoop.Part.allCases.filter { $0 == .chords ? !context.noteSequencers.isEmpty : !rows($0).isEmpty })
    }

    /// Notes that stay were written for the chords and the scale there are, so these stay too.
    private var notesStay: Bool {
        settings.loopHeld.contains(.melody) || settings.loopHeld.contains(.bass)
            || rows.contains { !$0.isFree && $0.role.map { SequenceLoopRole.notes.contains($0) } == true }
    }

    func isHeld(_ part: SequenceLoop.Part) -> Bool {
        settings.loopHeld.contains(part) || (part == .chords && notesStay)
    }

    /// Whether a part can be made anew.
    func canRenew(_ part: SequenceLoop.Part) -> Bool {
        available.contains(part) && !isHeld(part)
    }

    var obstacle: String? {
        if !available.subtracting([.chords]).isEmpty { return nil }
        if rows.isEmpty { return "A loop needs a note sequencer (SeqNote), or a SeqEvent that is cabled to drums." }
        return rows.contains(where: \.isFree) ? "No row plays a part of a loop." : "All sequencers are on Hold or muted. Release one on the left to make a loop."
    }

    var hint: String {
        if notesStay, !settings.loopHeld.contains(.chords), available.contains(.chords) {
            return "The chords stay as long as notes over them are on Hold."
        }
        return "Sequencers on Hold and locked steps stay. Keep makes the loop the pattern; Back brings the old one back."
    }

    // MARK: The loops

    /// The loop being heard.
    var now: SequenceLoopTake? {
        memory.audition.isActive ? settings.loopNow : nil
    }

    /// What New, Busier and the rest start from: the loop being heard, or the last one kept in this pattern.
    var current: SequenceLoopTake? {
        now ?? kept.map { SequenceLoopTake(loop: $0, parts: []) }
    }

    /// The last loop kept in this pattern.
    private var kept: SequenceLoop? {
        let key = key()
        return settings.keptLoops[key] ?? settings.keptLoops.first { $0.key.isRelated(to: key) }?.value
    }

    var hasLoop: Bool {
        current != nil
    }

    var takes: [SequenceLoopTake] {
        settings.loopTakesKey?.isRelated(to: key()) == true ? settings.loopTakes.map(withHeldParts) : []
    }

    /// Parts on Hold stay as they are heard now, whatever the loop would bring.
    func withHeldParts(_ take: SequenceLoopTake) -> SequenceLoopTake {
        var take = take
        for part in SequenceLoop.Part.allCases where isHeld(part) {
            if let now, now.parts.contains(part) {
                take.loop[part] = now.loop[part]
                take.parts.insert(part)
            } else {
                take.parts.remove(part)
            }
        }
        take.parts.formIntersection(available)
        return take
    }

    /// The loop as this patch plays it: its length and height, and the chords that stay.
    func fitted(_ take: SequenceLoopTake) -> SequenceLoop {
        var loop = take.loop
        loop.steps = steps
        loop.root = memory.root
        loop.bassBase = bassBase
        loop.melodyBase = melodyBase
        let mood = loop[.chords].mood
        if take.parts.contains(.chords) {
            if !take.bringsChords {
                loop.givenChords = nil
                loop.scale = mood.loopScale
            }
        } else {
            let chords = memory.chords(of: context.slot, in: context.state).prefix(steps / SequenceHarmony.stepsPerChord)
            loop.givenChords = chords.map { $0 ?? .degree(0) }
            loop.scale = memory.patternScale == .chromatic ? mood.loopScale : memory.patternScale
        }
        return loop
    }

    // MARK: Writing one

    private func score(_ take: SequenceLoopTake) -> (changes: SequenceCreator.Changes, chords: [SequenceChord?]?, scale: MusicalScale?) {
        let loop = fitted(take), result = loop.rendered()
        let old = memory.chords(of: context.slot, in: context.state)
        var chords: [SequenceChord?]?
        if take.parts.contains(.chords) {
            let longest = context.noteSequencers.map(\.steps).max() ?? steps
            chords = old.enumerated().map { position, degree in
                position < longest / SequenceHarmony.stepsPerChord ? result.chords[position % result.chords.count] : degree
            }
        }
        var changes: SequenceCreator.Changes = [:]
        var written: Set<SequenceTarget> = []
        for row in rows where row.isFree {
            guard let role = row.role, take.parts.contains(role.part) else { continue }
            let editor = row.lane.editor.original
            written.insert(editor.target)
            changes[editor.target, default: [:]].merge(self.changes(editor, role: role, result)) { $1 }
            for (target, values) in touchChanges(editor, role: role, result) {
                changes[target, default: [:]].merge(values) { $1 }
            }
        }
        // Note rows outside the loop follow its chords.
        if let chords {
            for editor in context.lineSequencers.map(\.original) where !written.contains(editor.target) && !memory.held.contains(editor.target) {
                let played = editor.values.prefix(editor.length)
                let notes = SequenceHarmony.fitted(editor.values, to: chords, from: old, scale: loop.scale, root: loop.root,
                                                   middle: ((played.min() ?? 60) + (played.max() ?? 60)) / 2)
                changes[editor.target] = editor.changes(row: 0, notes.map { loop.scale.snapped($0, root: loop.root) })
            }
            changes.merge(creator.voiceChanges(chords, scale: loop.scale, root: loop.root) { $0.original }) { $1 }
        }
        let playsNotes = take.parts.contains { $0 != .drums }
        return (changes, chords, playsNotes ? loop.scale : nil)
    }

    func changes(_ editor: SequenceEditing, role: SequenceLoopRole, _ loop: SequenceLoop.Rendered) -> [Int: Int] {
        func gates(_ row: [Bool]) -> [Int: Int] {
            editor.changes(row: editor.gateRow, editor.filled(row.map { $0 ? 1 : 0 }))
        }
        func notes(_ line: [Int?]) -> [Int: Int] {
            // A rest keeps the note before it, so a long release does not change its pitch.
            var last = line.compactMap { $0 }.last ?? 60
            let held = line.map { note -> Int in
                last = note ?? last
                return last
            }
            return editor.changes(row: 0, editor.filled(held)).merging(gates(line.map { $0 != nil })) { $1 }
        }
        var changes = switch role {
        case .bass: notes(loop.bass)
        case .melody: notes(loop.melody)
        case .kick: gates(loop.kick)
        case .snare: gates(loop.snare)
        case .hat: gates(loop.hat)
        }
        // All steps have to play, or the parts would drift apart.
        if let key = editor.lengthKey, editor.length < editor.steps { changes[key] = SequencerLayout.steps - 1 }
        return changes
    }

    /// How loud the notes are and which are tied, for the accent lane of a note row. `variation` = another one than the
    /// one playing.
    func touchChanges(_ editor: SequenceEditing, role: SequenceLoopRole, _ loop: SequenceLoop.Rendered,
                      variation: Int? = nil) -> SequenceCreator.Changes
    {
        guard SequenceLoopRole.notes.contains(role), let touch = context.touch(of: editor), let own = touch.lane,
              !memory.held.contains(own.target), memory.silenced[own.target] == nil else { return [:] }
        let lane = variation.map(own.original.variation) ?? own.original
        let line = role == .bass ? loop.bass : loop.melody, way = role == .bass ? loop.bassTouch : loop.melodyTouch
        var changes: [Int: Int] = [:]
        if touch.cables.setsStrength { changes = lane.changes(row: 0, lane.filled(way.strengths(of: line))) }
        if touch.cables.ties {
            let holds = context.sustains(touch.cables, area: editor.target.area, variation: variation)
            // A lane shorter than the line goes round with it: only ties that are there every time.
            let steps = lane.steps, count = max(line.count, steps)
            let ties = (0 ..< steps).map { step in
                holds && stride(from: step, to: count, by: steps).allSatisfy { way.ties[$0 % line.count] }
            }
            let valid = SequenceTies.valid(ties, gates: (0 ..< count).map { line[$0 % line.count] != nil })
            changes.merge(lane.changes(row: lane.gateRow, valid.map { $0 ? 1 : 0 })) { $1 }
        }
        if let key = lane.lengthKey, lane.length < lane.steps { changes[key] = SequencerLayout.steps - 1 }
        return [lane.target: changes]
    }

    func show(_ take: SequenceLoopTake, picked: Int?) {
        let take = withHeldParts(take), score = score(take)
        creator.show(score.changes, chords: score.chords, scale: score.scale, picked: picked)
        settings.loopNow = take
        settings.loopNowKey = key()
        for row in rows {
            settings.loopRoles.updateValue(row.role, forKey: RowKey(row.lane))
        }
        // The piano rolls go where the new notes are.
        for target in score.changes.keys {
            memory.lowNote[target] = nil
        }
    }

    // MARK: Buttons

    /// How many loops are on offer: each has its parts to change below it, so there is no room for more.
    private static let count = 6

    /// Six new loops; the first one plays.
    func make() {
        var random = SystemRandomNumberGenerator()
        settings.loopTakes = (0 ..< Self.count).map { _ in
            SequenceLoopTake(loop: SequenceLoop(style: settings.loopStyle, mood: settings.loopMood, root: memory.root,
                                                scale: settings.loopMood.loopScale, steps: steps, bassBase: bassBase,
                                                melodyBase: melodyBase, using: &random), parts: available)
        }
        settings.loopTakesKey = key()
        pick(0)
    }

    func keep() {
        memory.keepIdea(slot: context.slot, in: context.state)
    }

    func pick(_ index: Int) {
        guard settings.loopTakes.indices.contains(index) else { return }
        show(settings.loopTakes[index], picked: index)
    }

    /// Another style or mood: with a loop to compare it with, six new ones at once.
    func choose(_ change: (SequenceCreateSettings) -> Void) {
        change(settings)
        if !takes.isEmpty || now != nil { make() }
    }

    func renew(_ renewal: SequenceLoop.Renewal) {
        var random = SystemRandomNumberGenerator()
        // Without a loop yet, a part is made for the pattern as it is.
        let base = current ?? SequenceLoopTake(loop: SequenceLoop(
            style: settings.loopStyle, mood: settings.loopMood, root: memory.root, scale: settings.loopMood.loopScale, steps: steps,
            bassBase: bassBase, melodyBase: melodyBase, using: &random
        ), parts: [])
        change(base) { take in
            // New chords take the place of those the pattern or the favourite had.
            if renewal.part == .chords {
                take.parts.insert(.chords)
                take.bringsChords = false
            }
            take.loop = fitted(take).renewed(renewal, style: settings.loopStyle, mood: settings.loopMood, using: &random)
            take.parts.insert(renewal.part)
        }
    }

    /// Calmer or busier: every part that is not on Hold.
    func push(busy amount: Int) {
        guard let current else { return }
        change(current) { take in
            for part in SequenceLoop.Part.allCases where part != .chords && canRenew(part) {
                take.loop[part].busy = min(max(take.loop[part].busy + amount, SequenceLoop.busyRange.lowerBound), SequenceLoop.busyRange.upperBound)
                take.parts.insert(part)
            }
        }
    }

    func canPush(busy amount: Int) -> Bool {
        guard let current else { return false }
        return SequenceLoop.Part.allCases.contains {
            $0 != .chords && canRenew($0) && SequenceLoop.busyRange.contains(current.loop[$0].busy + amount)
        }
    }

    /// The melody an octave lower or higher.
    func push(octave amount: Int) {
        guard let current, canPush(octave: amount) else { return }
        change(current) { take in
            take.loop[.melody].octave += amount
            take.parts.insert(.melody)
        }
    }

    func canPush(octave amount: Int) -> Bool {
        guard let current, canRenew(.melody) else { return false }
        return SequenceLoop.octaveRange.contains(current.loop[.melody].octave + amount)
    }

    /// A change of the loop being heard; its button among the six follows.
    private func change(_ base: SequenceLoopTake, _ action: (inout SequenceLoopTake) -> Void) {
        var take = base
        action(&take)
        let picked = now == nil ? nil : settings.picked
        if let picked, settings.loopTakes.indices.contains(picked) { settings.loopTakes[picked] = take }
        show(take, picked: picked)
    }

    private var renewals: [SequenceLoop.Renewal] {
        [.melodyNotes, .melodyRhythm, .part(.bass), .part(.drums), .part(.chords)].filter { canRenew($0.part) }
    }

    var canVary: Bool {
        hasLoop && !renewals.isEmpty
    }

    /// Six loops that each have one thing new.
    func makeSimilar() {
        guard let current, !renewals.isEmpty else { return }
        var random = SystemRandomNumberGenerator()
        let base = fitted(current)
        var known: [Int: [SequenceLoop.Rendered]] = [:]
        settings.loopTakes = (0 ..< Self.count).map { index in
            let kind = index % renewals.count, renewal = renewals[kind], spec = base[renewal.part]
            var take = current, base = base
            if renewal.part == .chords {
                base.givenChords = nil
                take.bringsChords = false
            }
            take.loop = base.renewed(renewal, style: spec.style, mood: spec.mood, known: known[kind] ?? [], using: &random)
            known[kind, default: []].append(take.loop.rendered())
            take.parts.insert(renewal.part)
            take.news = renewal
            return take
        }
        settings.loopTakesKey = key()
        pick(0)
    }

    func toggleHold(_ part: SequenceLoop.Part) {
        settings.loopHeld.formSymmetricDifference([part])
    }

    /// `nil` = nothing.
    func setRole(_ role: SequenceLoopRole?, of row: Row) {
        let wasHeard = now, picked = settings.picked
        memory.dropIdea(in: context.state)
        settings.loopRoles.updateValue(role, forKey: RowKey(row.lane))
        // The row that had this part gets the other one: Bass and Melody change places.
        for other in rows where other.id != row.id && role != nil && other.role == role {
            settings.loopRoles.updateValue(row.role, forKey: RowKey(other.lane))
        }
        guard var take = wasHeard else { return }
        let maker = rebuilt()
        take.parts = maker.available
        maker.show(take, picked: picked)
    }

    // MARK: Pictures

    var ideas: [SequenceCreator.Idea] {
        takes.enumerated().map { index, take in
            idea(take, id: index, detail: take.news.map(Self.text) ?? "Loop \(index + 1)")
        }
    }

    func idea(_ take: SequenceLoopTake, id: Int, detail: String) -> SequenceCreator.Idea {
        let loop = fitted(take), result = loop.rendered()
        let names = stride(from: 0, to: result.chords.count, by: result.chords.count / SequenceHarmony.chordCount)
            .map { SequenceCreator.chordName(result.chords[$0], scale: loop.scale) }.joined(separator: " ")
        return .init(id: id, label: names, picture: .loop(result, colors), changes: [:], detail: detail)
    }

    private static func text(_ news: SequenceLoop.Renewal) -> String {
        switch news {
        case .melodyRhythm: "New melody rhythm"
        case .melodyNotes: "New melody notes"
        case let .part(part): "New \(part.rawValue.lowercased())"
        }
    }

    /// The colours the rows have in the list.
    private var colors: [SequenceLoop.Part: Color] {
        rows.reduce(into: [:]) { result, row in
            if let part = row.role?.part, result[part] == nil { result[part] = row.lane.color }
        }
    }

    /// What every eight steps of the melody being heard are.
    func phrases(of editor: SequenceEditing) -> [SequenceLoop.Phrase] {
        guard let now, now.parts.contains(.melody), rows(.melody).contains(where: { $0.lane.editor.target == editor.target }) else { return [] }
        let phrases = fitted(now).rendered().phrases
        return stride(from: 0, to: editor.steps, by: SequenceLoop.phraseSteps).map {
            phrases[(editor.firstStep + $0) / SequenceLoop.phraseSteps % phrases.count]
        }
    }

    /// The same for the patch as it is now: the rows here are those from before the last change.
    func rebuilt() -> SequenceLoopMaker {
        let context = SequenceSlotContext(state: context.state, slot: context.slot, current: creator.lane?.editor.target)
        return SequenceLoopMaker(creator: SequenceCreator(context: context, lane: context.currentLane(creator.lane?.editor.target)))
    }

    // MARK: Tempo

    /// The clock of the loop, and how to set it.
    @MainActor
    struct Clock {
        let state: PatchState
        let slot: Int
        let module: G2Module
        let followsTopBar: Bool
        let device: DeviceConnection?

        /// `nil` = a patch file has no master clock.
        var bpm: Int? {
            guard followsTopBar else { return ClockGenSettings.bpm(forRate: module.parameters[ClockGenSettings.rate]) }
            if let device, device.status == .connected { return device.clockBPM }
            return state.hasPerformanceSettings ? state.performance.masterClock : nil
        }

        var canSet: Bool {
            !followsTopBar || device?.clockIsExternal != true
        }

        /// The tempo this clock can have that is nearest to `bpm`.
        func nearest(_ bpm: Int) -> Int {
            followsTopBar ? bpm : ClockGenSettings.bpm(forRate: ClockGenSettings.rate(forBPM: bpm))
        }

        func set(_ bpm: Int) {
            if !followsTopBar {
                state.setParameter(slot: slot, moduleID: module.id, paramIndex: ClockGenSettings.rate, value: ClockGenSettings.rate(forBPM: bpm),
                                   area: .voice)
            } else if let device {
                MasterClockView.setBPM(bpm, state: state, device: device)
            }
        }
    }

    var clock: Clock? {
        let state = context.state
        guard let target = rows.first(where: { $0.isFree && $0.role != nil && $0.lane.editor.target.area == .voice })?.lane.editor.target,
              let info = state.sequencerClock(slot: target.slot, area: target.area, sequencerID: target.moduleID), let id = info.clockID,
              let module = state.slots[target.slot].modules(in: .voice).first(where: { $0.id == id && $0.parameters.count > ClockGenSettings.swing })
        else { return nil }
        return Clock(state: state, slot: target.slot, module: module, followsTopBar: info.followsTopBar, device: memory.device)
    }
}
