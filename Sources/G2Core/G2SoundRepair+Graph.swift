// G2SoundRepair+Graph.swift
// Skąd bierze się sygnał w danym wejściu: z szumu, z tonu czy z LFO — idąc wstecz po kablach
// przez filtry, miksery, wzmacniacze i efekty.

import Foundation

extension G2SoundRepair {
    struct Origins: OptionSet, Hashable {
        let rawValue: Int
        static let noise = Origins(rawValue: 1)
        static let tone = Origins(rawValue: 2)
        /// LFO i wolny generator losowy.
        static let wobble = Origins(rawValue: 4)
        /// Klawisz, obwiednia, sekwencer, losowanie taktowane zegarem — ruch, który jest muzyką.
        static let other = Origins(rawValue: 8)
    }

    struct Channel: Hashable {
        let module: Int
        let level: String
        let origins: Origins
    }

    final class Graph {
        let area: PatchArea
        /// Moduły, które słychać, razem z opisem.
        let audible: [(Int, ModuleDef)]
        private(set) var mixerChannels: [Channel] = []

        private let sound: G2Individual
        private let defs: [Int: ModuleDef]
        private let feeders: [Int: [Int: [(module: Int, output: Int)]]]
        private var produced: [[Int]: Origins] = [:]
        /// Opóźnienia, których wyjście wraca kablem na ich wejście.
        private var looped: Set<Int> = []

        init(patch: G2Patch, area: PatchArea, sound: G2Individual, audibility: G2AudibilityMap) {
            self.area = area
            self.sound = sound
            var defs: [Int: ModuleDef] = [:]
            for module in patch.modules(in: area) {
                defs[module.id] = ModuleDatabase.module(id: module.typeID)
            }
            self.defs = defs
            audible = defs.filter { !audibility.isSilent(area: area, module: $0.key) }.sorted { $0.key < $1.key }
                .map { ($0.key, $0.value) }
            var feeders: [Int: [Int: [(module: Int, output: Int)]]] = [:]
            for edge in G2SignalGraph(patch: patch, area: area).edges {
                feeders[edge.toModule, default: [:]][edge.toInput, default: []].append((edge.fromModule, edge.fromOutput))
            }
            self.feeders = feeders
            looped = Set(defs.filter { $0.value.page == "Delay" && feedsItself($0.key) }.keys)
            resolveOrigins()
            mixerChannels = audible.filter { $0.1.page == "Mixer" }.flatMap { channels(of: $0.0) }
        }

        func key(_ module: Int, _ param: String) -> G2Individual.Key? {
            defs[module]?.paramNames.firstIndex(of: param)
                .map { G2Individual.Key(area: area, moduleID: module, paramIndex: $0) }
        }

        func value(_ module: Int, _ param: String) -> Double? {
            key(module, param).flatMap { sound[$0] }
        }

        /// Czy słychać jakiś oscylator inny niż generator szumu.
        var hasTone: Bool {
            audible.contains { $0.1.page == "Osc" && !Self.noiseTypes.contains($0.1.shortName) }
        }

        func isLowPass(_ module: Int) -> Bool {
            guard let def = defs[module] else { return false }
            switch def.shortName {
            case "FltLP", "FltClassic": return true
            case "FltNord", "FltStatic": return value(module, "FilterType") == 0
            case "FltMulti":
                // Jedna gałka na trzy wyjścia: ściemniamy tylko, gdy wpięty jest sam LP.
                let used = Set(feeders.values.flatMap(\.values).joined().filter { $0.module == module }.map(\.output))
                return used == Set(def.outputs.indices.filter { def.outputs[$0].name == "LP" })
            default: return false
            }
        }

        // MARK: Pochodzenie sygnału

        /// `nil`, gdy wejście nie ma kabla.
        func origins(_ module: Int, _ input: String) -> Origins? {
            defs[module]?.inputs.firstIndex { $0.name == input }.flatMap { origins(module, $0) }
        }

        func origins(_ module: Int, _ input: Int) -> Origins? {
            guard let sources = feeders[module]?[input], !sources.isEmpty else { return nil }
            return sources.reduce(into: []) { $0.formUnion(produced[[$1.module, $1.output]] ?? []) }
        }

        private static let noiseTypes: Set<String> = ["Noise", "MetNoise"]
        private static let passingPages: Set<String> = ["Filter", "Shaper", "Level", "Mixer", "Delay", "FX", "Switch"]
        /// Rezonans, od którego filtr nadaje szumowi wysokość — to już głos, nie szum.
        private static let singingResonance = 100.0

