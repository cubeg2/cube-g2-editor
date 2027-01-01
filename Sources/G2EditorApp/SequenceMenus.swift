// SequenceMenus.swift
// What a right-click offers in the Sequence Editor: on a sequencer (its card, or its name among the rows) and on a step.
// → [[Docs/ui/sequence-editor-redesign]] "Prawy klik"

import G2Core
import G2EditorCore
import SwiftUI

// MARK: - A sequencer

/// Rename, show on the patch, delete.
private struct SequencerMenu: ViewModifier {
    let context: SequenceSlotContext
    let editor: SequenceEditing
    @Environment(\.showModuleOnPatch) private var showModule
    @State private var renaming = false
    @State private var name = ""

    func body(content: Content) -> some View {
        let isWatched = context.slot == context.state.selectedSlot, old = context.name(editor)
        // The chord sound knows its three sequencers by their names.
        let isVoice = context.chordVoices.contains { $0.target == editor.target }
        content
            .contextMenu {
                Button(isVoice ? "Rename (the chord sound needs this name)" : "Rename…") {
                    name = old
                    renaming = true
                }
                .disabled(isVoice)
                Button("Show on the Patch") { showModule(editor.target.area, editor.target.moduleID) }.disabled(!isWatched)
                Divider()
                Button("Delete \(old)", role: .destructive) { editor.delete(clockGroup: context.clockGroup(of: editor.target)) }
                    .disabled(!isWatched)
            }
            .alert("Rename \(old)", isPresented: $renaming) {
                TextField("Name", text: $name)
                Button("Rename") { editor.rename(to: name) }.disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Up to \(G2ModuleName.maxLength) characters; the module on the patch gets this name.")
            }
    }
}

extension EnvironmentValues {
    /// Selects a module and scrolls the patch to it.
    @Entry var showModuleOnPatch: (_ area: PatchArea, _ moduleID: Int) -> Void = { _, _ in }
}

extension SequenceEditing {
    func rename(to name: String) {
        settle()
        state.renameSequencer(slot: target.slot, area: target.area, sequencerID: target.moduleID, to: name.trimmingCharacters(in: .whitespaces))
    }

    /// Takes the whole sequencer out. One ⌘Z brings it back.
    func delete(clockGroup ids: [Int]) {
        settle()
        let heard = memory.heard
        state.undoManager.beginUndoGrouping()
        // Solo would go on silencing the others, and a muted one would come back with empty steps.
        if memory.muted.contains(target) || memory.soloed.contains(target) {
            memory.muted.remove(target)
            memory.soloed.remove(target)
            SequenceMixer.refresh(state: state, slot: target.slot, area: target.area, ids: ids)
        }
        let gone = state.deleteSequencer(slot: target.slot, area: target.area, sequencerID: target.moduleID)
        func stays(_ other: SequenceTarget) -> Bool {
            other.slot != target.slot || other.area != target.area || !gone.contains(other.moduleID)
        }
        // A new module may get the number of a deleted one.
        memory.silenced = memory.silenced.filter { stays($0.key) }
        memory.locks = memory.locks.filter { stays($0.key) }
        memory.restoreOnUndo(heard, in: state)
        state.undoManager.setActionName("Delete Sequencer")
        state.undoManager.endUndoGrouping()
        memory.held = memory.held.filter(stays)
        memory.autoFits = memory.autoFits.filter { stays($0.target) && memory.fits[$0].map { stays($0.leader) } == true }
        memory.ticked = memory.ticked.filter { stays($0.target) }
    }
}

// MARK: - A step

/// The menu of the step under the pointer. The grids are one picture each, so the step is worked out from the place of
/// the click; a monitor sees the click before the drawing gesture does.
private struct StepMenu: NSViewRepresentable {
    let editor: SequenceEditing
    /// A row of triggers: Clear switches the step off and leaves its value.
    let clearsGates: Bool
    let onUse: () -> Void

    @MainActor
    final class Coordinator: NSObject {
        var menu: StepMenu
        weak var view: NSView?
        private var monitor: Any?

        init(_ menu: StepMenu) {
            self.menu = menu
            super.init()
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.rightMouseDown, .leftMouseDown]) { [weak self] event in
                MainActor.assumeIsolated { self?.open(event) == true } ? nil : event
            }
        }

        func stop() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }

        private func open(_ event: NSEvent) -> Bool {
            guard event.type == .rightMouseDown || event.modifierFlags.contains(.control), let view, event.window === view.window else { return false }
            let point = view.convert(event.locationInWindow, from: nil), editor = menu.editor
            // The visible part alone is not enough: a view that does not clip sees past its own edges.
            guard view.bounds.contains(point), view.visibleRect.contains(point),
                  let step = StepCell.step(at: point.x, width: view.bounds.width, columns: editor.gridSteps, steps: editor.steps) else { return false }
            NSMenu.popUpContextMenu(items(step), with: event, for: view)
            return true
        }

        private func items(_ step: Int) -> NSMenu {
            let editor = menu.editor, number = editor.firstStep + step + 1, rest = editor.stepsFrom(step), result = NSMenu()
            result.autoenablesItems = false
            func add(_ title: String, isEnabled: Bool = true, _ action: @escaping () -> Void) {
                let item = NSMenuItem(title: title, action: #selector(choose(_:)), keyEquivalent: "")
                item.target = self
                item.isEnabled = isEnabled
                item.representedObject = action
                result.addItem(item)
            }
            let isLocked = editor.locks.contains(step), gates = menu.clearsGates
            add(isLocked ? "Unlock Step \(number)" : "Lock Step \(number)") { editor.toggleLock(step) }
            result.addItem(.separator())
            add("Clear Step \(number)", isEnabled: !isLocked && editor.hasSomething(in: step ..< step + 1, gates: gates)) {
                editor.clear(step ..< step + 1, gates: gates)
            }
            if rest.count > 1 {
                add("Clear Steps \(number)–\(number + rest.count - 1)", isEnabled: editor.hasSomething(in: rest, gates: gates)) { editor.clear(rest, gates: gates) }
            }
            return result
        }

        @objc private func choose(_ item: NSMenuItem) {
            menu.onUse()
            (item.representedObject as? () -> Void)?()
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        context.coordinator.view = view
        return view
    }

    func updateNSView(_: NSView, context: Context) {
        context.coordinator.menu = self
    }

    static func dismantleNSView(_: NSView, coordinator: Coordinator) {
        coordinator.stop()
    }
}

extension View {
    func sequencerMenu(_ context: SequenceSlotContext, _ editor: SequenceEditing) -> some View {
        modifier(SequencerMenu(context: context, editor: editor))
    }

    /// A right-click on a step of a grid that fills this view. `onUse` comes before the action.
    func stepMenu(_ editor: SequenceEditing, isOn: Bool = true, clearsGates: Bool = false, onUse: @escaping () -> Void = {}) -> some View {
        background { if isOn { StepMenu(editor: editor, clearsGates: clearsGates, onUse: onUse) } }
    }
}
