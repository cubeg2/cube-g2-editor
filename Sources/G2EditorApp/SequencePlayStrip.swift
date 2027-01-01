// SequencePlayStrip.swift
// Sequence Editor, under the top bar: how a note sequencer plays (By itself, Follows held keys, Rhythm on held keys).
// Shown once more than one way is offered. A change rewires the patch as one ⌘Z (`PatchState+AddSequencer`).
// → [[Docs/ui/sequence-editor-add-sequencer]]

import G2Core
import G2EditorCore
import SwiftUI

struct SequencePlayStrip: RestingPatchView {
    let state: PatchState
    let target: SequenceTarget
    /// The mode waiting for "Switch": a change rewires cables, so it is confirmed first.
    @State private var pending: SequencerPlayMode?

    private var isNoteSequencer: Bool {
        target.area == .voice && state.slots.indices.contains(target.slot)
            && state.slots[target.slot].modules(in: .voice)
            .contains { $0.id == target.moduleID && $0.typeID == PatchState.noteSequencerTypeID }
    }

    var content: some View {
        if SequencerPlayMode.offered.count > 1, isNoteSequencer {
            let mode = state.sequencerPlayMode(slot: target.slot, area: target.area, sequencerID: target.moduleID)
            VStack(alignment: .leading, spacing: 6) {
                plays(mode)
                if let pending, let mode { confirmation(from: mode, to: pending) }
            }
        }
    }

    private func caption(_ text: String) -> some View {
        Text(text.uppercased())
            .font(.system(size: 9.5, weight: .semibold))
            .tracking(0.8)
            .foregroundStyle(.secondary)
    }

    private func plays(_ mode: SequencerPlayMode?) -> some View {
        HStack(spacing: 6) {
            caption("Plays")
            ForEach(SequencerPlayMode.offered) { item in
                TopBarButton(content: .iconText(item.systemImage, item.title), isOn: (pending ?? mode) == item,
                             tint: SeqColor.blue, isEnabled: mode != nil)
                {
                    pending = item == mode ? nil : item
                }
                .help(mode == nil
                    ? "This sequencer is wired by hand (Custom). Plays changes sequencers added with Add sequencer, or wired the same way."
                    : item.summary)
            }
            if mode == nil {
                Text("Custom").font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
            }
        }
    }

    private func confirmation(from mode: SequencerPlayMode, to next: SequencerPlayMode) -> some View {
        HStack(spacing: 10) {
            Text(confirmationText(from: mode, to: next))
                .font(.system(size: 11))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            TopBarButton(content: .text("Switch"), isOn: true, tint: SeqColor.blue) {
                state.setSequencerPlayMode(next, slot: target.slot, sequencerID: target.moduleID)
                pending = nil
            }
            TopBarButton(content: .text("Cancel")) { pending = nil }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 6).fill(SeqColor.blue.opacity(0.12)))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(SeqColor.blue.opacity(0.6), lineWidth: 1))
    }

    private func confirmationText(from mode: SequencerPlayMode, to next: SequencerPlayMode) -> String {
        var text = "Switch to “\(next.title)”? The cables are rewired"
        if next == .byItself, state.voiceModeIndex(slot: target.slot) >= 2 {
            text += " and the patch becomes Mono"
        } else if mode == .byItself, state.voiceModeIndex(slot: target.slot) == 1,
                  state.voiceModeBeforeSequencer[target.slot] != nil
        {
            text += " and the voices come back"
        }
        return text + ". One ⌘Z undoes it."
    }
}
