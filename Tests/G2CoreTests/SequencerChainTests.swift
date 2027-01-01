import G2Core
@testable import G2EditorCore
import XCTest

/// Sequencers in series: reading a chain from its cables, +16 / −16 steps, the loop and restart of the whole pattern.
@MainActor
final class SequencerChainTests: XCTestCase {
    private let steps = SequencerLayout.steps

    /// ClkGen → SeqNote (loop) → oscillator and envelope.
    private func makeState(restart: Bool = true) throws -> (PatchState, seq: Int, clock: Int, osc: Int, env: Int) {
        let state = PatchState()
        state.undoManager.groupsByEvent = false
        state.undoManager.beginUndoGrouping()
        let osc = try XCTUnwrap(state.addModule(typeID: 7, area: .voice))
        let env = try XCTUnwrap(state.addModule(typeID: 20, area: .voice))
        let clock = try XCTUnwrap(state.addModule(typeID: 68, area: .voice))
        let seq = try XCTUnwrap(state.addModule(typeID: 121, area: .voice))
        cable(state, clock, "1/16", seq, "Clk")
        if restart { cable(state, clock, "Sync", seq, "Rst") }
        cable(state, seq, "Note", osc, 0)
        cable(state, seq, "Trig", env, 0)
        for variation in 0 ..< G2Patch.initVariation {
            for step in 0 ..< steps {
                state.slots[0].setParameter(moduleID: seq, paramIndex: step, value: 40 + step + variation, in: .voice, variation: variation)
            }
        }
        state.undoManager.endUndoGrouping()
        state.undoManager.removeAllActions()
        return (state, seq, clock, osc, env)
    }

    private func cable(_ state: PatchState, _ from: Int, _ output: String, _ to: Int, _ input: String) {
        cable(state, from, output, to, index(state, to, input, input: true))
    }

    private func cable(_ state: PatchState, _ from: Int, _ output: String, _ to: Int, _ input: Int) {
        state.addCable(G2Cable(fromModule: from, fromConnector: index(state, from, output, input: false),
                               toModule: to, toConnector: input, color: .yellow, area: .voice))
    }

    private func index(_ state: PatchState, _ id: Int, _ name: String, input: Bool) -> Int {
        let type = state.patch.voiceModules.first { $0.id == id }!.typeID
        let def = ModuleDatabase.module(id: type)!
        return (input ? def.inputs : def.outputs).firstIndex { $0.name == name }!
    }

    private func isFed(_ state: PatchState, _ id: Int, _ input: String, by source: Int, _ output: String) -> Bool {
        state.feeder(of: id, input: index(state, id, input, input: true), slot: 0, area: .voice)
            .map { $0.module == source && $0.output == index(state, source, output, input: false) } ?? false
    }

    private func module(_ state: PatchState, _ id: Int) throws -> G2Module {
        try XCTUnwrap(state.patch.voiceModules.first { $0.id == id })
    }

    func testAddingAPartMakesOneSoundChain() throws {
        let (state, seq, clock, osc, env) = try makeState()
        let before = state.patch
        let second = try XCTUnwrap(state.addSequencerPart(slot: 0, area: .voice, sequencerID: seq))
        let chain = try XCTUnwrap(state.sequencerChain(slot: 0, area: .voice, containing: seq))
        XCTAssertEqual(chain, SequencerChain(modules: [seq, second], loops: true))
        XCTAssertEqual(state.sequencerPatternLength(slot: 0, area: .voice, parts: chain.modules), 32)

        XCTAssertTrue(isFed(state, second, "Clk", by: clock, "1/16"))
        XCTAssertTrue(isFed(state, second, "Rst", by: seq, "Link"))
        XCTAssertTrue(isFed(state, seq, "Loop", by: second, "Link"))
        XCTAssertTrue(isFed(state, second, "Note", by: seq, "Note"))
        XCTAssertTrue(isFed(state, second, "Trig", by: seq, "Trig"))
        XCTAssertTrue(isFed(state, second, "Park", by: clock, "Sync"))
        // The patch listens to the last module only.
        let cables = state.patch.voiceCables
        XCTAssertTrue(cables.contains { $0.fromModule == second && $0.toModule == osc })
        XCTAssertTrue(cables.contains { $0.fromModule == second && $0.toModule == env })
        XCTAssertFalse(cables.contains { $0.fromModule == seq && [osc, env].contains($0.toModule) })
        // Same steps in every variation, both modules in 1-Cycle, Sync every 8 beats.
        let copy = try module(state, second), source = try module(state, seq)
        for variation in 0 ..< G2Patch.initVariation {
            XCTAssertEqual(copy.parameterVariations[variation], source.parameterVariations[variation])
            XCTAssertEqual(copy.parameterVariations[variation][32], 0)
            XCTAssertEqual(copy.parameterVariations[variation][0], 40 + variation)
        }
        XCTAssertEqual(try module(state, clock).parameters[3], 3)

        state.undoManager.undo()
        XCTAssertEqual(state.patch.voiceModules, before.voiceModules)
        XCTAssertEqual(Set(state.patch.voiceCables.map(key)), Set(before.voiceCables.map(key)))
    }

