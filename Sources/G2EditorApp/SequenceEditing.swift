// SequenceEditing.swift
// Reading and writing the steps of one sequencer: every pattern operation of the Sequence Editor window.
// → [[Docs/ui/sequence-editor-redesign]]

import G2Core
import G2EditorCore
import SwiftUI

/// The steps of a sequencer, or of several chained ones that play as one, plus every operation the window offers.
/// A value type rebuilt with each render, so it always works on the modules as they are now.
///
/// It shows `columns`: one part of the pattern (16 steps of one module) or the whole of it, and the operations change
/// exactly what is shown. Changes are kept by key, which names the module as well as the parameter.
@MainActor
struct SequenceEditing {
    typealias Scope = SequencePatternMap.Scope
    typealias Column = SequencePatternMap.Column

    let state: PatchState
    /// The first module: it stands for the pattern in the list, in Mute, Solo, Hold and the rest of the memory.
    let target: SequenceTarget
    /// The modules in playing order; more than one = a chain.
    let parts: [G2Module]
    let layout: SequencerLayout
    let map: SequencePatternMap
    /// Loop of a chain, a cable; `nil` = the module's own button.
    private let chainLoops: Bool?
    /// SeqEvent: the row the operations work on; `nil` = both.
    var eventRow: Int?
    private(set) var scope: Scope
    private(set) var columns: [Column]
    /// Steps shown that play, counted from the left.
    private(set) var length: Int
    /// Position in the pattern of the first step shown.
    private(set) var firstStep: Int
    /// Columns of the grid it is drawn in; more than its own beside a longer pattern.
    private(set) var gridSteps: Int
    /// The longer pattern it is drawn beside (one at most).
    private(set) var beside: [SequenceEditing] = []
    /// It goes round again beside the longer pattern.
    private(set) var repeats = false

    private static let stride = 64

    init(state: PatchState, slot: Int, area: PatchArea, parts: [G2Module], layout: SequencerLayout, chainLoops: Bool? = nil,
         eventRow: Int? = nil, scope: Scope = .whole)
    {
        self.state = state
        target = SequenceTarget(slot: slot, area: area, moduleID: parts[0].id)
        self.parts = parts
        self.layout = layout
        self.chainLoops = chainLoops
        self.eventRow = eventRow
        map = SequencePatternMap(lengths: parts.map { layout.length(in: $0.parameters) })
        self.scope = scope
        columns = map.columns(scope)
        length = map.played(scope)
        firstStep = map.start(of: scope)
        gridSteps = columns.count
    }

    var memory: SequenceEditorMemory {
        .shared
    }

    // MARK: Parts

    /// The first module: its clock and restart are those of the pattern.
    var module: G2Module {
        parts[0]
    }

    /// The last module: its outputs carry the pattern.
    var lastModule: G2Module {
        parts[parts.count - 1]
    }

    var isChain: Bool {
        parts.count > 1
    }

    /// The part shown; the first one when the whole pattern is.
    var shownPart: Int {
        if case let .part(part) = scope { part } else { 0 }
    }

    var partTargets: [SequenceTarget] {
        parts.indices.map(partTarget)
    }

    func partTarget(_ part: Int) -> SequenceTarget {
        SequenceTarget(slot: target.slot, area: target.area, moduleID: parts[part].id)
    }

    private func with(parts: [G2Module]) -> SequenceEditing {
        let new = SequenceEditing(state: state, slot: target.slot, area: target.area, parts: parts, layout: layout, chainLoops: chainLoops,
                                  eventRow: eventRow, scope: scope)
        return beside.first.map(new.aligned) ?? new
    }

    /// The same pattern in another view. A single sequencer has only one, and a part a shorter chain does not have
    /// is its last.
    func showing(_ scope: Scope) -> SequenceEditing {
        let scope: Scope = switch scope {
        case let .part(part) where isChain: .part(max(0, min(parts.count - 1, part)))
        default: .whole
        }
        return SequenceEditing(state: state, slot: target.slot, area: target.area, parts: parts, layout: layout, chainLoops: chainLoops,
                               eventRow: eventRow, scope: scope)
    }

    var whole: SequenceEditing {
        showing(.whole)
    }

