import Foundation
import G2Core

/// Spis zakładek instrukcji G2 (PDF): rozpoznaje właściwe wydanie i znajduje w nim moduł.
///
/// Przyjmujemy tylko ostatnie wydanie, dla systemu 1.4x — w starszych nie wszystko się
/// zgadza (decyzja użytkownika 2026-12-22). Rozpoznajemy po treści, nie po nazwie pliku.
/// Sam PDF czyta `G2Manual` w aplikacji; tu jest logika bez PDFKit, żeby dało się ją testować.
public struct G2ManualIndex: Sendable {
    /// Moduły, których instrukcja nie opisuje: Driver i Resonator.
    public static let undescribedTypeIDs: Set<Int> = [35, 56]

    /// Ile pierwszych stron podać w `openingText`: numer wydania stoi na okładce i nad spisem treści.
    public static let openingPageCount = 3

    private let positions: [String: Int]

    /// `nil`, gdy to nie jest instrukcja G2 w wydaniu 1.4x z zakładką każdego opisanego modułu.
    public init?(openingText: String, bookmarks: [String]) {
        guard Self.key(openingText).contains("NORDMODULARG2V1.4X") else { return nil }
        positions = Dictionary(bookmarks.enumerated().map { (Self.key($1), $0) }) { first, _ in first }
        guard ModuleDatabase.all.allSatisfy({
            Self.undescribedTypeIDs.contains($0.id) || bookmark(for: $0) != nil
        }) else { return nil }
    }

    /// Numer zakładki modułu na liście podanej w `init`.
    public func bookmark(for module: ModuleDef) -> Int? {
        guard !Self.undescribedTypeIDs.contains(module.id) else { return nil }
        return positions[Self.key(module.shortName)]
    }

    /// Instrukcja pisze te same nazwy raz wielkimi, raz małymi literami, czasem ze spacją.
    private static func key(_ text: String) -> String {
        text.uppercased().filter { !$0.isWhitespace }
    }
}
