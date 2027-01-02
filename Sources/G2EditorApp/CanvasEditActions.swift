// CanvasEditActions.swift
// Cut, Copy, Paste, Duplicate, Delete and Select All for the modules on the canvas: one place for the Edit menu
// and for the keys.

import G2Core
import G2EditorCore
import SwiftUI

@MainActor
struct CanvasEditActions {
    let state: PatchState
    let area: PatchArea
    let selection: CanvasSelection

    func copy() {
        guard let content = G2ClipboardContent.make(modules: state.patch.modules(in: area),
                                                    cables: state.patch.cables(in: area),
                                                    ids: selection.targets,
                                                    labels: state.patch.moduleLabels(in: area)) else { return }
        content.writeToPasteboard()
    }

    func cut() {
        copy()
        delete()
    }

    /// The modules hang at the pointer, a click on the canvas puts them down.
    func paste() {
        guard let content = G2ClipboardContent.readFromPasteboard(), !content.modules.isEmpty else { return }
        selection.pendingPaste = content
    }

    func pasteParams() {
        guard let content = G2ClipboardContent.readFromPasteboard() else { return }
        state.pasteParameters(content, into: selection.targets, area: area)
    }

    func duplicate() {
        let targets = selection.targets
        let types = state.patch.modules(in: area).filter { targets.contains($0.id) }.map(\.typeID)
        if ModuleRefusalAlert.shown(for: types, area: area, state: state) { return }
        let ids = state.duplicateModules(targets, area: area)
        guard !ids.isEmpty else { return }
        selection.clear()
        selection.moduleIDs = ids
    }

    /// Selected cables go first; on their own they leave the clicked module alone.
    func delete() {
        if !selection.cables.isEmpty {
            state.disconnectCables(selection.cables, area: area)
            selection.cables = []
            guard !selection.moduleIDs.isEmpty else { return }
        }
        let targets = selection.targets
        guard !targets.isEmpty else { return }
        state.deleteModules(moduleIDs: targets, area: area)
        selection.clear()
    }

    func selectAll() {
        selection.moduleIDs = Set(state.patch.modules(in: area).map(\.id))
        selection.activeID = nil
    }
}

/// ⌘C, ⌘V, ⌘A and Delete of an editor window, as invisible buttons.
///
/// They stand outside the canvas and hold nothing but objects, because SwiftUI keeps the action a shortcut had when
/// the window opened: as buttons of the canvas they went on with the patch and the area of that moment, and ⌘A
/// selected the modules of an empty patch, that is nothing (xav and Kuba, 2027-01-02).
struct CanvasShortcutButtons: View {
    let state: PatchState
    let viewState: CanvasViewState
    let selections: CanvasSelectionHub

    var body: some View {
        Group {
            Button("") { actions.delete() }.keyboardShortcut(.delete, modifiers: [])
            // The Delete key of a Mac sends 7F, which `.delete` (08) does not take.
            Button("") { actions.delete() }.keyboardShortcut("\u{7F}", modifiers: [])
            Button("") { actions.delete() }.keyboardShortcut(.deleteForward, modifiers: [])
            Button("") { actions.copy() }.keyboardShortcut("c", modifiers: .command)
            Button("") { actions.paste() }.keyboardShortcut("v", modifiers: .command)
            Button("") { actions.selectAll() }.keyboardShortcut("a", modifiers: .command)
        }
        .opacity(0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// The area under the pointer when both are on screen → `CanvasViewState.selectedArea`.
    private var actions: CanvasEditActions {
        let area = viewState.selectedArea
        return CanvasEditActions(state: state, area: area, selection: selections.selection(for: area))
    }
}
