// SequenceKeyRow.swift
// The key, the scale and the zoom over the steps of the Sequence Editor.
// → [[Docs/ui/sequence-editor-redesign]]

import G2Core
import G2EditorCore
import SwiftUI

/// Takes only plain values and reads the patch itself, so it is left alone when the window goes over to the next 16
/// steps of a chain: laying this row out in three widths took longer than a few steps (#256). For the same reason it
/// must not read `SequenceEditorMemory.scope` while drawing; the actions read it when they are clicked. What differs
/// between One and All (Snap notes, the zoom) stands in views of its own.
struct SequenceKeyRow: RestingPatchView {
    let state: PatchState
    /// The sequencer being edited, and its row.
    let target: SequenceTarget
    let row: Int
    @Bindable private var memory = SequenceEditorMemory.shared
    @State private var choosingScale = false

    init(state: PatchState, target: SequenceTarget, row: Int) {
        self.state = state
        self.target = target
        self.row = row
    }

    private var context: SequenceSlotContext {
        SequenceSlotContext(state: state, slot: target.slot, current: target)
    }

    var content: some View {
        let context = context
        if let editor = context.editor(for: target) {
            let keep = SequenceKeepInKeyButton.Status(context)
            SeqToolRow {
                content(context, editor, keep, keepTitle: "Keep in key on the G2", labels: true)
                content(context, editor, keep, keepTitle: "Keep in key", labels: true)
                content(context, editor, keep, keepTitle: "Keep in key", labels: false)
            }
        }
    }

    private func content(_ context: SequenceSlotContext, _ editor: SequenceEditing, _ keep: SequenceKeepInKeyButton.Status,
                         keepTitle: String, labels: Bool) -> some View
    {
        let chromatic = memory.scale == .chromatic
        return HStack(spacing: 6) {
            if labels { label("Key") }
            Picker("Key", selection: .init(get: { memory.root }, set: { setKey($0, scale: memory.scale) })) {
                ForEach(0 ..< 12, id: \.self) { Text(NoteName.pitchClass($0)).tag($0) }
            }
            .labelsHidden().controlSize(.small).fixedSize()
            .help("Key")
            if labels { label("Scale") }
            scaleButton(context)
            TopBarButton(content: .text("Snap drawing"), isOn: memory.snapDrawing && !chromatic, tint: SeqColor.blue, isEnabled: !chromatic) {
                memory.snapDrawing.toggle()
            }
            .help("Notes you draw land on the scale")
            SnapNotesButton(context: context, editor: editor, action: snapNotes)
            SequenceKeepInKeyButton(context: context, status: keep, title: keepTitle)
            Spacer(minLength: 4)
            if labels { label("Zoom") }
            NoteZoomControls(editor: editor)
        }
    }

    private func label(_ text: String) -> some View {
        Text(text).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize()
    }

    private func scaleButton(_ context: SequenceSlotContext) -> some View {
        Button { choosingScale = true } label: {
            HStack(spacing: 6) {
                Text(memory.scale.title).font(.system(size: TopBarMetrics.labelSize, weight: .medium)).lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 8)
            .frame(minWidth: 110, maxWidth: 190, minHeight: TopBarMetrics.controlSide)
            .background(RoundedRectangle(cornerRadius: TopBarMetrics.cornerRadius).fill(Color.primary.opacity(0.06)))
            .overlay(RoundedRectangle(cornerRadius: TopBarMetrics.cornerRadius).strokeBorder(Color.primary.opacity(0.25), lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Scale: \(memory.scale.title)")
        .accessibilityLabel("Scale \(memory.scale.title)")
        .popover(isPresented: $choosingScale, arrowEdge: .bottom) {
            SequenceScalePicker(context: context) { setKey(memory.root, scale: $0) }
        }
    }

    // MARK: Actions

    private func snapNotes() {
        let context = context
        guard let whole = context.editor(for: target),
              let lane = context.lanes(of: whole.showing(memory.scope)).first(where: { $0.id.row == row }) else { return }
        context.applyTool(for: lane) { if $0.layout.kind == .note { $0.snapToScale() } }
    }

    /// Another key or scale; the KeyQuant modules on the G2 follow.
    private func setKey(_ root: Int, scale: MusicalScale) {
        memory.dropIdea(in: state)
        memory.root = root
        memory.scale = scale
        state.setQuantizedNotes(slot: target.slot, to: scale.pitchClasses(root: root))
        SequenceCreator(context: context, lane: nil).revoice()
    }
}

private struct SnapNotesButton: RestingPatchView {
    let context: SequenceSlotContext
    let editor: SequenceEditing
    let action: () -> Void

    var content: some View {
        TopBarButton(content: .text("Snap notes"), isEnabled: editor.memory.scale != .chromatic && toolsHaveNotes, action: action)
            .help("Moves the notes that are already there to the scale")
    }

    /// Whether the tools work on a row of notes: `toolLanes` without the part shown.
    private var toolsHaveNotes: Bool {
        let memory = editor.memory
        let lanes = memory.showsAll && memory.ticked.contains { $0.target == editor.target } ? context.lanes.filter { memory.ticked.contains($0.id) } : []
        return ([editor] + lanes.map(\.editor)).contains { $0.layout.kind == .note }
    }
}

/// How much of the piano roll is shown, and which part of it. All has no piano roll.
private struct NoteZoomControls: RestingPatchView {
    let editor: SequenceEditing

    var content: some View {
        let memory = editor.memory, isOn = editor.layout.kind == .note && !memory.showsAll
        HStack(spacing: 6) {
            Picker("Zoom", selection: .init(get: { memory.noteZoom }, set: { editor.zoomNotes(to: $0) })) {
                ForEach([12, 24, 36], id: \.self) { Text("\($0)").tag($0) }
                Text("Fit").tag(0)
            }
            .labelsHidden().controlSize(.small).fixedSize()
            .disabled(!isOn)
            .help("Zoom: how many semitones the piano roll shows; Fit shows the notes that play")
            TopBarButton(content: .icon("arrow.up"), isEnabled: isOn && editor.visibleRange.upperBound < 127) { editor.scrollNotes(by: 12) }
                .help("Show higher notes: one octave")
            TopBarButton(content: .icon("arrow.down"), isEnabled: isOn && editor.lowNote > 0) { editor.scrollNotes(by: -12) }
                .help("Show lower notes: one octave")
        }
    }
}
