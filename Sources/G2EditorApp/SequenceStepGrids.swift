// SequenceStepGrids.swift
// The step surfaces of the Sequence Editor: notes, bars, on/off cells, locks and chords. All of them draw
// columns of the same width, so a step lines up from the chords down to Prob %. Orange = a step the idea being
// heard has changed.
// → [[Docs/ui/sequence-editor-redesign]]

import G2Core
import G2EditorCore
import SwiftUI

/// Hold ⇧ while dragging a bar: the grabbed step then moves by exactly one unit per few points
/// from where it was (user's idea 2026-11-16) instead of jumping to the pointer.
struct FineDrag {
    let step: Int
    let startValue: Int
    let startY: CGFloat

    func value(at y: CGFloat) -> Int {
        max(0, min(127, startValue + Int(((startY - y) / 2.5).rounded())))
    }
}

struct Stroke {
    var active = false
    var gateValue = 1
}

/// Which steps differ from the pattern that comes back with Back.
struct StepChanges {
    private var values: [Bool] = []
    private var gates: [Bool] = []

    @MainActor
    init(_ editor: SequenceEditing) {
        guard editor.memory.audition.isActive else {
            return
        }
        let old = editor.original
        gates = zip(old.gates, editor.gates).map { $0 != $1 }
        values = editor.layout.kind == .event ? gates : zip(gates, zip(old.values, editor.values)).map { $0 || $1.0 != $1.1 }
    }

    func contains(_ step: Int) -> Bool {
        values.indices.contains(step) && values[step]
    }

    /// Whether the step was switched on or off; a new note or value alone does not count.
    func switched(_ step: Int) -> Bool {
        gates.indices.contains(step) && gates[step]
    }
}

/// A note or a hit: filled when it plays, a dashed outline when its step is off.
func drawNote(_ context: GraphicsContext, rect: CGRect, color: Color, plays: Bool, radius: CGFloat = 3) {
    if plays {
        context.fill(Path(roundedRect: rect, cornerRadius: radius), with: .color(color))
    } else {
        context.stroke(Path(roundedRect: rect.insetBy(dx: 0.75, dy: 0.75), cornerRadius: radius), with: .color(color),
                       style: StrokeStyle(lineWidth: 1.2, dash: [3, 2]))
    }
}

/// A note that plays, by how it sits on the chord above it; orange around it = the idea being heard changes it. The
/// tense ones have a dark stripe too, so they do not depend on the colour alone.
func drawNote(_ context: GraphicsContext, rect: CGRect, tension: SequenceTension, changed: Bool, radius: CGFloat = 3) {
    let shape = Path(roundedRect: rect, cornerRadius: radius)
    context.fill(shape, with: .color(SeqColor.tension(tension)))
    if tension == .tense {
        let height = max(1.5, rect.height * 0.2)
        context.fill(Path(CGRect(x: rect.minX, y: rect.midY - height / 2, width: rect.width, height: height)), with: .color(.black.opacity(0.75)))
    }
    if changed {
        context.stroke(Path(roundedRect: rect.insetBy(dx: 0.75, dy: 0.75), cornerRadius: radius), with: .color(SeqColor.orange), lineWidth: 1.5)
    }
}

/// How the notes of a pattern sit on the chords above them.
struct StepTensions {
    /// For every half of a place in the chord row: a place can hold two chords.
    private let tones: [Set<Int>]
    private let firstStep: Int
    private static let half = SequenceHarmony.stepsPerChord / 2

    @MainActor
    init(_ editor: SequenceEditing) {
        let memory = editor.memory
        firstStep = editor.firstStep
        tones = memory.shownChords(of: editor.target.slot, in: editor.state).flatMap { chord in
            [chord?.first, chord?.last].map { half in
                Set(half.map { SequenceHarmony.pitchClasses(of: $0, scale: memory.scale, root: memory.root) } ?? [])
            }
        }
    }

    /// `nil` where no chord is set.
    func callAsFunction(_ step: Int, note: Int) -> SequenceTension? {
        let position = (firstStep + step) / Self.half
        guard tones.indices.contains(position), !tones[position].isEmpty else { return nil }
        return SequenceTension(note: note, chord: tones[position])
    }
}

/// What the colours of the notes mean.
struct TensionLegend: View {
    var body: some View {
        HStack(spacing: 14) {
            Color.clear.frame(width: labelWidth - 14, height: 1)
            ForEach(SequenceTension.allCases) { tension in
                HStack(spacing: 5) {
                    Canvas { context, size in drawNote(context, rect: CGRect(origin: .zero, size: size), tension: tension, changed: false) }
                        .frame(width: 16, height: 9)
                    Text(tension.rawValue).font(.system(size: 11)).foregroundStyle(.secondary)
                }
                .help(tension.help)
            }
            Spacer(minLength: 0)
        }
        .frame(height: 14)
    }
}

