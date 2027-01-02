// PatchFindBar.swift
// Edit ▸ Find in Patch: the bar over the canvas. What is found and where Enter goes is in
// `CanvasViewState+Find.swift`; the canvas itself dims the other modules.

import AppKit
import G2Core
import G2EditorCore
import SwiftUI

struct PatchFindBar: View {
    let state: PatchState
    let viewState: CanvasViewState
    let selections: CanvasSelectionHub
    let slot: Int

    @FocusState private var fieldFocused: Bool

    var body: some View {
        if let find = viewState.find, slot == state.selectedSlot {
            bar(find, matches: PatchFind.matches(of: find.text, in: patch))
                .onAppear { fieldFocused = true }
                .onChange(of: find.focusRequests) { fieldFocused = true }
        }
    }

    private var patch: G2Patch {
        state.patch(inSlot: slot)
    }

    private func bar(_ find: CanvasFind, matches: [PatchFind.Match]) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("Module name or type", text: Binding(
                get: { viewState.find?.text ?? "" },
                set: { viewState.setFindText($0, in: patch) }
            ))
            .textFieldStyle(.plain)
            .font(.system(size: 12))
            .frame(width: 170)
            .focused($fieldFocused)
            .onSubmit { step(forward: !NSEvent.modifierFlags.contains(.shift)) }
            .onExitCommand { viewState.closeFind() }
            Text(counter(find, matches: matches))
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .frame(width: 62, alignment: .trailing)
            TopBarButton(content: .icon("chevron.left"), isEnabled: !matches.isEmpty, repeats: true) { step(forward: false) }
                .help("Previous module (⇧Enter)")
            TopBarButton(content: .icon("chevron.right"), isEnabled: !matches.isEmpty, repeats: true) { step(forward: true) }
                .help("Next module (Enter)")
            TopBarButton(content: .text("Select All"), isEnabled: !matches.isEmpty) { selectAll(matches) }
                .help("Select the modules found in this area")
            Button { viewState.closeFind() } label: { Image(systemName: "xmark") }
                .buttonStyle(.borderless)
                .help("Close (Esc)")
        }
        .font(.system(size: 11))
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background { RoundedRectangle(cornerRadius: 6).fill(.background) }
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.4)))
        .shadow(color: .black.opacity(0.3), radius: 6, y: 2)
        .padding(.top, 8)
        .padding(.trailing, 20)
    }

    private func counter(_ find: CanvasFind, matches: [PatchFind.Match]) -> String {
        if find.text.allSatisfy(\.isWhitespace) { return "" }
        if matches.isEmpty { return "Not found" }
        guard let current = find.current, let index = matches.firstIndex(of: current) else {
            return "\(matches.count) found"
        }
        return "\(index + 1) of \(matches.count)"
    }

    private func step(forward: Bool) {
        viewState.findNext(forward: forward, in: patch)
        fieldFocused = true
    }

    /// The found modules become the selection, in one area: the one in use, or the other when nothing was found there.
    private func selectAll(_ matches: [PatchFind.Match]) {
        let used = viewState.selectedArea
        if let area = matches.contains(where: { $0.area == used }) ? used : matches.first?.area {
            selections.clear()
            selections.selection(for: area).moduleIDs = Set(matches.filter { $0.area == area }.map(\.moduleID))
        }
        viewState.closeFind()
    }
}
