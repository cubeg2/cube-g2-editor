// SequenceChordHints.swift
// Chord hints under the chord row (the bulb beside it, off until asked for): which chords go well at the chosen place and
// why, richer ones, and a few from outside the scale. The one under the pointer plays at once.
// → [[Docs/ui/sequence-editor-redesign]] "Podpowiedź akordu"

import G2Core
import G2EditorCore
import SwiftUI

/// Switches the hints on and off.
struct ChordHintsButton: View {
    static let help = "Chord hints: a row under the chords shows which ones go well at the place you clicked and why, and plays the one you point at"

    var body: some View {
        let memory = SequenceEditorMemory.shared
        Button { memory.chordHints.toggle() } label: {
            Image(systemName: memory.chordHints ? "lightbulb.fill" : "lightbulb").font(.system(size: 11))
                .foregroundStyle(memory.chordHints ? AnyShapeStyle(SeqColor.yellow) : AnyShapeStyle(.primary))
                .frame(width: 20, height: 22)
                .background(RoundedRectangle(cornerRadius: TopBarMetrics.cornerRadius)
                    .fill(memory.chordHints ? AnyShapeStyle(SeqColor.yellow.opacity(0.18)) : AnyShapeStyle(Color.primary.opacity(0.06))))
                .overlay(RoundedRectangle(cornerRadius: TopBarMetrics.cornerRadius)
                    .strokeBorder(memory.chordHints ? AnyShapeStyle(SeqColor.yellow) : AnyShapeStyle(Color.primary.opacity(0.25)), lineWidth: 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(Self.help)
        .accessibilityLabel("Chord hints")
        .accessibilityValue(memory.chordHints ? "on" : "off")
    }
}

/// Tries chords in one place over what was heard when the pointer came, and puts that back again.
@MainActor
struct SequenceChordPreview {
    let creator: SequenceCreator
    let position: Int
    let half: Int
    /// All chords as they were shown.
    let chords: [SequenceChord?]
    private let idea: SequenceCreator.Changes
    private let ideaChords: [SequenceChord?]?
    private let ideaScale: MusicalScale?
    private let picked: Int?
    private let fitted: SequenceFitted?

    private var memory: SequenceEditorMemory {
        .shared
    }

    private var context: SequenceSlotContext {
        creator.context
    }

    init(creator: SequenceCreator, position: Int, half: Int) {
        let memory = SequenceEditorMemory.shared, context = creator.context
        self.creator = creator
        self.position = position
        self.half = half
        chords = memory.shownChords(of: context.slot, in: context.state)
        idea = memory.audition.shown
        ideaChords = memory.auditionedChords
        ideaScale = memory.auditionedScale
        picked = memory.create.picked
        fitted = memory.auditionedFit
    }

    func play(_ chord: SequenceChord?) {
        var new = chords
        new[position] = chords[position].map { $0.replacing(half: half, with: chord) } ?? chord
        // The sequencers in `context` are those of the moment the pointer came, with the idea heard then.
        var real = idea
        for (target, changes) in creator.following(new, from: chords, of: { $0 }) {
            guard let editor = context.editor(for: target) else { continue }
            real.merge(editor.split(changes)) { $0.merging($1) { $1 } }
        }
        guard !real.isEmpty else { return end() }
        creator.play(real, chords: new, scale: ideaScale, picked: picked, fitted: fitted)
    }

    /// What was heard before comes back.
    func end() {
        guard memory.audition.isActive else { return }
        if idea.isEmpty {
            memory.dropIdea(in: context.state)
        } else {
            creator.play(idea, chords: ideaChords, scale: ideaScale, picked: picked, fitted: fitted)
        }
    }
}

/// The chords for the chosen place, right under the chord row: the best ones first, then the rest of the scale, richer
/// ones and a few from outside it. Point to listen, click to take; the choice then moves on to the next place.
struct SequenceChordHints: RestingPatchView {
    let context: SequenceSlotContext
    let editor: SequenceEditing
    /// The pattern whose steps are in view: in All the longest one, in One `editor` itself.
    let grid: SequenceEditing
    /// Taken when the pointer comes over the first chord, put back when it leaves.
    @State private var preview: SequenceChordPreview?
    @State private var pointed: SequenceChord?

    static let height: CGFloat = 80
    private static let chipsWidth: CGFloat = 410
    /// Passing over a chord on the way to another plays nothing.
    private static let pause = Duration.milliseconds(110)

    init(context: SequenceSlotContext, editor: SequenceEditing, grid: SequenceEditing) {
        self.context = context
        self.editor = editor
        self.grid = grid
    }

    /// The chords beside the place; the pattern goes round, so the last one stands before the first.
    private struct Lists {
        let good: [SequenceChordHint]
        let rest: [SequenceChord]
        let richer: [SequenceChordHint]
        let outside: [SequenceChordHint]
        let previous: SequenceChord?
        let next: SequenceChord?

        init(chords: [SequenceChord?], position: Int, half: Int, count: Int, melody: [Int?], scale: MusicalScale, root: Int) {
            let others = (1 ..< max(2, count)).map { (position + $0) % count }.filter { $0 != position }
            // Where two chords share the place, the other of them is one of the neighbours.
            let pair = chords[position].flatMap { $0.isPair ? $0 : nil }
            let next = (half == 0 ? pair?.last : nil) ?? others.lazy.compactMap { chords[$0] }.first?.first
            let previous = (half == 1 ? pair?.first : nil) ?? others.reversed().lazy.compactMap { chords[$0] }.first?.last
            func hints(_ some: [SequenceChord], _ count: Int) -> [SequenceChordHint] {
                SequenceHarmony.hints(among: some, after: previous, before: next, under: melody, scale: scale, root: root, count: count)
            }
            let plain = (0 ..< SequenceHarmony.degreeCount(of: scale)).map(SequenceChord.degree)
            let good = hints(plain, 4)
            self.good = good
            rest = plain.filter { chord in !good.contains { $0.chord == chord } }
            richer = hints(SequenceHarmony.richerChords(in: scale, root: root), 5)
            outside = hints(SequenceHarmony.outsideChords(of: scale), 3)
            self.previous = previous
            self.next = next
        }

        func hint(of chord: SequenceChord) -> SequenceChordHint? {
            (good + richer + outside).first { $0.chord == chord }
        }
    }

    var content: some View {
        let memory = editor.memory
        let chords = preview?.chords ?? memory.shownChords(of: context.slot, in: context.state)
        let steps = context.noteSequencers.map(\.total).max() ?? SequencerLayout.steps
        let position = grid.chordPlace, count = min(chords.count, max(position + 1, steps / SequenceHarmony.stepsPerChord))
        let whole = chords[position], half = whole?.isPair == true ? memory.chordHalf : 0
        let creator = SequenceCreator.forChords(context, beside: editor), melody = creator.leaderNotes(at: position, half: whole?.isPair == true ? half : nil)
        let lists = Lists(chords: chords, position: position, half: half, count: count, melody: melody, scale: memory.scale, root: memory.root)
        let current = whole.map { half == 0 ? $0.first : $0.last }
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 14) {
                // Scales of eight notes have more chords than fit in full size.
                ViewThatFits(in: .horizontal) {
                    chips(lists, current: current, isTight: false)
                    chips(lists, current: current, isTight: true)
                }
                // Squeezed, their frames would get narrower than their names.
                buttons(whole).fixedSize()
                Spacer(minLength: 0)
            }
            HStack(spacing: 14) {
                Text(text(lists, whole: whole, half: half, leader: creator.leader, melody: melody)).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 0)
                if let short = tooShort { longerButton(short).fixedSize() }
                if context.chordVoices.isEmpty { soundButton.fixedSize() }
            }
            .frame(height: TopBarMetrics.controlSide)
        }
        .frame(height: Self.height)
        .task(id: pointed) {
            try? await Task.sleep(for: Self.pause)
            guard !Task.isCancelled else { return }
            if let pointed { listen(to: pointed) } else { end() }
        }
        // Another place or another pattern: what was tried belongs to the old one.
        .onChange(of: position) { end() }
        .onChange(of: half) { end() }
        .onDisappear(perform: end)
    }

