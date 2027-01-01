// PatchState+Chain.swift
// Chained sequencers in the Sequence Editor: +16 and −16 steps, the length of the whole pattern, its loop,
// and "Fix cables" for a chain that does not play as one pattern. One ⌘Z each.
//
// Checked in the silent emulator 2026-12-24 (→ [[Docs/ui/sequencer-chains]]): two SeqNotes play 32 (and 28) steps
// with no step lost at 16 → 17 and at the end, in either order of the modules in the patch, restarted by
// ClkGen Active or Sync, or with no restart cable at all.

import Foundation
import G2Core

public extension PatchState {
    /// The longest chain +16 builds.
    nonisolated static let maxSequencerParts = 8

    /// Why +16 is not possible.
    enum SequencerPartRefusal: Equatable, Sendable {
        case noChain, longest, areaFull, tooHeavy, loopInputTaken
    }

    /// The chain a sequencer belongs to, when its cables make it one pattern; `nil` for a single sequencer.
    func sequencerChain(slot: Int, area: PatchArea, containing moduleID: Int) -> SequencerChain? {
        guard slots.indices.contains(slot) else { return nil }
        return SequencerChain.chains(in: slots[slot], area: area).first { $0.isSound && $0.modules.contains(moduleID) }
    }

    /// The modules that play one pattern, in order: the chain, or the sequencer alone.
    func sequencerParts(slot: Int, area: PatchArea, sequencerID: Int) -> [Int] {
        sequencerChain(slot: slot, area: area, containing: sequencerID)?.modules ?? [sequencerID]
    }

    /// Steps of the whole pattern.
    func sequencerPatternLength(slot: Int, area: PatchArea, parts: [Int]) -> Int {
        guard slots.indices.contains(slot) else { return 0 }
        let modules = slots[slot].modules(in: area)
        return parts.reduce(0) { sum, id in
            guard let module = modules.first(where: { $0.id == id }), let layout = SequencerLayout(typeID: module.typeID) else { return sum }
            return sum + layout.length(in: module.parameters)
        }
    }

    // MARK: - +16 and −16

    /// `nil` = another part can be added.
    func sequencerPartRefusal(slot: Int, area: PatchArea, sequencerID: Int) -> SequencerPartRefusal? {
        guard slot == selectedSlot, slots.indices.contains(slot),
              let module = chainModule(sequencerID, slot: slot, area: area),
              let jacks = SequencerChain.Jacks(typeID: module.typeID) else { return .noChain }
        let chains = SequencerChain.chains(in: slots[slot], area: area)
        if chains.contains(where: { !$0.isSound && $0.modules.contains(sequencerID) }) { return .noChain }
        let parts = sequencerParts(slot: slot, area: area, sequencerID: sequencerID)
        if parts.count >= Self.maxSequencerParts { return .longest }
        if refusal(ofModules: [module.typeID], in: area) != nil { return .areaFull }
        if parts.count == 1, loopButton(of: module), feeder(of: sequencerID, input: jacks.loop, slot: slot, area: area) != nil {
            return .loopInputTaken
        }
        let load = G2PatchLoad.estimate(area: area, patch: slots[slot]).adding(typeID: module.typeID)
        return load.cyclesPercent <= 100 && load.memoryPercent <= 100 ? nil : .tooHeavy
    }

