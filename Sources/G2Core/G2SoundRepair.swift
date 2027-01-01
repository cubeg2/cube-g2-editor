// G2SoundRepair.swift
// „Repair sound" w panelu Mutation settings: pięć suwaków, które poprawiają dźwięk właśnie
// słyszany, i lista gałek robiących szum dla anchora „Clean".
//
// To ustawianie gałek, nie filtr na dźwięku: z patcha czytamy, co z czego wychodzi, i dla
// każdej gałki mamy wartość docelową. Suwak mówi, jaką część drogi do niej przejść, więc
// 0 % to dźwięk bez zmian → Docs/mutator/window „Repair sound".

import Foundation

public struct G2SoundRepair {
    public enum Kind: String, CaseIterable, Sendable {
        case denoise = "Denoise"
        case soften = "Soften"
        case tune = "Tune"
        case dry = "Dry"
        case calm = "Calm"
    }

    /// Położenia suwaków, 0…1; brakujący stoi na zerze.
    public struct Amounts: Equatable, Sendable {
        private var values: [Kind: Double] = [:]

        public init(_ values: [Kind: Double] = [:]) {
            values.forEach { self[$0.key] = $0.value }
        }

        public subscript(kind: Kind) -> Double {
            get { values[kind] ?? 0 }
            set { values[kind] = newValue > 0 ? min(1, newValue) : nil }
        }

        public var isZero: Bool {
            values.isEmpty
        }
    }

    /// W którą stronę gałka robi więcej szumu.
    enum Noisier: Equatable {
        case up, down
        /// Gałka dwustronna: im dalej od środka, tym mocniej.
        case outward(from: Double)

        /// Ile szumu daje wartość — liczy się tylko porównanie dwóch wartości.
        func level(_ value: Double) -> Double {
            switch self {
            case .up: value
            case .down: -value
            case let .outward(center): abs(value - center)
            }
        }
    }

    /// Wartości docelowe suwaka przy 100 %.
    public private(set) var targets: [Kind: [G2Individual.Key: Double]] = [:]
    /// Gałki, którym „Clean" nie daje iść w stronę szumu.
    private(set) var noisyKnobs: [G2Individual.Key: Noisier] = [:]

    private let patch: G2Patch
    private let sound: G2Individual
    private let graphs: [PatchArea: Graph]

    public init(patch: G2Patch, sound: G2Individual) {
        self.patch = patch
        self.sound = sound
        let audibility = G2AudibilityMap(patch: patch, sound: sound)
        var graphs: [PatchArea: Graph] = [:]
        for area in [PatchArea.voice, PatchArea.fx] {
            graphs[area] = Graph(patch: patch, area: area, sound: sound, audibility: audibility)
        }
        self.graphs = graphs
        for graph in graphs.values {
            addNoise(graph)
            addDrive(graph)
            addRoom(graph)
            addWobble(graph)
        }
        addTuning()
    }

    /// Dźwięk z suwakami w `amounts`. Każdy liczy od `sound`, więc kolejność nie ma znaczenia;
    /// gałkę wspólną dla dwóch suwaków bierze ten, który rusza ją mocniej.
    public func apply(_ amounts: Amounts) -> G2Individual {
        var moves: [G2Individual.Key: Double] = [:]
        for kind in Kind.allCases where amounts[kind] > 0 {
            for (key, target) in targets[kind] ?? [:] {
                guard let base = sound[key] else { continue }
                let move = (target - base) * amounts[kind]
                if abs(move) > abs(moves[key] ?? 0) { moves[key] = move }
            }
        }
        var result = sound
        for (key, move) in moves {
            if let base = sound[key] { result[key] = base + move }
        }
        return result
    }

    /// „Clean": dziecko, w którym gałki robiące szum idą w jego stronę tylko o `1 − amount`
    /// wylosowanej drogi; w stronę czystego dźwięku ruszają się swobodnie.
    public func keepingClean(_ child: G2Individual, amount: Double) -> G2Individual {
        let keep = 1 - min(1, max(0, amount))
        guard keep < 1 else { return child }
        var result = child
        for (key, noisier) in noisyKnobs {
            guard let base = sound[key], let value = child[key],
                  noisier.level(value) > noisier.level(base) else { continue }
            result[key] = base + (value - base) * keep
        }
        return result
    }

