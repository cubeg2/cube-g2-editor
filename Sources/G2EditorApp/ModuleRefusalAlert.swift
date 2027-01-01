// ModuleRefusalAlert.swift
// Okienko, gdy moduły nie mogą wejść do obszaru, do którego ktoś je dodaje.

import AppKit
import G2Core
import G2EditorCore

@MainActor
enum ModuleRefusalAlert {
    /// `true` = modułów nie da się dodać i użytkownik już wie dlaczego.
    static func shown(for typeIDs: [Int], area: PatchArea, state: PatchState) -> Bool {
        guard let refusal = state.refusal(ofModules: typeIDs, in: area) else { return false }
        let alert = NSAlert()
        alert.alertStyle = .warning
        switch refusal {
        case .onlyInFX:
            alert.messageText = "Fx-In works only in the FX area."
            alert.informativeText = "Add it to the FX area of the patch instead."
        case .areaFull:
            alert.messageText = "Not enough room in the \(area == .voice ? "Voice" : "FX") area."
            alert.informativeText = "The G2 allows \(G2Patch.maxModulesPerArea) modules in each area."
        }
        alert.runModal()
        return true
    }
}