extension SequenceTension {
    var help: String {
        switch self {
        case .rest: "A note of the chord above it: it sounds settled"
        case .leaning: "A whole tone beside a note of the chord: it pulls a little"
        case .tense: "A half tone beside a note of the chord: it clashes and wants to move on. Short, between the beats, it gives the melody its spice."
        }
    }
}

/// Steps of a shorter pattern that goes round again beside a longer one.
let repeatedOpacity = 0.45

/// The empty background of a step; every other beat is a shade lighter.
func drawColumn(_ context: GraphicsContext, rect: CGRect, step: Int, radius: CGFloat = 2) {
    context.fill(Path(roundedRect: rect, cornerRadius: radius), with: .color(step / 4 % 2 == 0 ? SeqColor.grid : SeqColor.gridAlt))
}

struct RowLabel: View {
    let text: String

    var body: some View {
        Text(text).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            .frame(width: labelWidth, alignment: .leading)
    }
}

// MARK: - Chords and locks

/// The chords above the notes, one to four steps. Choosing one moves the notes under it to its nearest notes, in every note
/// sequencer that is not on Hold.
struct ChordRow: RestingPatchView {
    let context: SequenceSlotContext
    let editor: SequenceEditing
    /// The pattern whose steps are in view: in All the longest one, in One `editor` itself.
    let grid: SequenceEditing
    var leading = labelWidth

    /// Narrower than this a chord cannot hold its own name.
    private static let nameWidth: CGFloat = 26

