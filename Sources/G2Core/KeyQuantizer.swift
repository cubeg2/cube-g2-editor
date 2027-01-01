// KeyQuantizer.swift
// "Keep in key on the G2" of the Sequence Editor: which KeyQuant modules hold the notes of the note sequencers to the
// scale, and where one has to go when there is none yet.
//
// A KeyQuant with Range 127 passes notes on unchanged, C1…G7 checked in the silent emulator 2026-12-24; a note between
// its keys goes to the nearest one, halfway to the upper.
//
//     SeqNote.Note ──▶ (mixers that add to the note) ──▶ KeyQuant ──▶ Pitch
//
// It stands after the mixers, so whatever moves the melody on the way is held to the scale too, and before a LevAdd: that
// one shifts the notes for the keyboard, so after it they no longer have the names the window shows.
// → [[Docs/ui/sequence-editor-redesign]] "Keep in key on the G2"

import Foundation

public enum KeyQuantizer {
    public static let typeID = 152
    static let rangeIndex = 0
    static let captureIndex = 1
    /// The twelve keys start at E.
    static let firstKeyIndex = 2

    // MARK: Keys

    /// All parameters of a KeyQuant that lets only these notes through (0 = C … 11 = B).
    public static func values(keeping pitchClasses: Set<Int>) -> [Int: Int] {
        keyValues(pitchClasses).merging([rangeIndex: 127, captureIndex: 0]) { $1 }
    }

    /// The key switches alone.
    public static func keyValues(_ pitchClasses: Set<Int>) -> [Int: Int] {
        Dictionary(uniqueKeysWithValues: (0 ..< 12).map { (firstKeyIndex + $0, pitchClasses.contains(($0 + 4) % 12) ? 1 : 0) })
    }

    public static func pitchClasses(in parameters: [Int]) -> Set<Int> {
        Set((0 ..< 12).filter { parameters.indices.contains(firstKeyIndex + $0) && parameters[firstKeyIndex + $0] != 0 }.map { ($0 + 4) % 12 })
    }

    /// Whether a KeyQuant only holds notes to its keys. One with a smaller Range or Capture Evenly makes a melody of its
    /// own, and is left alone.
    static func onlyKeepsInKey(_ parameters: [Int]) -> Bool {
        parameters.count > firstKeyIndex && parameters[rangeIndex] == 127 && parameters[captureIndex] == 0
            && !pitchClasses(in: parameters).isEmpty
    }

    // MARK: Where the notes go

    public struct Output: Hashable, Sendable {
        public let module: Int
        public let output: Int
    }

    /// The way of the notes of every SeqNote of an area.
    public struct Routes: Equatable {
        /// The KeyQuants that hold them to a scale.
        public var quantizers: [Int] = []
        /// Outputs that still lead to a pitch input without one, with the cables that belong behind a new KeyQuant.
        public var open: [Output: [G2SignalGraph.Edge]] = [:]

        public init() {}

        /// Every note that reaches a pitch input is held to a scale.
        public var isComplete: Bool {
            open.isEmpty && !quantizers.isEmpty
        }
    }

    public static func routes(modules: [Int: G2Module], edges: [G2SignalGraph.Edge]) -> Routes {
        var search = Search(modules: modules, edges: edges)
        for module in modules.values.sorted(by: { $0.id < $1.id }) where module.typeID == Search.noteSequencerTypeID {
            search.follow(module: module.id, outputNamed: "Note")
        }
        return search.routes
    }
}

private struct Search {
    static let noteSequencerTypeID = 121 // SeqNote
    /// Mixers with one output: what comes out is the note plus whatever else goes in.
    private static let mixers: Set<String> = ["Mix1-1A", "Mix2-1A", "Mix2-1B", "Mix4-1A", "Mix4-1B", "Mix4-1C", "Mix8-1A", "Mix8-1B", "MixFader"]
    /// Modules a note passes on its way to a pitch input.
    private static let passing: Set<String> = ["LevAdd", "Glide", "S&H", "T&H", "X-Fade", "Fade1-2", "Fade2-1", "SwOnOffM", "SwOnOffT", "Sw1-2",
                                               "Sw1-2M", "Sw2-1", "Sw2-1M", "Sw1-4", "Sw4-1", "Sw1-8", "Sw8-1", "Mux1-8", "Mux8-1", "Mux8-1X",
                                               "DlyShiftReg", "LevConv"]