    /// Drawn in the columns of `other`, step under step: a shorter pattern that fits a whole number of times goes round
    /// again, any other one shows its own cycle.
    func aligned(to other: SequenceEditing) -> SequenceEditing {
        var result = showing(other.scope)
        guard other.target != target else { return result }
        if other.isChain, map.lengths != other.map.lengths, total < other.total, other.total % total == 0 {
            result = whole
            result.columns = map.repeated(from: other.firstStep, count: other.length)
            result.firstStep = other.firstStep
            result.length = result.columns.count
            result.repeats = true
        }
        result.gridSteps = max(result.steps, other.gridSteps)
        result.beside = [other]
        return result
    }

    /// Whether a column shows a step that already stood further left (or in an earlier part).
    func isRepeat(_ step: Int) -> Bool {
        repeats && firstStep + step >= total
    }

    /// One of the eight patterns of the patch.
    func variation(_ index: Int) -> SequenceEditing {
        with(parts: parts.map { part in
            var part = part
            if part.parameterVariations.indices.contains(index) { part.parameters = part.parameterVariations[index] }
            return part
        })
    }

    /// The same sequencer as it was before the idea that is being heard.
    var original: SequenceEditing {
        guard memory.audition.isActive else { return self }
        return with(parts: parts.indices.map { index in
            var part = parts[index]
            part.parameters = memory.audition.original(part.parameters, of: partTarget(index))
            return part
        })
    }

    /// The pattern with `changes` made, for a picture.
    func applying(_ changes: [Int: Int]) -> SequenceEditing {
        var parts = parts
        for (key, value) in changes where parts.indices.contains(key / Self.stride) {
            if parts[key / Self.stride].parameters.indices.contains(key % Self.stride) {
                parts[key / Self.stride].parameters[key % Self.stride] = value
            }
        }
        return with(parts: parts)
    }

    // MARK: Reading

    /// Number of columns.
    var steps: Int {
        columns.count
    }

    /// Steps of the whole pattern that play.
    var total: Int {
        map.total
    }

    var isBipolar: Bool {
        layout.isBipolar(in: module.parameters)
    }

    func row(_ row: Int) -> [Int] {
        let rows = parts.map { layout.row(row, in: $0.parameters) }
        return columns.map { rows[$0.part][$0.step] }
    }

    var values: [Int] {
        row(0)
    }

    /// The on/off steps: the chosen row of a SeqEvent, the step or trigger row elsewhere.
    var gates: [Int] {
        row(gateRow)
    }

    var gateRow: Int {
        layout.kind == .event ? eventRow ?? 0 : 1
    }

    private func key(row: Int, _ column: Column) -> Int {
        column.part * Self.stride + layout.rowStarts[row] + column.step
    }

    func keys(ofRow row: Int) -> [Int] {
        columns.map { key(row: row, $0) }
    }

    /// Key of the Length that ends the pattern: only its last module may be shorter than 16 steps.
    var lengthKey: Int? {
        layout.lengthIndex.map { (parts.count - 1) * Self.stride + $0 }
    }

    /// `changes` by module.
    func split(_ changes: [Int: Int]) -> [SequenceTarget: [Int: Int]] {
        changes.reduce(into: [:]) { result, item in
            let part = item.key / Self.stride, index = item.key % Self.stride
            guard parts.indices.contains(part), parts[part].parameters.indices.contains(index) else { return }
            result[partTarget(part), default: [:]][index] = item.value
        }
    }

    /// The other way round: what `changes` of the modules mean here.
    func joined(_ changes: [SequenceTarget: [Int: Int]]) -> [Int: Int] {
        parts.indices.reduce(into: [:]) { result, part in
            for (index, value) in changes[partTarget(part)] ?? [:] {
                result[part * Self.stride + index] = value
            }
        }
    }

    /// What these keys hold now.
    func currentValues(of keys: some Sequence<Int>) -> [Int: Int] {
        keys.reduce(into: [:]) { result, key in
            let part = key / Self.stride, index = key % Self.stride
            if parts.indices.contains(part), parts[part].parameters.indices.contains(index) { result[key] = parts[part].parameters[index] }
        }
    }

