// SequenceEditorPanel.swift
// The Sequence Editor window: the clock and the patterns on top, the sequencers of the slot on the left, the steps in
// the middle, ideas on the right. It edits the parameters of SeqNote, SeqEvent, SeqVal, SeqLev and SeqCtr modules —
// the same ones as on the canvas, so the patch stays a normal patch.
// → [[Docs/ui/sequence-editor-redesign]]

import G2Core
import G2EditorCore
import SwiftUI

struct SequenceEditorPanel: RestingPatchView {
    let state: PatchState
    @Bindable var panels: PanelController
    let device: DeviceConnection
    @State private var addingSequencer = false
    /// The selected slot as the window knows it, a moment after the canvas (→ `SequenceSlotFollower`).
    @State private var followedSlot: Int?
    @Bindable private var memory = SequenceEditorMemory.shared

    init(state: PatchState, panels: PanelController, device: DeviceConnection) {
        self.state = state
        self.panels = panels
        self.device = device
        // Before the first drawing: a playhead drawn without the connection would never start to follow it.
        SequenceEditorMemory.shared.device = device
    }

    var content: some View {
        let slot = panels.sequenceTarget?.slot ?? followedSlot ?? state.selectedSlot
        let context = SequenceSlotContext(state: state, slot: slot, current: panels.sequenceTarget)
        Group {
            if let lane = context.currentLane(panels.sequenceTarget) {
                window(context, lane: lane)
            } else {
                empty(slot: slot)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(WindowFloor(height: (PanelController.Panel.sequenceEditor.minWindowSize?.height ?? 0) + (memory.probTall ? 72 : 0)
                + (memory.chordHints ? SequenceChordHints.height + 6 : 0)))
        .sheet(isPresented: $addingSequencer) {
            let slot = state.selectedSlot
            AddSequencerSheet(state: state, slot: slot) { panels.sequenceTarget = .init(slot: slot, area: .voice, moduleID: $0) }
        }
        .onAppear(perform: open)
        .onDisappear { memory.dropIdea(in: state) }
        // Another sequencer: the idea for the old one goes away, and Create shows what suits the new one.
        .onChange(of: panels.sequenceTarget) { old, new in
            // Another module of the same chain is the same sequencer.
            if let old, let new = context.editor(for: new), new.target == context.editor(for: old)?.target { return }
            // A loop is for all sequencers of the slot: looking at another one leaves it playing.
            if memory.create.mode == .loop, old?.slot == new?.slot, context.editor(for: old) != nil { return }
            memory.dropIdea(in: state)
            settleMode(from: old)
        }
        // A module of a chain was clicked on the patch: its 16 steps come into view.
        .onChange(of: panels.sequenceClicks, initial: true) { showClickedPart() }
        // The voices of the chords know them better than the window does.
        .onChange(of: voiceToken(context), initial: true) { SequenceCreator(context: context, lane: nil).readChordsFromVoices() }
        // The G2 holds the notes to a scale: the window shows that one, also in another patch or variation and after ⌘Z.
        .onChange(of: context.keptNotes, initial: true) { _, kept in
            guard let kept, let found = MusicalScale.matching(kept, root: memory.root, scale: memory.scale) else { return }
            if memory.root != found.root { memory.root = found.root }
            if memory.scale != found.scale { memory.scale = found.scale }
        }
        // The variation was changed somewhere else (the top bar, the G2): what was heard stays in the old one.
        .onChange(of: state.slots.indices.contains(slot) ? state.slots[slot].activeVariation : 0) { old, _ in
            memory.keepIdea(slot: slot, variation: old, in: state)
        }
        .background(SequenceSlotFollower(state: state, panels: panels, followedSlot: $followedSlot))
        // "Sequences…" from the menu while the window is already open.
        .onChange(of: panels.sequenceOpensOnAll) { showAllIfAsked() }
    }

    /// Which patch and which sequencers play the chords.
    private func voiceToken(_ context: SequenceSlotContext) -> [String] {
        let voices = context.chordVoices
        return voices.isEmpty ? [] : [String(context.slot), state.slots[context.slot].name] + voices.flatMap(\.parts).map { String($0.id) }
    }

    private func window(_ context: SequenceSlotContext, lane: SequenceLane) -> some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                SequenceTopBar(context: context, lane: lane, device: device, panels: panels)
                SequencePlayStrip(state: state, target: lane.editor.target)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(SeqColor.column)
            Divider()
            HStack(spacing: 0) {
                SequenceListColumn(context: context, current: lane, select: { choose($0, in: context, current: lane) },
                                   addSequencer: { addingSequencer = true })
                    .frame(width: 236)
                    .background(SeqColor.column)
                Divider()
                // Takes the room that is left and is never asked how large it would like to be: between the columns it
                // was measured over and over, and One ⇄ All held the moving step for 15 ms longer (2027-01-01).
                Color.clear.overlay(alignment: .top) {
                    SequenceCentre(context: context, lane: lane, panels: panels, device: device, select: select)
                }
                Divider()
                SequenceCreateColumn(context: context, lane: lane)
                    .frame(width: 310)
                    .background(SeqColor.column)
            }
        }
    }

