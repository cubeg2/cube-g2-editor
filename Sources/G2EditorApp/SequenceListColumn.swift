// SequenceListColumn.swift
// Left side of the Sequence Editor: every sequencer of the slot as a card — what it plays, where it goes, Mute, Solo
// and Hold — and the buttons that add one.
// → [[Docs/ui/sequence-editor-redesign]]

import G2Core
import G2EditorCore
import SwiftUI

struct SequenceListColumn: RestingPatchView {
    let context: SequenceSlotContext
    let current: SequenceLane
    let select: (SequenceTarget) -> Void
    let addSequencer: () -> Void

    private var state: PatchState {
        context.state
    }

    var content: some View {
        let chosen = Set(context.toolLanes(for: current).map(\.id.target))
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline) {
                Text("Sequencers").font(.system(size: 13, weight: .semibold))
                Spacer()
                Text("Slot \(["A", "B", "C", "D"][max(0, min(3, context.slot))]) · \(context.sequencers.count)")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
            ScrollView {
                VStack(spacing: 7) {
                    ForEach(context.sequencers, id: \.target) { editor in
                        let isCurrent = editor.target == current.editor.target
                        SequencerCard(context: context, editor: editor, isCurrent: isCurrent, isAdded: !isCurrent && chosen.contains(editor.target), select: select)
                    }
                }
            }
            addButtons
        }
        .padding(12)
    }

    private var addButtons: some View {
        let editor = current.editor
        let watched = context.slot == state.selectedSlot, otherSlot = "Select this slot in the top bar first."
        let obstacle: String? = switch state.addSequencerObstacle(slot: context.slot) {
        case nil: nil
        case .noSoundSource: "This patch has nothing a sequencer could play yet: add an oscillator first."
        default: "Not enough DSP left for another sequencer. Delete modules you do not need to make room."
        }
        let label = PatchState.accentLabel(sequencerName: context.name(editor))
        let hasAccent = state.accentLaneID(slot: context.slot, area: editor.target.area, label: label) != nil
        let accentFits = editor.layout.kind != .controlled && state.accentLaneFits(slot: context.slot, area: editor.target.area)
        return HStack(spacing: 6) {
            ExplainedButton(title: "+ Sequencer",
                            refusal: !watched ? otherSlot : obstacle,
                            help: "Add another note sequencer to this slot: its clock, and what it drives. One ⌘Z takes it back.", fillsWidth: true)
            {
                editor.settle()
                addSequencer()
            }
            ExplainedButton(title: "+ Accent",
                            refusal: !watched ? otherSlot : hasAccent ? "\(context.name(editor)) already has an accent lane."
                                : editor.layout.kind == .controlled ? "\(context.name(editor)) has no clock for an accent lane to follow. Choose another sequencer first."
                                : accentFits ? nil : "Not enough DSP left for an accent lane. Delete modules you do not need to make room.",
                            help: "A SeqLev that walks with \(context.name(editor)): its bars are the strength of each step. "
                                + "Cable its Val output where you want it (VCA, filter…).", fillsWidth: true)
            {
                editor.settle()
                if let id = state.addAccentLane(slot: context.slot, area: editor.target.area, sequencerID: editor.module.id, label: label) {
                    let settings = editor.memory.create
                    settings.mode = .motion
                    settings.motion = .accent
                    select(.init(slot: context.slot, area: editor.target.area, moduleID: id))
                }
            }
        }
    }
}

private struct SequencerCard: RestingPatchView {
    let context: SequenceSlotContext
    let editor: SequenceEditing
    let isCurrent: Bool
    /// Ticked beside the current one in the All view.
    let isAdded: Bool
    let select: (SequenceTarget) -> Void