    /// Locked columns.
    var locks: Set<Int> {
        let locked = parts.indices.map { memory.locks[partTarget($0)] ?? [] }
        return Set(columns.indices.filter { locked[columns[$0].part].contains(columns[$0].step) })
    }

    var isLooping: Bool {
        if let chainLoops { return chainLoops }
        guard let index = layout.loopIndex, index < module.parameters.count else { return true }
        return module.parameters[index] != 0
    }

    /// Where the chords stand that are above the steps shown.
    var chordSpan: Range<Int> {
        SequenceHarmony.span(ofSteps: steps, from: firstStep)
    }

    /// "17–32": the steps shown.
    var stepsText: String {
        "\(firstStep + 1)–\(firstStep + length)"
    }

    /// A pattern of 16 steps over all columns, once per part.
    func filled(_ pattern: [Int]) -> [Int] {
        pattern.isEmpty ? Array(repeating: 0, count: steps) : columns.indices.map { pattern[$0 % pattern.count] }
    }

    var playedValues: ArraySlice<Int> {
        values.prefix(length)
    }

    // MARK: Note window (SeqNote)

    /// Rows of the piano roll: the zoom setting (12 or 24), or on Fit (0) the played range plus a margin.
    var visibleNotes: Int {
        guard memory.noteZoom == 0 else { return memory.noteZoom }
        let played = whole.playedValues
        guard let low = played.min(), let high = played.max() else { return 24 }
        return max(12, min(48, ((high - low + 1 + 4 + 11) / 12) * 12))
    }

    /// Lowest note row shown; follows the notes unless the user scrolled.
    var lowNote: Int {
        let span = visibleNotes
        let top = 127 - span + 1
        if let stored = memory.lowNote[target] { return max(0, min(top, stored)) }
        let played = whole.playedValues
        guard let lo = played.min(), let hi = played.max() else { return max(0, min(top, 60 - span / 2)) }
        if memory.noteZoom == 0 { return max(0, min(top, lo - (span - (hi - lo + 1)) / 2)) }
        return max(0, min(top, ((lo + hi) / 2 / 12) * 12 - (span - 12) / 2))
    }

    var visibleRange: ClosedRange<Int> {
        lowNote ... lowNote + visibleNotes - 1
    }

    func scrollNotes(by semitones: Int) {
        setLowNote(lowNote + semitones)
    }

    /// Puts the lowest shown note at `low` (kept inside the range) — dragging the keyboard, the scroll wheel.
    func setLowNote(_ low: Int) {
        memory.lowNote[target] = max(0, min(127 - visibleNotes + 1, low))
    }

    /// Zoom to 12, 24 or 36 notes (0 = Fit) around the middle of what is shown now.
    func zoomNotes(to rows: Int) {
        let middle = lowNote + visibleNotes / 2
        memory.noteZoom = rows
        memory.lowNote[target] = rows == 0 ? nil : max(0, min(127 - rows + 1, middle - rows / 2))
    }

    /// After a whole-pattern change: the notes come back into view when they left it.
    private func reveal(_ changes: [Int: Int]) {
        guard layout.kind == .note, memory.lowNote[target] != nil else { return }
        let notes = zip(keys(ofRow: 0), values).map { changes[$0] ?? $1 }.prefix(length)
        if notes.contains(where: { !visibleRange.contains($0) }) { memory.lowNote[target] = nil }
    }

    // MARK: Writing

    /// A drawing stroke begins: it is one ⌘Z, and the view of the notes stays where it is while drawing.
    func beginStroke() {
        settle()
        stopFollowing()
        if layout.kind == .note { setLowNote(lowNote) }
        memory.stroke = .still
        state.beginParameterGesture()
    }

    func endStroke() {
        // Together with the notes, so that one ⌘Z brings back both.
        if memory.stroke == .changed { memory.endFit(of: target, in: state) }
        memory.stroke = nil
        state.endParameterGesture()
    }

    /// An edit by hand works on what is seen and heard, so an idea being tried is kept first.
    func settle() {
        if memory.audition.isActive { memory.keepIdea(slot: target.slot, in: state) }
    }

