// SequenceSlotContext.swift
// The sequencers of one slot as the Sequence Editor shows them: names, colours, where they go, the clock groups and
// the Chance lanes that belong to them. Built once per redraw, so the views do not each read the cables again.
// → [[Docs/ui/sequence-editor-redesign]]

import G2Core
import G2EditorCore
import SwiftUI

/// One row of steps: a sequencer, or one of the two rows of a SeqEvent.
struct SequenceLaneID: Hashable {
    let target: SequenceTarget
    let row: Int
}

struct SequenceLane: Identifiable {
    let id: SequenceLaneID
    let editor: SequenceEditing
    let name: String
    let typeName: String
    let color: Color
    /// Where its cables go: "Module · Input".
    let targets: [String]

    var targetText: String {
        guard let first = targets.first else { return "no cable out" }
        return targets.count == 1 ? "→ \(first)" : "→ \(first) +\(targets.count - 1)"
    }
}

@MainActor
struct SequenceSlotContext {
    let state: PatchState
    let slot: Int
    /// Voice before FX, by clock; the Chance lanes that show as Prob % are left out.
    let sequencers: [SequenceEditing]
    private let areas: [PatchArea: Area]
    /// Sequencers cabled in a row whose cables do not make one pattern; they stand in the list one by one.
    private let faulty: [PatchArea: [SequencerChain]]

    private struct Area {
        let modules: [Int: G2Module]
        let edges: [G2SignalGraph.Edge]
        let groups: [SequencerClockGroup]
        let chains: [SequencerChain]
        /// Chance lanes: the sequencer output each one gates → the lane's module.
        let chance: [Output: Int]
    }

    private struct Output: Hashable {
        let module: Int
        let output: Int
    }

