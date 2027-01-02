// G2KnobAutoAssign.swift
// Automatyczne przypisanie 120 gałek stron parametrów — tak, jak robią to patche
// fabryczne Clavii: jeden moduł na stronę, litera strony po rodzaju modułu (A Osc,
// B LFO, C Env, D Filter, E Effect), ważniejsze moduły na stronę „1".
//
// Ważność modułu = jak często autorzy fabryki przypinają ten typ (`factoryWeights`)
// plus premia za własną nazwę modułu — moduł nazwany przez autora („AmpEnv", „Cutoff")
// był przypięty w 69 % przypadków, z nazwą domyślną w 40 %.
// Dane i decyzje → [[Docs/ui/parameter-pages-auto]].

import Foundation

public enum G2KnobAutoAssign {
    /// Do czego ma służyć mapa gałek.
    public enum Purpose: Equatable, Sendable {
        /// Mapa całego patcha: moduł na stronę, jak w patchach fabrycznych.
        case explore
        /// Strona A1 = osiem najważniejszych parametrów z różnych modułów, reszta jak `explore`.
        case playLive
    }

    /// Ile parametrów każdego modułu przypiąć.
    public enum Depth: Equatable, Sendable {
        /// Tylko te, które autorzy fabryki zwykle przypinają (Attack/Decay/Sustain/Release, a nie KB),
        /// i gałki siły modulacji, do których wejścia dochodzi sygnał.
        case main
        /// Wszystkie parametry modułu.
        case all
    }

    /// Jeden moduł patcha: obszar (`PatchArea.rawValue`) i numer modułu.
    public struct ModuleRef: Hashable, Sendable {
        public let location: UInt8
        public let id: Int

        public init(location: UInt8, id: Int) {
            self.location = location
            self.id = id
        }
    }

    public struct Options: Equatable, Sendable {
        public var purpose: Purpose
        public var depth: Depth
        /// Grupy stron A–E (0…4), z których moduły mają dostać gałki. Sekwencery mają
        /// osobny przełącznik (`includeSequencers`), choć ich strony leżą pod B.
        public var groups: Set<Int>
        /// Kroki sekwencerów na gałki — przycisk pod gałką (Evnt/Gate kroku) przypina się sam.
        public var includeSequencers: Bool
        /// Moduły pominięte z wyboru (np. sekwencery odznaczone w kreatorze).
        public var excludedModules: Set<ModuleRef>
        /// `true` — istniejące przypisania zostają, nowe idą tylko na wolne gałki.
        public var keepExisting: Bool

        public init(purpose: Purpose = .explore, depth: Depth = .main,
                    groups: Set<Int> = Set(0 ..< G2KnobPages.groupNames.count), includeSequencers: Bool = true,
                    excludedModules: Set<ModuleRef> = [], keepExisting: Bool = false)
        {
            self.purpose = purpose
            self.depth = depth
            self.groups = groups
            self.includeSequencers = includeSequencers
            self.excludedModules = excludedModules
            self.keepExisting = keepExisting
        }

        /// Czy wybrano cokolwiek do przypięcia: część A–E albo choć jeden sekwencer patcha.
        /// Bez tego „od nowa" tylko skasowałoby mapę.
        public func choosesAnything(in patch: G2Patch) -> Bool {
            guard groups.isEmpty else { return true }
            return includeSequencers
                && G2KnobAutoAssign.sequencers(in: patch).contains { !excludedModules.contains($0.ref) }
        }

        /// Jeden klik „Auto Assign": mapa jak w fabryce, od nowa.
        public static let autoAssign = Options()
        /// „Fill Free Pages": to samo, ale bez ruszania tego, co już jest.
        public static let fillFree = Options(keepExisting: true)
    }

    /// Moduł poniżej tej wagi nie dostaje gałek — odcina to moduły pomocnicze, których
    /// fabryka prawie nigdy nie przypina (`Mix2-1B` 4 %, `LevConv` 0 %).
    static let minimumScore = 0.2
    static let customLabelBonus = 0.3
    /// Typ nieobecny w patchach fabrycznych — bez danych traktujemy go jako średnio ważny.
    static let unknownTypeShare = 0.3