    var content: some View {
        let lanes = context.lanes(of: editor)
        let memory = editor.memory
        VStack(alignment: .leading, spacing: 5) {
            Button { select(editor.target) } label: {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        if isAdded { Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)) }
                        Circle().fill(lanes[0].color).frame(width: 8, height: 8)
                        Text(context.name(editor)).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                        Text(context.typeName(editor) + (editor.target.area == .fx ? " · FX" : ""))
                            .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                        Spacer(minLength: 0)
                        if let fit = memory.autoFit(of: editor.target, in: editor.state), let leader = context.editor(for: fit.leader) {
                            Image(systemName: "link").font(.system(size: 10, weight: .semibold)).foregroundStyle(context.lanes(of: leader)[0].color)
                                .help("Auto-fit: changes when \(context.name(leader)) does")
                        }
                        if context.faultyChain(of: editor) != nil {
                            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 10)).foregroundStyle(SeqColor.orange)
                                .help("Cabled in a row, but not as one pattern. Choose it to see why.")
                        }
                    }
                    PatternMiniature(editor: editor, color: lanes[0].color, secondColor: lanes.last?.color)
                        .frame(height: 24)
                        .overlay { PlayheadMark(editor: editor, look: .miniature) }
                        .background(RoundedRectangle(cornerRadius: 3).fill(SeqColor.field))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Edit \(context.name(editor))")
            .help(memory.showsAll ? "Click to choose the sequencer, ⇧-click to add it for the tools or take it out" : "Shows this sequencer")
            HStack(spacing: 4) {
                Text(targetText(lanes)).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                    .help(lanes.flatMap(\.targets).joined(separator: "\n"))
                Spacer(minLength: 2)
                MuteSoloControls(editor: editor, ids: context.clockGroup(of: editor.target))
                TopBarButton(content: .text("Hold"), isOn: memory.held.contains(editor.target), tint: SeqColor.orange) {
                    memory.dropIdea(in: editor.state)
                    memory.held.formSymmetricDifference([editor.target])
                    SequenceAutoFit.catchUp(slot: editor.target.slot, in: editor.state)
                }
                .help("Hold: Create leaves this sequencer alone")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 7).fill(isCurrent ? SeqColor.blue.opacity(0.3) : isAdded ? SeqColor.blue.opacity(0.12) : SeqColor.card))
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(isCurrent ? SeqColor.blue : isAdded ? SeqColor.blue.opacity(0.6) : SeqColor.cardBorder, lineWidth: isCurrent ? 2 : 1))
        .contentShape(Rectangle())
        .onTapGesture { select(editor.target) }
        .sequencerMenu(context, editor)
    }

    private func targetText(_ lanes: [SequenceLane]) -> String {
        lanes.count == 1 ? lanes[0].targetText
            : lanes.contains { !$0.targets.isEmpty } ? "→ " + lanes.map { $0.targets.isEmpty ? "–" : $0.name }.joined(separator: ", ") : "no cable out"
    }
}

/// M and S of a sequencer.
struct MuteSoloControls: RestingPatchView {
    let editor: SequenceEditing
    /// The sequencers on the same clock: what Solo silences.
    let ids: [Int]

    var content: some View {
        let memory = editor.memory
        HStack(spacing: 4) {
            TopBarButton(content: .text("M"), isOn: memory.muted.contains(editor.target), tint: SeqColor.orange) {
                toggle(\.muted)
            }
            .help("Mute: silences this sequencer's steps. The steps come back when you unmute — save the patch while muted and they are gone from the file.")
            TopBarButton(content: .text("S"), isOn: memory.soloed.contains(editor.target), tint: SeqColor.yellow) {
                toggle(\.soloed)
            }
            .help("Solo: silences the other sequencers of this clock until you switch Solo off")
        }
    }

    /// Works on a copy: `refresh` reads the same sets, so passing them in-out was a simultaneous
    /// access and crashed (user's Xcode screenshot 2026-11-16).
    private func toggle(_ keyPath: ReferenceWritableKeyPath<SequenceEditorMemory, Set<SequenceTarget>>) {
        let memory = editor.memory
        memory.dropIdea(in: editor.state)
        var set = memory[keyPath: keyPath]
        set.formSymmetricDifference([editor.target])
        memory[keyPath: keyPath] = set
        SequenceMixer.refresh(state: editor.state, slot: editor.target.slot, area: editor.target.area, ids: ids)
    }
}
