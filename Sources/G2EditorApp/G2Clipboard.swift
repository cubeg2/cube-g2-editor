// G2Clipboard.swift
// Typy do kopiowania/wklejania modułów (⌘C / ⌘V).
// G2ClipboardContent jest Codable i trafia na NSPasteboard jako JSON.

import AppKit
import G2Core
import G2EditorCore

// MARK: - NSPasteboard helpers

extension G2ClipboardContent {
    private static let pasteboardType = NSPasteboard.PasteboardType("com.g2editor.modules")

    /// Zapisuje zawartość na systemowy schowek.
    func writeToPasteboard() {
        guard let data = try? JSONEncoder().encode(self) else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setData(data, forType: Self.pasteboardType)
    }

    /// Czy na schowku w ogóle są nasze moduły — samo sprawdzenie typu, bez dekodowania
    /// JSON-a. Tyle wystarczy, żeby włączyć albo wygasić „Paste" w menu, a menu pyta o to
    /// wielokrotnie, dopóki jest otwarte.
    static var hasModulesOnPasteboard: Bool {
        NSPasteboard.general.availableType(from: [pasteboardType]) != nil
    }

    /// Czyta zawartość ze schowka. Zwraca nil jeśli brak danych G2.
    static func readFromPasteboard() -> G2ClipboardContent? {
        guard let data = NSPasteboard.general.data(forType: pasteboardType),
              let content = try? JSONDecoder().decode(G2ClipboardContent.self, from: data)
        else { return nil }
        return content
    }
}

// MARK: - Duch wklejenia

extension G2ClipboardContent {
    /// Moduły ze schowka jako obrysy dla `BlockDropGhost` — typ, pozycja i nazwa.
    func ghostModules(in area: PatchArea) -> [G2Module] {
        modules.enumerated().map { index, clip in
            var module = G2Module(id: index + 1, typeID: clip.typeID, area: area)
            module.column = clip.column
            module.row = clip.row
            module.label = clip.label
            return module
        }
    }
}