    /// Pełna tablica 120 gałek po przypisaniu. Wejściowe przypisania zostają tylko przy
    /// `keepExisting`; jeden parametr nigdy nie trafia na dwie gałki.
    public static func plan(for patch: G2Patch, options: Options) -> [G2KnobAssignment?] {
        let start = Board(knobs: options.keepExisting
            ? patch.knobAssignments
            : Array(repeating: nil, count: G2KnobPages.knobCount))
        var candidates = candidates(in: patch, options: options)
        let mainOnly = fill(start, with: candidates.map(\.withoutModulation), options: options)

        // Gałki modulacji nie mogą wypchnąć głównych: gdy brakuje miejsca, oddają je
        // najpierw najmniej ważne moduły.
        while let last = candidates.lastIndex(where: { !$0.modulation.isEmpty }) {
            let board = fill(start, with: candidates, options: options)
            if mainOnly.taken.isSubset(of: board.taken) { return board.knobs }
            candidates[last] = candidates[last].withoutModulation
        }
        return mainOnly.knobs
    }

    static func fill(_ start: Board, with candidates: [Candidate], options: Options) -> Board {
        var board = start
        if options.purpose == .playLive {
            board.placeMacros(macroTargets(from: candidates, taken: board.taken))
        }

        // Najpierw każdy moduł tylko na strony swojej litery, w kolejności ważności;
        // dopiero to, co się nie zmieściło, szuka miejsca na stronach innych liter.
        var leftovers: [(Candidate, [Int])] = []
        for candidate in candidates {
            let params = candidate.allParams.filter { !board.taken.contains(candidate.key(param: $0)) }
            guard !params.isEmpty else { continue }
            let rest = board.place(candidate, params: params, pages: pages(ofGroup: candidate.group))
            if !rest.isEmpty { leftovers.append((candidate, rest)) }
        }
        for (candidate, params) in leftovers {
            _ = board.place(candidate, params: params, pages: Array(0 ..< G2KnobPages.pageCount))
        }
        return board
    }

    // MARK: - Kandydaci

    struct Candidate {
        let area: PatchArea
        let moduleID: Int
        let typeName: String
        let modulePage: String
        let group: Int
        let score: Double
        /// Miejsce modułu w patchu — rozstrzyga remis wag.
        let order: Int
        /// Parametry do przypięcia, w kolejności gałek (`ModuleKnobOrder`).
        let params: [Int]
        /// Gałki siły modulacji z sygnałem na wejściu, spoza `params`.
        var modulation: [Int] = []
        let knobOrder: [Int]
        let paramNames: [String]

        /// Wszystko w kolejności gałek; gdy nie mieści się na jednej stronie — główne najpierw.
        var allParams: [Int] {
            let all = params + modulation
            return all.count > G2KnobPages.knobsPerPage ? all : knobOrder.filter(all.contains)
                + all.filter { !knobOrder.contains($0) }
        }

        var withoutModulation: Candidate {
            var copy = self
            copy.modulation = []
            return copy
        }

        func key(param: Int) -> ParamKey {
            ParamKey(location: area.rawValue, moduleID: moduleID, paramIndex: param)
        }
    }

    struct ParamKey: Hashable {
        let location: UInt8
        let moduleID: Int
        let paramIndex: Int
    }