    private mutating func aim(_ kind: Kind, _ graph: Graph, _ module: Int, _ param: String,
                              noisier: Noisier? = nil, _ target: (Double) -> Double)
    {
        guard let key = graph.key(module, param), let base = sound[key] else { return }
        if let noisier { noisyKnobs[key] = noisier }
        let wanted = target(base)
        if wanted != base { targets[kind, default: [:]][key] = wanted }
    }

    // MARK: - Denoise

    /// Do ilu schodzą przy 100 % FM i sprzężenia: tyle, by zostały słyszalne, ale nie szumiały.
    private static let calmFM = 40.0
    private static let calmFeedback = 76.0
    private static let calmResonatorFeedback = 40.0
    private static let calmNoiseWidth = 8.0
    private static let cleanDigitizerBits = 11.0
    private static let cleanDigitizerRate = 112.0

    private mutating func addNoise(_ graph: Graph) {
        // Patch zrobiony z samego szumu nie może przez suwak zamilknąć.
        let hasTone = graphs.values.contains(where: \.hasTone)
        for channel in graph.mixerChannels where channel.origins == .noise {
            aim(.denoise, graph, channel.module, channel.level, noisier: .up) { hasTone ? 0 : $0 }
        }
        for (module, def) in graph.audible {
            for (param, input) in G2AudibilityMap.modulationInputs[def.id] ?? [:]
                where graph.origins(module, input) == .noise
            {
                aim(.denoise, graph, module, def.paramNames[param], noisier: .up) { _ in 0 }
            }
            switch def.shortName {
            case "X-Fade", "Fade2-1":
                guard let first = graph.origins(module, "In1"), let second = graph.origins(module, "In2") else { break }
                if first == .noise, second != .noise {
                    aim(.denoise, graph, module, "Mix", noisier: .down) { _ in 127 }
                } else if second == .noise, first != .noise {
                    aim(.denoise, graph, module, "Mix", noisier: .up) { _ in 0 }
                }
            case "DrumSynth":
                aim(.denoise, graph, module, "Noise", noisier: .up) { _ in 0 }
            case "OscNoise":
                aim(.denoise, graph, module, "Width", noisier: .up) { min($0, Self.calmNoiseWidth) }
            case "DelayA", "DelayB", "DlyStereo":
                for param in ["FB", "FBLeft", "FBRight", "XFBLeft", "XFBRight"] {
                    aim(.denoise, graph, module, param, noisier: .up) { min($0, Self.calmFeedback) }
                }
            case "Flanger", "Phaser":
                aim(.denoise, graph, module, "FeedBack", noisier: .up) { min($0, Self.calmFeedback) }
            case "FltComb", "FltPhase":
                let reach = Self.calmResonatorFeedback
                aim(.denoise, graph, module, "FB", noisier: .outward(from: 64)) { min(64 + reach, max(64 - reach, $0)) }
            case "DXRouter":
                aim(.denoise, graph, module, "Feedback", noisier: .up) { min($0, 2) }
            case "Digitizer":
                aim(.denoise, graph, module, "Bits", noisier: .down) { max($0, Self.cleanDigitizerBits) }
                aim(.denoise, graph, module, "Rate", noisier: .down) { max($0, Self.cleanDigitizerRate) }
            default: break
            }
            for (param, input) in [("FmAmount", "FmMod"), ("PhaseMod", "PhaseMod"), ("FM_Lin", "FMLin")]
                where def.page != "LFO" && def.shortName != "OscDual"
            {
                guard let origins = graph.origins(module, input), origins != .noise else { continue }
                aim(.denoise, graph, module, param, noisier: .up) { min($0, Self.calmFM) }
            }
        }
    }

    // MARK: - Soften

    private static let calmResonance = 40.0
    /// Od tej wysokości cutoff schodzi o połowę nadwyżki — jasny filtr ciemnieje, ciemny zostaje.
    private static let brightCutoff = 60.0

