// SequencerTouch.swift
// The accent lane of a note sequencer, read from its cables: a SeqLev that walks with it. Its bars go to the AM inputs
// of the envelopes the sequencer opens (how loud each note is); its on/off steps go into the Trig input of the first
// module, where the G2 adds them to the sequencer's own (a gate that stays open ties a note to the next one).
// Measured → [[Docs/techniki/rytm/akcenty-i-laczenie-nut]]

import Foundation

public struct SequencerTouch: Equatable, Sendable {
    /// An envelope the sequencer opens.
    public struct Envelope: Equatable, Sendable {
        public let module: Int
        /// Its AM input.
        public let strength: Int
        /// The output that feeds AM; `nil` = nothing.
        public let feeder: Int?
        /// It lets the sound itself through, not only a filter or a level.
        public let isAmplifier: Bool
    }

    static let laneTypeID = 146 // SeqLev
    static let noteTypeID = 121 // SeqNote
    private static let randomTriggerTypeID = 205 // RndTrig
    /// Envelope → the input that opens it.
    private static let openers: [Int: String] = [
        20: "Gate", 23: "Gate", 41: "Trig", 46: "Trig", 52: "Gate", 55: "Trig", 84: "Gate", 119: "Gate", 169: "Trig",
    ]

    public let envelopes: [Envelope]
    /// The last module of the lane, whose outputs carry it; `nil` = the sequencer has none.
    public let lane: Int?
    /// The bars reach at least one envelope.
    public let setsStrength: Bool
    /// The on/off steps hold the gate.
    public let ties: Bool
    /// The Trig input of the first module has no cable.
    public let tieInputIsFree: Bool
    /// The trigger goes straight to the envelopes. A RndTrig passes on only short pulses.
    public let isDirect: Bool

    /// `parts` = the modules of the sequencer in playing order; `nil` when it is not a SeqNote.
    public init?(parts: [Int], modules: [Int: G2Module], edges: [G2SignalGraph.Edge]) {
        guard let first = parts.first, let last = parts.last, modules[first]?.typeID == Self.noteTypeID,
              let trigger = Self.output(Self.noteTypeID, "Trig"), let tie = Self.input(Self.noteTypeID, "Trig"),
              let laneTrigger = Self.output(Self.laneTypeID, "Trig") else { return nil }
        func reached(from module: Int, _ output: Int) -> [G2SignalGraph.Edge] {
            edges.filter { $0.fromModule == module && $0.fromOutput == output }
        }
        let own = reached(from: last, trigger)
        let dice = own.filter { modules[$0.toModule]?.typeID == Self.randomTriggerTypeID }
        isDirect = dice.isEmpty
        envelopes = (own + dice.flatMap { reached(from: $0.toModule, 0) }).reduce(into: []) { result, edge in
            guard let module = modules[edge.toModule], let opener = Self.openers[module.typeID], Self.input(module.typeID, opener) == edge.toInput,
                  let strength = Self.input(module.typeID, "AM"), !result.contains(where: { $0.module == module.id }) else { return }
            let signal = Self.input(module.typeID, "In")
            result.append(Envelope(module: module.id, strength: strength,
                                   feeder: edges.first { $0.toModule == module.id && $0.toInput == strength }?.fromModule,
                                   isAmplifier: edges.contains { $0.toModule == module.id && $0.toInput == signal }))
        }
        let row = Self.input(Self.laneTypeID, "Val")
        /// The user's own rows of bars stay theirs: a lane is one made as such. In a chain its first module has the name.
        func isLane(_ id: Int?) -> Bool {
            var seen: Set<Int> = [], next = id
            while let id = next, let module = modules[id], module.typeID == Self.laneTypeID, seen.insert(id).inserted {
                if module.label.hasPrefix(Self.labelPrefix) { return true }
                next = edges.first { $0.toModule == id && $0.toInput == row }?.fromModule
            }
            return false
        }
        let holder = edges.first { $0.toModule == first && $0.toInput == tie }
        let lane = envelopes.compactMap(\.feeder).first(where: isLane) ?? holder.map(\.fromModule).flatMap { isLane($0) ? $0 : nil }
        self.lane = lane
        setsStrength = lane != nil && envelopes.contains { $0.feeder == lane }
        ties = lane != nil && holder?.fromModule == lane && holder?.fromOutput == laneTrigger
        tieInputIsFree = holder == nil
    }

    public static let labelPrefix = "Accent"

    /// Whether a held note goes on sounding: the envelopes that let the sound through stay open. `modules` holds the
    /// values of the variation in question.
    public func sustains(in modules: [Int: G2Module]) -> Bool {
        let amplifiers = envelopes.filter(\.isAmplifier)
        let opened = (amplifiers.isEmpty ? envelopes : amplifiers).compactMap { modules[$0.module] }
        return !opened.isEmpty && opened.allSatisfy(Self.stays)
    }

    private static func stays(_ module: G2Module) -> Bool {
        func value(_ name: String) -> Int {
            guard let index = ModuleDatabase.module(id: module.typeID)?.paramNames.firstIndex(of: name),
                  module.parameters.indices.contains(index) else { return 0 }
            return module.parameters[index]
        }
        switch module.typeID {
        case 20, 23: return value("Sustain") >= audible
        case 84: return value("TG") == 1 && value("DcyRel") == 1
        case 119: return value(value("SustainMode") == 1 ? "Level2" : "Level1") >= audible
        default: return false
        }
    }

    /// The lowest sustain level at which a held note is not lost, 0…127.
    private static let audible = 32

    private static func input(_ typeID: Int, _ name: String) -> Int? {
        ModuleDatabase.module(id: typeID)?.inputs.firstIndex { $0.name == name }
    }

    private static func output(_ typeID: Int, _ name: String) -> Int? {
        ModuleDatabase.module(id: typeID)?.outputs.firstIndex { $0.name == name }
    }
}