    /// Follow would take the part being edited away.
    private func stopFollowing() {
        if isChain, memory.follows { memory.follows = false }
    }

    func write(_ changes: [Int: Int]) {
        guard !changes.isEmpty else { return }
        settle()
        stopFollowing()
        let all = linked(changes)
        reveal(all)
        set(all)
    }

    /// The notes went to another chord, together with those of the other sequencers: the melodies that follow are among them.
    func writeForChords(_ changes: [Int: Int]) {
        guard !changes.isEmpty else { return }
        settle()
        stopFollowing()
        reveal(changes)
        state.setParameters(split(changes).merging(touchFollowing(changes)) { $1 })
    }

    /// What the accent lane of a note sequencer changes together with these steps (`PatchState.touchFollowing`).
    func touchFollowing(_ changes: [Int: Int]) -> [SequenceTarget: [Int: Int]] {
        guard layout.kind == .note else { return [:] }
        let whole = whole
        guard lengthKey.map({ changes[$0] != nil }) == true || whole.keys(ofRow: 1).contains(where: { changes[$0] == 0 }) else { return [:] }
        let new = whole.applying(changes)
        let following = state.touchFollowing(slot: target.slot, area: target.area, sequencerID: target.moduleID,
                                             gates: new.row(1).prefix(new.total).map { $0 != 0 }, played: total)
        { memory.audition.original($0.parameters, of: .init(slot: target.slot, area: target.area, moduleID: $0.id)) }
        return Dictionary(uniqueKeysWithValues: following.map { (.init(slot: target.slot, area: target.area, moduleID: $0.key), $0.value) })
    }

    /// `changes` with what Row 2 does when it plays the rests of Row 1.
    func linked(_ changes: [Int: Int]) -> [Int: Int] {
        guard layout.kind == .event, memory.linkedRests.contains(target) else { return changes }
        let whole = whole
        if whole.keys(ofRow: 0).contains(where: { changes[$0] != nil }) || lengthKey.map({ changes[$0] != nil }) == true {
            return changes.merging(whole.restsOfFirstRow(applying: changes)) { $1 }
        }
        if whole.keys(ofRow: 1).contains(where: { changes[$0] != nil }) {
            memory.linkedRests.remove(target) // Row 2 was edited by hand: the link ends
        }
        return changes
    }

    /// Row 2 as the rests of Row 1 (after `changes`): on where Row 1 is off, within the played steps.
    func restsOfFirstRow(applying changes: [Int: Int] = [:]) -> [Int: Int] {
        let first = zip(keys(ofRow: 0), row(0)).map { changes[$0] ?? $1 }
        let played = lengthKey.flatMap { changes[$0] }.map { map.start(of: parts.count - 1) + $0 + 1 } ?? length
        return self.changes(row: 1, first.enumerated().map { $0.offset < played && $0.element == 0 ? 1 : 0 })
    }

    /// What has to change for a row to show `newValues`.
    func changes(row: Int, _ newValues: [Int], keepLocked: Bool = true) -> [Int: Int] {
        let old = self.row(row)
        let final = keepLocked ? SequencePattern.respectingLocks(newValues, old: old, locked: locks) : newValues
        var result: [Int: Int] = [:]
        for (index, (key, value)) in zip(keys(ofRow: row), final).enumerated() where value != old[index] {
            result[key] = value
        }
        return result
    }

    /// One step of a row (locked steps stay).
    func changes(row: Int, step: Int, _ value: Int) -> [Int: Int] {
        guard columns.indices.contains(step), !locks.contains(step) else { return [:] }
        return [key(row: row, columns[step]): value]
    }

    /// One value inside a drawing stroke (the stroke itself is the undo step).
    func setStep(row: Int, step: Int, value: Int) {
        let changes = changes(row: row, step: step, value)
        set(changes)
    }

    /// `changes` with what the accent lane and the melodies fitted to this one do then.
    private func set(_ changes: [Int: Int]) {
        if layout.kind == .note, changes.contains(where: { $0.key != lengthKey && currentValues(of: [$0.key])[$0.key] != $0.value }) {
            if memory.stroke == nil { memory.endFit(of: target, in: state) } else { memory.stroke = .changed }
        }
        state.setParameters(SequenceAutoFit.following(split(changes).merging(touchFollowing(changes)) { $1 }, slot: target.slot, in: state))
    }