    /// Makes the pattern 16 steps longer: one more module after the last one, a copy of it, with all cables.
    /// Returns the new module's number.
    @discardableResult
    func addSequencerPart(slot: Int, area: PatchArea, sequencerID: Int) -> Int? {
        guard sequencerPartRefusal(slot: slot, area: area, sequencerID: sequencerID) == nil else { return nil }
        let chain = sequencerChain(slot: slot, area: area, containing: sequencerID)
        let parts = chain?.modules ?? [sequencerID]
        guard let lastID = parts.last, let last = chainModule(lastID, slot: slot, area: area),
              let layout = SequencerLayout(typeID: last.typeID), let jacks = SequencerChain.Jacks(typeID: last.typeID),
              let loopIndex = layout.loopIndex, let lengthIndex = layout.lengthIndex else { return nil }
        let loops = chain?.loops ?? loopButton(of: last), touch = touchLane(slot: slot, area: area, sequencerID: parts[0], parts: parts.count)
        var added: Int?
        asOneStructureChange("Add 16 Steps", slot: slot, area: area, pattern: parts[0]) {
            let place = freePlace(below: last, slot: slot, area: area)
            guard let newID = addModule(typeID: last.typeID, area: area, column: place.column, row: place.row) else { return }
            for variation in 0 ..< G2Patch.initVariation where last.parameterVariations.indices.contains(variation) {
                write(last.parameterVariations[variation], to: newID, variation: variation, slot: slot, area: area)
            }
            // Only the last part may be shorter, and a module in Loop never hands over.
            let all = SequencerLayout.steps - 1
            writeEverywhere(slot: slot, area: area, moduleID: newID, values: [loopIndex: 0, lengthIndex: all])
            writeEverywhere(slot: slot, area: area, moduleID: lastID, values: [loopIndex: 0, lengthIndex: all])

            for input in recordInputs(typeID: last.typeID) + [jacks.clock] {
                if let source = feeder(of: lastID, input: input, slot: slot, area: area) {
                    connect(source, to: newID, input: input, slot: slot, area: area)
                }
            }
            // Everything the pattern drove now comes from the new last module, its Link included.
            moveOutputs(from: lastID, to: newID, slot: slot, area: area)
            connect(Source(module: lastID, output: jacks.link, color: .yellow), to: newID, input: jacks.reset, slot: slot, area: area)
            for row in jacks.rows {
                connect(Source(module: lastID, output: row.output, color: rowColor(typeID: last.typeID, output: row.output)),
                        to: newID, input: row.input, slot: slot, area: area)
            }
            if loops, chain == nil {
                connect(Source(module: newID, output: jacks.link, color: .yellow), to: parts[0], input: jacks.loop, slot: slot, area: area)
            }
            updateRestart(of: parts + [newID], slot: slot, area: area)
            added = newID
            if let touch { addSequencerPart(slot: slot, area: area, sequencerID: touch) }
        }
        return added
    }

    /// Takes the last 16 steps away again: the last module and its cables. The one before it takes over what it drove.
    /// With `position` it is that part that goes: the ones after it move up, in all variations, and the last module, now
    /// empty-handed, is the one taken out. Returns the module that is last now.
    @discardableResult
    func removeSequencerPart(slot: Int, area: PatchArea, sequencerID: Int, at position: Int? = nil) -> Int? {
        guard slot == selectedSlot, let chain = sequencerChain(slot: slot, area: area, containing: sequencerID),
              let last = chainModule(chain.last, slot: slot, area: area), let jacks = SequencerChain.Jacks(typeID: last.typeID),
              let loopIndex = SequencerLayout(typeID: last.typeID)?.loopIndex else { return nil }
        let rest = Array(chain.modules.dropLast())
        let newLast = rest[rest.count - 1], touch = touchLane(slot: slot, area: area, sequencerID: chain.first, parts: chain.modules.count)
        asOneStructureChange("Remove 16 Steps", slot: slot, area: area, pattern: chain.first) {
            if let position { moveParts(of: chain.modules, downTo: position, slot: slot, area: area) }
            for input in [jacks.reset, jacks.loop, jacks.park, jacks.clock] + jacks.rows.map(\.input) + recordInputs(typeID: last.typeID) {
                disconnect(chain.last, input: input, slot: slot, area: area)
            }
            moveOutputs(from: chain.last, to: newLast, slot: slot, area: area)
            deleteModule(moduleID: chain.last, area: area)
            if rest.count == 1 {
                // One module left: it loops by its own button.
                if chain.loops {
                    disconnect(newLast, input: jacks.loop, slot: slot, area: area)
                    writeEverywhere(slot: slot, area: area, moduleID: newLast, values: [loopIndex: 1])
                }
            }
            updateRestart(of: rest, slot: slot, area: area)
            if let touch { removeSequencerPart(slot: slot, area: area, sequencerID: touch, at: position) }
        }
        return newLast
    }

