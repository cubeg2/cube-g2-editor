// SequenceMelodyTools.swift
// Create ▸ Notes, "Your melody": Polish, Answer and Rests work on the melody being heard and keep as much of it as they
// can. The line of Shape is drawn here too.
// → [[Docs/ui/sequence-editor-redesign]] "Twoja melodia"

import G2Core
import G2EditorCore
import SwiftUI

extension SequenceCreator {
    /// The sequencer as it sounds this moment; `lane` can be from before the last change of a slider.
    private var heard: SequenceEditing? {
        guard let editor = lane?.editor, editor.layout.kind == .note else { return nil }
        return SequenceSlotContext(state: context.state, slot: context.slot, current: editor.target).editor(for: editor.target)?.showing(editor.scope)
    }

    private func melody(of editor: SequenceEditing) -> SequenceMelody {
        let memory = SequenceEditorMemory.shared, chords = memory.shownChords(of: context.slot, in: context.state)
        return SequenceMelody(notes: Array(editor.values.prefix(editor.length)), gates: editor.gates.prefix(editor.length).map { $0 != 0 },
                              scale: memory.scale, root: memory.root, chords: Array(chords[editor.chordSpan.clamped(to: chords.indices)]))
    }

    /// Adds `changes` to what is heard, an idea included.
    private func playOver(_ editor: SequenceEditing, _ changes: [Int: Int]) {
        guard !changes.isEmpty else { return }
        let memory = SequenceEditorMemory.shared
        let new = editor.split(changes).merging(editor.touchFollowing(changes)) { $1 }
        // A melody that follows this one is made again, from what this one plays now.
        play(memory.audition.shown.filter { !memory.fitted.contains($0.key) }.merging(new) { $0.merging($1) { $1 } }, chords: memory.auditionedChords, scale: memory.auditionedScale, picked: nil, fitted: memory.auditionedFit)
    }

    private func row(_ new: [Int], over old: [Int]) -> [Int] {
        new + old.dropFirst(new.count)
    }

    func polish() {
        guard let editor = heard else { return }
        let settings = SequenceEditorMemory.shared.create, result = melody(of: editor).polished(locked: editor.locks)
        playOver(editor, editor.changes(row: 0, row(result.notes, over: editor.values)))
        let fixes = SequenceMelody.Fix.allCases.compactMap { fix in result.fixes[fix].map(fix.text) }
        settings.polishReport = fixes.isEmpty ? "Nothing to mend: this melody holds together." : "Mended: \(fixes.joined(separator: ", "))."
    }

    var canAnswer: Bool {
        lane.map { melody(of: $0.editor).answered() != nil } == true
    }

    func answer() {
        guard let editor = heard, let result = melody(of: editor).answered() else { return }
        playOver(editor, editor.changes(row: 0, row(result.notes, over: editor.values))
            .merging(editor.changes(row: 1, row(result.gates.map { $0 ? 1 : 0 }, over: editor.gates))) { $1 })
        SequenceEditorMemory.shared.create.polishReport = nil
    }

    /// Always worked out from the steps that played before the slider was touched.
    func rest(percent: Int) {
        let memory = SequenceEditorMemory.shared, settings = memory.create
        guard let editor = heard else { return }
        var rests = settings.rests.flatMap { $0.target == editor.target && $0.scope == editor.scope ? $0 : nil }
            ?? .init(target: editor.target, scope: editor.scope, gates: editor.gates.map { $0 != 0 }, hadIdea: memory.audition.isActive, percent: 0)
        rests.percent = percent
        if percent == 0, !rests.hadIdea { return memory.dropIdea(in: context.state) }
        var melody = melody(of: editor)
        melody.gates = Array(rests.gates.prefix(editor.length))
        playOver(editor, editor.changes(row: 1, row(melody.thinned(percent: percent).map { $0 ? 1 : 0 }, over: editor.gates)))
        settings.rests = rests
    }
}