    private func key(_ cable: G2Cable) -> [Int] {
        [cable.fromModule, cable.fromConnector, cable.toModule, cable.toConnector, cable.sourceIsOutput ? 1 : 0]
    }

    func testRemovingThePartGivesTheOldPatchBack() throws {
        let (state, seq, _, _, _) = try makeState()
        let before = state.patch
        _ = try XCTUnwrap(state.addSequencerPart(slot: 0, area: .voice, sequencerID: seq))
        XCTAssertEqual(state.removeSequencerPart(slot: 0, area: .voice, sequencerID: seq), seq)
        XCTAssertEqual(Set(state.patch.voiceCables.map(key)), Set(before.voiceCables.map(key)))
        XCTAssertEqual(state.patch.voiceModules, before.voiceModules)
        XCTAssertNil(state.sequencerChain(slot: 0, area: .voice, containing: seq))
    }

    /// Steps 1–16, 17–32 or 33–40 go: the others stay in order, in every variation, and only the last part is short.
    func testRemovingAnyPartMovesTheLaterOnesUp() throws {
        for position in 0 ..< 3 {
            let (state, seq, _, _, _) = try makeState()
            _ = try XCTUnwrap(state.addSequencerPart(slot: 0, area: .voice, sequencerID: seq))
            _ = try XCTUnwrap(state.addSequencerPart(slot: 0, area: .voice, sequencerID: seq))
            let parts = state.sequencerParts(slot: 0, area: .voice, sequencerID: seq)
            let length = try XCTUnwrap(SequencerLayout(typeID: 121)?.lengthIndex)
            for (part, id) in parts.enumerated() {
                for variation in 0 ..< G2Patch.initVariation {
                    state.slots[0].setParameter(moduleID: id, paramIndex: 0, value: 10 * part + variation, in: .voice, variation: variation)
                }
            }
            state.writeEverywhere(slot: 0, area: .voice, moduleID: parts[2], values: [length: 7])
            let before = state.patch
            XCTAssertEqual(state.removeSequencerPart(slot: 0, area: .voice, sequencerID: seq, at: position), parts[1])
            let rest = state.sequencerParts(slot: 0, area: .voice, sequencerID: seq)
            XCTAssertEqual(rest, [parts[0], parts[1]])
            for (part, old) in [0, 1, 2].filter({ $0 != position }).enumerated() {
                let values = try module(state, rest[part]).parameterVariations
                XCTAssertEqual((0 ..< G2Patch.initVariation).map { values[$0][0] }, (0 ..< G2Patch.initVariation).map { 10 * old + $0 })
            }
            XCTAssertEqual(state.sequencerPatternLength(slot: 0, area: .voice, parts: rest), position == 2 ? 32 : 24)
            XCTAssertTrue(state.sequencerPatternLoops(slot: 0, area: .voice, sequencerID: seq))
            state.undoManager.undo()
            XCTAssertEqual(state.patch.voiceModules, before.voiceModules)
            XCTAssertEqual(Set(state.patch.voiceCables.map(key)), Set(before.voiceCables.map(key)))
        }
    }

    func testRemovingKeepsInputsThatTookTheClockThroughTheLastPart() throws {
        let (state, seq, clock, _, _) = try makeState()
        let second = try XCTUnwrap(state.addSequencerPart(slot: 0, area: .voice, sequencerID: seq))
        state.undoManager.beginUndoGrouping()
        let other = try XCTUnwrap(state.addModule(typeID: 146, area: .voice))
        state.addCable(G2Cable(fromModule: other, fromConnector: 0, toModule: second, toConnector: 0,
                               color: .yellow, area: .voice, sourceIsOutput: false))
        state.undoManager.endUndoGrouping()
        XCTAssertTrue(isFed(state, other, "Clk", by: clock, "1/16"))
        state.removeSequencerPart(slot: 0, area: .voice, sequencerID: seq)
        XCTAssertTrue(isFed(state, other, "Clk", by: clock, "1/16"))
    }