    var content: some View {
        let memory = editor.memory
        let shown = memory.shownChords(of: context.slot, in: context.state)
        let kept = memory.chords(of: context.slot, in: context.state)
        let span = grid.chordSpan.clamped(to: shown.indices)
        HStack(spacing: 0) {
            HStack(spacing: 2) {
                Text("Chord").font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 0)
                ChordHintsButton()
            }
            .padding(.trailing, 4)
            .frame(width: leading, alignment: .leading)
            GeometryReader { geometry in
                let width = geometry.size.width / CGFloat(max(1, span.count))
                let named = width >= Self.nameWidth
                HStack(spacing: 0) {
                    // By place in the row, not by chord: the next 16 steps then reuse the menus, which are slow to make (#256).
                    ForEach(0 ..< span.count, id: \.self) { place in
                        let position = span.lowerBound + place
                        self.place(shown[position], at: position, width: width,
                                   changed: memory.audition.isActive && shown[position] != kept[position])
                            .frame(width: width)
                    }
                }
                if !named { names(Array(shown[span]), width: width) }
            }
        }
        .frame(height: 26)
    }

    /// Wide enough for a padlock beside the name.
    private static let lockWidth: CGFloat = 76

    /// A place of the row: one chord, or two of half the length.
    private func place(_ chord: SequenceChord?, at position: Int, width: CGFloat, changed: Bool) -> some View {
        let halves = chord?.halves.map(Optional.some) ?? [nil], own = width / CGFloat(halves.count)
        return HStack(spacing: 0) {
            ForEach(halves.indices, id: \.self) { half in
                cell(halves[half], of: chord, at: position, half: half, named: own >= Self.nameWidth, changed: changed).frame(width: own)
            }
        }
        .overlay(alignment: .trailing) { padlock(chord, at: position, width: width) }
    }

    @ViewBuilder
    private func padlock(_ chord: SequenceChord?, at position: Int, width: CGFloat) -> some View {
        let isLocked = editor.memory.chordLocks(of: context.slot, in: context.state).contains(position)
        if chord != nil, width >= Self.lockWidth {
            Button { toggleLock(position) } label: {
                Image(systemName: isLocked ? "lock.fill" : "lock.open").font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white.opacity(isLocked ? 1 : 0.4))
                    .frame(width: 22, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.trailing, 3)
            .help(Self.lockHelp)
            .accessibilityLabel(isLocked ? "Unlock this chord" : "Lock this chord")
        } else if chord != nil, isLocked, width >= Self.nameWidth {
            Image(systemName: "lock.fill").font(.system(size: 7)).foregroundStyle(.white)
                .frame(maxHeight: .infinity, alignment: .top).padding(.top, 3).padding(.trailing, 4)
                .allowsHitTesting(false)
        }
    }

    static let lockHelp = "A locked chord stays when you fill the rest, try ideas, a progression or a row, or fit chords to a melody. Your own click still changes it."

    private func cell(_ chord: SequenceChord?, of whole: SequenceChord?, at position: Int, half: Int, named: Bool, changed: Bool) -> some View {
        let name = chord.map { SequenceCreator.chordName($0) }, isPair = whole?.isPair == true
        let span = SequenceHarmony.stepsPerChord, first = position * span + (isPair ? half * span / 2 : 0) + 1
        let steps = "steps \(first)–\(first + (isPair ? span / 2 : span) - 1)"
        let isChosen = editor.memory.chordHints && grid.chordPlace == position && (!isPair || editor.memory.chordHalf == half)
        let label = Text(named ? name ?? "–" : "")
            .font(.system(size: 13, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.6)
            .foregroundStyle(chord == nil ? Color.secondary : .white)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(RoundedRectangle(cornerRadius: named ? 4 : 2)
                .fill(chord.map(LaneColor.chord) ?? SeqColor.empty))
            .overlay(RoundedRectangle(cornerRadius: named ? 4 : 2)
                .strokeBorder(changed ? SeqColor.orange : SeqColor.rim, lineWidth: changed ? 1.5 : 1))
            .contentShape(Rectangle())
            // The hints are for this place.
            .overlay {
                if isChosen { RoundedRectangle(cornerRadius: named ? 6 : 3).strokeBorder(SeqColor.blue, lineWidth: 2).padding(-2) }
            }
        return Group {
            if editor.memory.chordHints {
                Button {
                    editor.memory.chordPlace = position
                    editor.memory.chordHalf = half
                } label: { label }
            } else {
                Menu { menu(whole, at: position, half: half) } label: { label }
                    .menuStyle(.button)
                    .menuIndicator(.hidden)
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, named ? StepCell.gap / 2 : 0.5)
        .accessibilityLabel("Chord of \(steps): \(name ?? "none")")
        .help("\(name.map { "\($0), the chord" } ?? "Chord") of \(steps). The notes under it move to its nearest notes; + Chord sound plays the chord itself.")
    }

    @ViewBuilder
    private func menu(_ whole: SequenceChord?, at position: Int, half: Int) -> some View {
        Button("No chord") { choose(nil, at: position, half: half) }
        Divider()
        ForEach(0 ..< SequenceHarmony.degreeCount(of: editor.memory.scale), id: \.self) { degree in
            let chord = SequenceChord.degree(degree)
            Button("\(degree + 1)  \(SequenceCreator.chordName(chord))   (\(SequenceCreator.chordNotes(chord)))") { choose(chord, at: position, half: half) }
        }
        if let whole {
            Divider()
            Button(whole.isPair ? "One chord for all four steps" : "Add a passing chord (two steps each)") {
                editor.settle()
                SequenceCreator.forChords(context, beside: editor).togglePassingChord(at: position)
            }
            Toggle("Lock this chord", isOn: .init(get: { editor.memory.chordLocks(of: context.slot, in: context.state).contains(position) },
                                                  set: { _ in toggleLock(position) }))
        }
        if context.chordVoices.isEmpty {
            Divider()
            Button("+ Chord sound (three sequencers play the chords)") { SequenceLoopMaker(creator: .init(context: context, lane: nil)).hearChords() }
        }
    }

    private func toggleLock(_ position: Int) {
        // The lock is for the chord that is seen.
        editor.settle()
        editor.memory.toggleChordLock(position, slot: context.slot, in: context.state)
    }

    /// The whole of a long chain: one name over every group of the same chord that is wide enough for it.
    private func names(_ chords: [SequenceChord?], width: CGFloat) -> some View {
        ForEach(SequenceHarmony.runs(of: chords), id: \.lowerBound) { run in
            if let chord = chords[run.lowerBound], CGFloat(run.count) * width >= Self.nameWidth {
                Text(SequenceCreator.chordName(chord))
                    .font(.system(size: 13, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.6)
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.6), radius: 1)
                    .frame(width: CGFloat(run.count) * width, height: 26)
                    .offset(x: CGFloat(run.lowerBound) * width)
            }
        }
        .allowsHitTesting(false)
    }

    private func choose(_ chord: SequenceChord?, at position: Int, half: Int) {
        editor.settle()
        SequenceCreator.forChords(context, beside: editor).setChord(chord, at: position, half: half)
    }
}

/// Step numbers with their locks.
struct LockRow: RestingPatchView {
    let editor: SequenceEditing
    var leading = labelWidth
    var title = "Lock"
    var grouped = false