    /// Rows the operations change: the chosen row of a SeqEvent (or both), values + gates elsewhere.
    private var rows: [Int] {
        layout.kind == .event ? eventRow.map { [$0] } ?? [0, 1] : [0, 1]
    }

    // MARK: Operations

    func shift(_ amount: Int) {
        var all: [Int: Int] = [:]
        for row in rows {
            all.merge(changes(row: row, SequencePattern.rotated(self.row(row), by: amount, length: length),
                              keepLocked: false)) { $1 }
        }
        write(all)
    }

    func reverse() {
        var all: [Int: Int] = [:]
        for row in rows {
            all.merge(changes(row: row, SequencePattern.reversed(self.row(row), length: length),
                              keepLocked: false)) { $1 }
        }
        write(all)
    }

    func invert() {
        switch layout.kind {
        case .event:
            var all: [Int: Int] = [:]
            for row in rows {
                all.merge(changes(row: row, SequencePattern.invertedGates(self.row(row)))) { $1 }
            }
            write(all)
        case .note:
            // Upside down between its own lowest and highest note, so the melody stays where it is.
            let played = values.prefix(length)
            guard let low = played.min(), let high = played.max() else { return }
            write(changes(row: 0, values.map { max(0, min(127, low + high - $0)) }))
        case .value, .controlled:
            write(changes(row: 0, SequencePattern.inverted(values)))
        }
    }

    func doubleFirstHalf() {
        var all: [Int: Int] = [:]
        for row in rows {
            all.merge(changes(row: row, SequencePattern.doubledFirstHalf(self.row(row)))) { $1 }
        }
        write(all)
    }

    func transpose(_ semitones: Int) {
        write(changes(row: 0, SequencePattern.transposed(values, by: semitones)))
    }

    func snapToScale() {
        write(changes(row: 0, values.map { memory.scale.snapped($0, root: memory.root) }))
    }

    /// Silences the pattern: the steps go off (the notes stay as dashed outlines); value rows go to their rest value.
    /// `range` = only these steps. `gates`: the triggers of a value sequencer instead of its values.
    func clear(_ range: Range<Int>? = nil, gates: Bool = false) {
        write(cleared(range ?? 0 ..< steps, gates: gates))
    }

    private func cleared(_ range: Range<Int>, gates: Bool) -> [Int: Int] {
        func changes(row: Int, to value: Int) -> [Int: Int] {
            self.changes(row: row, self.row(row).enumerated().map { range.contains($0.offset) ? value : $0.element })
        }
        switch layout.kind {
        case .event, .note:
            return rows.filter(layout.isGateRow).reduce(into: [:]) { $0.merge(changes(row: $1, to: 0)) { $1 } }
        case .value, .controlled:
            return gates ? changes(row: gateRow, to: 0)
                : changes(row: 0, to: SequencePattern.clearedValue(kind: layout.kind, bipolar: isBipolar))
        }
    }

    /// Whether Clear would change anything there.
    func hasSomething(in range: Range<Int>, gates: Bool) -> Bool {
        !cleared(range, gates: gates).isEmpty
    }

    /// From a step to the last one shown; of a pattern that goes round again, to the end of that round.
    func stepsFrom(_ step: Int) -> Range<Int> {
        step ..< (repeats ? min(steps, ((firstStep + step) / total + 1) * total - firstStep) : steps)
    }

    /// Presets menu: a curve, a note figure or a rhythm in place of the pattern (locked steps stay).
    func applyPreset(_ preset: SequencePresets.Preset) {
        switch layout.kind {
        case .event:
            memory.linkedRests.remove(target) // both rows are set: a link to Row 1 would overwrite Row 2
            var all = changes(row: 0, filled(preset.steps))
            all.merge(changes(row: 1, filled(preset.second))) { $1 }
            write(all)
        case .note:
            // The root note in the lowest visible octave leaves room above for arpeggios.
            let low = visibleRange.lowerBound
            let base = low + ((memory.root - low) % 12 + 12) % 12
            write(changes(row: 0, filled(SequencePresets.notes(of: preset, base: base))))
        case .value, .controlled:
            write(changes(row: 0, filled(preset.steps)))
        }
    }

