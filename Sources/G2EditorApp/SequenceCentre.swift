// SequenceCentre.swift
// Middle of the Sequence Editor: the tools and the steps. One = the chosen sequencer, large; All = every row at once,
// and the tools work on the ticked ones.
// → [[Docs/ui/sequence-editor-redesign]]

import G2Core
import G2EditorCore
import SwiftUI

struct SequenceCentre: RestingPatchView {
    let context: SequenceSlotContext
    let lane: SequenceLane
    let panels: PanelController
    let device: DeviceConnection
    let select: (SequenceLaneID) -> Void
    @Bindable private var memory = SequenceEditorMemory.shared

    init(context: SequenceSlotContext, lane: SequenceLane, panels: PanelController, device: DeviceConnection,
         select: @escaping (SequenceLaneID) -> Void)
    {
        self.context = context
        self.lane = lane
        self.panels = panels
        self.device = device
        self.select = select
    }

    private var editor: SequenceEditing {
        lane.editor
    }

    /// The pattern that sets the columns and the parts.
    private var anchor: SequenceEditing {
        context.anchor(for: lane)
    }

    /// The rows the tools work on, in the part shown.
    private var active: [SequenceLane] {
        context.toolLanes(for: lane)
    }

    var content: some View {
        let anchor = anchor
        VStack(alignment: .leading, spacing: 8) {
            if let chain = context.faultyChain(of: editor) { SequenceCableNotice(context: context, editor: editor, chain: chain) }
            SeqToolRow { nameRow }
            SeqToolRow {
                tools(names: true)
                tools(names: false)
            }
            if showsKey { SequenceKeyRow(state: context.state, target: editor.target, row: lane.id.row) }
            if anchor.isChain {
                SequencePartStrip(context: context, editor: anchor, color: context.lanes(of: anchor)[0].color, resized: resized,
                                  chosen: memory.showsAll ? lane : nil)
            }
            steps
            SequenceIdeaBar(context: context, lane: lane, anchor: anchor)
            if !memory.showsAll { jacks }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }

    /// The sequencers +16 and −16 work on: the ticked ones, a SeqEvent once for its two rows, a chord with all its voices.
    private var resized: [SequenceEditing] {
        var seen: Set<SequenceTarget> = []
        return context.withTheirVoices(active.map(\.editor).filter { seen.insert($0.target).inserted })
    }

    // MARK: Rows of tools

    private var nameRow: some View {
        let active = active
        let looping = active.allSatisfy(\.editor.isLooping)
        return HStack(spacing: 6) {
            TopBarButton(content: .text("One"), isOn: !memory.showsAll, tint: SeqColor.blue) { memory.showsAll = false }
                .fixedSize()
                .help("The chosen sequencer, large")
            TopBarButton(content: .text("All"), isOn: memory.showsAll, tint: SeqColor.blue) { memory.showsAll = true }
                .fixedSize()
                .help("Every sequencer at once")
            Text(active.count > 1 ? "\(lane.name) +\(active.count - 1)" : lane.name)
                .font(.system(size: 14, weight: .semibold)).lineLimit(1).fixedSize()
                .padding(.leading, 6)
            Group {
                if memory.showsAll {
                    ViewThatFits(in: .horizontal) {
                        Text(active.count > 1 ? "Tools: ticked rows" : "⇧-click a name to add a row")
                        Text(active.count > 1 ? "Ticked rows" : "⇧-click adds a row")
                        Text(active.count > 1 ? "Ticked" : "⇧ adds")
                    }
                    .help("The tools work on the chosen row. Click a name on the left to choose it, ⇧-click others to add them or take them out.")
                } else {
                    ViewThatFits(in: .horizontal) {
                        Text("\(lane.typeName) · \(lane.targetText)")
                        Text(lane.typeName)
                        Color.clear.frame(width: 1, height: 1)
                    }
                    .help(lane.targets.joined(separator: "\n"))
                }
            }
            .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            Spacer(minLength: 4)
            if active.contains(where: { $0.editor.layout.lengthIndex != nil }) {
                SeqNumberControl(title: "Length", value: active[0].editor.total, range: active[0].editor.totalRange, state: context.state,
                                 onBegin: { editor.settle() }, set: { length in apply { $0.setTotal(length) } })
                    .help("Steps played before the pattern starts again. Or drag the blue line over the steps."
                        + (active[0].editor.isChain ? " Only the last 16 can be shortened; −16 beside it takes them away." : ""))
                resizeButtons
                SeqToolButton(icon: "repeat", title: "Loop", isOn: looping) { apply { $0.setLooping(!looping) } }
                    .help(active[0].editor.isChain ? "Start again after the last step (a cable from the last Link to the first Loop), or play once"
                        : "Loop, or play once")
                    .fixedSize()
            }
            SeqDivider()
            SequencePresetsMenu(lane: active[0])
        }
    }

    /// Always beside Length: a button that moves after the first click has to be looked for (user's note 2027-01-01).
    private var resizeButtons: some View {
        let editors = resized
        return HStack(spacing: 4) {
            SequenceShortenButton(context: context, editors: editors)
            SequenceLengthenButton(context: context, editors: editors)
        }
        .fixedSize()
    }

    private func tools(names: Bool) -> some View {
        let half = active[0].editor.steps / 2, first = active[0].editor.firstStep
        let hasNotes = active.contains { $0.editor.layout.kind == .note }
        return HStack(spacing: 5) {
            TopBarButton(content: .icon("arrow.left")) { apply { $0.shift(-1) } }.help("Shift one step left")
            TopBarButton(content: .icon("arrow.right")) { apply { $0.shift(1) } }.help("Shift one step right")
            tool("arrow.left.arrow.right", "Reverse", names, help: "Play the steps backwards") { apply { $0.reverse() } }
            tool("arrow.up.arrow.down", "Invert", names, help: "High becomes low, a hit becomes a rest") { apply { $0.invert() } }
            tool("square.on.square", "Double \(first + 1)–\(first + half)", names,
                 help: "Copy steps \(first + 1)–\(first + half) to \(first + half + 1)–\(first + 2 * half)") { apply { $0.doubleFirstHalf() } }
            SeqDivider()
            ForEach([-12, -1, 1, 12], id: \.self) { amount in
                TopBarButton(content: .text(amount < 0 ? "−\(-amount)" : "+\(amount)"), isEnabled: hasNotes) {
                    apply { if $0.layout.kind == .note { $0.transpose(amount) } }
                }
                .help(abs(amount) == 12 ? "One octave \(amount < 0 ? "down" : "up")" : "One semitone \(amount < 0 ? "down" : "up")")
            }
            Spacer(minLength: 4)
            tool("doc.on.doc", "Copy", names, help: "Copy the pattern") { active[0].editor.copy() }
            tool("doc.on.clipboard", "Paste", names, isEnabled: memory.clipboard != nil,
                 help: "Paste the copied pattern; between different kinds of sequencers only which steps play") { apply { $0.paste() } }
            tool("trash", "Clear", names, outline: SeqColor.red, help: "Switch the steps off (locked steps stay)") { apply { $0.clear() } }
            UndoButton(state: context.state, device: device, showsName: names)
        }
    }

    private func tool(_ icon: String, _ title: String, _ names: Bool, isEnabled: Bool = true, outline: Color? = nil, help: String,
                      action: @escaping () -> Void) -> some View
    {
        TopBarButton(content: names ? .text(title) : .icon(icon), isEnabled: isEnabled, outline: outline, action: action)
            .accessibilityLabel(title)
            .help(names ? help : "\(title): \(help)")
    }

    /// The key, the scale and the chords belong to the slot; a drum grid has no use for them.
    private var showsKey: Bool {
        !context.noteSequencers.isEmpty && (memory.showsAll || editor.layout.kind != .event)
    }

    // MARK: Steps

    @ViewBuilder
    private var steps: some View {
        if memory.showsAll {
            SequenceAllRows(context: context, current: lane, grid: anchor, active: Set(active.map(\.id)), select: select)
        } else if editor.layout.kind == .event {
            SequenceDrumGrid(context: context, current: lane, select: select)
        } else {
            VStack(spacing: 6) {
                if !context.noteSequencers.isEmpty {
                    ChordRow(context: context, editor: editor, grid: editor)
                    if memory.chordHints { SequenceChordHints(context: context, editor: editor, grid: editor).id(context.slot) }
                }
                VStack(spacing: 6) {
                    LockRow(editor: editor)
                    if editor.layout.kind == .note {
                        if !phrases.isEmpty { LoopPhraseRow(phrases: phrases) }
                        NoteRoll(editor: editor, color: lane.color, chords: shownChords)
                            .frame(minHeight: 160, maxHeight: .infinity)
                        if shownChords.contains(where: { $0 != nil }) { TensionLegend() }
                    } else {
                        HStack(spacing: 0) {
                            ValueScale(editor: editor).frame(width: labelWidth)
                            StepBars(editor: editor, color: lane.color)
                        }
                        .frame(minHeight: 160, maxHeight: .infinity)
                    }
                    HStack(spacing: 0) {
                        RowLabel(text: editor.layout.kind == .note ? "Steps" : "Trigger")
                        StepCells(editor: editor, color: SeqColor.green)
                    }
                    .frame(height: 24)
                    HStack(spacing: 0) {
                        if context.chanceOutput(of: lane) != nil { ProbabilityLabel().frame(width: labelWidth, alignment: .leading) }
                        ProbabilityBars(context: context, lane: lane)
                    }
                }
                .stepOverlay(editor)
                .stepHover(columns: editor.gridSteps)
            }
        }
    }

    /// The parts of the phrase, while a loop is heard and this is its melody.
    private var phrases: [SequenceLoop.Phrase] {
        guard memory.create.loopNow != nil else { return [] }
        return SequenceLoopMaker(creator: SequenceCreator(context: context, lane: lane)).phrases(of: editor)
    }

    /// The chords above the steps shown.
    private var shownChords: ArraySlice<SequenceChord?> {
        let chords = memory.shownChords(of: context.slot, in: context.state)
        return chords[editor.chordSpan.clamped(to: chords.indices)]
    }

    private func apply(_ operation: (SequenceEditing) -> Void) {
        context.applyTool(for: lane, operation)
    }

    // MARK: Jacks

    /// A jack with a cable is a button: it selects the module on the other end.
    private var jacks: some View {
        HStack(spacing: 12) {
            ForEach(context.jacks(of: editor)) { jack in
                Button {
                    if let id = jack.link?.moduleID { panels.onSelectModule?(editor.target.area, id) }
                } label: {
                    HStack(spacing: 5) {
                        Circle().fill(jack.link == nil ? Color.gray : SeqColor.blue).frame(width: 7, height: 7)
                        Text(jack.link.map { "\(jack.title) \($0.text)" } ?? jack.title)
                            .font(.system(size: 11)).foregroundStyle(jack.link == nil ? Color.secondary : SeqColor.blue).lineLimit(1)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(jack.link == nil)
                .help(jack.help + (jack.link == nil ? " (nothing connected)" : ". Click to select the module on the patch."))
            }
            Spacer(minLength: 0)
        }
    }
}

/// Its own view: it reads the undo revision, which changes with every edit.
private struct UndoButton: RestingPatchView {
    let state: PatchState
    let device: DeviceConnection
    let showsName: Bool

    var content: some View {
        _ = state.undoRevision
        return TopBarButton(content: showsName ? .text("Undo") : .icon("arrow.uturn.backward"),
                            isEnabled: state.undoManager.canUndo && device.acceptsPatchChange) { state.undo() }
            .accessibilityLabel("Undo")
            .help("Undo (⌘Z)")
    }
}

/// 127 – 64 – 0 beside the bars, or +63 – 0 – −64 on a bipolar SeqVal.
private struct ValueScale: RestingPatchView {
    let editor: SequenceEditing

    var content: some View {
        let bipolar = editor.isBipolar
        VStack(alignment: .trailing) {
            ForEach([127, 64, 0], id: \.self) { value in
                Text(editor.layout.displayValue(value, bipolar: bipolar))
                if value > 0 { Spacer() }
            }
        }
        .font(.system(size: 11).monospacedDigit())
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.trailing, 8)
    }
}

// MARK: - The bar under the steps

/// While an idea is heard: Back and Keep. Otherwise the step under the pointer.
private struct SequenceIdeaBar: RestingPatchView {
    let context: SequenceSlotContext
    let lane: SequenceLane
    let anchor: SequenceEditing

    var content: some View {
        let memory = lane.editor.memory
        let isActive = memory.audition.isActive
        HStack(spacing: 8) {
            Group {
                if isActive {
                    Text("Preview: you hear it now, the old pattern is safe. Orange = what changes.")
                } else {
                    StepReadout(context: context, lane: lane, anchor: anchor)
                }
            }
            .font(.system(size: 12, weight: .medium))
            .lineLimit(1)
            Spacer(minLength: 4)
            TopBarButton(content: .text("Back"), isEnabled: isActive) { memory.dropIdea(in: context.state) }
                .help("Back to the pattern from before the ideas")
            TopBarButton(content: .text("Keep"), isOn: isActive, tint: SeqColor.blue, isEnabled: isActive) {
                memory.keepIdea(slot: context.slot, in: context.state)
            }
            .help("Make what you hear the pattern. One ⌘Z takes it back.")
        }
        .padding(.horizontal, 10)
        .frame(height: 38)
        .background(RoundedRectangle(cornerRadius: 7).fill(isActive ? SeqColor.orange.opacity(0.16) : SeqColor.card))
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(isActive ? SeqColor.orange : SeqColor.cardBorder, lineWidth: 1))
    }
}

/// Reads the pointer's step on its own, so moving the mouse redraws only this line.
private struct StepReadout: RestingPatchView {
    let context: SequenceSlotContext
    let lane: SequenceLane
    let anchor: SequenceEditing