    /// Moduły warte gałek, od najważniejszego. Pomija wejścia/wyjścia (przestawienie
    /// `Destination` potrafi uciszyć patch) i moduły, których wyjście nigdzie nie idzie.
    static func candidates(in patch: G2Patch, options: Options) -> [Candidate] {
        var result: [Candidate] = []
        var order = 0
        for area in [PatchArea.voice, .fx] {
            let graph = G2SignalGraph(patch: patch, area: area)
            for module in patch.modules(in: area) {
                order += 1
                guard let def = ModuleDatabase.module(id: module.typeID), !def.paramNames.isEmpty,
                      let group = group(ofModulePage: def.page, area: area),
                      def.page == sequencerPage ? options.includeSequencers : options.groups.contains(group),
                      !options.excludedModules.contains(ModuleRef(location: area.rawValue, id: module.id))
                else { continue }
                if !def.outputs.isEmpty, graph.downstream(of: module.id).isEmpty { continue }

                let weights = factoryWeights[def.shortName]
                let isNamed = !module.label.isEmpty
                    && !ModuleAutoLabel.isUntouchedDefault(module.label, shortName: def.shortName)
                let score = (weights?.share ?? unknownTypeShare) + (isNamed ? customLabelBonus : 0)
                guard score >= minimumScore else { continue }

                let main = Set(weights?.main ?? [])
                let chosen = def.paramNames.indices.filter { index in
                    options.depth == .all || main.isEmpty || main.contains(def.paramNames[index])
                }
                let params = inKnobOrder(chosen, typeID: module.typeID, count: def.paramNames.count)
                guard !params.isEmpty else { continue }
                let candidate = Candidate(area: area, moduleID: module.id, typeName: def.shortName,
                                          modulePage: def.page, group: group, score: score, order: order,
                                          params: params,
                                          modulation: drivenModulation(of: module, graph: graph)
                                              .filter { !params.contains($0) },
                                          knobOrder: ModuleKnobOrder.parameters(ofModuleType: module.typeID,
                                                                                count: def.paramNames.count),
                                          paramNames: def.paramNames)
                result.append(candidate)
            }
        }
        // Stabilnie: równe wagi zostają w kolejności z patcha (najpierw Voice, potem FX).
        return result.sorted { ($0.score, -$0.order) > ($1.score, -$1.order) }
    }

    /// The chosen parameters in knob order. A button whose knob is chosen too comes along with it;
    /// chosen without its knob, it gets a place of its own at the end.
    private static func inKnobOrder(_ chosen: [Int], typeID: Int, count: Int) -> [Int] {
        let order = ModuleKnobOrder.parameters(ofModuleType: typeID, count: count)
        let alone = chosen.filter { button in
            !order.contains(button) && !chosen.contains {
                $0 != button && ModuleParameterLinks.buttonParameter(moduleTypeID: typeID, knobParameter: $0) == button
            }
        }
        return order.filter(chosen.contains) + alone
    }

    /// Gałki siły modulacji, do których wejścia dochodzi sygnał — bez niego nic nie robią.
    private static func drivenModulation(of module: G2Module, graph: G2SignalGraph) -> [Int] {
        (G2AudibilityMap.modulationInputs[module.typeID] ?? [:])
            .filter { _, input in graph.edges.contains { $0.toModule == module.id && $0.toInput == input } }
            .keys.sorted()
    }

    static let sequencerPage = "Seq"

    /// Sekwencery, które Auto Assign wziąłby pod uwagę (podłączone, z parametrami),
    /// w kolejności z patcha — lista do wyboru w kreatorze.
    public static func sequencers(in patch: G2Patch) -> [(ref: ModuleRef, name: String)] {
        let onlySequencers = Options(groups: [], includeSequencers: true)
        return candidates(in: patch, options: onlySequencers)
            .sorted { $0.order < $1.order }
            .map { candidate in
                let label = patch.modules(in: candidate.area).first { $0.id == candidate.moduleID }?.label ?? ""
                return (ModuleRef(location: candidate.area.rawValue, id: candidate.moduleID),
                        label.isEmpty ? candidate.typeName : label)
            }
    }

    /// Litera strony (0 = A … 4 = E) dla grupy modułu z biblioteki. `nil` = moduł nie dostaje gałek.
    static func group(ofModulePage page: String, area: PatchArea) -> Int? {
        switch page {
        case "Osc", "PM": 0
        case "Mixer": area == .fx ? 4 : 0
        case "LFO", "Rnd", "Seq", "Logic", "Note", "Switch", "MIDI": 1
        case "Env": 2
        case "Filter", "Shaper", "Level": 3
        case "FX", "Delay": 4
        default: nil // In/Out
        }
    }

    static func pages(ofGroup group: Int) -> [Int] {
        (0 ..< 3).map { group * 3 + $0 }
    }

    // MARK: - A1 do grania

