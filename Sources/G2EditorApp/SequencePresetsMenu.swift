// SequencePresetsMenu.swift
// ‹ Presets › and Save of the Sequence Editor: ready-made patterns for the kind of sequencer, the rhythm bank and the
// user's own patterns. The arrows step through the same list as the menu.
// → [[Docs/ui/sequence-editor-redesign]]

import G2Core
import G2EditorCore
import SwiftUI

struct SequencePresetsMenu: RestingPatchView {
    let lane: SequenceLane
    @State private var saving = false
    @State private var name = ""

    private struct Entry {
        let name: String
        let group: String?
        let apply: () -> Void
    }

    private var editor: SequenceEditing {
        lane.editor
    }

    private var memory: SequenceEditorMemory {
        editor.memory
    }

    /// Scale runs (SeqNote), the ready-made patterns, then My patterns: the order the arrows go in.
    private var readyMade: [Entry] {
        let presets = switch editor.layout.kind {
        case .note: SequencePresets.figures
        case .event: SequencePresets.rhythms
        case .value, .controlled: SequencePresets.curves
        }
        let runs = editor.layout.kind == .note ? [
            Entry(name: "Scale up", group: nil) { editor.applyScaleRun(descending: false) },
            Entry(name: "Scale down", group: nil) { editor.applyScaleRun(descending: true) },
        ] : []
        return runs + presets.map { preset in Entry(name: preset.name, group: preset.group) { editor.applyPreset(preset) } }
    }

    private var mine: [SequenceUserPattern] {
        memory.library.patterns(in: editor.userCategory)
    }

    var content: some View {
        let ready = readyMade, mine = mine
        let entries = ready + mine.map { pattern in Entry(name: pattern.name, group: nil) { editor.applyUserPattern(pattern) } }
        let cursor = memory.presetCursor[editor.target]
        let groups = ready.compactMap(\.group).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        HStack(spacing: 4) {
            TopBarButton(content: .icon("chevron.left"), repeats: true) { step(-1, entries) }.help("Previous preset")
            Menu(cursor.flatMap { entries.indices.contains($0) ? entries[$0].name : nil } ?? "Presets") {
                ForEach(ready.indices.filter { ready[$0].group == nil }, id: \.self) { item($0, entries) }
                ForEach(groups, id: \.self) { group in
                    Menu(group) { ForEach(ready.indices.filter { ready[$0].group == group }, id: \.self) { item($0, entries) } }
                }
                Divider()
                Menu("My patterns (\(mine.count))") {
                    ForEach(mine.indices, id: \.self) { item(ready.count + $0, entries) }
                    if !mine.isEmpty {
                        Divider()
                        Menu("Delete") {
                            ForEach(mine) { pattern in Button(pattern.name) { editor.deleteUserPattern(pattern) } }
                        }
                    }
                }
            }
            .menuStyle(.button)
            .controlSize(.small)
            .frame(width: 104)
            .help("Ready-made patterns. Locked steps stay; one ⌘Z brings the old pattern back.")
            TopBarButton(content: .icon("chevron.right"), repeats: true) { step(1, entries) }.help("Next preset")
            TopBarButton(content: .text("Save")) {
                name = ""
                saving = true
            }
            .help("Save this pattern among your own")
        }
        .fixedSize()
        .alert("Save pattern", isPresented: $saving) {
            TextField("Name", text: $name)
            Button("Save") { editor.saveCurrentAsUserPattern(named: name) }
                .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Saved under Presets ▸ My patterns, among your \(editor.userCategory.title) patterns. The same name replaces the old one.")
        }
    }

    private func item(_ index: Int, _ entries: [Entry]) -> some View {
        Toggle(entries[index].name, isOn: .init(get: { memory.presetCursor[editor.target] == index }, set: { _ in apply(index, entries) }))
    }

    private func step(_ delta: Int, _ entries: [Entry]) {
        guard !entries.isEmpty else { return }
        apply(memory.presetCursor[editor.target].map { ($0 + delta + entries.count) % entries.count } ?? (delta > 0 ? 0 : entries.count - 1), entries)
    }

    private func apply(_ index: Int, _ entries: [Entry]) {
        guard entries.indices.contains(index) else { return }
        memory.presetCursor[editor.target] = index
        entries[index].apply()
    }
}