    let modules: [Int: G2Module]
    let outgoing: [Int: [G2SignalGraph.Edge]]
    let incoming: [Int: [G2SignalGraph.Edge]]
    var routes = KeyQuantizer.Routes()
    private var seen: Set<KeyQuantizer.Output> = []

    init(modules: [Int: G2Module], edges: [G2SignalGraph.Edge]) {
        self.modules = modules
        outgoing = Dictionary(grouping: edges, by: \.fromModule)
        incoming = Dictionary(grouping: edges, by: \.toModule)
    }

    mutating func follow(module id: Int, outputNamed name: String) {
        guard let output = def(id)?.outputs.firstIndex(where: { $0.name == name }) else { return }
        let point = KeyQuantizer.Output(module: id, output: output)
        guard seen.insert(point).inserted else { return }
        for edge in outgoing[id] ?? [] where edge.fromOutput == output {
            guard let module = modules[edge.toModule], let target = def(edge.toModule), let input = inputName(edge) else { continue }
            if module.typeID == KeyQuantizer.typeID {
                if KeyQuantizer.onlyKeepsInKey(module.parameters), !routes.quantizers.contains(module.id) { routes.quantizers.append(module.id) }
            } else if SequencerLayout.isSequencer(typeID: module.typeID), target.outputs.contains(where: { $0.name == input }) {
                // A row of another sequencer adds its step to the note.
                follow(module: module.id, outputNamed: input)
            } else if Self.mixers.contains(target.shortName), !mixesAudio(module.id) {
                follow(module: module.id, outputNamed: "Out")
            } else if leadsToPitch(edge) {
                routes.open[point, default: []].append(edge)
            }
        }
    }

    private func def(_ id: Int) -> ModuleDef? {
        modules[id].flatMap { ModuleDatabase.module(id: $0.typeID) }
    }

    private func inputName(_ edge: G2SignalGraph.Edge) -> String? {
        guard let inputs = def(edge.toModule)?.inputs, inputs.indices.contains(edge.toInput) else { return nil }
        return inputs[edge.toInput].name
    }

    /// An oscillator in the mixer is FM: a KeyQuant after it would turn it into steps.
    private func mixesAudio(_ id: Int) -> Bool {
        (incoming[id] ?? []).contains { edge in
            guard let outputs = def(edge.fromModule)?.outputs, outputs.indices.contains(edge.fromOutput) else { return false }
            return outputs[edge.fromOutput].color == .audio
        }
    }

    private func leadsToPitch(_ start: G2SignalGraph.Edge) -> Bool {
        var visited: Set<Int> = []
        var queue = [start]
        while let edge = queue.popLast() {
            guard let target = def(edge.toModule), let input = inputName(edge) else { continue }
            switch input {
            case "Pitch": return true
            case "PitchVar" where target.shortName.hasPrefix("Osc"): return true
            case "Note" where ["NoteSend", "Operator"].contains(target.shortName): return true
            default: break
            }
            guard Self.passing.contains(target.shortName) || Self.mixers.contains(target.shortName),
                  input.hasPrefix("In") || input == "Chain", visited.insert(edge.toModule).inserted else { continue }
            queue += outgoing[edge.toModule] ?? []
        }
        return false
    }
}

public extension MusicalScale {
    /// The notes of the scale from `root`, 0 = C … 11 = B.
    func pitchClasses(root: Int) -> Set<Int> {
        Set(intervals.map { (($0 + root) % 12 + 12) % 12 })
    }

    /// The key and scale that a set of notes belongs to. Many share the same notes (A minor and C major): the one in use
    /// stays when it fits, then the same scale from another key, then the same key.
    static func matching(_ pitchClasses: Set<Int>, root: Int, scale: MusicalScale) -> (root: Int, scale: MusicalScale)? {
        if scale.pitchClasses(root: root) == pitchClasses { return (root, scale) }
        if let other = (0 ..< 12).first(where: { scale.pitchClasses(root: $0) == pitchClasses }) { return (other, scale) }
        if let other = allCases.first(where: { $0.pitchClasses(root: root) == pitchClasses }) { return (root, other) }
        for other in allCases {
            if let key = (0 ..< 12).first(where: { other.pitchClasses(root: $0) == pitchClasses }) { return (key, other) }
        }
        return nil
    }
}
