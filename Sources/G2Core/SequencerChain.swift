// SequencerChain.swift
// Step sequencers cabled in series: 32 steps and more played as one pattern.
//
// How a chain is cabled (manual, "Serial connection"): every module stands in 1-Cycle and shares one clock;
// Link of a module goes to Rst of the next one, Link of the last to Loop of the first (without that cable the
// pattern plays once); each row output goes to the row input of the next module, so the last module's outputs
// carry the whole pattern. A restart goes to Rst of the first module and to Park of the others. When it comes only
// with Run, the modules take turns without Park as well.
// → [[Docs/ui/sequencer-chains]]

import Foundation

public struct SequencerChain: Equatable, Sendable {
    /// Something in the cables that keeps the modules from playing as one pattern.
    public enum Fault: Equatable, Hashable, Sendable {
        /// A module other than the first is started through Loop, or by the chain's own restart.
        case strayStart
        /// A module stands in Loop, so it never hands over to the next one.
        case moduleLoops
        /// The modules do not share one clock.
        case differentClocks
        /// A row that is used does not run through all modules.
        case brokenRow
        /// A restart that comes again and again starts the first module but does not stop the others.
        case notParked
    }

    /// Module ids in playing order, two or more.
    public let modules: [Int]
    /// Link of the last module starts the first one again.
    public let loops: Bool
    public let faults: Set<Fault>

    public init(modules: [Int], loops: Bool, faults: Set<Fault> = []) {
        self.modules = modules
        self.loops = loops
        self.faults = faults
    }

    /// Only a chain without faults is shown and edited as one sequencer.
    public var isSound: Bool {
        faults.isEmpty
    }

    public var first: Int {
        modules[0]
    }

    public var last: Int {
        modules[modules.count - 1]
    }
}

public extension SequencerChain {
    /// A row output and the input of the next module it continues into.
    struct RowJacks: Equatable, Sendable {
        public let output: Int
        public let input: Int
    }

    /// Jacks of a step sequencer that take part in a chain; `nil` for a module without Link.
    struct Jacks: Equatable, Sendable {
        public let clock: Int
        public let reset: Int
        public let loop: Int
        public let park: Int
        public let link: Int
        /// Row output and the row input it continues into.
        public let rows: [RowJacks]

        public init?(typeID: Int) {
            guard SequencerLayout(typeID: typeID)?.lengthIndex != nil,
                  let def = ModuleDatabase.module(id: typeID) else { return nil }
            func input(_ name: String) -> Int? {
                def.inputs.firstIndex { $0.name == name }
            }
            guard let clock = input("Clk"), let reset = input("Rst"), let loop = input("Loop"), let park = input("Park"),
                  let link = def.outputs.firstIndex(where: { $0.name == "Link" }) else { return nil }
            self.clock = clock
            self.reset = reset
            self.loop = loop
            self.park = park
            self.link = link
            rows = def.outputs.enumerated().compactMap { output, connector in
                connector.name == "Link" ? nil : input(connector.name).map { RowJacks(output: output, input: $0) }
            }
        }
    }

    /// All chains of an area, in patch order of their first module; faulty ones too.
    static func chains(in patch: G2Patch, area: PatchArea) -> [SequencerChain] {
        let content = AreaContent(modules: patch.modules(in: area), cables: patch.cables(in: area))
        return recent.result(for: content) {
            let modules = content.modules.filter { Jacks(typeID: $0.typeID) != nil }
            guard modules.count > 1 else { return [] }
            let clockIDs = Set(content.modules.filter { $0.typeID == ClockGenSettings.typeID }.map(\.id))
            return Reader(modules: modules, clockIDs: clockIDs, edges: G2SignalGraph.edges(of: content.cables)).chains()
        }
    }

    private struct AreaContent: Equatable {
        let modules: [G2Module]
        let cables: [G2Cable]
    }

    /// The editor asks once for every sequencer it shows.
    private static let recent = RecentResults<AreaContent, [SequencerChain]>(capacity: 8)

    private struct Source: Hashable {
        let module: Int
        let output: Int
    }

    private struct Reader {
        let modules: [G2Module]
        private let byID: [Int: G2Module]
        private let clockIDs: Set<Int>
        private let outgoing: [Int: [G2SignalGraph.Edge]]
        private let incoming: [Int: [G2SignalGraph.Edge]]

        init(modules: [G2Module], clockIDs: Set<Int>, edges: [G2SignalGraph.Edge]) {
            self.modules = modules
            self.clockIDs = clockIDs
            byID = Dictionary(modules.map { ($0.id, $0) }) { first, _ in first }
            outgoing = Dictionary(grouping: edges, by: \.fromModule)
            incoming = Dictionary(grouping: edges, by: \.toModule)
        }