    var content: some View {
        HStack(spacing: 0) {
            Text(title).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                .frame(width: leading, alignment: .leading)
            GeometryReader { geometry in
                let locks = editor.locks
                let numberEvery = Self.numberEvery(StepCell.rect(0, in: geometry.size, columns: editor.gridSteps, grouped: grouped).width)
                ForEach(0 ..< editor.steps, id: \.self) { step in
                    let locked = locks.contains(step), number = editor.firstStep + step + 1
                    let cell = StepCell.rect(step, in: geometry.size, columns: editor.gridSteps, grouped: grouped)
                    // No room for both in a narrow column: the number stays, orange when locked.
                    let narrow = cell.width < 30
                    Button { editor.toggleLock(step) } label: {
                        HStack(spacing: 3) {
                            if !narrow {
                                Image(systemName: locked ? "lock.fill" : "lock.open")
                                    .font(.system(size: 9))
                                    .foregroundStyle(locked ? SeqColor.lock : Color.secondary.opacity(0.6))
                            }
                            Text(step % numberEvery == 0 ? "\(number)" : "")
                                .font(.system(size: 11, weight: step % 4 == 0 ? .semibold : .regular).monospacedDigit())
                                .fixedSize()
                                .foregroundStyle(narrow && locked ? SeqColor.lock : step < editor.length ? Color.primary.opacity(0.75) : Color.secondary.opacity(0.5))
                        }
                        .frame(width: cell.width, height: cell.height)
                        .opacity(editor.isRepeat(step) ? 0.5 : 1)
                        .background(RoundedRectangle(cornerRadius: 3).fill(locked ? SeqColor.lock.opacity(0.22) : .clear))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .position(x: cell.midX, y: cell.midY)
                    .help(locked ? "Unlock step \(number)" : "Lock step \(number): ideas, Paste, presets and Clear leave it alone")
                }
            }
            .stepMenu(editor)
        }
        .frame(height: 20)
    }

    /// Very narrow columns: one number to a beat, to two, or to as many as three digits need (256 steps ran together).
    private static func numberEvery(_ column: CGFloat) -> Int {
        guard column < 14 else { return 1 }
        var every = column < 7 ? 8 : 4
        while CGFloat(every) * column < 24, every < SequencerLayout.mostSteps {
            every *= 2
        }
        return every
    }
}

// MARK: - Notes

/// Scroll wheel and two-finger scrolling over a piano roll: reports how many semitones to move the
/// window (positive = higher notes, as the content moves down). Reads the events with a local monitor,
/// because the drawing view above it would swallow them; only events inside its own bounds count.
struct NoteScrollWheel: NSViewRepresentable {
    let rowHeight: CGFloat
    let onScroll: (Int) -> Void

    final class Coordinator {
        var monitor: Any?
        weak var view: NSView?
        var accumulated: CGFloat = 0
        var rowHeight: CGFloat = 12
        var onScroll: (Int) -> Void = { _ in }

        deinit {
            if let monitor { NSEvent.removeMonitor(monitor) }
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        let coordinator = context.coordinator
        coordinator.view = view
        coordinator.monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak coordinator] event in
            guard let coordinator, let view = coordinator.view, event.window === view.window,
                  view.bounds.contains(view.convert(event.locationInWindow, from: nil)) else { return event }
            // A trackpad reports points; a wheel reports lines — three rows to a click.
            let points = event.hasPreciseScrollingDeltas
                ? event.scrollingDeltaY : event.scrollingDeltaY * 3 * coordinator.rowHeight
            coordinator.accumulated += points
            let rows = Int(coordinator.accumulated / coordinator.rowHeight)
            if rows != 0 {
                coordinator.accumulated -= CGFloat(rows) * coordinator.rowHeight
                coordinator.onScroll(rows)
            }
            return nil
        }
        return view
    }

    func updateNSView(_: NSView, context: Context) {
        context.coordinator.rowHeight = max(1, rowHeight)
        context.coordinator.onScroll = onScroll
    }
}

/// The notes of a SeqNote: a keyboard on the left, the notes of the chord above each step in its colour, and the
/// name above every note. A note outside the view stands as a sign with its name at the edge.
struct NoteRoll: RestingPatchView {
    let editor: SequenceEditing
    let color: Color
    /// Above the steps shown, one to four steps.
    let chords: ArraySlice<SequenceChord?>
    @State private var stroke = Stroke()
    @State private var pointer: CGPoint?
    /// Lowest note shown when a drag on the keyboard began.
    @State private var dragStartLow: Int?

    var content: some View {
        let low = editor.lowNote
        let rows = editor.visibleNotes
        HStack(spacing: 0) {
            GeometryReader { geometry in
                let rowHeight = geometry.size.height / CGFloat(max(1, rows))
                NoteKeyboard(editor: editor, color: color, low: low, rows: rows)
                    .gesture(scrollDrag(rowHeight: rowHeight))
                    .background(NoteScrollWheel(rowHeight: rowHeight) { editor.scrollNotes(by: $0) })
                    .help("Drag or scroll to see higher and lower notes")
            }
            .frame(width: labelWidth - 6)
            .padding(.trailing, 6)

            GeometryReader { geometry in
                ZStack(alignment: .topLeading) {
                    Canvas { context, size in draw(context, size: size, low: low, rows: rows) }
                        .gesture(drawGesture(size: geometry.size, low: low, rows: rows))
                        .onContinuousHover { phase in
                            if case let .active(point) = phase { pointer = point } else { pointer = nil }
                        }
                    readout(in: geometry.size, low: low, rows: rows)
                }
                .stepMenu(editor)
                .background(NoteScrollWheel(rowHeight: geometry.size.height / CGFloat(max(1, rows))) {
                    editor.scrollNotes(by: $0)
                })
            }
        }
    }

