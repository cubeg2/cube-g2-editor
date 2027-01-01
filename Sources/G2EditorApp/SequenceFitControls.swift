// SequenceFitControls.swift
// Create ▸ Notes ▸ Fit to another: a second melody, notes and rhythm, for the one another sequencer plays. And the row
// World rhythms of Create ▸ Rhythm.
// → [[Docs/ui/sequence-editor-redesign]] "Druga melodia do pierwszej", "Rytmy świata"

import G2Core
import G2EditorCore
import SwiftUI

extension SequenceCreator {
    /// What was chosen under Fit to another for the sequencer being edited.
    var fitting: SequenceCreateSettings.Fitting {
        get { fittingKey.flatMap { SequenceEditorMemory.shared.create.fittings[$0] } ?? .init() }
        nonmutating set { if let key = fittingKey { SequenceEditorMemory.shared.create.fittings[key] = newValue } }
    }

    /// The same in every variation.
    private var fittingKey: SequenceEditorMemory.FitKey? {
        lane.flatMap { SequenceEditorMemory.shared.fitKey($0.editor.target, variation: 0, in: context.state) }
    }

    /// Note sequencers with a melody the one being edited can be fitted to.
    var fitLeaders: [SequenceEditing] {
        context.lineSequencers.filter { $0.target != lane?.editor.target }
    }

    /// The one that leads: as chosen, or the one that plays most.
    var fitLeader: SequenceEditing? {
        let all = fitLeaders, chosen = fitting.leader
        func hits(_ editor: SequenceEditing) -> Int {
            editor.original.gates.prefix(editor.length).filter { $0 != 0 }.count
        }
        return all.first { $0.target == chosen } ?? all.max { hits($0) < hits($1) }
    }

    /// For the chord row and its hints while `editor` is being fitted to another sequencer: the chords are chosen for
    /// that melody too, and it does not move to them unless Auto-fit links the two.
    static func forChords(_ context: SequenceSlotContext, beside editor: SequenceEditing) -> SequenceCreator {
        let creator = SequenceCreator(context: context, lane: context.currentLane(editor.target))
        guard SequenceEditorMemory.shared.create.mode == .notes, creator.fitting.isOn, editor.layout.kind == .note else { return .init(context: context, lane: nil) }
        // With Auto-fit between the two, both go to the chords: the leader moves and the other one is fitted to it again.
        let memory = SequenceEditorMemory.shared, leader = creator.fitLeader
        let isLinked = memory.autoFit(of: editor.target, in: context.state) != nil
            || leader.flatMap { memory.autoFit(of: $0.target, in: context.state) }?.leader == editor.target
        return .init(context: context, lane: nil, leader: isLinked ? nil : leader)
    }

    /// What the leading melody plays, `nil` = a rest. Empty without one.
    var leaderLine: [Int?] {
        guard let leader = leader?.original else { return [] }
        return zip(leader.values, leader.gates).prefix(leader.length).map { $1 != 0 ? $0 : nil }
    }

    /// The same over one place of the chord row, or over half of it.
    func leaderNotes(at place: Int, half: Int?) -> [Int?] {
        let line = leaderLine, span = SequenceHarmony.stepsPerChord, steps = half == nil ? span : span / 2
        guard !line.isEmpty else { return [] }
        return (0 ..< steps).map { line[(place * span + (half ?? 0) * steps + $0) % line.count] }
    }

    /// Why there is no second melody to offer.
    var fitObstacle: String? {
        guard let leader = fitLeader else { return "There is no other melody to fit to. Add a note sequencer with + Sequencer, or choose another one on the left." }
        return leader.original.gates.prefix(leader.length).contains { $0 != 0 } ? nil : "\(context.name(leader)) plays no steps yet."
    }

    /// The steps of `editor` a second melody is made for.
    func fitted(_ editor: SequenceEditing) -> SequenceEditing {
        let part = fitting.part
        return editor.showing(part.map { editor.parts.indices.contains($0) ? .part($0) : .whole } ?? .whole)
    }

    /// The way the controls say, for the idea with this number.
    func fit(_ index: Int) -> SequenceFit? {
        guard let editor = lane?.editor, let leader = fitLeader else { return nil }
        let fitting = fitting, shown = fitted(editor)
        return SequenceFit(leader: leader.target, style: fitting.style, height: fitting.height, part: shown.scope == .whole ? nil : shown.shownPart,
                           seed: SequenceEditorMemory.shared.create.seed, idea: index)
    }

    func companionIdea(_ index: Int) -> Idea? {
        guard let editor = lane?.editor.original, let leader = fitLeader?.original, let fit = fit(index),
              let made = fit.melody(for: editor, beside: leader, chords: SequenceEditorMemory.shared.chords(of: context.slot, in: context.state))
        else { return nil }
        return Idea(id: index, label: "\(NoteName.name(made.low)) – \(NoteName.name(made.high))", picture: .pattern(made.editor.applying(made.changes)),
                    changes: [editor.target: made.changes], fit: fit)
    }
}

struct SequenceFitControls: RestingPatchView {
    let creator: SequenceCreator

    private var context: SequenceSlotContext {
        creator.context
    }

    private func change(_ action: () -> Void) {
        SequenceEditorMemory.shared.dropIdea(in: context.state)
        action()
    }