struct SequenceMelodyTools: RestingPatchView {
    let creator: SequenceCreator
    let lane: SequenceLane
    let settings: SequenceCreateSettings

    var content: some View {
        let rests = settings.rests.flatMap { $0.target == lane.editor.target && $0.scope == lane.editor.scope ? $0.percent : nil } ?? 0
        CreateSection("Your melody", text: "keeps your idea") {
            HStack(spacing: 6) {
                TopBarButton(content: .text("Polish"), fillsWidth: true) { creator.polish() }
                    .help("Mends the weak spots: notes outside the scale, a clash with the chord on the beat, a leap that is too big, an ending that hangs. "
                        + "Mended notes turn orange; locked steps stay.")
                TopBarButton(content: .text("Answer"), isEnabled: creator.canAnswer, fillsWidth: true) { creator.answer() }
                    .help("Question and answer: the second half repeats the first one and comes home. Writes over the second half.")
            }
            if let report = settings.polishReport {
                Text(report).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            CreateSlider(title: "Rests %", value: rests, range: 0 ... 80) { creator.rest(percent: $0) }
                .help("Takes notes away, the least important ones first. At 0 they are all back.")
        }
    }
}

/// Shape: a line drawn with the mouse, and the steps it becomes.
struct ShapePad: RestingPatchView {
    let creator: SequenceCreator
    let settings: SequenceCreateSettings
    let color: Color
    /// Where the stroke was a moment ago, so a quick one leaves no holes.
    @State private var last: (point: Int, value: Double)?

    private static let height: CGFloat = 96

    var content: some View {
        let line = settings.shapeLine
        Canvas { context, size in
            let steps = creator.lane?.editor.length ?? SequencerLayout.steps
            for step in 0 ..< steps {
                let width = size.width / CGFloat(max(1, steps))
                context.fill(Path(CGRect(x: CGFloat(step) * width + 0.5, y: 0, width: max(0.5, width - 1), height: size.height)),
                             with: .color(step / 4 % 2 == 0 ? SeqColor.grid : SeqColor.gridAlt))
            }
            var path = Path()
            path.addLines(line.enumerated().map { point, value in
                CGPoint(x: (CGFloat(point) + 0.5) * size.width / CGFloat(line.count), y: 4 + (size.height - 8) * (1 - value))
            })
            context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
        }
        .frame(height: Self.height)
        .background(RoundedRectangle(cornerRadius: 5).fill(SeqColor.field))
        .clipShape(RoundedRectangle(cornerRadius: 5))
        .contentShape(Rectangle())
        .overlay {
            GeometryReader { geometry in
                Color.clear.contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0)
                        .onChanged { draw(at: $0.location, in: geometry.size) }
                        .onEnded { _ in last = nil })
            }
        }
        .accessibilityLabel("The line the melody follows")
        .help("Draw a line: up is higher. The melody follows it on the notes of the scale and the chords.")
        SeqWrapLayout(hSpacing: 6, vSpacing: 6) {
            ForEach(SequenceShape.allCases) { shape in
                TopBarButton(content: .text(shape.rawValue)) {
                    settings.shapeLine = shape.line(count: SequenceCreateSettings.shapePoints)
                    creator.showShape()
                }
            }
        }
    }

    private func draw(at location: CGPoint, in size: CGSize) {
        let count = settings.shapeLine.count
        let point = min(count - 1, max(0, Int(location.x / max(1, size.width) * CGFloat(count))))
        let value = min(1, max(0, 1 - Double((location.y - 4) / max(1, size.height - 8))))
        let from = last ?? (point, value)
        for place in min(from.point, point) ... max(from.point, point) {
            let share = point == from.point ? 1 : Double(place - from.point) / Double(point - from.point)
            settings.shapeLine[place] = from.value + (value - from.value) * share
        }
        last = (point, value)
        creator.showShape()
    }
}