    /// Every part from `position` on gets the steps of the one after it. Only the last part may be shorter than 16 steps,
    /// so the one that is last afterwards gets its length too.
    private func moveParts(of modules: [Int], downTo position: Int, slot: Int, area: PatchArea) {
        for (id, nextID) in zip(modules, modules.dropFirst()).dropFirst(max(0, position)) {
            guard let next = chainModule(nextID, slot: slot, area: area), let loopIndex = SequencerLayout(typeID: next.typeID)?.loopIndex else { return }
            for (variation, values) in next.parameterVariations.enumerated() {
                for (index, value) in values.enumerated() where index != loopIndex {
                    slots[slot].setParameter(moduleID: id, paramIndex: index, value: value, in: area, variation: variation)
                }
            }
        }
    }

    /// The accent lane that is as long as its sequencer and stays so.
    private func touchLane(slot: Int, area: PatchArea, sequencerID: Int, parts: Int) -> Int? {
        sequencerTouch(slot: slot, area: area, sequencerID: sequencerID)?.lane
            .map { sequencerParts(slot: slot, area: area, sequencerID: $0) }.flatMap { $0.count == parts ? $0[0] : nil }
    }

    // MARK: - Loop and length

    /// Whether the pattern starts again after its last step.
    func sequencerPatternLoops(slot: Int, area: PatchArea, sequencerID: Int) -> Bool {
        if let chain = sequencerChain(slot: slot, area: area, containing: sequencerID) { return chain.loops }
        return slots.indices.contains(slot) && chainModule(sequencerID, slot: slot, area: area).map(loopButton) == true
    }

    /// Loop of a chain is the cable from Link of its last module to Loop of the first.
    func setSequencerChainLooping(_ on: Bool, slot: Int, area: PatchArea, sequencerID: Int) {
        guard slot == selectedSlot, let chain = sequencerChain(slot: slot, area: area, containing: sequencerID), chain.loops != on,
              let module = chainModule(chain.first, slot: slot, area: area),
              let jacks = SequencerChain.Jacks(typeID: module.typeID) else { return }
        undoManager.beginUndoGrouping()
        defer {
            undoManager.setActionName(on ? "Loop Pattern" : "Play Pattern Once")
            undoManager.endUndoGrouping()
        }
        disconnect(chain.first, input: jacks.loop, slot: slot, area: area)
        if on {
            connect(Source(module: chain.last, output: jacks.link, color: .yellow), to: chain.first, input: jacks.loop,
                    slot: slot, area: area)
        }
    }

    // MARK: - Fix cables

    /// Chains of an area whose cables do not make one pattern.
    func faultySequencerChains(slot: Int, area: PatchArea) -> [SequencerChain] {
        guard slots.indices.contains(slot) else { return [] }
        return SequencerChain.chains(in: slots[slot], area: area).filter { !$0.isSound }
    }

    /// Recables the modules of `chain` as one pattern, in the order their Link cables already give. Cables that are
    /// right stay as they are, colour included. At the end the clock restarts the pattern: Active is already high when
    /// its cable reaches Rst and Park, so without a new pulse modules that ran side by side would go on that way.
    func fixSequencerChain(_ chain: SequencerChain, slot: Int, area: PatchArea) {
        guard slot == selectedSlot, !chain.isSound, chain.modules.count > 1,
              let first = chainModule(chain.first, slot: slot, area: area), let jacks = SequencerChain.Jacks(typeID: first.typeID),
              let loopIndex = SequencerLayout(typeID: first.typeID)?.loopIndex else { return }
        asOneStructureChange("Fix Sequencer Cables", slot: slot, area: area, pattern: chain.first) {
            recable(chain, first: first, jacks: jacks, loopIndex: loopIndex, slot: slot, area: area)
        }
    }