    private func draw(_ context: GraphicsContext, size: CGSize, low: Int, rows: Int) {
        let memory = editor.memory
        let rowHeight = size.height / CGFloat(rows)
        let values = editor.values, gates = editor.gates
        let changes = StepChanges(editor)
        let top = low + rows - 1
        let inScale = (0 ..< 12).map { memory.scale.contains($0, root: memory.root) }
        let shown = Array(chords)
        let above = (0 ..< editor.steps).map { SequenceHarmony.chord(above: $0, of: shown) }
        let tones = Set(above.compactMap(\.self)).reduce(into: [SequenceChord: Set<Int>]()) {
            $0[$1] = Set(SequenceHarmony.pitchClasses(of: $1, scale: memory.scale, root: memory.root))
        }
        let tensions = StepTensions(editor)
        func draw(_ step: Int, in rect: CGRect) {
            let plays = gates[step] != 0, changed = changes.contains(step)
            if plays, let tension = tensions(step, note: values[step]) {
                drawNote(context, rect: rect, tension: tension, changed: changed)
            } else {
                drawNote(context, rect: rect, color: changed ? SeqColor.orange : color, plays: plays)
            }
        }
        for step in 0 ..< editor.steps {
            let column = StepCell.rect(step, in: size, columns: editor.gridSteps)
            let chord = step / SequenceHarmony.stepsPerChord
            for index in 0 ..< rows {
                let pitch = (top - index) % 12
                let rect = CGRect(x: column.minX, y: CGFloat(index) * rowHeight + 0.5, width: column.width, height: rowHeight - 1)
                context.fill(Path(rect), with: .color(!inScale[pitch] ? SeqColor.offScale : chord % 2 == 0 ? SeqColor.grid : SeqColor.gridAlt))
                if let above = above[step], tones[above]?.contains(pitch) == true {
                    context.fill(Path(rect), with: .color(LaneColor.chord(above).opacity(0.5)))
                }
            }
        }
        let label: CGFloat = 14
        for step in 0 ..< editor.steps {
            let column = StepCell.rect(step, in: size, columns: editor.gridSteps)
            let note = values[step], plays = gates[step] != 0
            let text = Text(NoteName.name(note)).font(.system(size: 11, weight: .semibold))
            guard note >= low, note <= top else {
                let above = note > top
                let sign = CGRect(x: column.minX, y: above ? 0 : size.height - 17, width: column.width, height: 17)
                // Only a sign that points to the note: without a fill, so it does not look like a note that stands here.
                let ink = Color.primary.opacity(plays ? 0.9 : 0.45)
                context.fill(Path(roundedRect: sign, cornerRadius: 3), with: .color(SeqColor.field))
                context.stroke(Path(roundedRect: sign.insetBy(dx: 0.5, dy: 0.5), cornerRadius: 3), with: .color(changes.contains(step) ? SeqColor.orange : ink),
                               style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
                let arrow = Text(above ? "↑" : "↓").font(.system(size: 11, weight: .bold))
                context.draw((column.width >= 22 ? arrow + Text(" ") + text : arrow).foregroundStyle(ink), at: CGPoint(x: sign.midX, y: sign.midY))
                continue
            }
            let rect = CGRect(x: column.minX, y: CGFloat(top - note) * rowHeight + 0.5, width: column.width, height: rowHeight - 1)
            draw(step, in: rect)
            if column.width >= 22 {
                context.draw(text.foregroundStyle(Color.primary.opacity(plays ? 1 : 0.55)),
                             at: CGPoint(x: rect.midX, y: rect.minY >= label ? rect.minY - label / 2 : rect.maxY + label / 2))
            }
        }
        shadeBeyondLength(context: context, size: size, columns: editor.gridSteps, length: editor.length)
    }

    /// "A3 (57)" next to the pointer — the note a click would write (after Snap drawing).
    @ViewBuilder
    private func readout(in size: CGSize, low: Int, rows: Int) -> some View {
        if let pointer, let note = note(at: pointer, size: size, low: low, rows: rows) {
            Text("\(NoteName.name(note)) (\(note))")
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .foregroundStyle(.white)
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background(RoundedRectangle(cornerRadius: 4).fill(Color.black.opacity(0.82)))
                .offset(x: min(max(pointer.x + 12, 0), size.width - 70), y: max(pointer.y - 26, 0))
                .allowsHitTesting(false)
        }
    }

    private func note(at point: CGPoint, size: CGSize, low: Int, rows: Int) -> Int? {
        let index = Int(point.y / (size.height / CGFloat(rows)))
        guard (0 ..< rows).contains(index), point.y >= 0, (0 ..< size.width).contains(point.x) else { return nil }
        let note = low + rows - 1 - index
        let memory = editor.memory
        return memory.snapDrawing ? memory.scale.snapped(note, root: memory.root) : note
    }

    /// Dragging the keyboard moves the notes with the pointer: down shows higher notes, up lower ones.
    private func scrollDrag(rowHeight: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { drag in
                let start = dragStartLow ?? editor.lowNote
                dragStartLow = start
                guard rowHeight > 0 else { return }
                editor.setLowNote(start + Int((drag.translation.height / rowHeight).rounded()))
            }
            .onEnded { _ in dragStartLow = nil }
    }

    /// A drawn note also switches its step on.
    private func drawGesture(size: CGSize, low: Int, rows: Int) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { drag in
                pointer = drag.location
                if !stroke.active {
                    stroke.active = true
                    editor.beginStroke()
                }
                guard let step = StepCell.step(at: drag.location.x, width: size.width, columns: editor.gridSteps, steps: editor.steps),
                      let note = note(at: drag.location, size: size, low: low, rows: rows) else { return }
                editor.setStep(row: 0, step: step, value: note)
                editor.setStep(row: 1, step: step, value: 1)
            }
            .onEnded { _ in
                stroke.active = false
                editor.endStroke()
            }
    }
}