    private func chips(_ lists: Lists, current: SequenceChord?, isTight: Bool) -> some View {
        func chip(_ chord: SequenceChord, strength: Int? = nil, isOutside: Bool = false) -> some View {
            self.chip(chord, strength: strength, current: current, isOutside: isOutside, isTight: isTight)
        }
        let spacing: CGFloat = isTight ? 3 : 5
        // Longer and shorter names of chords leave the buttons where they are.
        return ZStack(alignment: .leading) {
            Color.clear.frame(width: Self.chipsWidth, height: 1)
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: spacing) {
                    caption(lists.previous.map { "After \(SequenceCreator.chordName($0))" } ?? "Start with")
                    ForEach(lists.good, id: \.chord) { chip($0.chord, strength: $0.strength) }
                    SeqDivider()
                    ForEach(lists.rest, id: \.self) { chip($0) }
                }
                HStack(spacing: spacing) {
                    caption("Richer")
                    ForEach(lists.richer, id: \.chord) { chip($0.chord) }
                    SeqDivider()
                    ForEach(lists.outside, id: \.chord) { chip($0.chord, isOutside: true) }
                }
            }
            .fixedSize()
        }
    }

    /// A melody that starts again before the chosen place: no chord there can move it.
    private var tooShort: SequenceEditing? {
        context.lineSequencers.first { $0.steps <= grid.chordPlace * SequenceHarmony.stepsPerChord && !editor.memory.held.contains($0.target) }
    }

    private func longerButton(_ short: SequenceEditing) -> some View {
        let steps = context.noteSequencers.map(\.steps).max() ?? SequencerLayout.steps, name = context.name(short)
        return HStack(spacing: 5) {
            Circle().fill(context.lanes(of: short)[0].color).frame(width: 8, height: 8)
            TopBarButton(content: .text("Make \(name) \(steps) steps"), isEnabled: short.partRefusal == nil) {
                end()
                keepHeard()
                creator.lengthen(short)
            }
            .help(short.partRefusal?.text
                ?? "\(name) has \(short.steps) steps and starts again here, so this chord cannot move it. Adds modules that start as a copy of its notes. "
                + "One ⌘Z removes them.")
        }
    }

    private var soundButton: some View {
        TopBarButton(content: .text("+ Chord sound")) {
            end()
            SequenceLoopMaker(creator: .init(context: now, lane: nil)).hearChords()
        }
        .help("Until now only your notes move to the chords. This adds a soft sound that plays the chords themselves.")
    }

    private func buttons(_ whole: SequenceChord?) -> some View {
        let isLocked = editor.memory.chordLocks(of: context.slot, in: context.state).contains(grid.chordPlace), isPair = whole?.isPair == true
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
                TopBarButton(content: .text("Fill the rest"), isEnabled: whole != nil) {
                    end()
                    keepHeard()
                    creator.continueChords()
                }
                .help("Adds the other chords to suit this one. Chords you chose yourself stay; every click is another try.")
                TopBarButton(content: .text("No chord"), isEnabled: whole != nil) { choose(nil) }
                    .help("The notes stay free here")
            }
            HStack(spacing: 5) {
                TopBarButton(content: .text("Passing chord"), isOn: isPair, tint: SeqColor.blue, isEnabled: whole != nil) {
                    end()
                    keepHeard()
                    creator.togglePassingChord(at: grid.chordPlace)
                }
                .help(isPair ? "One chord for all four steps again"
                    : "Two chords in this place, two steps each: the second one leads on to the next chord. Click a half to choose another chord for it.")
                TopBarButton(content: .icon(isLocked ? "lock.fill" : "lock.open"), isOn: isLocked, tint: SeqColor.blue, isEnabled: whole != nil) {
                    end()
                    keepHeard()
                    editor.memory.toggleChordLock(grid.chordPlace, slot: context.slot, in: context.state)
                }
                .help(ChordRow.lockHelp)
                .accessibilityLabel("Lock this chord")
            }
        }
    }

    /// One line for the chord under the pointer, or what to do.
    private func text(_ lists: Lists, whole: SequenceChord?, half: Int, leader: SequenceEditing?, melody: [Int?]) -> String {
        let span = SequenceHarmony.stepsPerChord, isPair = whole?.isPair == true
        let steps = grid.chordPlace * span + half * span / 2
        if pointed == nil, let short = tooShort {
            return "Steps \(steps + 1)–\(steps + (isPair ? span / 2 : span)): \(context.name(short)) has only \(short.steps) steps, so this chord does not move it"
        }
        guard let pointed else { return "Steps \(steps + 1)–\(steps + (isPair ? span / 2 : span)): point to a chord to hear "
            + (context.chordVoices.isEmpty ? "your notes fitted to it" : "it") + ", click to take it"
            + (leader.map { ". The best ones suit \(context.name($0)) too" } ?? "")
        }
        let name = "\(SequenceCreator.chordName(pointed)) (\(SequenceCreator.chordNotes(pointed)))"
        let held = leader.flatMap { leader in
            SequenceHarmony.held(of: melody, by: pointed, scale: editor.memory.scale, root: editor.memory.root)
                .map { "; has \($0.notes) of \($0.all) notes of \(context.name(leader))" }
        } ?? ""
        guard let hint = lists.hint(of: pointed) else { return "\(name): in the scale, \(leader == nil ? "not the easiest step from here" : "others go better here")\(held)" }
        let reason = hint.text(home: SequenceCreator.chordName(.degree(0)), next: lists.next.map { SequenceCreator.chordName($0) })
        guard lists.outside.contains(where: { $0.chord == pointed }) else { return "\(name): \(reason)\(held)" }
        return "\(name), outside the scale: " + (context.keptNotes == nil ? reason + held : "Keep in key is on, so the G2 moves its odd notes back")
    }

    private func caption(_ text: String) -> some View {
        Text(text).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
            // The chords then start right under the first step.
            .frame(width: labelWidth - 5, alignment: .leading)
    }

    /// The colour is that of the chord in the row above; the dots say how well it goes here.
    private func chip(_ chord: SequenceChord, strength: Int?, current: SequenceChord?, isOutside: Bool, isTight: Bool) -> some View {
        let name = SequenceCreator.chordName(chord), isPointed = pointed == chord
        return Button { choose(chord) } label: {
            HStack(spacing: 5) {
                Text(name).font(.system(size: 12, weight: .semibold)).lineLimit(1).fixedSize()
                if let strength {
                    HStack(spacing: 2) {
                        ForEach(0 ..< 3, id: \.self) { Circle().fill(Color.primary.opacity($0 < strength ? 0.85 : 0.2)).frame(width: 4, height: 4) }
                    }
                }
            }
            .padding(.horizontal, isTight ? 4 : 7)
            .frame(minWidth: isTight ? 24 : 30, minHeight: 22)
            .background(RoundedRectangle(cornerRadius: 5).fill(LaneColor.chord(chord).opacity(isPointed ? 0.75 : strength == nil ? 0.2 : 0.4)))
            .overlay(RoundedRectangle(cornerRadius: 5)
                .strokeBorder(current == chord ? SeqColor.blue : isPointed ? Color.primary.opacity(0.6) : SeqColor.rim,
                              style: StrokeStyle(lineWidth: current == chord ? 2 : 1, dash: isOutside && current != chord ? [3, 2] : [])))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .onHover { inside in
            if inside { pointed = chord } else if pointed == chord { pointed = nil }
        }
        .accessibilityLabel(strength.map { "\(name), goes \($0) of 3" } ?? name)
    }

    // MARK: Actions

    /// Read again: what was tried has just been taken back.
    private var now: SequenceSlotContext {
        SequenceSlotContext(state: context.state, slot: context.slot, current: editor.target)
    }

    private var creator: SequenceCreator {
        .forChords(now, beside: editor)
    }

    private func listen(to chord: SequenceChord) {
        // ⌘Z while the pointer is over the chords takes back what is heard, so the next one starts from the pattern.
        let known = editor.memory.audition.isActive ? preview : nil
        let preview = known ?? SequenceChordPreview(creator: creator, position: grid.chordPlace, half: grid.chordHalf(in: context))
        self.preview = preview
        preview.play(chord)
    }

    private func end() {
        preview?.end()
        preview = nil
    }

    /// An idea that was heard before the chord was changed becomes the pattern, as with every other edit.
    private func keepHeard() {
        if editor.memory.audition.isActive { editor.memory.keepIdea(slot: context.slot, in: context.state) }
    }

    private func choose(_ chord: SequenceChord?) {
        pointed = nil
        end()
        keepHeard()
        let half = grid.chordHalf(in: context), place = grid.chordPlace
        let isPair = editor.memory.chords(of: context.slot, in: context.state)[place]?.isPair == true
        creator.setChord(chord, at: place, half: half)
        guard chord != nil else { return }
        // On to the next place of the steps shown, so a row of chords is a row of clicks.
        if isPair, half == 0 {
            editor.memory.chordHalf = 1
        } else {
            editor.memory.chordPlace = min(place + 1, grid.chordSpan.upperBound - 1)
            editor.memory.chordHalf = 0
        }
    }
}

extension SequenceEditing {
    /// The place in the chord row the hints are for: always one of the steps shown.
    var chordPlace: Int {
        let span = chordSpan.clamped(to: SequenceEditorMemory.noChords.indices)
        return min(max(memory.chordPlace, span.lowerBound), span.upperBound - 1)
    }

    /// Which chord of that place, when there are two.
    func chordHalf(in context: SequenceSlotContext) -> Int {
        memory.shownChords(of: context.slot, in: context.state)[chordPlace]?.isPair == true ? memory.chordHalf : 0
    }
}