    /// Role kolejnych gałek A1 w trybie „do grania": filtr, obwiednia, ruch, efekt, barwa.
    /// Każdą rolę bierze najważniejszy moduł, który ma taki parametr.
    static let macroRoles: [(pages: Set<String>, params: [String])] = [
        (["Filter"], ["Freq"]),
        (["Filter"], ["Res"]),
        (["Env"], ["Attack"]),
        (["Env"], ["Decay", "Decay1", "Time2"]),
        (["Env"], ["Release"]),
        (["LFO"], ["Rate"]),
        (["FX", "Delay"], ["DryWet", "Amount"]),
        (["Shaper"], ["Amount", "Curve"]),
        (["Osc"], ["Shape", "FmAmount", "Waveform"]),
    ]

    static func macroTargets(from candidates: [Candidate], taken: Set<ParamKey>) -> [(Candidate, Int)] {
        var picked: [(Candidate, Int)] = []
        var used = taken
        func pick(_ candidate: Candidate, _ param: Int) {
            guard picked.count < G2KnobPages.knobsPerPage, used.insert(candidate.key(param: param)).inserted
            else { return }
            picked.append((candidate, param))
        }
        for role in macroRoles {
            for candidate in candidates where role.pages.contains(candidate.modulePage) {
                // Rola sięga po parametr modułu, nawet jeśli `main` go pominął.
                if let param = role.params.lazy.compactMap({ candidate.paramNames.firstIndex(of: $0) })
                    .first(where: { !used.contains(candidate.key(param: $0)) })
                {
                    pick(candidate, param)
                    break
                }
            }
        }
        // Wolne miejsca A1: pierwszy jeszcze wolny parametr kolejnych modułów, po jednym z modułu.
        for candidate in candidates where picked.count < G2KnobPages.knobsPerPage {
            if let param = candidate.params.first(where: { !used.contains(candidate.key(param: $0)) }) {
                pick(candidate, param)
            }
        }
        return picked
    }

    // MARK: - Rozkładanie na strony

    struct Board {
        var knobs: [G2KnobAssignment?]
        var taken: Set<ParamKey>

        init(knobs: [G2KnobAssignment?]) {
            self.knobs = knobs
            taken = Set(knobs.compactMap { $0 }.map {
                ParamKey(location: $0.location, moduleID: $0.moduleID, paramIndex: $0.paramIndex)
            })
        }

        func freeKnobs(onPage page: Int) -> [Int] {
            (0 ..< G2KnobPages.knobsPerPage)
                .map { G2KnobPages.knobIndex(page: page, slot: $0) }
                .filter { knobs[$0] == nil }
        }

        mutating func assign(_ candidate: Candidate, param: Int, knob: Int) {
            knobs[knob] = G2KnobAssignment(location: candidate.area.rawValue,
                                           moduleID: candidate.moduleID, paramIndex: param)
            taken.insert(candidate.key(param: param))
        }

        /// Osiem ról na A1 — tam, gdzie A1 ma wolne gałki.
        mutating func placeMacros(_ targets: [(Candidate, Int)]) {
            for ((candidate, param), knob) in zip(targets, freeKnobs(onPage: 0)) {
                assign(candidate, param: param, knob: knob)
            }
        }

        /// Kładzie parametry modułu w porcjach po osiem, każdą porcję na pierwszej stronie
        /// z listy, która ma na nią dość wolnych gałek — moduł nie rozsypuje się po stronach.
        /// Zwraca parametry, dla których miejsca nie było.
        mutating func place(_ candidate: Candidate, params: [Int], pages: [Int]) -> [Int] {
            var rest: [Int] = []
            for start in stride(from: 0, to: params.count, by: G2KnobPages.knobsPerPage) {
                let chunk = Array(params[start ..< min(start + G2KnobPages.knobsPerPage, params.count)])
                guard let page = pages.first(where: { freeKnobs(onPage: $0).count >= chunk.count }) else {
                    rest += chunk
                    continue
                }
                for (param, knob) in zip(chunk, freeKnobs(onPage: page)) {
                    assign(candidate, param: param, knob: knob)
                }
            }
            return rest
        }
    }
}
