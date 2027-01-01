// G2Manual.swift
// Instrukcja Nord Modular G2 (PDF) z dysku użytkownika: wskazanie pliku i otwieranie od razu
// na opisie modułu (okno: ManualWindow.swift). Pliku nie dołączamy — należy do Clavii.
//
// Własne okno zamiast Podglądu, bo innemu programowi nie da się kazać otworzyć pliku na
// danej stronie. Odnośniki w tekście obsługuje sam `PDFView`.

import AppKit
import G2Core
import G2EditorCore
import PDFKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
@Observable
final class G2Manual {
    static let shared = G2Manual()

    private static let pathKey = "g2_manual_path"
    /// Strona Clavii (Nord Keyboards) z plikami do G2 — stąd użytkownik sam pobiera instrukcję.
    private static let downloadPage = "https://www.nordkeyboards.com/legacy-products/nord-modular-g2/downloads/"

    private(set) var path = UserDefaults.standard.string(forKey: G2Manual.pathKey)

    private struct Loaded {
        let path: String
        let document: PDFDocument
        let index: G2ManualIndex
        let destinations: [PDFDestination?]
    }

    @ObservationIgnored private var loaded: Loaded?

    // MARK: Opening

    /// Otwiera instrukcję na opisie modułu, a bez modułu — tam, gdzie była (na początku
    /// za pierwszym razem). Gdy pliku nie ma, najpierw prosi o wskazanie.
    func open(module: ModuleDef? = nil) {
        guard let manual = load() ?? askForFile() else { return }
        ManualWindow.show(manual.document, at: module.flatMap { destination(of: $0, in: manual) })
    }

    /// Strona z opisem modułu; `nil`, gdy instrukcji nie wskazano albo go nie opisuje.
    func page(of module: ModuleDef) -> Int? {
        guard let manual = load(), let page = destination(of: module, in: manual)?.page else { return nil }
        return manual.document.index(for: page) + 1
    }

    /// Pozycja menu pod prawym przyciskiem, ta sama w przeglądarce i na kanwie;
    /// `nil` = instrukcja nie opisuje modułu.
    func menuTitle(for module: ModuleDef) -> String? {
        guard !G2ManualIndex.undescribedTypeIDs.contains(module.id) else { return nil }
        return page(of: module).map { "Open Manual (Page \($0))" } ?? "Open Manual…"
    }

    private func destination(of module: ModuleDef, in manual: Loaded) -> PDFDestination? {
        guard let bookmark = manual.index.bookmark(for: module),
              let target = manual.destinations[bookmark] else { return nil }
        return target.atHeading
    }

    // MARK: Choosing the file

    /// Przycisk w Settings ▸ General.
    func choose() {
        _ = pickFile()
    }

    func openDownloadPage() {
        if let url = URL(string: Self.downloadPage) { NSWorkspace.shared.open(url) }
    }

    private func askForFile() -> Loaded? {
        path == nil
            ? ask("Choose the G2 manual",
                  "The editor opens the Nord Modular G2 manual (PDF, version 1.4) from your Mac. "
                      + "You can download it for free from Clavia's website.")
            : ask("The G2 manual can't be opened",
                  "The file was moved, deleted or changed. Choose it again, or download it from Clavia's website.")
    }

    private func ask(_ title: String, _ text: String) -> Loaded? {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        alert.addButton(withTitle: "Choose File…")
        alert.addButton(withTitle: "Download from Clavia")
        alert.addButton(withTitle: "Cancel")
        switch alert.runModal() {
        case .alertFirstButtonReturn: return pickFile()
        case .alertSecondButtonReturn: openDownloadPage()
        default: break
        }
        return nil
    }

    private func pickFile() -> Loaded? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.pdf]
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        panel.message = "Choose the Nord Modular G2 manual, version 1.4 (PDF)"
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        guard let manual = Self.read(url.path) else {
            return ask("This isn't the G2 manual version 1.4",
                       "The editor needs the last edition of the manual, \u{201C}Nord Modular G2 V1.4x\u{201D}. "
                           + "You can download it for free from Clavia's website.")
        }
        loaded = manual
        path = url.path
        UserDefaults.standard.set(url.path, forKey: Self.pathKey)
        return manual
    }

    // MARK: Reading the file

    private func load() -> Loaded? {
        guard let path, FileManager.default.fileExists(atPath: path) else { return nil }
        if loaded?.path != path { loaded = Self.read(path) }
        return loaded
    }

    private static func read(_ path: String) -> Loaded? {
        guard let document = PDFDocument(url: URL(fileURLWithPath: path)), let root = document.outlineRoot
        else { return nil }
        var labels: [String] = []
        var destinations: [PDFDestination?] = []
        func collect(_ outline: PDFOutline) {
            for child in (0 ..< outline.numberOfChildren).compactMap({ outline.child(at: $0) }) {
                labels.append(child.label ?? "")
                destinations.append(child.destination ?? (child.action as? PDFActionGoTo)?.destination)
                collect(child)
            }
        }
        collect(root)
        let opening = (0 ..< min(G2ManualIndex.openingPageCount, document.pageCount))
            .compactMap { document.page(at: $0)?.string }.joined(separator: "\n")
        return G2ManualIndex(openingText: opening, bookmarks: labels).map {
            Loaded(path: path, document: document, index: $0, destinations: destinations)
        }
    }
}

/// „Open Manual” w menu modułu i jego kontrolek na kanwie. Osobny widok, bo treść menu kanwy
/// liczy się przy każdym jej odrysowaniu, a numer strony wymaga wczytania pliku.
struct ManualMenuButton: View {
    let typeID: Int

    var body: some View {
        if let module = ModuleDatabase.module(id: typeID) {
            if let title = G2Manual.shared.menuTitle(for: module) {
                Button(title) { G2Manual.shared.open(module: module) }
            } else {
                Button("Not in the G2 Manual") {}.disabled(true)
            }
        }
    }
}

extension PDFDestination {
    /// Od lewej krawędzi strony i odrobinę nad nagłówkiem — inaczej okno ucina margines.
    var atHeading: PDFDestination? {
        page.map { PDFDestination(page: $0, at: NSPoint(x: 0, y: point.y + 8)) }
    }
}