    var content: some View {
        Text(text).foregroundStyle(.secondary)
    }

    private var text: String {
        let editor = lane.editor.aligned(to: anchor), memory = editor.memory
        guard !memory.showsAll, let step = memory.hoverStep, editor.gates.indices.contains(step) else {
            return "Click or drag across steps to draw. Pick an idea on the right to hear it first."
        }
        var parts = ["Step \(editor.firstStep + step + 1)"]
        let value = editor.values[step]
        switch editor.layout.kind {
        case .note: parts.append("\(NoteName.name(value)) (\(value))")
        case .value, .controlled: parts.append(editor.layout.displayValue(value, bipolar: editor.isBipolar))
        case .event: parts.insert(lane.name, at: 0)
        }
        parts.append(editor.gates[step] != 0 ? "plays" : "rest")
        if editor.layout.kind == .note, editor.gates[step] != 0, let tension = StepTensions(editor)(step, note: value) {
            parts.append(tension.rawValue.lowercased())
        }
        if let chance = context.chance(of: lane)?.aligned(to: anchor), chance.values.indices.contains(step) { parts.append("\(Int((Double(chance.values[step]) * 100 / 127).rounded())) %") }
        if editor.locks.contains(step) { parts.append("locked") }
        if step >= editor.length { parts.append("after the end") }
        return parts.joined(separator: " · ")
    }
}

// MARK: - All

extension SequenceLaneSelection {
    /// Whether the click now being handled adds to the rows chosen already.
    @MainActor
    static var isAdding: Bool {
        !NSEvent.modifierFlags.isDisjoint(with: [.shift, .command])
    }
}

/// Every row at once. A click on a name chooses the row, ⇧-click adds it for the tools, a double click opens it.
private struct SequenceAllRows: RestingPatchView {
    let context: SequenceSlotContext
    let current: SequenceLane
    /// The pattern whose steps set the columns.
    let grid: SequenceEditing
    let active: Set<SequenceLaneID>
    let select: (SequenceLaneID) -> Void
    private static let header: CGFloat = 112

