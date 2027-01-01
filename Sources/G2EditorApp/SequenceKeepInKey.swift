// SequenceKeepInKey.swift
// "Keep in key on the G2" in the Sequence Editor: KeyQuant modules behind the note sequencers, set to the key and scale
// of the window.
// → [[Docs/ui/sequence-editor-redesign]] "Keep in key on the G2"

import G2Core
import G2EditorCore
import SwiftUI

struct SequenceKeepInKeyButton: RestingPatchView {
    /// Read once for all the widths the row is tried in: it adds up the load of the whole patch.
    struct Status {
        let isOn: Bool
        let refusal: PatchState.KeepInKeyRefusal?

        @MainActor
        init(_ context: SequenceSlotContext) {
            let routes = context.keyRoutes
            isOn = routes.contains { !$0.quantizers.isEmpty } && routes.allSatisfy(\.open.isEmpty)
            refusal = isOn ? nil : context.state.keepInKeyRefusal(slot: context.slot)
        }
    }

    let context: SequenceSlotContext
    let status: Status
    let title: String

    private var memory: SequenceEditorMemory {
        .shared
    }

    private var isOn: Bool {
        status.isOn
    }

    var content: some View {
        let refusal = status.refusal
        let needsScale = !isOn && memory.scale == .chromatic
        let isEnabled = refusal == nil && !needsScale && context.slot == context.state.selectedSlot
        TopBarButton(content: .text(title), isOn: isOn, tint: SeqColor.blue, isEnabled: isEnabled) {
            if memory.audition.isActive { memory.keepIdea(slot: context.slot, in: context.state) }
            if isOn {
                context.state.removeKeyQuantizers(slot: context.slot)
            } else {
                context.state.addKeyQuantizers(slot: context.slot, keeping: memory.scale.pitchClasses(root: memory.root))
            }
        }
        .fixedSize()
        .help(help(refusal: refusal, needsScale: needsScale))
    }

    private func help(refusal: PatchState.KeepInKeyRefusal?, needsScale: Bool) -> String {
        if let refusal { return refusal.text }
        if needsScale { return "Choose a scale first. The G2 can then hold the notes to it while it plays." }
        guard isOn else {
            return "The G2 itself holds the notes to the key and scale while it plays, also when an LFO or another sequencer moves them. "
                + "Adds a KeyQuant module after the note sequencers. A note outside the scale plays as the nearest one in it, "
                + "halfway as the upper one."
        }
        let kept = context.keptNotes ?? []
        guard kept == memory.scale.pitchClasses(root: memory.root) else {
            return "The G2 holds the notes to \((0 ..< 12).filter(kept.contains).map { NoteName.pitchClass($0) }.joined(separator: " ")). "
                + "Choose a key or a scale to change that. Click to take the KeyQuant modules away."
        }
        return "The G2 holds the notes to the key and scale while it plays. Click to take the KeyQuant modules away."
    }
}

extension PatchState.KeepInKeyRefusal {
    var text: String {
        switch self {
        case .otherSlot: "Select this slot first."
        case .noPitchCable: "No note sequencer here goes to a pitch input, or it already runs through a KeyQuant with a melody range of its own."
        case .areaFull: "No room for another module in this area."
        case .tooHeavy: "Not enough DSP or memory left for a KeyQuant module."
        }
    }
}