        func chains() -> [SequencerChain] {
            var next: [Int: Int] = [:]
            var previous: [Int: Int] = [:]
            for module in modules {
                guard let follower = follower(of: module), previous[follower] == nil else { continue }
                next[module.id] = follower
                previous[follower] = module.id
            }
            var used = Set<Int>()
            var result: [SequencerChain] = []
            for module in modules where !used.contains(module.id) && (next[module.id] != nil || previous[module.id] != nil) {
                // Back to the module nothing starts; a ring has none, so there the one started through Loop is first.
                var ring = [module.id]
                while let before = previous[ring[0]], before != module.id { ring.insert(before, at: 0) }
                while let after = next[ring[ring.count - 1]], after != ring[0] { ring.append(after) }
                let isRing = next[ring[ring.count - 1]] == ring[0]
                if isRing, let start = ring.firstIndex(where: { isStartedByLoop($0, from: previous[$0]) }) {
                    ring = Array(ring[start...] + ring[..<start])
                }
                used.formUnion(ring)
                if ring.count > 1 { result.append(chain(ring, loops: isRing)) }
            }
            let order = Dictionary(modules.enumerated().map { ($0.element.id, $0.offset) }) { first, _ in first }
            return result.sorted { (order[$0.first] ?? 0) < (order[$1.first] ?? 0) }
        }

        /// The module of the same type that Link of `module` starts. Two of them: the one its rows continue into.
        private func follower(of module: G2Module) -> Int? {
            guard let jacks = Jacks(typeID: module.typeID) else { return nil }
            var started: [Int] = []
            for edge in outgoing[module.id] ?? [] where edge.fromOutput == jacks.link && edge.toModule != module.id {
                guard byID[edge.toModule]?.typeID == module.typeID, edge.toInput == jacks.reset || edge.toInput == jacks.loop,
                      !started.contains(edge.toModule) else { continue }
                started.append(edge.toModule)
            }
            guard started.count > 1 else { return started.first }
            let continued = started.filter { id in
                jacks.rows.contains { source(of: id, input: $0.input) == Source(module: module.id, output: $0.output) }
            }
            return continued.count == 1 ? continued[0] : nil
        }

        private func source(of module: Int, input: Int) -> Source? {
            incoming[module]?.first { $0.toInput == input }.map { Source(module: $0.fromModule, output: $0.fromOutput) }
        }

        private func isStartedByLoop(_ id: Int, from previous: Int?) -> Bool {
            guard let previous, let module = byID[id], let jacks = Jacks(typeID: module.typeID) else { return false }
            return source(of: id, input: jacks.loop) == Source(module: previous, output: jacks.link)
        }

        private func chain(_ ids: [Int], loops: Bool) -> SequencerChain {
            let parts = ids.compactMap { byID[$0] }
            guard let layout = SequencerLayout(typeID: parts[0].typeID), let jacks = Jacks(typeID: parts[0].typeID) else {
                return SequencerChain(modules: ids, loops: loops, faults: [.strayStart])
            }
            var faults = Set<Fault>()
            if parts.contains(where: { part in layout.loopIndex.map { part.parameters.indices.contains($0) && part.parameters[$0] != 0 } == true }) {
                faults.insert(.moduleLoops)
            }
            if Set(ids.map { source(of: $0, input: jacks.clock) }).count > 1 { faults.insert(.differentClocks) }

            let links = Set(ids.map { Source(module: $0, output: jacks.link) })
            let restart = source(of: ids[0], input: jacks.reset)
            let needsPark = restart.map { !links.contains($0) && !comesOnlyWithRun($0) } == true
            // A ring closed through Rst has no module that is marked as the first.
            if loops, !isStartedByLoop(ids[0], from: ids[ids.count - 1]) { faults.insert(.strayStart) }
            for (previous, id) in zip(ids, ids.dropFirst()) {
                let link = Source(module: previous, output: jacks.link)
                if source(of: id, input: jacks.reset) != link || source(of: id, input: jacks.loop) != nil {
                    faults.insert(.strayStart)
                }
                if needsPark, source(of: id, input: jacks.park) != restart {
                    faults.insert(.notParked)
                }
                for row in jacks.rows where ids.contains(where: { isUsed($0, output: row.output) })
                    && source(of: id, input: row.input) != Source(module: previous, output: row.output)
                {
                    faults.insert(.brokenRow)
                }
            }
            return SequencerChain(modules: ids, loops: loops, faults: faults)
        }

        /// Whether the restart comes only when the clock is switched on. Without Park the modules may then overlap until
        /// the later one ends, and take turns again. Sync comes back every few beats and keeps them overlapped for good
        /// (both measured on the emulator 2026-12-24).
        private func comesOnlyWithRun(_ restart: Source) -> Bool {
            clockIDs.contains(restart.module)
                && ModuleDatabase.module(id: ClockGenSettings.typeID)?.outputs[restart.output].name == "ClkActive"
        }

        private func isUsed(_ id: Int, output: Int) -> Bool {
            (outgoing[id] ?? []).contains { $0.fromOutput == output }
        }
    }
}
