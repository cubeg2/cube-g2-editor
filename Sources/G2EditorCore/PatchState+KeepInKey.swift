// PatchState+KeepInKey.swift
// "Keep in key on the G2" of the Sequence Editor: puts KeyQuant modules behind the note sequencers of a slot, takes
// them away again, and sets their keys when another key or scale is chosen. One ⌘Z each.
// Where they go → KeyQuantizer.swift

import Foundation
import G2Core

public extension PatchState {
    /// Why the notes cannot be kept in key.
    enum KeepInKeyRefusal: Equatable, Sendable {
        case otherSlot, noPitchCable, areaFull, tooHeavy
    }

    /// The way of the notes of all note sequencers in an area.
    func keyQuantizerRoutes(slot: Int, area: PatchArea) -> KeyQuantizer.Routes {
        guard slots.indices.contains(slot), slots[slot].modules(in: area).contains(where: { $0.typeID == Self.noteSequencerTypeID }) else { return .init() }
        let modules = Dictionary(slots[slot].modules(in: area).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return KeyQuantizer.routes(modules: modules, edges: G2SignalGraph(patch: slots[slot], area: area).edges)
    }

    /// `nil` = the missing KeyQuants can be added.
    func keepInKeyRefusal(slot: Int) -> KeepInKeyRefusal? {
        guard slot == selectedSlot, slots.indices.contains(slot) else { return .otherSlot }
        var isNeeded = false
        for area in [PatchArea.voice, .fx] {
            let count = keyQuantizerRoutes(slot: slot, area: area).open.count
            guard count > 0 else { continue }
            isNeeded = true
            if refusal(ofModules: Array(repeating: KeyQuantizer.typeID, count: count), in: area) != nil { return .areaFull }
            let load = (0 ..< count).reduce(G2PatchLoad.estimate(area: area, patch: slots[slot])) { load, _ in
                load.adding(typeID: KeyQuantizer.typeID)
            }
            if load.cyclesPercent > 100 || load.memoryPercent > 100 { return .tooHeavy }
        }
        return isNeeded ? nil : .noPitchCable
    }

    /// Puts a KeyQuant wherever notes still reach a pitch input without one, and sets all of them to the given notes.
    func addKeyQuantizers(slot: Int, keeping pitchClasses: Set<Int>) {
        guard keepInKeyRefusal(slot: slot) == nil, !pitchClasses.isEmpty,
              let jack = ModuleDatabase.module(id: KeyQuantizer.typeID)?.inputs.firstIndex(where: { $0.name == "In" }),
              let out = ModuleDatabase.module(id: KeyQuantizer.typeID)?.outputs.firstIndex(where: { $0.name == "Out" }) else { return }
        undoManager.beginUndoGrouping()
        defer {
            undoManager.setActionName("Keep in Key on the G2")
            undoManager.endUndoGrouping()
        }
        setQuantizedNotes(slot: slot, to: pitchClasses)
        // Module, keys and cables in one: cables first and keys after would play wrong notes meanwhile (#261).
        asOneStructureChange("Keep in Key on the G2", slot: slot, area: .voice) {
            for area in [PatchArea.voice, .fx] {
                let open = keyQuantizerRoutes(slot: slot, area: area).open
                for (point, edges) in open.sorted(by: { ($0.key.module, $0.key.output) < ($1.key.module, $1.key.output) }) {
                    guard let source = chainModule(point.module, slot: slot, area: area) else { continue }
                    let place = freePlace(below: source, for: KeyQuantizer.typeID, slot: slot, area: area)
                    guard let id = addModule(typeID: KeyQuantizer.typeID, area: area, column: place.column, row: place.row) else { continue }
                    renameModule(moduleID: id, label: "Keep in key", area: area, slot: slot)
                    writeEverywhere(slot: slot, area: area, moduleID: id, values: KeyQuantizer.values(keeping: pitchClasses))
                    reconnect(edges, to: Source(module: id, output: out, color: .blue), slot: slot, area: area)
                    connect(Source(module: point.module, output: point.output, color: .blue), to: id, input: jack, slot: slot, area: area)
                }
            }
        }
    }

    /// Takes the KeyQuants of the note sequencers away; the notes go straight on.
    func removeKeyQuantizers(slot: Int) {
        guard slot == selectedSlot, slots.indices.contains(slot) else { return }
        asOneStructureChange("Stop Keeping in Key", slot: slot, area: .voice) {
            for area in [PatchArea.voice, .fx] {
                for id in keyQuantizerRoutes(slot: slot, area: area).quantizers {
                    let edges = G2SignalGraph(patch: slots[slot], area: area).edges.filter { $0.fromModule == id }
                    if let source = feeder(of: id, input: 0, slot: slot, area: area) {
                        // First: an input that got its signal through this one goes back to the source by itself.
                        disconnect(id, input: 0, slot: slot, area: area)
                        reconnect(edges, to: source, slot: slot, area: area)
                    }
                    deleteModule(moduleID: id, area: area)
                }
            }
        }
    }

    /// Another key or scale. It goes to every variation that held the same notes as the one playing; a variation with
    /// notes of its own keeps them.
    func setQuantizedNotes(slot: Int, to pitchClasses: Set<Int>) {
        guard slots.indices.contains(slot), !pitchClasses.isEmpty else { return }
        let inGesture = gestureActive
        if !inGesture { beginParameterGesture() }
        for area in [PatchArea.voice, .fx] {
            for id in keyQuantizerRoutes(slot: slot, area: area).quantizers {
                guard let module = chainModule(id, slot: slot, area: area) else { continue }
                let old = KeyQuantizer.pitchClasses(in: module.parameters)
                let same = module.parameterVariations.indices.filter {
                    KeyQuantizer.pitchClasses(in: module.parameterVariations[$0]) == old
                }
                // Keys go on before others go off: a KeyQuant must not stand without any.
                for (index, value) in KeyQuantizer.keyValues(pitchClasses).sorted(by: { ($1.value, $0.key) < ($0.value, $1.key) }) {
                    setParameter(slot: slot, moduleID: id, paramIndex: index, value: value, area: area, inVariations: Set(same))
                }
            }
        }
        if !inGesture { endParameterGesture() }
    }

    /// Moves inputs over to another output; the cables keep their colours.
    private func reconnect(_ edges: [G2SignalGraph.Edge], to source: Source, slot: Int, area: PatchArea) {
        let colors = edges.map { edge in
            slots[slot].cables(in: area).first { $0.toModule == edge.toModule && $0.toConnector == edge.toInput }?.color ?? source.color
        }
        for (edge, color) in zip(edges, colors) {
            disconnect(edge.toModule, input: edge.toInput, slot: slot, area: area)
            connect(Source(module: source.module, output: source.output, color: color), to: edge.toModule, input: edge.toInput,
                    slot: slot, area: area)
        }
    }
}