    // MARK: Which sequencer

    private func showClickedPart() {
        guard panels.sequenceClicks > 0, let target = panels.sequenceTarget,
              let editor = SequenceSlotContext(state: state, slot: target.slot, current: target).editor(for: target), editor.isChain,
              let part = editor.parts.firstIndex(where: { $0.id == target.moduleID }) else { return }
        memory.follows = false
        memory.scope = .part(part)
    }

    /// A click in the list. In the All view it does what a click on a row does, for a SeqEvent with the row chosen last;
    /// else the sequencer is the only one the tools work on.
    private func choose(_ target: SequenceTarget, in context: SequenceSlotContext, current: SequenceLane) {
        let order = context.lanes.map(\.id), rows = order.filter { $0.target == target }
        let row = memory.eventRow[target] ?? 0
        let id = rows.count > 1 ? rows.first { $0.row == row } : rows.first
        guard memory.showsAll, SequenceLaneSelection<SequenceLaneID>.isAdding, let id else {
            memory.ticked = []
            select(.init(target: target, row: row))
            return
        }
        var selection = SequenceLaneSelection(active: current.id, selected: memory.ticked)
        let ticked = rows.filter(selection.selected.contains)
        for id in ticked.isEmpty ? [id] : ticked {
            selection.click(id, adding: true, order: order)
        }
        memory.ticked = selection.selected
        select(selection.active)
    }

    private func select(_ lane: SequenceLaneID) {
        let editorKind = SequenceSlotContext(state: state, slot: lane.target.slot, current: lane.target).editor(for: lane.target)?.layout.kind
        if editorKind == .event, memory.eventRow[lane.target] ?? 0 != lane.row {
            if memory.create.mode != .loop { memory.dropIdea(in: state) }
            memory.eventRow[lane.target] = lane.row
        }
        if panels.sequenceTarget != lane.target { panels.sequenceTarget = lane.target }
    }

    /// Create opens on what the chosen sequencer is made of. From one note sequencer to another it stays put.
    private func settleMode(from old: SequenceTarget?) {
        guard let target = panels.sequenceTarget else { return }
        let context = SequenceSlotContext(state: state, slot: target.slot, current: target)
        guard let kind = context.editor(for: target)?.layout.kind else { return }
        let settings = memory.create
        settings.layer = 0
        switch kind {
        case _ where settings.mode == .loop: break
        case .event: settings.mode = .rhythm
        case .value, .controlled: settings.mode = .motion
        case .note where settings.mode == .motion: settings.mode = .notes
        case .note:
            if let old, let oldKind = context.editor(for: old)?.layout.kind, oldKind != .note { settings.mode = .notes }
        }
        if settings.motion == .accent, context.editor(for: target).flatMap({ context.accentPair($0) }) == nil { settings.motion = .orbit }
    }

