// PatchFind.swift
// Finding modules in a patch by name: the user's own label or the name of the module type.

import Foundation

public enum PatchFind {
    /// A found module. Module numbers repeat between the areas, so the area is part of it.
    public struct Match: Hashable, Sendable {
        public let area: PatchArea
        public let moduleID: Int

        public init(area: PatchArea, moduleID: Int) {
            self.area = area
            self.moduleID = moduleID
        }
    }

    /// Modules whose names contain every word of `text`, in reading order: Voice before FX,
    /// column by column, top to bottom. Case and accents do not matter; no text finds nothing.
    public static func matches(of text: String, in patch: G2Patch) -> [Match] {
        let words = text.split(whereSeparator: \.isWhitespace).map { folded(String($0)) }
        guard !words.isEmpty else { return [] }
        return [PatchArea.voice, .fx].flatMap { area in
            patch.modules(in: area)
                .filter { module in
                    let names = searchedNames(of: module)
                    return words.allSatisfy { names.contains($0) }
                }
                .sorted { ($0.column, $0.row, $0.id) < ($1.column, $1.row, $1.id) }
                .map { Match(area: area, moduleID: $0.id) }
        }
    }

    private static func searchedNames(of module: G2Module) -> String {
        let definition = ModuleDatabase.module(id: module.typeID)
        return folded([module.label, definition?.shortName ?? "", definition?.longName ?? ""].joined(separator: "\n"))
    }

    private static func folded(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }
}