    func testThreePartsRestartWithRunBecauseSyncHasNoTwelveBeats() throws {
        let (state, seq, clock, _, _) = try makeState()
        let second = try XCTUnwrap(state.addSequencerPart(slot: 0, area: .voice, sequencerID: seq))
        XCTAssertTrue(state.sequencerRestartFits(slot: 0, area: .voice, sequencerID: seq))
        let third = try XCTUnwrap(state.addSequencerPart(slot: 0, area: .voice, sequencerID: seq))
        XCTAssertEqual(state.sequencerParts(slot: 0, area: .voice, sequencerID: second), [seq, second, third])
        XCTAssertFalse(state.sequencerRestartFits(slot: 0, area: .voice, sequencerID: third))
        XCTAssertTrue(isFed(state, seq, "Rst", by: clock, "ClkActive"))
        XCTAssertTrue(isFed(state, second, "Park", by: clock, "ClkActive"))
        XCTAssertTrue(isFed(state, seq, "Loop", by: third, "Link"))
        // Four parts: 16 beats, the restart can come back.
        _ = state.addSequencerPart(slot: 0, area: .voice, sequencerID: seq)
        XCTAssertTrue(state.sequencerRestartFits(slot: 0, area: .voice, sequencerID: seq))
        state.setSequencerRestart(true, slot: 0, sequencerID: third)
        XCTAssertTrue(isFed(state, seq, "Rst", by: clock, "Sync"))
        XCTAssertTrue(isFed(state, third, "Park", by: clock, "Sync"))
        XCTAssertEqual(try module(state, clock).parameters[3], 4)
    }

    func testAPatternThatPlaysOnceStaysThatWay() throws {
        let (state, seq, _, _, _) = try makeState(restart: false)
        state.writeEverywhere(slot: 0, area: .voice, moduleID: seq, values: [32: 0])
        let second = try XCTUnwrap(state.addSequencerPart(slot: 0, area: .voice, sequencerID: seq))
        XCTAssertFalse(state.sequencerPatternLoops(slot: 0, area: .voice, sequencerID: seq))
        state.setSequencerChainLooping(true, slot: 0, area: .voice, sequencerID: second)
        XCTAssertTrue(state.sequencerPatternLoops(slot: 0, area: .voice, sequencerID: seq))
        XCTAssertTrue(isFed(state, seq, "Loop", by: second, "Link"))
        state.setSequencerChainLooping(false, slot: 0, area: .voice, sequencerID: second)
        XCTAssertNotNil(state.sequencerChain(slot: 0, area: .voice, containing: seq))
        XCTAssertFalse(state.sequencerPatternLoops(slot: 0, area: .voice, sequencerID: seq))
    }

    func testStepLengthAndClockChangeForAllParts() throws {
        let (state, seq, clock, _, _) = try makeState()
        let second = try XCTUnwrap(state.addSequencerPart(slot: 0, area: .voice, sequencerID: seq))
        state.setSequencerStep(.eighth, slot: 0, sequencerID: second)
        XCTAssertEqual(state.sequencerClock(slot: 0, area: .voice, sequencerID: seq)?.step, .eighth)
        XCTAssertNotNil(state.sequencerChain(slot: 0, area: .voice, containing: seq))
        XCTAssertEqual(try module(state, clock).parameters[3], 4)
        state.setSequencerClock(.newOwnTempo, slot: 0, sequencerID: second)
        let info = try XCTUnwrap(state.sequencerClock(slot: 0, area: .voice, sequencerID: second))
        XCTAssertNotEqual(info.clockID, clock)
        XCTAssertEqual(state.sequencerParts(slot: 0, area: .voice, sequencerID: seq), [seq, second])
    }