    private func recable(_ chain: SequencerChain, first: G2Module, jacks: SequencerChain.Jacks, loopIndex: Int, slot: Int, area: PatchArea) {
        let ids = chain.modules
        let links = Set(ids)
        func outside(_ id: Int, _ input: Int) -> Source? {
            feeder(of: id, input: input, slot: slot, area: area).flatMap { source in
                links.contains(source.module) && source.output == jacks.link ? nil : source
            }
        }
        func link(of id: Int) -> Source {
            Source(module: id, output: jacks.link, color: .yellow)
        }
        let loops = chain.loops || ids.compactMap { chainModule($0, slot: slot, area: area) }.contains(where: loopButton)
        let clock = ids.lazy.compactMap { outside($0, jacks.clock) }.first
        let restart = outside(chain.first, jacks.reset) ?? ids.lazy.compactMap { outside($0, jacks.park) }.first
        for (position, id) in ids.enumerated() {
            let isFirst = position == 0
            writeEverywhere(slot: slot, area: area, moduleID: id, values: [loopIndex: 0])
            feed(clock, to: id, input: jacks.clock, slot: slot, area: area)
            feed(isFirst ? restart : link(of: ids[position - 1]), to: id, input: jacks.reset, slot: slot, area: area)
            feed(isFirst && loops ? link(of: chain.last) : nil, to: id, input: jacks.loop, slot: slot, area: area)
            feed(isFirst ? nil : restart, to: id, input: jacks.park, slot: slot, area: area)
        }
        for (previous, id) in zip(ids, ids.dropFirst()) {
            for row in jacks.rows {
                let source = Source(module: previous, output: row.output, color: rowColor(typeID: first.typeID, output: row.output))
                if feeder(of: id, input: row.input, slot: slot, area: area) == source { continue }
                // What a module before the last drove would hear only its own part.
                moveOutputs(from: previous, to: chain.last, slot: slot, area: area, only: row.output)
                feed(source, to: id, input: row.input, slot: slot, area: area)
            }
        }
        // Not only without a restart: a Sync that comes every bar would never let the later parts play (#260).
        updateRestart(of: ids, slot: slot, area: area)
    }
}

// MARK: - Cables

extension PatchState {
    struct Source: Equatable {
        let module: Int
        let output: Int
        let color: CableColor

        static func == (lhs: Source, rhs: Source) -> Bool {
            lhs.module == rhs.module && lhs.output == rhs.output
        }
    }

    func chainModule(_ id: Int, slot: Int, area: PatchArea) -> G2Module? {
        guard slots.indices.contains(slot) else { return nil }
        return slots[slot].modules(in: area).first { $0.id == id }
    }

    func loopButton(of module: G2Module) -> Bool {
        guard let index = SequencerLayout(typeID: module.typeID)?.loopIndex, module.parameters.indices.contains(index) else { return false }
        return module.parameters[index] != 0
    }

    /// The output that feeds an input, through other inputs too.
    func feeder(of id: Int, input: Int, slot: Int, area: PatchArea) -> Source? {
        guard let edge = G2SignalGraph(patch: slots[slot], area: area).edges.first(where: { $0.toModule == id && $0.toInput == input })
        else { return nil }
        let color = slots[slot].cables(in: area).first {
            $0.fromModule == edge.fromModule && $0.fromConnector == edge.fromOutput && $0.sourceIsOutput
        }?.color ?? .yellow
        return Source(module: edge.fromModule, output: edge.fromOutput, color: color)
    }