    /// Which of the user's pattern lists this sequencer uses: notes, rhythms or curves.
    var userCategory: SequenceUserPattern.Category {
        SequenceUserPattern.Category(kind: layout.kind)
    }

    /// Presets ▸ My patterns ▸ Save: the pattern the module holds now — Row 1, Row 2 and Length.
    func saveCurrentAsUserPattern(named name: String) {
        let memory = SequenceEditorMemory.shared
        memory.library.save(name: name, category: userCategory,
                            values: row(0), gates: row(1),
                            length: layout.lengthIndex == nil ? nil : length)
        memory.saveLibrary()
    }

    /// Presets ▸ My patterns ▸ a name: both rows and the Length in place of the pattern (locked steps
    /// stay). One ⌘Z.
    func applyUserPattern(_ pattern: SequenceUserPattern) {
        var all = changes(row: 0, filled(pattern.values))
        all.merge(changes(row: 1, filled(pattern.gates))) { $1 }
        // The length belongs to the whole pattern, so one that fills it brings its length along.
        if let saved = pattern.length, scope == .whole, !isChain || pattern.values.count == steps, min(saved, steps) != total {
            all.merge(lengthChange(min(saved, steps))) { $1 }
        }
        if layout.kind == .event { SequenceEditorMemory.shared.linkedRests.remove(target) } // both rows are set
        write(all)
    }

    func deleteUserPattern(_ pattern: SequenceUserPattern) {
        let memory = SequenceEditorMemory.shared
        memory.library.remove(id: pattern.id)
        memory.saveLibrary()
    }

    /// SeqNote: the notes of the chosen scale in the visible octaves, from the root upwards (or from
    /// the top downwards), repeated over the 16 steps.
    func applyScaleRun(descending: Bool) {
        guard layout.kind == .note else { return }
        let all = memory.scale.notes(in: visibleRange, root: memory.root)
        let run = descending ? all.sorted(by: >) : all.filter { $0 % 12 == memory.root }.first.map { root in
            all.filter { $0 >= root }
        } ?? all
        guard !run.isEmpty else { return }
        write(changes(row: 0, filled(run)))
    }

    func copy() {
        memory.clipboard = .init(kind: layout.kind, values: layout.kind == .event ? [] : values, gates: gates)
    }

    /// Values and steps from a sequencer of the same kind, the on/off steps alone from another one.
    func paste() {
        guard let clip = memory.clipboard else { return }
        var all = changes(row: gateRow, filled(clip.gates))
        let bars: [SequencerLayout.Kind] = [.value, .controlled]
        if clip.kind != .event, clip.kind == layout.kind || (bars.contains(clip.kind) && bars.contains(layout.kind)) {
            all.merge(changes(row: 0, filled(clip.values))) { $1 }
        }
        write(all)
    }

    // MARK: Length, loop, locks

    /// Lengths the pattern can have: its earlier parts stay as they are.
    var totalRange: ClosedRange<Int> {
        let start = map.start(of: parts.count - 1)
        return start + 1 ... start + SequencerLayout.steps
    }

    /// Whether the line at the end of the steps can be dragged here.
    var canDragLength: Bool {
        layout.lengthIndex != nil && !repeats && (scope == .whole || shownPart == parts.count - 1)
    }

    private func lengthChange(_ total: Int) -> [Int: Int] {
        guard let lengthKey else { return [:] }
        let range = totalRange
        return [lengthKey: max(range.lowerBound, min(range.upperBound, total)) - range.lowerBound]
    }

    /// The length of the whole pattern.
    func setTotal(_ total: Int) {
        write(lengthChange(total))
    }

    func setLooping(_ looping: Bool) {
        if isChain {
            state.setSequencerChainLooping(looping, slot: target.slot, area: target.area, sequencerID: target.moduleID)
        } else if let index = layout.loopIndex {
            write([index: looping ? 1 : 0])
        }
    }

    func toggleLock(_ step: Int) {
        let column = columns[step], owner = partTarget(column.part)
        memory.locks[owner, default: []].formSymmetricDifference([column.step])
    }