    private func open() {
        // The remembered module may have gone with its patch while the window was closed (#263).
        let target = panels.sequenceTarget
        let isGone = target.map { SequenceSlotContext(state: state, slot: $0.slot, current: $0).editor(for: $0) == nil } ?? true
        if isGone || (!panels.sequencePinned && target?.slot != state.selectedSlot) {
            panels.sequenceTarget = SequenceSlotFollower.firstSequencer(of: state)
        }
        settleMode(from: nil)
        showAllIfAsked()
    }

    private func showAllIfAsked() {
        guard panels.sequenceOpensOnAll else { return }
        memory.showsAll = true
        panels.sequenceOpensOnAll = false
    }

    // MARK: No sequencer

    /// A patch without a sequencer: one click adds a note sequencer in the keyboard's place (see
    /// `PatchState.addSequencer`); without a keyboard to take over, the reason is shown instead.
    private func empty(slot: Int) -> some View {
        let obstacle = state.addSequencerObstacle(slot: slot)
        return VStack(spacing: 10) {
            Text("No sequencer in this slot").font(.system(size: 15, weight: .semibold))
            Button("Add sequencer…") { addingSequencer = true }.disabled(obstacle == .noSoundSource)
            Text(addSequencerHint(obstacle))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(24)
    }

    private func addSequencerHint(_ obstacle: PatchState.AddSequencerResult?) -> String {
        switch obstacle {
        case .noSoundSource: "No oscillator or keyboard cable here that a sequencer could drive."
        case .wontFit: "Not enough DSP left for a sequencer and a clock."
        default: "Choose how it plays, its clock and what it drives. A starter pattern is written in; one ⌘Z takes it all back."
        }
    }
}

/// Chooses the sequencer when the slot or its patch changes. It is a view of its own, so that another slot selected does
/// not wake the whole window.
private struct SequenceSlotFollower: RestingPatchView {
    let state: PatchState
    let panels: PanelController
    @Binding var followedSlot: Int?

    /// The canvas shows the new slot first and the window comes right after it: together they held the editor for
    /// 0.28 s with 16 sequencers, the canvas alone takes 0.09 s (measured 2026-12-31). Slots passed on the way are skipped.
    private static let delay = Duration.milliseconds(40)

    var content: some View {
        Color.clear
            // A patch was opened, or the module deleted: the first sequencer takes over.
            .onChange(of: sequencerToken) {
                // Another slot has other sequencers too; the task below sees to that.
                if state.selectedSlot == followedSlot { takeOverIfGone() }
            }
            // The window follows the selected slot unless it is pinned.
            .task(id: state.selectedSlot) {
                try? await Task.sleep(for: Self.delay)
                guard !Task.isCancelled else { return }
                followedSlot = state.selectedSlot
                if !panels.sequencePinned, panels.sequenceTarget?.slot != state.selectedSlot {
                    panels.sequenceTarget = Self.firstSequencer(of: state)
                } else {
                    takeOverIfGone()
                }
            }
    }

    private func takeOverIfGone() {
        let target = panels.sequenceTarget
        let isThere = target.map { SequenceSlotContext(state: state, slot: $0.slot, current: $0).editor(for: $0) != nil } ?? false
        if !isThere { panels.sequenceTarget = Self.firstSequencer(of: state) }
    }

    /// The sequencers of the selected slot (number, type, area), to notice a patch being opened or a sequencer added or
    /// removed.
    private var sequencerToken: [Int] {
        guard state.slots.indices.contains(state.selectedSlot) else { return [] }
        let patch = state.slots[state.selectedSlot]
        return [PatchArea.voice, .fx].flatMap { area in
            patch.modules(in: area).filter { SequencerLayout.isSequencer(typeID: $0.typeID) }
                .flatMap { [$0.id, $0.typeID, area == .voice ? 0 : 1] }
        }
    }

    /// The first card of the list for the selected slot.
    static func firstSequencer(of state: PatchState) -> SequenceTarget? {
        SequenceSlotContext(state: state, slot: state.selectedSlot, current: nil).sequencers.first?.target
    }
}