    init(state: PatchState, slot: Int, current: SequenceTarget?) {
        self.state = state
        self.slot = slot
        var areas: [PatchArea: Area] = [:]
        var sequencers: [SequenceEditing] = []
        var faulty: [PatchArea: [SequencerChain]] = [:]
        let patch = state.slots.indices.contains(slot) ? state.slots[slot] : G2Patch()
        for area in [PatchArea.voice, .fx] {
            let modules = Dictionary(patch.modules(in: area).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            guard modules.values.contains(where: { SequencerLayout.isSequencer(typeID: $0.typeID) }) else { continue }
            let edges = G2SignalGraph(patch: patch, area: area).edges
            let groups = SequencerClockGroup.groups(in: patch, area: area)
            let chance = Self.chanceLanes(modules: modules, edges: edges)
            let chains = SequencerChain.chains(in: patch, area: area)
            faulty[area] = chains.filter { !$0.isSound }
            let content = Area(modules: modules, edges: edges, groups: groups, chains: chains.filter(\.isSound), chance: chance)
            areas[area] = content
            let hidden = Set(chance.values)
            var seen: Set<Int> = []
            for id in groups.flatMap(\.sequencerIDs) where !seen.contains(id) {
                guard let editor = Self.pattern(containing: id, in: content, state: state, slot: slot, area: area) else { continue }
                let ids = Set(editor.parts.map(\.id))
                seen.formUnion(ids)
                let isCurrent = current?.area == area && current.map { ids.contains($0.moduleID) } == true
                if ids.isDisjoint(with: hidden) || isCurrent { sequencers.append(editor) }
            }
        }
        self.faulty = faulty
        self.areas = areas
        self.sequencers = sequencers
    }

    /// The pattern a module belongs to: the module alone, or its chain.
    private static func pattern(containing id: Int, in content: Area, state: PatchState, slot: Int, area: PatchArea) -> SequenceEditing? {
        let chain = content.chains.first { $0.modules.contains(id) }
        let parts = (chain?.modules ?? [id]).compactMap { content.modules[$0] }
        guard let first = parts.first, let layout = SequencerLayout(typeID: first.typeID) else { return nil }
        return SequenceEditing(state: state, slot: slot, area: area, parts: parts, layout: layout, chainLoops: chain?.loops)
    }

    private static func chanceLanes(modules: [Int: G2Module], edges: [G2SignalGraph.Edge]) -> [Output: Int] {
        guard let prob = ModuleDatabase.module(id: PatchState.chanceTriggerTypeID)?.inputs
            .firstIndex(where: { $0.name == "Prob" }) else { return [:] }
        var result: [Output: Int] = [:]
        for edge in edges where modules[edge.toModule]?.typeID == PatchState.chanceTriggerTypeID && edge.toInput != prob {
            guard let source = modules[edge.fromModule],
                  PatchState.chanceOutputs(typeID: source.typeID).contains(where: { $0.output == edge.fromOutput }),
                  let level = edges.first(where: {
                      $0.toModule == edge.toModule && $0.toInput == prob
                          && modules[$0.fromModule]?.typeID == PatchState.chanceLevelTypeID
                  }) else { continue }
            result[Output(module: edge.fromModule, output: edge.fromOutput)] = level.fromModule
        }
        return result
    }

    // MARK: Lanes

    /// The whole pattern `target` belongs to; any module of a chain finds it.
    func editor(for target: SequenceTarget?) -> SequenceEditing? {
        guard let target, target.slot == slot, let area = areas[target.area] else { return nil }
        return Self.pattern(containing: target.moduleID, in: area, state: state, slot: slot, area: target.area)
    }

    /// The chain with wrong cables a sequencer stands in.
    func faultyChain(of editor: SequenceEditing) -> SequencerChain? {
        faulty[editor.target.area]?.first { $0.modules.contains(editor.target.moduleID) }
    }

    /// The pattern whose steps set the columns of the grid: the longest one drawn there, the one being edited when
    /// no other is longer. It is the one the parts above the steps belong to.
    func anchor(for lane: SequenceLane) -> SequenceEditing {
        let shown = SequenceEditorMemory.shared.showsAll ? sequencers
            : lane.editor.layout.kind == .event ? sequencers.filter { $0.layout.kind == .event } : []
        let own = lane.editor.whole
        let longest = shown.reduce(own) { $1.parts.count > $0.parts.count ? $1 : $0 }
        return longest.showing(SequenceEditorMemory.shared.scope)
    }

    /// The row the tools work on: the sequencer itself, or the chosen row of a SeqEvent.
    func currentLane(_ target: SequenceTarget?) -> SequenceLane? {
        editor(for: target).map { editor in
            let memory = SequenceEditorMemory.shared
            return lane(editor.showing(memory.scope), row: memory.eventRow[editor.target] ?? 0)
        }
    }

    func lanes(of editor: SequenceEditing) -> [SequenceLane] {
        editor.layout.kind == .event ? [lane(editor, row: 0), lane(editor, row: 1)] : [lane(editor, row: 1)]
    }

    /// Every row, as whole patterns.
    var lanes: [SequenceLane] {
        sequencers.flatMap { lanes(of: $0) }
    }

    // MARK: Tools

    /// The rows the tools work on, in the part shown: the one being edited first, in All with the ticked ones.
    func toolLanes(for lane: SequenceLane) -> [SequenceLane] {
        let memory = SequenceEditorMemory.shared
        guard memory.showsAll, memory.ticked.contains(lane.id) else { return [lane] }
        return [lane] + sequencers.flatMap { lanes(of: $0.showing(memory.scope)) }.filter { $0.id != lane.id && memory.ticked.contains($0.id) }
    }

    /// One action on all the rows the tools work on is one ⌘Z.
    func applyTool(for lane: SequenceLane, _ operation: (SequenceEditing) -> Void) {
        lane.editor.settle()
        state.beginParameterGesture()
        for lane in toolLanes(for: lane) {
            operation(lane.editor)
        }
        state.endParameterGesture()
    }

    var noteSequencers: [SequenceEditing] {
        sequencers.filter { $0.layout.kind == .note }
    }

    /// The three SeqNotes that play the chords above the steps (+ Chord sound), the lowest voice first; empty without them.
    var chordVoices: [SequenceEditing] {
        for area in [PatchArea.voice, .fx] {
            let notes = noteSequencers.filter { $0.target.area == area }
            let voices = (0 ..< SequenceVoicing.voices).compactMap { voice in
                notes.first { name($0) == SequenceVoicing.label(ofVoice: voice) }
            }
            if voices.count == SequenceVoicing.voices { return voices }
        }
        return []
    }

    /// The three voices of the chords are as long as each other, or they would stop playing the same chord: what makes one
    /// longer or shorter does it to the others, too. One that is longer already is left alone, so uneven ones can be mended.
    func withTheirVoices(_ editors: [SequenceEditing]) -> [SequenceEditing] {
        let voices = chordVoices, given = Set(editors.map(\.target))
        return editors + voices.filter { voice in
            !given.contains(voice.target) && editors.contains { one in
                one.parts.count == voice.parts.count && voices.contains { $0.target == one.target }
            }
        }
    }

    /// The note sequencers that play a melody or a bass: all but the voices of the chords.
    var lineSequencers: [SequenceEditing] {
        let voices = Set(chordVoices.map(\.target))
        return noteSequencers.filter { !voices.contains($0.target) }
    }

    var valueSequencers: [SequenceEditing] {
        sequencers.filter { $0.layout.kind == .value || $0.layout.kind == .controlled }
    }

    private func lane(_ editor: SequenceEditing, row: Int) -> SequenceLane {
        var editor = editor
        let isEvent = editor.layout.kind == .event
        if isEvent { editor.eventRow = row }
        let output = isEvent ? PatchState.chanceOutputs(typeID: editor.module.typeID).first { $0.title.hasSuffix("\(row + 1)") }?.output : nil
        let targets = targets(of: editor, output: output)
        // A drum row goes by what it plays; without a cable it is just the row.
        let name = isEvent ? targets.first.map { String($0.split(separator: " · ").first ?? "") } ?? "Row \(row + 1)" : name(editor)
        return SequenceLane(id: .init(target: editor.target, row: editor.gateRow), editor: editor, name: name, typeName: typeName(editor), color: color(editor, row: row),
                            targets: targets)
    }

    // MARK: Names and colours

    func name(_ editor: SequenceEditing) -> String {
        name(of: editor.module)
    }

    /// "SeqNote", or "SeqNote ×2 · 32" for a chain.
    func typeName(_ editor: SequenceEditing) -> String {
        typeName(editor.module) + (editor.isChain ? " ×\(editor.parts.count) · \(editor.total)" : "")
    }

    func partName(_ part: Int, of editor: SequenceEditing) -> String {
        name(of: editor.parts[part])
    }

    private func typeName(_ module: G2Module) -> String {
        ModuleDatabase.module(id: module.typeID)?.shortName ?? "Sequencer"
    }

    private func name(of module: G2Module) -> String {
        module.label.isEmpty ? typeName(module) : module.label
    }

    /// A colour of its own for every lane, the same in the list, the grids and the rings.
    private func color(_ editor: SequenceEditing, row: Int) -> Color {
        let family = sequencers.filter { Self.family($0) == Self.family(editor) }
        let position = family.firstIndex { $0.target == editor.target } ?? 0
        switch editor.layout.kind {
        case .note: return LaneColor.notes[position % LaneColor.notes.count]
        case .event: return LaneColor.drums[(position * 2 + row) % LaneColor.drums.count]
        case .value, .controlled: return LaneColor.values[position % LaneColor.values.count]
        }
    }

    private static func family(_ editor: SequenceEditing) -> Int {
        switch editor.layout.kind {
        case .note: 0
        case .event: 1
        case .value, .controlled: 2
        }
    }

    // MARK: Cables

    /// Where a sequencer's cables go; a RndTrig (a Chance lane) or a KeyQuant on the way is looked through.
    private func targets(of editor: SequenceEditing, output: Int?) -> [String] {
        guard let area = areas[editor.target.area] else { return [] }
        func label(_ edge: G2SignalGraph.Edge) -> String? {
            guard let destination = area.modules[edge.toModule] else { return nil }
            let inputs = ModuleDatabase.module(id: destination.typeID)?.inputs ?? []
            let input = inputs.indices.contains(edge.toInput) ? inputs[edge.toInput].name : nil
            return input.map { "\(name(of: destination)) · \($0)" } ?? name(of: destination)
        }
        let own = editor.isChain ? Set(editor.parts.map(\.id)) : []
        let edges = area.edges.filter {
            $0.fromModule == editor.lastModule.id && (output == nil || $0.fromOutput == output) && !own.contains($0.toModule)
        }
        // The value first, then the triggers, whatever the order of the modules behind them.
        return (area.modules[editor.lastModule.id].flatMap { ModuleDatabase.module(id: $0.typeID)?.outputs.indices }.map(Array.init) ?? [])
            .flatMap { output in edges.filter { $0.fromOutput == output } }
            .flatMap { edge in
                [PatchState.chanceTriggerTypeID, KeyQuantizer.typeID].contains(area.modules[edge.toModule]?.typeID)
                    ? area.edges.filter { $0.fromModule == edge.toModule } : [edge]
            }
            .compactMap(label)
    }

    /// The way of the notes to the pitch inputs, for "Keep in key on the G2".
    var keyRoutes: [KeyQuantizer.Routes] {
        [PatchArea.voice, .fx].compactMap { areas[$0] }.map { KeyQuantizer.routes(modules: $0.modules, edges: $0.edges) }
    }

    /// The notes the G2 holds the sequencers to in the variation playing; `nil` without a KeyQuant.
    var keptNotes: Set<Int>? {
        for area in [PatchArea.voice, .fx].compactMap({ areas[$0] }) {
            if let id = KeyQuantizer.routes(modules: area.modules, edges: area.edges).quantizers.first, let module = area.modules[id] {
                return KeyQuantizer.pitchClasses(in: module.parameters)
            }
        }
        return nil
    }

    /// What the KeyQuants on the way of the notes have to change to let exactly these through; compared with how they
    /// were before the idea being heard.
    func quantizerChanges(to pitchClasses: Set<Int>) -> [SequenceTarget: [Int: Int]] {
        var result: [SequenceTarget: [Int: Int]] = [:]
        for (area, content) in areas {
            for id in KeyQuantizer.routes(modules: content.modules, edges: content.edges).quantizers {
                guard let module = content.modules[id] else { continue }
                let target = SequenceTarget(slot: slot, area: area, moduleID: id)
                let old = SequenceEditorMemory.shared.audition.original(module.parameters, of: target)
                let new = KeyQuantizer.keyValues(pitchClasses).filter { old.indices.contains($0.key) && old[$0.key] != $0.value }
                if !new.isEmpty { result[target] = new }
            }
        }
        return result
    }

    /// The Chance lane that sets how likely the steps of this lane are.
    func chance(of lane: SequenceLane) -> SequenceEditing? {
        guard let output = chanceOutput(of: lane),
              let id = areas[lane.editor.target.area]?.chance[Output(module: lane.editor.lastModule.id, output: output)]
        else { return nil }
        return editor(for: .init(slot: slot, area: lane.editor.target.area, moduleID: id))
    }

    /// The trigger output a Chance lane would sit on; `nil` when the module has none.
    func chanceOutput(of lane: SequenceLane) -> Int? {
        let outputs = PatchState.chanceOutputs(typeID: lane.editor.module.typeID)
        guard lane.editor.layout.kind == .event else { return outputs.first?.output }
        return outputs.indices.contains(lane.editor.gateRow) ? outputs[lane.editor.gateRow].output : nil
    }

    /// The sequencers on the same clock — what Solo silences.
    func clockGroup(of target: SequenceTarget) -> [Int] {
        areas[target.area]?.groups.first { $0.sequencerIDs.contains(target.moduleID) }?.sequencerIDs ?? [target.moduleID]
    }

    /// Whether the on/off steps of a sequencer are heard: always on SeqNote and SeqEvent, on a value sequencer only
    /// when its trigger output goes somewhere.
    func stepsAreHeard(_ editor: SequenceEditing) -> Bool {
        switch editor.layout.kind {
        case .note, .event: return true
        case .value, .controlled:
            let trig = ModuleDatabase.module(id: editor.module.typeID)?.outputs.firstIndex { $0.name == "Trig" }
            return areas[editor.target.area]?.edges.contains { $0.fromModule == editor.lastModule.id && $0.fromOutput == trig } == true
        }
    }

    /// The accent lane of `editor` with the sequencer it belongs to; `editor` may be either of the two.
    func accentPair(_ editor: SequenceEditing) -> (source: SequenceEditing, accent: SequenceEditing)? {
        for source in sequencers where source.target.area == editor.target.area {
            let label = PatchState.accentLabel(sequencerName: name(source))
            guard let id = state.accentLaneID(slot: slot, area: source.target.area, label: label),
                  let accent = self.editor(for: .init(slot: slot, area: source.target.area, moduleID: id)),
                  source.target == editor.target || accent.target == editor.target else { continue }
            return (source, accent)
        }
        return nil
    }

    /// How the accent lane of a note sequencer is cabled, and the lane itself.
    func touch(of editor: SequenceEditing) -> (cables: SequencerTouch, lane: SequenceEditing?)? {
        guard let area = areas[editor.target.area],
              let cables = SequencerTouch(parts: editor.parts.map(\.id), modules: area.modules, edges: area.edges) else { return nil }
        return (cables, cables.lane.flatMap { self.editor(for: .init(slot: slot, area: editor.target.area, moduleID: $0)) })
    }

    /// Whether a note this sequencer holds goes on sounding in a variation (the one playing, unless given).
    func sustains(_ cables: SequencerTouch, area: PatchArea, variation: Int? = nil) -> Bool {
        guard let modules = areas[area]?.modules else { return false }
        guard let variation else { return cables.sustains(in: modules) }
        return cables.sustains(in: modules.mapValues { module in
            var module = module
            if module.parameterVariations.indices.contains(variation) { module.parameters = module.parameterVariations[variation] }
            return module
        })
    }

    /// The KeyQuants on the way of the notes, and the parameters that are their keys.
    var quantizerKeys: [(target: SequenceTarget, indices: [Int])] {
        areas.flatMap { area, content in
            KeyQuantizer.routes(modules: content.modules, edges: content.edges).quantizers.map {
                (SequenceTarget(slot: slot, area: area, moduleID: $0), KeyQuantizer.keyValues([0]).keys.sorted())
            }
        }
    }

    struct Jack: Identifiable {
        let title: String
        /// Text and the module on the other end; `nil` = nothing connected.
        let link: (text: String, moduleID: Int)?
        let help: String
        var id: String {
            title
        }
    }

    /// What the jacks of the module shown are wired to, read from the cables, as on the module itself.
    func jacks(of editor: SequenceEditing) -> [Jack] {
        let shown = editor.parts[editor.shownPart]
        guard let area = areas[editor.target.area], let def = ModuleDatabase.module(id: shown.typeID) else { return [] }
        func source(_ input: String) -> (String, Int)? {
            guard let index = def.inputs.firstIndex(where: { $0.name == input }),
                  let edge = area.edges.first(where: { $0.toModule == shown.id && $0.toInput == index }),
                  let module = area.modules[edge.fromModule] else { return nil }
            let outputs = ModuleDatabase.module(id: module.typeID)?.outputs ?? []
            let output = outputs.indices.contains(edge.fromOutput) ? " · \(outputs[edge.fromOutput].name)" : ""
            return (name(of: module) + output, module.id)
        }
        let inputs: [(name: String, title: String, help: String)] = [
            ("Clk", "Clk", "Clock input"), ("Rst", "Rst", "Reset input: back to step 1"),
            ("Ctrl", "Ctrl", "The signal that picks the step"),
            ("Loop", "Loop", "Loop input"), ("Park", "Park", "Park input: stops the sequencer on its step"),
            ("RecVal", "Rec", "Rec input: the value recorded on each Clk while Rec Enable is high"),
            ("RecEnable", "Rec En", "Rec Enable input: high = record instead of play"),
        ]
        var jacks = inputs.filter { item in def.inputs.contains { $0.name == item.name } }
            .map { Jack(title: $0.title, link: source($0.name), help: $0.help) }
        if let link = def.outputs.firstIndex(where: { $0.name == "Link" }) {
            let next = area.edges.first { $0.fromModule == shown.id && $0.fromOutput == link }
                .flatMap { area.modules[$0.toModule] }
            jacks.append(Jack(title: "Link", link: next.map { (name(of: $0), $0.id) },
                              help: "Link output: end of the pattern, for chaining sequencers"))
        }
        return jacks
    }
}

/// Lane colours: light and clear on the dark window, darker on the light one.
enum LaneColor {
    private static func hue(_ dark: UInt32, _ light: UInt32) -> Color {
        func color(_ hex: UInt32) -> NSColor {
            NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255,
                    blue: CGFloat(hex & 255) / 255, alpha: 1)
        }
        return Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? color(dark) : color(light)
        })
    }

    static let notes = [hue(0x5BD873, 0x2AA545), hue(0x6FA8FF, 0x2F6FDB), hue(0x7FE0C8, 0x1C9A80), hue(0xC9B3FF, 0x7B5BD0)]
    static let drums = [hue(0xFF8F8F, 0xD9534F), hue(0xFFB1D0, 0xD0578A), hue(0xFFD27A, 0xC08A1A), hue(0x8FD8FF, 0x2B8FC4),
                        hue(0xA6E39A, 0x4C9A3D), hue(0xC9B3FF, 0x7B5BD0)]
    static let values = [hue(0xF2C14E, 0xB98512), hue(0xD58CFF, 0x9A45CF), hue(0x66D0C0, 0x1C9A80), hue(0x9DB4FF, 0x4B66CF)]
    /// The chords: one colour per degree.
    private static let chords = [hue(0x2B4D86, 0x4A78C4), hue(0x6B4A1C, 0xB07B2E), hue(0x4C3470, 0x8257B8), hue(0x24604F, 0x35937A),
                                 hue(0x7A2F3F, 0xBD4F66), hue(0x5B5B22, 0x8E8E34), hue(0x2F5F78, 0x3F86AA)]
    /// Of a chord that is not written in degrees.
    private static let otherChord = hue(0x55585F, 0x7C818C)

    static func chord(_ chord: SequenceChord) -> Color {
        chord.degree.map { chords[$0 % chords.count] } ?? otherChord
    }

    static let probability = hue(0x8A5A20, 0xD9A766)
}