    /// These 16 steps come into view, unless all of them are.
    private func show(_ part: Int, of _: SequenceEditing) {
        let memory = SequenceEditorMemory.shared
        creator.fitting.part = part
        guard memory.scope != .whole else { return }
        memory.follows = false
        memory.scope = .part(part)
    }

    @ViewBuilder
    private func autoFit(_ leader: SequenceEditing) -> some View {
        if let editor = creator.lane?.editor {
            let followed = SequenceEditorMemory.shared.autoFit(of: editor.target, in: context.state)
            TopBarButton(content: .text("Auto-fit"), isOn: followed != nil, tint: SeqColor.blue, fillsWidth: true) { creator.setAutoFit(followed == nil) }
                .help("On: when \(context.name(leader)) changes in this window, \(context.name(editor)) is fitted to it again, and one ⌘Z takes both back. "
                    + "Locked steps stay. Changing notes here by hand switches it off.")
            Text(followed.map(followText) ?? "Off: this melody stays as it is when \(context.name(leader)) changes.")
                .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func followText(_ fit: SequenceFit) -> String {
        let name = context.editor(for: fit.leader).map(context.name) ?? "the other melody"
        return "Follows \(name): \(fit.style.rawValue), \(fit.height.title)." + " Keep another idea to follow in that way."
    }

    var content: some View {
        if let leader = creator.fitLeader {
            CreatePicker(title: "Fit to", dot: context.lanes(of: leader)[0].color, options: creator.fitLeaders.map { (context.name($0), $0.target) }, selection: leader.target) { target in
                change { creator.fitting.leader = target }
            }
            .help("The sequencer with the melody that is ready. It does not change.")
            SeqWrapLayout(hSpacing: 6, vSpacing: 6) {
                ForEach(SequenceCompanion.Style.allCases) { style in
                    TopBarButton(content: .text(style.rawValue), isOn: creator.fitting.style == style, tint: SeqColor.blue) { change { creator.fitting.style = style } }
                        .help(style.summary)
                }
            }
            if creator.fitObstacle == nil {
                Text(creator.fitting.style.summary + ".").font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            CreateButtons(title: "Height") {
                ForEach(SequenceCompanion.Height.allCases) { height in
                    TopBarButton(content: .text(height.title), isOn: creator.fitting.height == height, tint: SeqColor.blue) { change { creator.fitting.height = height } }
                }
            }
            if let editor = creator.lane?.editor, editor.isChain {
                let chosen = creator.fitted(editor)
                CreateButtons(title: "Steps") {
                    TopBarButton(content: .text("All \(editor.total)"), isOn: chosen.scope == .whole, tint: SeqColor.blue) { change { creator.fitting.part = nil } }
                        .help("The ideas are for the whole of \(context.name(editor)), also for steps that are not in view")
                    ForEach(editor.parts.indices, id: \.self) { part in
                        let steps = editor.showing(.part(part)).stepsText
                        TopBarButton(content: .text(steps), isOn: chosen.scope == .part(part), tint: SeqColor.blue) { change { show(part, of: editor) } }
                            .help("Only steps \(steps) change; the other ones keep their notes")
                    }
                }
            }
            if let own = creator.lane?.editor.whole, own.total < leader.total {
                TopBarButton(content: .text("Make \(context.name(own)) \(leader.steps) steps"), isEnabled: own.partRefusal == nil) {
                    creator.lengthen([own], toParts: leader.parts.count)
                }
                .help(own.partRefusal?.text ?? "\(context.name(leader)) is longer: with as many steps the second melody follows all of it. One ⌘Z removes them.")
            }
            if creator.fitObstacle == nil { autoFit(leader) }
        }
        if let obstacle = creator.fitObstacle {
            Text(obstacle).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Rhythms of the world

/// ‹ name › — by region in the menu, one after the other with the arrows.
struct WorldRhythmPicker: View {
    let creator: SequenceCreator
    let editor: SequenceEditing

    var body: some View {
        let usable = WorldRhythm.all.filter(creator.canPlay), chosen = editor.memory.worldCursor[editor.target]
        let current = usable.firstIndex { $0.id == chosen }
        CreateRow(title: "World") {
            CreateStepper { delta in
                guard !usable.isEmpty else { return }
                creator.show(usable[current.map { ($0 + delta + usable.count) % usable.count } ?? (delta > 0 ? 0 : usable.count - 1)])
            } content: {
                Menu(current.map { usable[$0].name } ?? "\(usable.count) rhythms") {
                    ForEach(WorldRhythm.Region.allCases) { region in
                        let rhythms = WorldRhythm.rhythms(of: region)
                        Menu("\(region.rawValue) (\(rhythms.count))") {
                            ForEach(rhythms) { rhythm in
                                Toggle("\(rhythm.name)   \(Self.dots(rhythm))", isOn: .init(get: { rhythm.id == chosen }, set: { _ in creator.show(rhythm) }))
                                    .disabled(!creator.canPlay(rhythm))
                            }
                        }
                    }
                }
            }
        }
        .help(editor.isChain ? "Rhythms known by name, from Cuba to India, repeated through the steps shown"
            : "Rhythms known by name, from Cuba to India; they set the Length too")
        if let current {
            let rhythm = usable[current]
            Text("\(rhythm.region.rawValue), \(rhythm.steps.count) steps: \(rhythm.detail)").font(.system(size: 11)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private static func dots(_ rhythm: WorldRhythm) -> String {
        rhythm.steps.map { $0 ? "●" : "○" }.joined()
    }
}