    // MARK: 16 steps more or less

    /// Why the pattern cannot be made longer; `nil` = it can.
    var partRefusal: PatchState.SequencerPartRefusal? {
        state.sequencerPartRefusal(slot: target.slot, area: target.area, sequencerID: target.moduleID)
    }

    /// One more module that starts as a copy of the last one, with the chords above it and what Mute keeps of it.
    @discardableResult
    func addPart() -> Bool {
        settle()
        let last = partTarget(parts.count - 1)
        guard let id = state.addSequencerPart(slot: target.slot, area: target.area, sequencerID: target.moduleID) else { return false }
        memory.silenced[SequenceTarget(slot: target.slot, area: target.area, moduleID: id)] = memory.silenced[last]
        if layout.kind == .note { memory.repeatChords(ofPart: parts.count - 1, slot: target.slot, in: state) }
        return true
    }

    /// The same for several sequencers at once, as one ⌘Z.
    func addPart(with others: [SequenceEditing]) -> Bool {
        settle()
        state.undoManager.beginUndoGrouping()
        let grown = addPart()
        for other in others where other.hasPartsAsShown {
            other.addPart()
        }
        state.undoManager.setActionName("Add 16 Steps")
        state.undoManager.endUndoGrouping()
        return grown
    }

    /// False once its sequencer took it along: an accent lane gets longer and shorter together with the notes it follows.
    private var hasPartsAsShown: Bool {
        state.sequencerParts(slot: target.slot, area: target.area, sequencerID: target.moduleID).count == parts.count
    }

    /// Takes the last 16 steps of each of `chains` away, as one ⌘Z.
    static func removeParts(of chains: [SequenceEditing], in state: PatchState) {
        state.undoManager.beginUndoGrouping()
        for chain in chains where chain.hasPartsAsShown {
            chain.removePart()
        }
        state.undoManager.setActionName("Remove 16 Steps")
        state.undoManager.endUndoGrouping()
    }

    /// Takes one part out, wherever it stands: what comes after it moves up, with its locks, what Mute keeps of it and
    /// the chords above, unless another sequencer plays under those. `voices` lose the same part. One ⌘Z.
    func removePart(at position: Int, with voices: [SequenceEditing] = []) {
        guard isChain, parts.indices.contains(position) else { return }
        settle()
        let context = SequenceSlotContext(state: state, slot: target.slot, current: nil), all = [self] + voices.filter { $0.target != target }
        let othersUseChords = (context.lineSequencers + context.chordVoices).contains { other in
            other.parts.count > position && !all.contains { $0.target == other.target }
        }
        state.undoManager.beginUndoGrouping()
        defer {
            state.undoManager.setActionName("Delete 16 Steps")
            state.undoManager.endUndoGrouping()
        }
        guard all.map({ $0.takeOut(position) })[0] else { return }
        if layout.kind == .note, !othersUseChords { memory.removeChords(ofPart: position, slot: target.slot, in: state) }
        // The steps that were in view stay there.
        if case let .part(shown) = memory.scope { memory.scope = .part(min(shown > position ? shown - 1 : shown, parts.count - 2)) }
    }

    private func takeOut(_ position: Int) -> Bool {
        let targets = parts.indices.map(partTarget)
        guard state.removeSequencerPart(slot: target.slot, area: target.area, sequencerID: target.moduleID, at: position) != nil else { return false }
        var (silenced, locks) = (memory.silenced, memory.locks)
        for (part, next) in zip(targets, targets.dropFirst()).dropFirst(position) {
            silenced[part] = silenced[next]
            locks[part] = locks[next]
        }
        silenced[targets[targets.count - 1]] = nil
        locks[targets[targets.count - 1]] = nil
        memory.setPartMemory(silenced: silenced, locks: locks, in: state)
        return true
    }

    /// Takes the last module away; what it drove is driven by the one before it.
    private func removePart() {
        settle()
        let last = partTarget(parts.count - 1)
        guard state.removeSequencerPart(slot: target.slot, area: target.area, sequencerID: target.moduleID) != nil else { return }
        memory.silenced[last] = nil
        memory.locks[last] = nil
    }
}
