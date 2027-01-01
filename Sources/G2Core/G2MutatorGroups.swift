// G2MutatorGroups.swift
// „Profile & Groups" w panelu Mutation settings: grupa brzmieniowa każdego parametru,
// suwak „ile ruszać" na grupę i gotowe profile (ustawienia wszystkich suwaków naraz).
//
// Waga grupy to „ile", nie „czy": Quick Lock dalej jest twardym stopem i wygrywa,
// waga 0 % po prostu zostawia grupę w spokoju → Docs/mutator/plan-ui „Dwie reguły".

import MutatorCore

/// Grupa brzmieniowa w panelu — pięć grup silnika i „Other" dla parametrów bez grupy.
public enum G2MutatorGroup: String, CaseIterable, Sendable {
    case pitch = "Pitch"
    case timbre = "Timbre"
    case envelope = "Envelope"
    case motion = "Motion"
    case space = "Space"
    case other = "Other"

    public init(_ group: SemanticGroup?) {
        switch group {
        case .pitch: self = .pitch
        case .timbre: self = .timbre
        case .envelope: self = .envelope
        case .motion: self = .motion
        case .space: self = .space
        case nil: self = .other
        }
    }

    /// Grupa parametru. Najpierw ręczny opis klasy (`G2ParamSemantics`), potem to,
    /// co o parametrze wiedzą już Quick Locks i Patch Adjuster — dzięki temu strój
    /// oscylatora czy czas obwiedni w module bez ręcznego opisu też trafiają do swojej grupy.
    public static func of(paramClass: G2ParamClass?, category: G2MutatorCategory?) -> G2MutatorGroup {
        if let described = paramClass?.describedGroup { return G2MutatorGroup(described) }
        switch category {
        case .oscFreq, .oscFine: return .pitch
        case .envelope: return .envelope
        case .delays, .effects: return .space
        default: break
        }
        switch paramClass?.adjusterKnob {
        case .attack, .decay, .sustain, .release: return .envelope
        case .modRate: return .motion
        case .timbre, .resonance: return .timbre
        case .effects: return .space
        case nil: return .other
        }
    }
}

/// Składowe pod suwakiem Timbre: ile z jego ruchu dostaje każda część brzmienia.
/// Pełne nie zmieniają niczego, więc sam Timbre działa jak przed podziałem (Kuba 2026-12-31).
public enum G2MutatorTimbrePart: String, CaseIterable, Sendable {
    case filter = "Filter"
    case waves = "Waves"
    case dirt = "Dirt"
    case mixer = "Mixer"

    /// Składowa parametru albo `nil`. Liczy się moduł, nie grupa: `Overdrive.Shape` rusza
    /// się z Other, ale na zero ściągnięty Dirt ma zatrzymać cały przester.
    static func of(moduleTypeID: Int, paramClass: G2ParamClass?, group: G2MutatorGroup) -> G2MutatorTimbrePart? {
        guard let def = ModuleDatabase.module(id: moduleTypeID) else { return nil }
        if def.shortName == "Digitizer" { return .dirt }
        guard group == .timbre || group == .other else { return nil }
        if paramClass?.rawValue == G2ParamClass.fmAmount { return .dirt }
        if def.shortName == "DrumSynth" {
            guard let paramClass else { return nil }
            return paramClass.rawValue == G2ParamClass.sourceLevel ? .mixer : .filter
        }
        return switch def.page {
        case "Filter": .filter
        case "Osc": .waves
        case "Shaper": .dirt
        case "Mixer": .mixer
        default: nil
        }
    }

    public var help: String {
        switch self {
        case .filter: "filter cutoff, resonance, types and EQ"
        case .waves: "waveforms and their shape"
        case .dirt: "FM, distortion and bit reduction"
        case .mixer: "mixer levels"
        }
    }
}

/// Suwaki „ile ruszać" — 0…1 na grupę; pełne = zachowanie bez panelu.
public struct G2MutatorGroupWeights: Equatable, Sendable {
    private var values: [G2MutatorGroup: Double]
    private var parts: [G2MutatorTimbrePart: Double] = [:]

    /// Brakujące grupy dostają 1.
    public init(_ values: [G2MutatorGroup: Double] = [:], parts: [G2MutatorTimbrePart: Double] = [:]) {
        self.values = [:]
        for part in G2MutatorTimbrePart.allCases {
            self[part] = parts[part] ?? 1
        }
        for group in G2MutatorGroup.allCases {
            self[group] = values[group] ?? 1
        }
    }

    public static let full = G2MutatorGroupWeights()

    public subscript(group: G2MutatorGroup) -> Double {
        get { values[group] ?? 1 }
        set { values[group] = min(1, max(0, newValue)) }
    }

    public subscript(part: G2MutatorTimbrePart) -> Double {
        get { parts[part] ?? 1 }
        set { parts[part] = min(1, max(0, newValue)) }
    }

    /// Czy któraś składowa Timbre jest ściągnięta — przy zwiniętych suwakach okno to zaznacza.
    public var hasTrimmedParts: Bool {
        G2MutatorTimbrePart.allCases.contains { self[$0] < 1 }
    }

    /// Wszystkie grupy na zerze: Mutate i Randomize nie mają czego ruszyć.
    public var movesNothing: Bool {
        G2MutatorGroup.allCases.allSatisfy { self[$0] == 0 }
    }

    /// Ile ruszać parametr: suwak grupy razy składowa.
    func weight(of gene: G2MutatorGenome.Gene) -> Double {
        self[gene.group] * (gene.timbrePart.map { self[$0] } ?? 1)
    }
}

/// Gotowe ustawienia wszystkich suwaków. Profil nie jest osobnym stanem — przycisk
/// świeci, gdy suwaki stoją dokładnie tak jak w profilu.
public enum G2MutatorProfile: String, CaseIterable, Sendable {
    case all = "All"
    case none = "None"
    case timbre = "Timbre"
    case keepPitch = "Keep pitch"
    case motion = "Motion"
    case space = "Space"
    case subtle = "Subtle"

    public var weights: G2MutatorGroupWeights {
        switch self {
        case .all: .full
        case .none: Self.every(0)
        case .timbre: Self.only(.timbre)
        case .keepPitch: G2MutatorGroupWeights([.pitch: 0])
        case .motion: Self.only(.motion)
        case .space: Self.only(.space)
        case .subtle: Self.every(0.3)
        }
    }

    public var help: String {
        switch self {
        case .all: "Every group moves fully"
        case .none: "Everything at 0%: raise only the groups that should move"
        case .timbre: "Only the colour of the sound: waveforms, filters, mixer levels"
        case .keepPitch: "Everything except tuning"
        case .motion: "Only LFOs and other movement"
        case .space: "Only delays, effects and panning"
        case .subtle: "Every group moves, but only a little"
        }
    }

    private static func every(_ weight: Double) -> G2MutatorGroupWeights {
        G2MutatorGroupWeights(Dictionary(uniqueKeysWithValues: G2MutatorGroup.allCases.map { ($0, weight) }))
    }

    private static func only(_ group: G2MutatorGroup) -> G2MutatorGroupWeights {
        G2MutatorGroupWeights(Dictionary(uniqueKeysWithValues: G2MutatorGroup.allCases.map {
            ($0, $0 == group ? 1 : 0)
        }))
    }
}