    func testBadCablesAreReportedAndFixed() throws {
        let (state, seq, _, osc, _) = try makeState()
        let second = try XCTUnwrap(state.addSequencerPart(slot: 0, area: .voice, sequencerID: seq))
        let third = try XCTUnwrap(state.addSequencerPart(slot: 0, area: .voice, sequencerID: seq))
        // Link into Loop instead of Rst, the note taken from the middle, a module in Loop.
        state.undoManager.beginUndoGrouping()
        state.disconnect(third, input: index(state, third, "Rst", input: true), slot: 0, area: .voice)
        cable(state, second, "Link", third, "Loop")
        state.disconnect(third, input: index(state, third, "Note", input: true), slot: 0, area: .voice)
        state.writeEverywhere(slot: 0, area: .voice, moduleID: second, values: [32: 1])
        state.undoManager.endUndoGrouping()
        XCTAssertNil(state.sequencerChain(slot: 0, area: .voice, containing: seq))
        let faulty = try XCTUnwrap(state.faultySequencerChains(slot: 0, area: .voice).first)
        XCTAssertEqual(Set(faulty.modules), [seq, second, third])
        XCTAssertTrue(faulty.faults.isSuperset(of: [.strayStart, .brokenRow, .moduleLoops]))
        XCTAssertEqual(state.sequencerPartRefusal(slot: 0, area: .voice, sequencerID: seq), .noChain)

        state.fixSequencerChain(faulty, slot: 0, area: .voice)
        XCTAssertTrue(state.faultySequencerChains(slot: 0, area: .voice).isEmpty)
        let fixed = try XCTUnwrap(state.sequencerChain(slot: 0, area: .voice, containing: seq))
        XCTAssertTrue(fixed.loops)
        XCTAssertTrue(state.patch.voiceCables.contains { $0.fromModule == fixed.last && $0.toModule == osc })
    }

    /// +16 on a running pattern (#254): the G2 got a dozen steps in between, the new module without its values, and on
    /// ⌘Z the old one kept its Loop off. Now one change with everything in it, then the values of modules that stay.
    func testAddingAndTakingAwayAPartGoesToTheG2AsOneChange() throws {
        let (state, seq, clock, _, _) = try makeState(restart: false)
        let loop = try XCTUnwrap(SequencerLayout(typeID: 121)?.loopIndex)
        var events: [String] = []
        var sent: G2Patch?
        state.onLiveStructureChange = { _, patch in
            events.append("structure")
            sent = patch
        }
        state.onLiveParameterChange = { _, _, module, index, value, variation in
            XCTAssertEqual(index, loop)
            if variation == 0 { events.append("\(module == seq ? "first" : "other") loop \(value)") }
        }
        state.onClockRestart = { _, _, module, _ in
            XCTAssertEqual(module, clock)
            events.append("restart")
        }
        let alone = state.patch

        let second = try XCTUnwrap(state.addSequencerPart(slot: 0, area: .voice, sequencerID: seq))
        XCTAssertEqual(events, ["structure", "first loop 0", "restart"])
        let added = try XCTUnwrap(sent?.voiceModules.first { $0.id == second })
        XCTAssertEqual(added.parameters[loop], 0)
        XCTAssertEqual(added.parameters[3], 43)
        let both = state.patch

        events = []
        state.undoManager.undo()
        XCTAssertEqual(events.first, "structure")
        XCTAssertTrue(events.contains("first loop 1"))
        XCTAssertEqual(events.count(where: { $0 == "structure" }), 1)
        XCTAssertEqual(state.patch, alone)

        events = []
        state.undoManager.redo()
        XCTAssertEqual(events, ["structure", "first loop 0", "restart"])
        XCTAssertEqual(state.patch, both)

        events = []
        state.removeSequencerPart(slot: 0, area: .voice, sequencerID: seq)
        XCTAssertEqual(events, ["structure", "first loop 1", "restart"])
    }

    /// ⌘Z of +16 in a chain without Park: both modules would start together and stay together. The G2 gets the cable for
    /// the restart only; the patch comes back exactly as it was.
    func testUndoParksAModuleWithoutParkOnlyForTheRestart() throws {
        let (state, seq, _, _, _) = try makeState(restart: false)
        let second = try XCTUnwrap(state.addSequencerPart(slot: 0, area: .voice, sequencerID: seq))
        let park = index(state, second, "Park", input: true)
        state.undoManager.beginUndoGrouping()
        state.disconnect(second, input: park, slot: 0, area: .voice)
        state.undoManager.endUndoGrouping()
        let own = state.patch
        XCTAssertNotNil(state.addSequencerPart(slot: 0, area: .voice, sequencerID: seq))

        var events: [String] = []
        state.onLiveStructureChange = { _, patch in
            events.append(patch.voiceCables.contains { $0.toModule == second && $0.toConnector == park } ? "parked" : "own")
        }
        state.onClockRestart = { _, _, _, _ in events.append("restart") }
        state.undoManager.undo()
        XCTAssertEqual(events, ["own", "parked", "restart", "own"])
        XCTAssertEqual(state.patch, own)
    }