/// The keys left of the notes: those the pattern plays in its colour, the one sounding now bright, those outside
/// the scale grey.
private struct NoteKeyboard: RestingPatchView {
    let editor: SequenceEditing
    let color: Color
    let low: Int
    let rows: Int

    var content: some View {
        let memory = editor.memory
        let values = editor.values, gates = editor.gates
        let played = Set((0 ..< editor.length).filter { gates[$0] != 0 }.map { values[$0] })
        let step = SequencePlayhead.column(of: editor)
        let sounding = step.flatMap { gates[$0] != 0 ? values[$0] : nil }
        Canvas { context, size in
            let rowHeight = size.height / CGFloat(rows)
            for index in 0 ..< rows {
                let note = low + rows - 1 - index
                let rect = CGRect(x: 0, y: CGFloat(index) * rowHeight + 0.5, width: size.width, height: rowHeight - 1)
                let inScale = memory.scale.contains(note, root: memory.root)
                let lit: Color? = note == sounding ? SeqColor.ice : played.contains(note) ? color : nil
                if NoteName.isBlack(note) {
                    // A black key sits on the white strip behind it, so the gap between white keys stays.
                    context.fill(Path(rect), with: .color(Color(white: 0.9)))
                    let key = CGRect(x: 0, y: rect.minY, width: size.width * 0.6, height: rect.height)
                    context.fill(Path(key), with: .color(lit ?? Color(white: inScale ? 0.09 : 0.32)))
                } else {
                    context.fill(Path(rect), with: .color(lit ?? Color(white: inScale ? 0.9 : 0.58)))
                }
                if note % 12 == 0 || (lit != nil && rowHeight >= 11) {
                    context.draw(Text(NoteName.name(note)).font(.system(size: min(11, max(8, rowHeight - 2)), weight: .semibold))
                        .foregroundStyle(Color.black), at: CGPoint(x: size.width - 4, y: rect.midY), anchor: .trailing)
                }
            }
        }
    }
}

// MARK: - Bars

/// Bars of a SeqVal, SeqLev or SeqCtr, and of Prob %.
struct StepBars: RestingPatchView {
    let editor: SequenceEditing
    let color: Color
    /// Steps drawn weakly because they do not trigger (their value still comes out); `nil` = the sequencer's own steps.
    var gates: [Int]?
    var length: Int?
    /// Prob %: the number stands in the middle of the step, as a percentage.
    var percent = false
    /// Drum rows: groups of four.
    var grouped = false
    @State private var stroke = Stroke()
    @State private var fine: FineDrag?