    var content: some View {
        let sequencers = context.sequencers
        let tall = sequencers.filter { $0.layout.kind != .event }.count
        VStack(spacing: 6) {
            if !context.noteSequencers.isEmpty {
                ChordRow(context: context, editor: current.editor, grid: grid, leading: Self.header)
                if SequenceEditorMemory.shared.chordHints {
                    SequenceChordHints(context: context, editor: current.editor, grid: grid).id(context.slot)
                }
            }
            LockRow(editor: current.editor.aligned(to: grid), leading: Self.header, title: "Lock · \(current.name)")
            GeometryReader { geometry in
                rows(sequencers, heights: RowHeights(window: geometry.size.height, tall: tall, drums: sequencers.count - tall))
            }
        }
    }

    /// The rows share the window; at their smallest height the list scrolls.
    private struct RowHeights {
        var drum: CGFloat = 35
        var tall: CGFloat = 74

        /// `drums`: SeqEvent modules, two rows each. They grow to the height of the drum grid, the others take the rest.
        init(window: CGFloat, tall count: Int, drums: Int) {
            let gaps = CGFloat(max(0, count + drums - 1)) * 8
            let spare = window - gaps - CGFloat(count) * tall - CGFloat(drums) * (2 * drum + 4)
            guard spare > 0 else { return }
            let grown = min(17, spare / CGFloat(2 * drums + count))
            drum += grown
            if count > 0 { tall += (spare - CGFloat(2 * drums) * grown) / CGFloat(count) }
        }
    }