    /// User's patch 2026-12-24: no Park cable, yet the modules take turns, because ClkActive comes only with Run. Sync
    /// comes back and after Stop and Run in the middle leaves two playing at once.
    func testAMissingParkIsAFaultOnlyWhenTheRestartComesBack() throws {
        for sync in [false, true] {
            let (state, seq, _, _, _) = try makeState(restart: sync)
            let second = try XCTUnwrap(state.addSequencerPart(slot: 0, area: .voice, sequencerID: seq))
            state.undoManager.beginUndoGrouping()
            state.disconnect(second, input: index(state, second, "Park", input: true), slot: 0, area: .voice)
            state.undoManager.endUndoGrouping()
            XCTAssertEqual(state.faultySequencerChains(slot: 0, area: .voice).map(\.faults), sync ? [[.notParked]] : [])
            XCTAssertEqual(state.sequencerParts(slot: 0, area: .voice, sequencerID: second), sync ? [second] : [seq, second])
        }
    }

    /// Fix took every cable out, the orange Link ones came back yellow, and on a running clock both modules went on
    /// side by side (user's report 2026-12-24).
    func testFixTouchesOnlyTheWrongCablesAndRestartsTheClock() throws {
        let (state, seq, clock, _, _) = try makeState(restart: false)
        let second = try XCTUnwrap(state.addSequencerPart(slot: 0, area: .voice, sequencerID: seq))
        let park = index(state, second, "Park", input: true)
        state.undoManager.beginUndoGrouping()
        state.disconnect(second, input: park, slot: 0, area: .voice)
        state.writeEverywhere(slot: 0, area: .voice, moduleID: second, values: [32: 1])
        for index in state.slots[0].voiceCables.indices where [seq, second].contains(state.slots[0].voiceCables[index].toModule) {
            state.slots[0].voiceCables[index].color = .orange
        }
        state.undoManager.endUndoGrouping()
        let before = state.patch.voiceCables
        var events: [String] = []
        state.onLiveStructureChange = { _, _ in events.append("cables") }
        state.onClockRestart = { slot, area, module, variation in
            XCTAssertEqual([slot, Int(area.rawValue), module, variation], [0, Int(PatchArea.voice.rawValue), clock, 0])
            events.append("restart")
        }

        let faulty = try XCTUnwrap(state.faultySequencerChains(slot: 0, area: .voice).first)
        XCTAssertEqual(faulty.faults, [.moduleLoops])
        state.fixSequencerChain(faulty, slot: 0, area: .voice)
        XCTAssertNotNil(state.sequencerChain(slot: 0, area: .voice, containing: seq))
        XCTAssertTrue(isFed(state, second, "Park", by: clock, "ClkActive"))
        let after = state.patch.voiceCables
        XCTAssertEqual(after.count, before.count + 1)
        for cable in before { XCTAssertTrue(after.contains { key($0) == key(cable) && $0.color == cable.color }) }
        XCTAssertEqual(events, ["cables", "restart"])
        XCTAssertEqual(try module(state, clock).parameters[ClockGenSettings.active], 1)
    }

    /// Sync comes again by itself, but it may take bars, and until then the chain plays beside the others (#278).
    func testFixLeavesAStoppedClockAloneAndDoesNotWaitForSync() throws {
        for sync in [false, true] {
            let (state, seq, clock, _, _) = try makeState(restart: sync)
            let second = try XCTUnwrap(state.addSequencerPart(slot: 0, area: .voice, sequencerID: seq))
            state.undoManager.beginUndoGrouping()
            state.writeEverywhere(slot: 0, area: .voice, moduleID: second, values: [32: 1])
            if !sync { state.writeEverywhere(slot: 0, area: .voice, moduleID: clock, values: [ClockGenSettings.active: 0]) }
            state.undoManager.endUndoGrouping()
            var restarts: [Int] = []
            state.onClockRestart = { _, _, module, _ in restarts.append(module) }
            try state.fixSequencerChain(XCTUnwrap(state.faultySequencerChains(slot: 0, area: .voice).first), slot: 0, area: .voice)
            XCTAssertNotNil(state.sequencerChain(slot: 0, area: .voice, containing: seq))
            XCTAssertEqual(restarts, sync ? [clock] : [])
        }
    }