    var content: some View {
        GeometryReader { geometry in
            Canvas { context, size in draw(context, size: size) }
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { edit($0.location, size: geometry.size) }
                    .onEnded { _ in
                        stroke.active = false
                        fine = nil
                        editor.endStroke()
                    })
                .stepMenu(editor, isOn: !percent)
        }
    }

    private func edit(_ point: CGPoint, size: CGSize) {
        if !stroke.active {
            stroke.active = true
            editor.beginStroke()
        }
        guard let step = StepCell.step(at: point.x, width: size.width, columns: editor.gridSteps, steps: editor.steps), size.height > 0 else { return }
        if FineAdjust.isHeld {
            if fine == nil { fine = FineDrag(step: step, startValue: editor.values[step], startY: point.y) }
            if let fine { editor.setStep(row: 0, step: fine.step, value: fine.value(at: point.y)) }
            return
        }
        fine = nil
        editor.setStep(row: 0, step: step, value: max(0, min(127, Int(((1 - point.y / size.height) * 127).rounded()))))
    }

    private func draw(_ context: GraphicsContext, size: CGSize) {
        let bipolar = !percent && editor.isBipolar
        let zero = bipolar ? size.height * (1 - 64.0 / 127) : size.height
        let values = editor.values, gates = gates ?? editor.gates
        let changes = StepChanges(editor)
        for step in 0 ..< editor.steps {
            let column = StepCell.rect(step, in: size, columns: editor.gridSteps, grouped: grouped)
            drawColumn(context, rect: column, step: step)
            var context = context
            if editor.isRepeat(step) { context.opacity = repeatedOpacity }
            let plays = gates.indices.contains(step) && gates[step] != 0
            let level = size.height * (1 - CGFloat(values[step]) / 127)
            let bar = CGRect(x: column.minX, y: min(level, zero, size.height - 3), width: column.width, height: max(3, abs(zero - level)))
            let tint = !percent && changes.contains(step) ? SeqColor.orange : color
            context.fill(Path(roundedRect: bar, cornerRadius: 2), with: .color(tint.opacity(plays ? 0.85 : percent ? 0.3 : 0.55)))
            guard column.width >= 22 else { continue }
            let text = percent ? "\(Int((Double(values[step]) * 100 / 127).rounded()))"
                : editor.layout.displayValue(values[step], bipolar: bipolar)
            let y = percent ? size.height / 2 : bar.minY >= 15 ? bar.minY - 8 : bar.minY + 9
            context.draw(Text(text).font(.system(size: percent && column.width < 28 ? 9 : 11, weight: .semibold).monospacedDigit())
                .foregroundStyle(Color.primary.opacity(plays ? 0.95 : 0.5)), at: CGPoint(x: column.midX, y: y))
        }
        if bipolar {
            context.stroke(Path { $0.move(to: CGPoint(x: 0, y: zero))
                $0.addLine(to: CGPoint(x: size.width, y: zero))
            }, with: .color(.gray.opacity(0.6)), lineWidth: 1)
        }
        shadeBeyondLength(context: context, size: size, columns: editor.gridSteps, length: length ?? editor.length)
    }
}

/// The notes of a SeqNote as bars at their height, for the All view. The range is frozen while a stroke is drawn, so
/// the picture does not jump under the mouse.
struct NoteStrip: RestingPatchView {
    let editor: SequenceEditing
    let color: Color
    @State private var stroke = Stroke()
    @State private var frozenRange: ClosedRange<Int>?

    private var liveRange: ClosedRange<Int> {
        let played = editor.playedValues
        let low = max(0, (played.min() ?? 0) - 3)
        return low ... max(low + 6, min(127, (played.max() ?? 127) + 3))
    }

    var content: some View {
        let range = frozenRange ?? liveRange
        GeometryReader { geometry in
            Canvas { context, size in draw(context, size: size, range: range) }
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        if !stroke.active {
                            stroke.active = true
                            frozenRange = liveRange
                            editor.beginStroke()
                        }
                        let size = geometry.size
                        guard let step = StepCell.step(at: drag.location.x, width: size.width, columns: editor.gridSteps, steps: editor.steps),
                              size.height > 0 else { return }
                        let level = max(0, min(1, 1 - drag.location.y / size.height))
                        let value = range.lowerBound + Int((level * CGFloat(range.count - 1)).rounded())
                        let memory = editor.memory
                        editor.setStep(row: 0, step: step,
                                       value: max(0, min(127, memory.snapDrawing ? memory.scale.snapped(value, root: memory.root) : value)))
                    }
                    .onEnded { _ in
                        stroke.active = false
                        frozenRange = nil
                        editor.endStroke()
                    })
                .stepMenu(editor)
        }
    }

    private func draw(_ context: GraphicsContext, size: CGSize, range: ClosedRange<Int>) {
        let values = editor.values, gates = editor.gates
        let changes = StepChanges(editor)
        let tensions = StepTensions(editor)
        // A tall row: thicker notes, up to the height of one semitone.
        let height = min(14, max(7, size.height / CGFloat(range.count) * 0.8))
        for step in 0 ..< editor.steps {
            let column = StepCell.rect(step, in: size, columns: editor.gridSteps)
            drawColumn(context, rect: column, step: step)
            var context = context
            if editor.isRepeat(step) { context.opacity = repeatedOpacity }
            let plays = gates[step] != 0
            let level = max(0, min(1, CGFloat(values[step] - range.lowerBound) / CGFloat(range.count - 1)))
            let rect = CGRect(x: column.minX + 1, y: (size.height - height) * (1 - level), width: column.width - 2, height: height)
            if plays, let tension = tensions(step, note: values[step]) {
                drawNote(context, rect: rect, tension: tension, changed: changes.contains(step), radius: 2)
            } else {
                drawNote(context, rect: rect, color: changes.contains(step) ? SeqColor.orange : color, plays: plays, radius: 2)
            }
            if column.width >= 22 {
                context.draw(Text(NoteName.name(values[step])).font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color.primary.opacity(plays ? 0.95 : 0.5)),
                    at: CGPoint(x: column.midX, y: rect.minY >= 14 ? rect.minY - 7 : rect.maxY + 8))
            }
        }
        shadeBeyondLength(context: context, size: size, columns: editor.gridSteps, length: editor.length)
    }
}