    private mutating func addDrive(_ graph: Graph) {
        for (module, def) in graph.audible {
            if ["Saturate", "ShpExp", "Overdrive", "WaveWrap", "Clip"].contains(def.shortName) {
                for param in ["Amount", "AmountMod", "ClipLev", "ClipLevMod"] {
                    aim(.soften, graph, module, param, noisier: .up) { $0 * 0.25 }
                }
            }
            guard def.page == "Filter", let input = graph.origins(module, "In"),
                  !input.isDisjoint(with: [.noise, .tone]) else { continue } // sam gwiżdże albo „pinguje"
            aim(.soften, graph, module, "Res", noisier: .up) {
                min($0, def.shortName == "FltVoice" ? 64 : Self.calmResonance)
            }
            guard graph.isLowPass(module) else { continue }
            aim(.soften, graph, module, "Freq") {
                $0 > Self.brightCutoff ? Self.brightCutoff + ($0 - Self.brightCutoff) / 2 : $0
            }
        }
    }

    // MARK: - Dry

    /// Od tylu w górę efekt jest „na wysyłce": oddaje sam pogłos, a czysty dźwięk idzie obok.
    private static let wetOnly = 120.0

    private mutating func addRoom(_ graph: Graph) {
        for (module, def) in graph.audible
            where ["Reverb", "DelayA", "DelayB", "DlyStereo"].contains(def.shortName)
        {
            guard let key = graph.key(module, "DryWet"), let wet = sound[key] else { continue }
            let sends = wet >= Self.wetOnly ? graph.channels(fedBy: module) : []
            if sends.isEmpty {
                aim(.dry, graph, module, "DryWet") { _ in 0 }
                aim(.dry, graph, module, "DryWetMod") { _ in 0 }
            } else {
                for channel in sends {
                    aim(.dry, graph, channel.module, channel.level) { _ in 0 }
                }
            }
        }
    }

    // MARK: - Calm

    private static let calmDepth = 0.1

    private mutating func addWobble(_ graph: Graph) {
        for (module, def) in graph.audible where def.page != "Mixer" && def.page != "LFO" {
            let knobs = Dictionary((G2AudibilityMap.modulationInputs[def.id] ?? [:]).map { ($0.value, $0.key) }) { a, _ in a }
            for (index, input) in def.inputs.enumerated() where input.color != .logic {
                guard let origins = graph.origins(module, index), origins.contains(.wobble) else { continue }
                if origins == .wobble, let knob = knobs[index] {
                    aim(.calm, graph, module, def.paramNames[knob]) { $0 * Self.calmDepth }
                } else {
                    // Bez własnej gałki głębokości: poziom LFO w mikserze po drodze.
                    for channel in graph.channels(upstreamOf: module, index) where channel.origins == .wobble {
                        aim(.calm, graph, channel.module, channel.level) { $0 * Self.calmDepth }
                    }
                }
            }
        }
    }

    // MARK: - Tune

    /// Lekkie rozstrojenie daje szerokość i zostaje; dalej już fałszuje.
    private static let wantedDetune = 19.0 // około 15 centów
    private static let centerFine = 64.0

    /// Oscylatory w trybie Semi, grane z klawisza: `FreqFine` na zero, gdy odjechał za daleko,
    /// a półton i tryton od pozostałych na najbliższą zgodną nutę.
    private mutating func addTuning() {
        var tuned: [(graph: Graph, module: Int, coarse: Int)] = []
        for graph in graphs.values {
            for (module, def) in graph.audible where def.page == "Osc" {
                guard graph.value(module, "FreqMode") == 0, graph.value(module, "Kbt") != 0,
                      let coarse = graph.value(module, "FreqCoarse") else { continue }
                aim(.tune, graph, module, "FreqFine") {
                    abs($0 - Self.centerFine) > Self.wantedDetune ? Self.centerFine : $0
                }
                tuned.append((graph, module, Int(coarse.rounded())))
            }
        }
        // Punkt odniesienia: nuta (bez oktawy), na której gra najwięcej oscylatorów, przy remisie najniższa.
        let votes = Dictionary(grouping: tuned.map(\.coarse)) { $0 % 12 }
        guard let root = votes.min(by: {
            ($1.value.count, $0.value.min() ?? 0) < ($0.value.count, $1.value.min() ?? 0)
        })?.key else { return }
        for entry in tuned {
            let step: Double = switch ((entry.coarse - root) % 12 + 12) % 12 {
            case 1: -1
            case 6, 11: 1
            default: 0
            }
            aim(.tune, entry.graph, entry.module, "FreqCoarse") { $0 + step }
        }
    }
}