    func connect(_ source: Source, to id: Int, input: Int, slot: Int, area: PatchArea) {
        addCable(G2Cable(fromModule: source.module, fromConnector: source.output, toModule: id, toConnector: input,
                         color: source.color, area: area), slot: slot)
    }

    /// Takes the signal from an input. Inputs that got it through this one keep it, straight from its output.
    func disconnect(_ id: Int, input: Int, slot: Int, area: PatchArea) {
        let source = feeder(of: id, input: input, slot: slot, area: area)
        for cable in slots[slot].cables(in: area) {
            let isTo = cable.toModule == id && cable.toConnector == input
            let isFrom = !cable.sourceIsOutput && cable.fromModule == id && cable.fromConnector == input
            guard isTo || isFrom else { continue }
            removeCable(cable)
            // An input-to-input cable is stored from the taking input to the feeding one.
            if isTo, !cable.sourceIsOutput, let source {
                connect(source, to: cable.fromModule, input: cable.fromConnector, slot: slot, area: area)
            }
        }
    }

    /// Makes `source` the one that feeds an input (`nil` = nothing). An input that already gets it is left alone.
    func feed(_ source: Source?, to id: Int, input: Int, slot: Int, area: PatchArea) {
        if let source, feeder(of: id, input: input, slot: slot, area: area) == source { return }
        disconnect(id, input: input, slot: slot, area: area)
        if let source { connect(source, to: id, input: input, slot: slot, area: area) }
    }

    /// Asks the device to start the clock again when its Active or Sync output restarts a pattern and it is switched on.
    /// Sync comes again by itself, but that can take 32 beats, and until then a chain that lost or got a module plays
    /// beside the other sequencers. A key or anything else restarts it when it likes.
    func restartRunningClock(of first: Int, slot: Int, area: PatchArea) {
        guard let module = chainModule(first, slot: slot, area: area), let jacks = SequencerChain.Jacks(typeID: module.typeID),
              let restart = feeder(of: first, input: jacks.reset, slot: slot, area: area),
              let clock = chainModule(restart.module, slot: slot, area: area), clock.typeID == ClockGenSettings.typeID,
              let output = ModuleDatabase.module(id: clock.typeID)?.outputs[restart.output].name, ["ClkActive", "Sync"].contains(output),
              clock.parameters[ClockGenSettings.active] != 0 else { return }
        // Without Park the later modules may have started together with the first one, and then stay together for good.
        // The G2 gets the missing cables just for the restart; the patch stays as the user made it.
        var parked = slots[slot]
        for id in sequencerParts(slot: slot, area: area, sequencerID: first).dropFirst()
            where feeder(of: id, input: jacks.park, slot: slot, area: area) == nil
        {
            parked.add(cable: G2Cable(fromModule: restart.module, fromConnector: restart.output, toModule: id, toConnector: jacks.park,
                                      color: .yellow, area: area))
        }
        let needsPark = parked != slots[slot]
        if needsPark { onLiveStructureChange?(slot, parked) }
        onClockRestart?(slot, area, clock.id, slots[slot].activeVariation)
        if needsPark { onLiveStructureChange?(slot, slots[slot]) }
    }

