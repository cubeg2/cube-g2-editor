// KnobAutoAssignSnapshotTool.swift
// Zdjęcia Parameter Overview przed i po Auto Assign oraz okna Assign Wizard — kontrola
// wyglądu i wyniku bez Norda i bez otwierania aplikacji.
//
// Użycie:
//   swift run G2EditorApp --snapshot-knob-assign <katalog> --patch <plik.pch2> [--dark] [--macros]
//
// Zapisuje `overview-before.png`, `overview-after.png` i `wizard.png`, a na konsolę
// wypisuje, co trafiło na każdą stronę.

import AppKit
import G2Core
import G2EditorCore
import SwiftUI

enum KnobAutoAssignSnapshot {
    /// Zwraca kod wyjścia, gdy rozpoznał swój tryb; `nil` = zwykły start aplikacji.
    static func handleCommandLine(_ args: [String]) -> Int32? {
        guard let flag = args.firstIndex(of: "--snapshot-knob-assign") else { return nil }
        guard args.indices.contains(flag + 1) else {
            print("❌ Podaj katalog: --snapshot-knob-assign <katalog> --patch <plik.pch2>")
            return 2
        }
        let directory = URL(fileURLWithPath: (args[flag + 1] as NSString).expandingTildeInPath)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let dark = args.contains("--dark")
        app.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        AppFonts.register()
        app.finishLaunching()

        return MainActor.assumeIsolated {
            let state = PatchState()
            if let index = args.firstIndex(of: "--patch"), args.indices.contains(index + 1) {
                _ = state.load(url: URL(fileURLWithPath: (args[index + 1] as NSString).expandingTildeInPath))
            }
            let scheme: ColorScheme = dark ? .dark : .light
            /// Prawdziwe okno AppKit, nie `ImageRenderer` — ten nie rysuje kontrolek systemowych
            /// (GroupBox, Button) i zostawia w ich miejscu znak zakazu.
            @MainActor func save(_ view: some View, _ name: String) -> Bool {
                let host = NSHostingView(rootView: view.environment(\.colorScheme, scheme)
                    .background(Color(nsColor: .windowBackgroundColor)))
                let size = host.fittingSize
                let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                                      styleMask: [.borderless], backing: .buffered, defer: false)
                window.appearance = app.appearance
                window.contentView = host
                host.frame = NSRect(origin: .zero, size: size)
                host.layoutSubtreeIfNeeded()
                RunLoop.main.run(until: Date().addingTimeInterval(0.3))
                guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return false }
                host.cacheDisplay(in: host.bounds, to: rep)
                guard let png = rep.representation(using: .png, properties: [:]),
                      (try? png.write(to: directory.appendingPathComponent(name), options: .atomic)) != nil
                else {
                    print("❌ Nie mogę zapisać \(name)")
                    return false
                }
                return true
            }
            guard save(ParameterOverviewPanel(state: state), "overview-before.png"),
                  save(KnobAutoAssignWizard(state: state), "wizard.png") else { return 2 }
            let options = args.contains("--macros")
                ? G2KnobAutoAssign.Options(purpose: .playLive) : .autoAssign
            print("Zmienione gałki: \(state.autoAssignKnobs(options))")
            guard save(ParameterOverviewPanel(state: state), "overview-after.png") else { return 2 }
            let patch = state.slots[state.selectedSlot]
            for page in 0 ..< G2KnobPages.pageCount {
                let names = (0 ..< G2KnobPages.knobsPerPage).compactMap { slot -> String? in
                    guard let knob = patch.knobAssignments[G2KnobPages.knobIndex(page: page, slot: slot)],
                          let area = knob.area,
                          let module = patch.modules(in: area).first(where: { $0.id == knob.moduleID }),
                          let def = ModuleDatabase.module(id: module.typeID),
                          def.paramNames.indices.contains(knob.paramIndex) else { return nil }
                    return "\(module.label)#\(module.id).\(def.paramNames[knob.paramIndex])"
                }
                if !names.isEmpty { print("\(G2KnobPages.pageLabel(page)): \(names.joined(separator: ", "))") }
            }
            print("✅ Zdjęcia w \(directory.path)")
            return 0
        }
    }
}
