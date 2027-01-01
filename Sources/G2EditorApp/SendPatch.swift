// SendPatch.swift
// Patch ▸ Send Patch to ▸ <Nord> ▸ Slot A–D: cały patch z tego Norda do slotu innego,
// i Performance ▸ Send Performance to ▸ <Nord>: wszystkie cztery sloty z ustawieniami.
// Jedzie to, co widać w edytorze, razem z niezapisanymi zmianami; Nord, z którego patch
// pochodzi, niczego nie dostaje i gra dalej → [[Docs/usb/kilka-nordow]].

import AppKit
import G2Core
import G2EditorCore
import SwiftUI

/// Przy jednym Nordzie nie ma tu nic. Odłączony Nord zostaje na liście wyszarzony, żeby
/// było widać, czemu nie da się do niego wysłać.
struct SendPatchMenu: View {
    let state: PatchState?

    private static let letters = ["A", "B", "C", "D"]

    var body: some View {
        let sessions = NordSessions.shared
        if sessions.hasSeveral, let state, let source = sessions.session(of: state) {
            Menu("Send Patch to") {
                ForEach(sessions.all.filter { $0 !== source }) { target in
                    Menu(sessions.label(of: target) + target.connectionNote) {
                        ForEach(Self.letters.indices, id: \.self) { slot in
                            Button(title(slot, in: target)) {
                                SendPatch.send(slot: state.selectedSlot, of: state, to: target, slot: slot)
                            }
                        }
                    }
                    .disabled(!target.isConnected || !target.device.acceptsPatchChange)
                }
            }
            .disabled(!state.isLoaded)
        }
    }

    /// Z nazwą patcha, który teraz tam siedzi — widać, co zostanie zastąpione.
    private func title(_ slot: Int, in target: NordSession) -> String {
        let name = target.state.slots.indices.contains(slot) ? target.state.slots[slot].name : ""
        return "Slot \(Self.letters[slot])" + (name.isEmpty ? "" : " — \(name)")
    }
}

/// Performance ▸ Send Performance to ▸ <Nord>: cztery sloty i ustawienia naraz.
struct SendPerformanceMenu: View {
    let state: PatchState?

    var body: some View {
        let sessions = NordSessions.shared
        if sessions.hasSeveral, let state, let source = sessions.session(of: state) {
            Menu("Send Performance to") {
                ForEach(sessions.all.filter { $0 !== source }) { target in
                    Button(sessions.label(of: target) + target.connectionNote) {
                        SendPatch.sendPerformance(of: state, to: target)
                    }
                    .disabled(!target.isConnected || !target.device.acceptsPatchChange)
                }
            }
            .disabled(!state.hasPerformanceSettings)
        }
    }
}

@MainActor
enum SendPatch {
    static func send(slot: Int, of source: PatchState, to target: NordSession, slot targetSlot: Int) {
        let (state, device) = (target.state, target.device)
        guard source.slots.indices.contains(slot),
              UnsavedChangesGuard.shared.confirmDiscard(slot: targetSlot, in: state),
              target.isConnected, device.acceptsPatchChange else { return }
        let patch = source.slots[slot]
        state.receivePatch(patch, fileData: source.fileData(ofSlot: slot), intoSlot: targetSlot)
        deliver(patch.name, to: target, slots: [targetSlot]) { await device.send(state, onlyFocusedSlot: true) }
    }

    /// Nord docelowy przechodzi przy tym w tryb Performance, jak przy otwarciu `.prf2`.
    static func sendPerformance(of source: PatchState, to target: NordSession) {
        let (state, device) = (target.state, target.device)
        guard source.hasPerformanceSettings,
              UnsavedChangesGuard.shared.confirmDiscard(in: state),
              target.isConnected, device.acceptsPatchChange else { return }
        state.receivePerformance(from: source)
        deliver(state.performanceName, to: target, slots: Array(state.slots.indices)) {
            await device.send(state, followDocument: true)
        }
    }

    /// Wysyłka i napis na wskaźniku; `slots` — te, które Nord ma potwierdzić.
    private static func deliver(_ name: String, to target: NordSession, slots: [Int],
                                upload: @escaping () async -> Void)
    {
        let sessions = NordSessions.shared
        let label = sessions.label(of: target)
        Task {
            sessions.sendNote = "Sending to \(label)…"
            await upload()
            guard target.isConnected, slots.allSatisfy(target.device.isSlotConfirmed) else {
                sessions.sendNote = nil
                // W oknie tego Norda powód stoi na pasku błędu; z innego okna go nie widać.
                if !sessions.isOnScreen(target) {
                    explain(name, label: label, reason: target.device.uploadFailure)
                }
                return
            }
            let note = "Sent to \(label)"
            sessions.sendNote = note
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            if sessions.sendNote == note { sessions.sendNote = nil }
        }
    }

    private static func explain(_ name: String, label: String, reason: String?) {
        let alert = NSAlert()
        alert.messageText = "“\(name)” was not sent to \(label)"
        alert.informativeText = reason ?? "The G2 was disconnected or did not accept it."
        alert.runModal()
    }
}
