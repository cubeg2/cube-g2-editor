// SequenceDrumGrid.swift
// The drum grid of the Sequence Editor: the rows of every SeqEvent in the slot under each other, the steps in
// groups of four. The chosen row is the one the tools, the locks and Create work on.
// → [[Docs/ui/sequence-editor-redesign]] "Siatka perkusyjna"

import G2Core
import G2EditorCore
import SwiftUI

struct SequenceDrumGrid: RestingPatchView {
    let context: SequenceSlotContext
    let current: SequenceLane
    let select: (SequenceLaneID) -> Void
    @Bindable private var memory = SequenceEditorMemory.shared
    private static let header: CGFloat = 196

    init(context: SequenceSlotContext, current: SequenceLane, select: @escaping (SequenceLaneID) -> Void) {
        self.context = context
        self.current = current
        self.select = select
    }

    var content: some View {
        let sequencers = context.sequencers.filter { $0.layout.kind == .event }
        let anchor = context.anchor(for: current)
        VStack(alignment: .leading, spacing: 6) {
            LockRow(editor: current.editor.aligned(to: anchor), leading: Self.header, title: "Lock · \(current.name)", grouped: true)
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(sequencers, id: \.target) { editor in
                        // Both rows share the playhead and the length of their module.
                        VStack(spacing: 6) {
                            ForEach(context.lanes(of: editor)) { lane in row(lane, anchor: anchor) }
                        }
                        .stepOverlay(editor.aligned(to: anchor), leading: Self.header, grouped: true)
                    }
                    probability.padding(.top, 12)
                    addRows.padding(.top, 12)
                }
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .stepHover(columns: anchor.gridSteps, leading: Self.header)
    }

    private func row(_ lane: SequenceLane, anchor: SequenceEditing) -> some View {
        let isCurrent = lane.id == current.id
        let editor = lane.editor.aligned(to: anchor)
        let hits = lane.editor.gates.prefix(lane.editor.length).filter { $0 != 0 }.count
        return HStack(spacing: 6) {
            HStack(spacing: 6) {
                Button { select(lane.id) } label: {
                    HStack(spacing: 7) {
                        Circle().fill(lane.color).frame(width: 9, height: 9)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(lane.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                            Text("\(context.name(lane.editor)) · \(lane.editor.gateRow + 1) · \(hits)/\(lane.editor.length)")
                                .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(lane.targets.isEmpty ? "This row has no cable out yet" : lane.targets.joined(separator: "\n"))
                .accessibilityLabel("Edit row \(lane.name)")
                if lane.editor.gateRow == 0 {
                    // Mute and Solo silence the whole module, so they stand once for its two rows.
                    MuteSoloControls(editor: lane.editor,
                                     ids: context.clockGroup(of: lane.editor.target))
                }
            }
            .padding(.horizontal, 9)
            .frame(width: Self.header - 6, height: 52)
            .background(RoundedRectangle(cornerRadius: 6).fill(isCurrent ? SeqColor.blue.opacity(0.18) : SeqColor.card))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(isCurrent ? SeqColor.blue : SeqColor.cardBorder, lineWidth: 1))
            .sequencerMenu(context, lane.editor)
            StepCells(editor: editor, color: lane.color, grouped: true) { if !isCurrent { select(lane.id) } }
                .frame(height: 52)
        }
    }

    private var probability: some View {
        HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                ProbabilityLabel()
                Text("\(current.name): chance of each hit").font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(width: Self.header, alignment: .leading)
            ProbabilityBars(context: context, lane: current, anchor: context.anchor(for: current), grouped: true)
        }
    }

    private var addRows: some View {
        let editor = current.editor
        let fits = context.state.drumRowsFit(slot: context.slot, area: editor.target.area)
        return TopBarButton(content: .text("+ Two drum rows"), isEnabled: context.slot == context.state.selectedSlot && fits) {
            editor.settle()
            if let id = context.state.addDrumRows(slot: context.slot, area: editor.target.area, sequencerID: editor.target.moduleID) {
                select(.init(target: .init(slot: context.slot, area: editor.target.area, moduleID: id), row: 0))
            }
        }
        .help(fits ? "One more SeqEvent on the same clock. Cable its Trig1 and Trig2 to the sounds. One ⌘Z removes it."
            : "Not enough DSP left for another SeqEvent.")
    }
}

/// "Prob %" beside the bars; a click makes them tall for exact values.
struct ProbabilityLabel: View {
    @Bindable private var memory = SequenceEditorMemory.shared

    var body: some View {
        Button { memory.probTall.toggle() } label: {
            HStack(spacing: 3) {
                Text("Prob %").font(.system(size: 11))
                Image(systemName: memory.probTall ? "chevron.up" : "chevron.down").font(.system(size: 7, weight: .bold))
            }
            .foregroundStyle(.secondary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("How likely each step plays. Click for taller bars.")
    }
}