    private func rows(_ sequencers: [SequenceEditing], heights: RowHeights) -> some View {
        ScrollView {
            VStack(spacing: 8) {
                ForEach(sequencers.map { $0.aligned(to: grid) }, id: \.target) { editor in
                    VStack(spacing: 4) {
                        ForEach(context.lanes(of: editor)) { lane in
                            row(lane).frame(height: editor.layout.kind == .event ? heights.drum : heights.tall)
                        }
                    }
                    .stepOverlay(editor, leading: Self.header)
                }
            }
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    private func row(_ lane: SequenceLane) -> some View {
        // The chosen row is blue all over, as a button that is on; the ones added to it are ticked.
        let isChosen = lane.id == current.id, isAdded = !isChosen && active.contains(lane.id)
        return HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    if isAdded { Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)) }
                    Text(lane.name).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                }
                Text(length(of: lane)).font(.system(size: 10)).foregroundStyle(isChosen ? AnyShapeStyle(.white.opacity(0.8)) : AnyShapeStyle(.secondary)).lineLimit(1)
            }
            .foregroundStyle(isChosen ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
            .padding(.horizontal, 7)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 5).fill(isChosen ? SeqColor.solid : isAdded ? SeqColor.blue.opacity(0.22) : SeqColor.card))
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(isChosen ? SeqColor.solidBorder : isAdded ? SeqColor.blue : SeqColor.cardBorder, lineWidth: 1))
            .contentShape(Rectangle())
            .onTapGesture { tap(lane) }
            .accessibilityAddTraits(isChosen || isAdded ? [.isButton, .isSelected] : .isButton)
            .help((lane.editor.repeats ? "\(lane.editor.total) steps long: it starts again while a longer one plays on. " : "")
                + "Click to choose the row, ⇧-click to add it for the tools or take it out, double-click to open it")
            .frame(width: Self.header - 6)
            .sequencerMenu(context, lane.editor)
            VStack(spacing: 3) {
                switch lane.editor.layout.kind {
                case .note: NoteStrip(editor: lane.editor, color: lane.color)
                case .value, .controlled: StepBars(editor: lane.editor, color: lane.color)
                case .event: EmptyView()
                }
                StepCells(editor: lane.editor, color: lane.editor.layout.kind == .event ? lane.color : SeqColor.green)
                    .frame(maxHeight: lane.editor.layout.kind == .event ? .infinity : 14)
            }
        }
    }

    private func length(of lane: SequenceLane) -> String {
        let editor = lane.editor
        return editor.repeats ? "\(editor.total) steps, repeats" : editor.isChain ? lane.typeName : "\(lane.typeName) · \(editor.total)"
    }

    private func tap(_ lane: SequenceLane) {
        let memory = SequenceEditorMemory.shared
        if (NSApp.currentEvent?.clickCount ?? 1) >= 2 {
            memory.showsAll = false
            select(lane.id)
            return
        }
        var selection = SequenceLaneSelection(active: current.id, selected: memory.ticked)
        selection.click(lane.id, adding: SequenceLaneSelection<SequenceLaneID>.isAdding, order: context.lanes.map(\.id))
        memory.ticked = selection.selected
        select(selection.active)
    }
}