        /// Co wychodzi z każdego gniazda. Powtarzamy, aż przestanie się zmieniać, więc pętla
        /// sprzężenia dostaje to samo, bez względu na to, od którego modułu zaczniemy.
        private func resolveOrigins() {
            var changed = true
            while changed {
                changed = false
                for (module, def) in defs {
                    for output in def.outputs.indices {
                        let origins = origins(leaving: module, def, output)
                        if produced[[module, output]] != origins {
                            produced[[module, output]] = origins
                            changed = true
                        }
                    }
                }
            }
        }

        private func feedsItself(_ module: Int) -> Bool {
            var seen: Set<Int> = []
            var queue = [module]
            while let id = queue.popLast() {
                guard let def = defs[id], def.page != "Osc" || def.shortName == "DXRouter" else { continue }
                for (index, port) in def.inputs.enumerated() where Self.isSignal(port.name) {
                    for source in feeders[id]?[index] ?? [] {
                        if source.module == module { return true }
                        if seen.insert(source.module).inserted { queue.append(source.module) }
                    }
                }
            }
            return false
        }

        private func origins(leaving module: Int, _ def: ModuleDef, _ output: Int) -> Origins {
            if Self.noiseTypes.contains(def.shortName) { return .noise }
            if def.page == "Osc", def.shortName != "DXRouter" { return .tone }
            if def.page == "LFO" { return def.shortName == "ClkGen" ? .other : .wobble }
            if ["RandomA", "RandomB"].contains(def.shortName) { return .wobble }
            if def.shortName.hasSuffix("-In") { return .tone }
            guard passes(def, output: output) || def.shortName == "DXRouter" else { return .other }
            var inside: Origins = []
            for (index, port) in def.inputs.enumerated() where Self.isSignal(port.name) {
                inside.formUnion(origins(module, index) ?? [])
            }
            // Szum krążący w pętli z opóźnieniem to struna albo piszczałka, nie szum.
            let sings = def.shortName == "FltComb" || (value(module, "Res") ?? 0) >= Self.singingResonance
                || (def.page == "Delay" && looped.contains(module))
            if sings, inside.contains(.noise) {
                inside.subtract(.noise)
                inside.formUnion(.tone)
            }
            return inside
        }

        private func passes(_ def: ModuleDef, output: Int) -> Bool {
            guard def.inputs.contains(where: { Self.isSignal($0.name) }), def.outputs.indices.contains(output),
                  !["EnvFollow", "CompLev"].contains(def.shortName) else { return false }
            let name = def.outputs[output].name
            return def.shortName == "Glide" || Self.passingPages.contains(def.page) && name != "Env"
                || def.page == "Env" && name.hasPrefix("Out")
        }

        private static func isSignal(_ name: String) -> Bool {
            name.hasPrefix("In") || name.contains("Chain")
        }

        // MARK: Kanały mikserów

        /// Kanały z kablem i własną gałką poziomu.
        private func channels(of mixer: Int) -> [Channel] {
            guard let def = defs[mixer], def.page == "Mixer" else { return [] }
            var byLevel: [String: Origins] = [:]
            for (index, input) in def.inputs.enumerated() where input.name.hasPrefix("In") {
                let level = "Lev" + input.name.dropFirst(2).filter(\.isNumber)
                guard def.paramNames.contains(level), let origins = origins(mixer, index) else { continue }
                byLevel[level, default: []].formUnion(origins)
            }
            return byLevel.sorted { $0.key < $1.key }.map { Channel(module: mixer, level: $0.key, origins: $0.value) }
        }

        /// Kanały mikserów wpiętych prosto za efektem, gdy obok gra jeszcze coś innego.
        func channels(fedBy effect: Int) -> [Channel] {
            var result: Set<Channel> = []
            for (mixer, def) in audible where def.page == "Mixer" {
                let all = channels(of: mixer)
                let fed = Set(def.inputs.indices.filter { index in
                    feeders[mixer]?[index]?.contains { $0.module == effect } == true
                }.map { "Lev" + def.inputs[$0].name.dropFirst(2).filter(\.isNumber) })
                guard all.contains(where: { !fed.contains($0.level) }) else { continue }
                result.formUnion(all.filter { fed.contains($0.level) })
            }
            return Array(result)
        }

        /// Kanały mikserów na drodze do wejścia, wstecz przez moduły przepuszczające sygnał.
        func channels(upstreamOf module: Int, _ input: Int) -> [Channel] {
            var result: [Channel] = []
            var seen: Set<Int> = []
            var queue = feeders[module]?[input] ?? []
            while let source = queue.popLast() {
                guard let def = defs[source.module], passes(def, output: source.output),
                      seen.insert(source.module).inserted else { continue }
                result += channels(of: source.module)
                for (index, port) in def.inputs.enumerated() where Self.isSignal(port.name) {
                    queue += feeders[source.module]?[index] ?? []
                }
            }
            return result
        }
    }
}