    /// Brings the restart of a pattern in line with its parts: the pulse that starts the first module parks the others.
    /// A chain without a restart gets the clock's Active output, so Run starts it at step 1. `movedFrom` is the clock
    /// the chain listened to before.
    func updateRestart(of parts: [Int], slot: Int, area: PatchArea, movedFrom oldClock: Int? = nil) {
        guard let first = chainModule(parts[0], slot: slot, area: area), let jacks = SequencerChain.Jacks(typeID: first.typeID),
              let clock = ModuleDatabase.module(id: Self.clockGeneratorTypeID),
              let sync = clock.outputs.firstIndex(where: { $0.name == "Sync" }),
              let active = clock.outputs.firstIndex(where: { $0.name == "ClkActive" }) else { return }
        let clockID = sequencerClock(slot: slot, area: area, sequencerID: parts[0])?.clockID
        var restart = feeder(of: parts[0], input: jacks.reset, slot: slot, area: area)
        if let clockID, let current = restart, current.module == clockID, current.output == sync,
           patternBeats(slot: slot, area: area, parts: parts) != nil
        {
            if beatSyncRaw(slot: slot, area: area, parts: parts) != nil {
                writeBeatSync(slot: slot, area: area, clockID: clockID, parts: parts)
            } else if parts.count > 1 {
                // No Sync length ends with this pattern: restart it with Run only.
                restart = nil
            }
        }
        if parts.count > 1, let oldClock, restart?.module == oldClock, clockID != nil, oldClock != clockID { restart = nil }
        if parts.count > 1, restart == nil, let clockID { restart = Source(module: clockID, output: active, color: .yellow) }
        if restart != feeder(of: parts[0], input: jacks.reset, slot: slot, area: area) {
            disconnect(parts[0], input: jacks.reset, slot: slot, area: area)
            if let restart { connect(restart, to: parts[0], input: jacks.reset, slot: slot, area: area) }
        }
        for id in parts.dropFirst() where feeder(of: id, input: jacks.park, slot: slot, area: area) != restart {
            disconnect(id, input: jacks.park, slot: slot, area: area)
            if let restart { connect(restart, to: id, input: jacks.park, slot: slot, area: area) }
        }
    }

    /// Cables that leave the outputs of one module now leave the same outputs of another.
    /// Those that would end in the new module itself are dropped.
    func moveOutputs(from oldID: Int, to newID: Int, slot: Int, area: PatchArea, only output: Int? = nil) {
        for cable in slots[slot].cables(in: area)
            where cable.sourceIsOutput && cable.fromModule == oldID && output.map({ $0 == cable.fromConnector }) ?? true
        {
            removeCable(cable)
            guard cable.toModule != newID else { continue }
            var moved = cable
            moved.fromModule = newID
            addCable(moved, slot: slot)
        }
    }

    private func recordInputs(typeID: Int) -> [Int] {
        ModuleDatabase.module(id: typeID)?.inputs.indices.filter {
            ["RecVal", "RecEnable"].contains(ModuleDatabase.module(id: typeID)?.inputs[$0].name)
        } ?? []
    }

    private func rowColor(typeID: Int, output: Int) -> CableColor {
        ModuleDatabase.module(id: typeID)?.outputs[output].name.hasPrefix("Trig") == true ? .yellow : .blue
    }

    private func write(_ parameters: [Int], to id: Int, variation: Int, slot: Int, area: PatchArea) {
        for (index, value) in parameters.enumerated() {
            slots[slot].setParameter(moduleID: id, paramIndex: index, value: value, in: area, variation: variation)
            if !changesStructureAtOnce { onLiveParameterChange?(slot, area, id, index, value, variation) }
        }
    }

    /// The first free place under a module, or at its height in a column to the right.
    func freePlace(below module: G2Module, for newTypeID: Int? = nil, slot: Int, area: PatchArea) -> (column: Int, row: Int) {
        func height(_ typeID: Int) -> Int {
            ModuleDatabase.module(id: typeID)?.height ?? 2
        }
        let own = height(newTypeID ?? module.typeID)
        let others = slots[slot].modules(in: area)
        func isFree(_ column: Int, _ row: Int) -> Bool {
            !others.contains { $0.column == column && $0.row < row + own && row < $0.row + height($0.typeID) }
        }
        let below = module.row + height(module.typeID)
        if isFree(module.column, below) { return (module.column, below) }
        let last = others.map(\.column).max() ?? module.column
        let columns = Array(module.column + 1 ..< max(last, module.column) + 2)
        if let column = columns.first(where: { isFree($0, module.row) }) { return (column, module.row) }
        return (last + 1, module.row)
    }
}
