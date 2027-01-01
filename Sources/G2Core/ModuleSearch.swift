// ModuleSearch.swift
// Finding a module type by a few typed letters, best match first — for Add Module (key M).

import Foundation

public enum ModuleSearch {
    /// The module types that match every word of `text`. The short name comes first (`osc` →
    /// OscA, OscB…), then words of the full name, then any part of a name, then the category.
    /// Equal matches: recently used ones first, the rest as in the module bar.
    /// No text matches everything. Modules the area does not take are left out.
    public static func results(for text: String, recent: [Int] = [], in area: PatchArea) -> [ModuleDef] {
        let query = folded(text).trimmingCharacters(in: .whitespacesAndNewlines)
        let recentRank = Dictionary(recent.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        return ModuleCatalogOrder.orderedModules(from: ModuleDatabase.all).enumerated()
            .compactMap { position, module -> (key: (Int, Int, Int), module: ModuleDef)? in
                guard G2Patch.allows(typeID: module.id, in: area), let rank = rank(of: module, for: query)
                else { return nil }
                return ((rank, recentRank[module.id] ?? .max, position), module)
            }
            .sorted { $0.key < $1.key }
            .map(\.module)
    }

    /// 0 = the best match, `nil` = none.
    private static func rank(of module: ModuleDef, for query: String) -> Int? {
        guard !query.isEmpty else { return 0 }
        let whole = rank(of: module, forWord: query)
        let words = query.split(whereSeparator: \.isWhitespace).map(String.init)
        let ranks = words.compactMap { rank(of: module, forWord: $0) }
        let together = ranks.count == words.count ? ranks.max() : nil
        return [whole, together].compactMap { $0 }.min()
    }

    private static func rank(of module: ModuleDef, forWord word: String) -> Int? {
        let short = folded(module.shortName)
        // „2out” finds 2-Out, „flt nord” finds FltNord.
        let compactShort = short.filter { $0.isLetter || $0.isNumber }
        let compactWord = word.filter { $0.isLetter || $0.isNumber }
        if short == word { return 0 }
        if short.hasPrefix(word) { return 1 }
        if !compactWord.isEmpty, compactShort.hasPrefix(compactWord) { return 2 }
        if (parts(of: module.shortName) + parts(of: module.longName)).contains(where: { $0.hasPrefix(word) }) { return 3 }
        if short.contains(word) || folded(module.longName).contains(word) { return 4 }
        return folded(module.page).contains(word) ? 5 : nil
    }

    /// Words of a name, also inside a short name: FltNord → flt, nord.
    private static func parts(of name: String) -> [String] {
        var parts = [""]
        var previous: Character?
        for character in name {
            let startsWord = character.isUppercase && previous?.isUppercase == false
            if startsWord || !(character.isLetter || character.isNumber) { parts.append("") }
            if character.isLetter || character.isNumber { parts[parts.count - 1].append(character) }
            previous = character
        }
        return parts.filter { !$0.isEmpty }.map(folded)
    }

    private static func folded(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }
}
