// G2MorphOverview.swift
// Everything the Morphs window shows about one variation: the eight morphs, the parameters
// that follow each of them and how far each morph takes them. No drawing here.

import Foundation

public struct G2MorphOverview: Equatable, Sendable {
    /// Address of a parameter — the same parameter under three morphs has one key.
    public struct ParameterKey: Hashable, Sendable {
        public let location: UInt8
        public let moduleID: Int
        public let paramIndex: Int
    }

    public struct RowKey: Hashable, Sendable {
        public let morph: Int
        public let key: ParameterKey
    }

    /// One parameter under one morph.
    public struct Row: Equatable, Identifiable, Sendable {
        public let id: RowKey
        public let moduleName: String
        public let parameterName: String
        /// Highest value of the parameter; the bar runs from 0 to here.
        public let maxValue: Int
        /// The value of the knob itself, with all morphs at zero.
        public let base: Int
        /// Where this morph alone takes the parameter when turned all the way up.
        public let end: Int
        /// Where the parameter is now, with all its morphs added up.
        public let current: Int
        public let baseText: String
        public let endText: String
        public let currentText: String
        /// How many morphs this parameter follows.
        public let morphCount: Int

        public var key: ParameterKey {
            id.key
        }

        public var area: PatchArea? {
            PatchArea(rawValue: id.key.location)
        }

        /// The range that puts the end of the bar at `value`. `nil` on the knob's own value:
        /// range 0 removes the assignment, and a drag across that point must not lose it.
        public func range(endingAt value: Int) -> Int? {
            let range = min(max(value, 0), maxValue) - base
            return range == 0 ? nil : range
        }
    }

    /// Rows of each morph, 0…7; an empty list = nothing assigned to that morph.
    public let rows: [[Row]]
    /// Different parameters that follow any morph — what counts towards the limit of 25.
    public let parameterCount: Int

    public init(patch: G2Patch) {
        let variation = patch.activeVariation
        let assignments = patch.morphs(in: variation).filter {
            $0.range != 0 && (0 ..< G2Morph.count).contains($0.morph)
        }
        let byKey = Dictionary(grouping: assignments, by: Self.key)
        var rows = [[Row]](repeating: [], count: G2Morph.count)
        // Voice first, then FX, then the patch settings — the order of the areas on screen.
        let order: [UInt8: Int] = [PatchArea.voice.rawValue: 0, PatchArea.fx.rawValue: 1]
        for (_, list) in Dictionary(grouping: assignments, by: \.location)
            .sorted(by: { order[$0.key, default: 2] < order[$1.key, default: 2] })
        {
            for assignment in list {
                let key = Self.key(assignment)
                let all = byKey[key] ?? []
                let parameter = Parameter(patch: patch, variation: variation, key: key)
                let sum = all.reduce(0.0) {
                    $0 + Double($1.range) * Double(patch.morphDial($1.morph, in: variation)) / 127
                }
                let clamp = { (value: Int) in min(max(value, 0), parameter.maxValue) }
                let base = clamp(parameter.value)
                let end = clamp(base + assignment.range)
                let current = clamp(base + Int(sum.rounded()))
                rows[assignment.morph].append(Row(
                    id: RowKey(morph: assignment.morph, key: key),
                    moduleName: parameter.moduleName,
                    parameterName: parameter.name,
                    maxValue: parameter.maxValue,
                    base: base, end: end, current: current,
                    baseText: parameter.text(base),
                    endText: parameter.text(end),
                    currentText: parameter.text(current),
                    morphCount: all.count
                ))
            }
        }
        self.rows = rows
        parameterCount = byKey.count
    }

    private static func key(_ assignment: G2MorphAssignment) -> ParameterKey {
        ParameterKey(location: assignment.location, moduleID: assignment.moduleID,
                     paramIndex: assignment.paramIndex)
    }

    /// Name, value and text of a parameter: of a module, or of the patch settings (area 2).
    private struct Parameter {
        let moduleName: String
        let name: String
        let value: Int
        let maxValue: Int
        let text: (Int) -> String

        init(patch: G2Patch, variation: Int, key: ParameterKey) {
            if let area = PatchArea(rawValue: key.location),
               let module = patch.modules(in: area).first(where: { $0.id == key.moduleID })
            {
                moduleName = module.label.isEmpty
                    ? (ModuleDatabase.module(id: module.typeID)?.shortName ?? "Module \(module.id)")
                    : module.label
                name = G2ParameterText.name(moduleTypeID: module.typeID, paramIndex: key.paramIndex)
                value = module.parameters.indices.contains(key.paramIndex) ? module.parameters[key.paramIndex] : 0
                maxValue = max(1, ParameterRangeDatabase
                    .range(moduleTypeID: module.typeID, codeRef: key.paramIndex)?.upperBound ?? 127)
                let names = patch.buttonNames(of: module, in: area)
                text = { G2ParameterText.value(paramIndex: key.paramIndex, value: $0, module: module, names: names) }
            } else if PatchArea(rawValue: key.location) == nil,
                      let setting = G2PatchSetting.allCases.first(where: {
                          $0.module == key.moduleID && $0.param == key.paramIndex
                      })
            {
                moduleName = "Patch"
                name = setting.label
                value = patch.variationSettings.indices.contains(variation)
                    ? patch.variationSettings[variation][keyPath: setting.keyPath] : 0
                maxValue = max(1, setting.range.upperBound)
                text = { setting.valueText($0) }
            } else {
                // An address with nothing behind it still takes one of the 25 places.
                moduleName = "Module \(key.moduleID)"
                name = "Param \(key.paramIndex)"
                value = 0
                maxValue = 127
                text = { "\($0)" }
            }
        }
    }
}