    /// #260: the cables were right after Fix, but the clock still restarted every bar, so steps 17–32 never played.
    func testFixSetsTheRestartToTheLengthOfThePattern() throws {
        let (state, seq, clock, _, _) = try makeState()
        let second = try XCTUnwrap(state.addSequencerPart(slot: 0, area: .voice, sequencerID: seq))
        let beatSync = try XCTUnwrap(ModuleDatabase.module(id: PatchState.clockGeneratorTypeID)?.paramNames.firstIndex(of: "BeatSync"))
        XCTAssertEqual(try module(state, clock).parameters[beatSync], 3) // 8 beats
        state.undoManager.beginUndoGrouping()
        state.writeEverywhere(slot: 0, area: .voice, moduleID: clock, values: [beatSync: 2]) // 4 beats
        state.disconnect(second, input: index(state, second, "Park", input: true), slot: 0, area: .voice)
        state.undoManager.endUndoGrouping()
        let broken = state.patch
        var sent: [Int] = []
        state.onLiveParameterChange = { _, _, module, index, value, _ in
            if module == clock, index == beatSync { sent.append(value) }
        }

        try state.fixSequencerChain(XCTUnwrap(state.faultySequencerChains(slot: 0, area: .voice).first), slot: 0, area: .voice)
        XCTAssertTrue(isFed(state, seq, "Rst", by: clock, "Sync"))
        XCTAssertTrue(isFed(state, second, "Park", by: clock, "Sync"))
        XCTAssertEqual(try module(state, clock).parameters[beatSync], 3)
        XCTAssertEqual(sent, Array(repeating: 3, count: G2Patch.initVariation))
        state.undoManager.undo()
        XCTAssertEqual(state.patch, broken)
    }

    func testLanesOfAChainFollowItsFirstModuleAndGoRound() throws {
        let (state, seq, clock, _, env) = try makeState()
        let second = try XCTUnwrap(state.addSequencerPart(slot: 0, area: .voice, sequencerID: seq))
        let accent = try XCTUnwrap(state.addAccentLane(slot: 0, area: .voice, sequencerID: second, label: "Accent"))
        XCTAssertTrue(isFed(state, accent, "Rst", by: clock, "Sync"))
        XCTAssertEqual(try module(state, accent).parameters[32], 1)
        let output = index(state, second, "Trig", input: false)
        let chance = try XCTUnwrap(state.addChanceLane(slot: 0, area: .voice, sequencerID: seq, trigOutput: output))
        XCTAssertTrue(isFed(state, chance, "Rst", by: clock, "Sync"))
        XCTAssertEqual(try module(state, chance).parameters[32], 1)
        XCTAssertFalse(state.patch.voiceCables.contains { $0.fromModule == second && $0.toModule == env })
        XCTAssertNotNil(state.sequencerChain(slot: 0, area: .voice, containing: seq))
    }

    func testTheNewPartStandsOnAFreePlace() throws {
        let (state, seq, _, _, _) = try makeState()
        for _ in 0 ..< 3 { _ = state.addSequencerPart(slot: 0, area: .voice, sequencerID: seq) }
        let modules = state.patch.voiceModules
        for (offset, one) in modules.enumerated() {
            for other in modules.dropFirst(offset + 1) where one.column == other.column {
                let height = { (module: G2Module) in ModuleDatabase.module(id: module.typeID)!.height }
                XCTAssertFalse(one.row < other.row + height(other) && other.row < one.row + height(one), "\(one.label) on \(other.label)")
            }
        }
    }

    /// Three chains of ten SeqLev with two stray cables: found, reported, not glued together.
    func testPerformanceWithStrayCables() throws {
        let path = NSHomeDirectory() + "/Developer/G2-reference/Ptches pch2 i prf2/NORDD G2 - OK/Performances/gas.prf2"
        guard let data = FileManager.default.contents(atPath: path) else { throw XCTSkip("the reference patch is not on this Mac") }
        let patch = try PatchParser.parseFile(data: data).patches[0]
        let chains = SequencerChain.chains(in: patch, area: .voice)
        XCTAssertEqual(chains.map(\.modules.count), [10, 10, 10])
        XCTAssertEqual(chains.map(\.isSound), [true, true, false])
    }
}