// MARK: - On/off steps

/// One row of on/off steps; dragging paints the value set by the first cell touched.
struct StepCells: RestingPatchView {
    let editor: SequenceEditing
    let color: Color
    /// Drum rows: groups of four, filled cells.
    var grouped = false
    /// Called when a stroke begins (the drum grid selects the row it is drawn in).
    var onBegin: () -> Void = {}
    @State private var stroke = Stroke()

    var content: some View {
        GeometryReader { geometry in
            let gates = editor.gates
            let changes = StepChanges(editor)
            Canvas { context, size in
                for step in 0 ..< editor.steps {
                    var context = context
                    if editor.isRepeat(step) { context.opacity = repeatedOpacity }
                    let rect = StepCell.rect(step, in: size, columns: editor.gridSteps, grouped: grouped)
                    let radius: CGFloat = grouped ? 5 : 3
                    let tint = changes.switched(step) ? SeqColor.orange : color
                    if gates[step] != 0 {
                        if grouped {
                            context.fill(Path(roundedRect: rect, cornerRadius: radius), with: .color(tint))
                        } else {
                            drawCell(context, rect: rect, color: tint, strong: true, radius: radius)
                        }
                    } else {
                        // The drum grid parts its beats with gaps; equal columns need the two shades.
                        if !grouped { drawColumn(context, rect: rect, step: step, radius: radius) }
                        drawEmptyCell(context, rect: rect, radius: radius)
                        if changes.switched(step) {
                            context.stroke(Path(roundedRect: rect.insetBy(dx: 0.75, dy: 0.75), cornerRadius: radius),
                                           with: .color(SeqColor.orange), style: StrokeStyle(lineWidth: 1.2, dash: [3, 2]))
                        }
                    }
                }
                shadeBeyondLength(context: context, size: size, columns: editor.gridSteps, length: editor.length)
            }
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { drag in
                    guard let step = StepCell.step(at: drag.location.x, width: geometry.size.width, columns: editor.gridSteps, steps: editor.steps)
                    else { return }
                    if !stroke.active {
                        onBegin()
                        stroke.active = true
                        stroke.gateValue = gates[step] == 0 ? 1 : 0
                        editor.beginStroke()
                    }
                    paint(step)
                }
                .onEnded { _ in
                    stroke.active = false
                    editor.endStroke()
                })
            .stepMenu(editor, clearsGates: true, onUse: onBegin)
        }
    }

    private func paint(_ step: Int) {
        guard editor.gates[step] != stroke.gateValue else { return }
        // Through `write`, so a Row 2 that plays the rests of Row 1 follows.
        editor.write(editor.changes(row: editor.gateRow, step: step, stroke.gateValue))
    }
}

/// How likely each step plays: the bars of the Chance lane behind this row, or a button that adds one.
struct ProbabilityBars: RestingPatchView {
    let context: SequenceSlotContext
    let lane: SequenceLane
    /// Drum rows: the pattern whose steps set the columns.
    let anchor: SequenceEditing?
    let grouped: Bool
    @Bindable private var memory = SequenceEditorMemory.shared

    init(context: SequenceSlotContext, lane: SequenceLane, anchor: SequenceEditing? = nil, grouped: Bool = false) {
        self.context = context
        self.lane = lane
        self.anchor = anchor
        self.grouped = grouped
    }

    var content: some View {
        let hits = anchor.map(lane.editor.aligned) ?? lane.editor
        if let chance = context.chance(of: lane)?.aligned(to: anchor ?? lane.editor) {
            StepBars(editor: chance, color: LaneColor.probability, gates: hits.gates, length: hits.length, percent: true,
                     grouped: grouped)
                .frame(height: memory.probTall ? 110 : 38)
        } else if let output = context.chanceOutput(of: lane) {
            let editor = lane.editor
            let fits = context.state.chanceLaneFits(slot: context.slot, area: editor.target.area)
            HStack {
                ExplainedButton(title: "Add step probability",
                                refusal: context.slot != context.state.selectedSlot ? "Select this slot in the top bar first."
                                    : fits ? nil : "Not enough DSP left in this area: a SeqLev and a RndTrig would push the patch over 100 %. "
                                    + "Delete modules you do not need to make room.",
                                help: "Adds a SeqLev and a RndTrig (about 2.5 % cycles): the bars set how likely each step plays. One ⌘Z removes them.")
                {
                    editor.settle()
                    context.state.addChanceLane(slot: context.slot, area: editor.target.area, sequencerID: editor.module.id,
                                                trigOutput: output,
                                                label: editor.layout.kind == .event ? "Chance \(editor.gateRow + 1)" : "Chance")
                }
                Spacer()
            }
            .padding(.leading, StepCell.gap / 2)
            .frame(height: 38)
        }
    }
}
