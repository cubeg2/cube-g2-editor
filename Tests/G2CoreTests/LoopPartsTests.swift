// LoopPartsTests.swift
// Make a loop in a patch that lacks something for it: an accent lane, a bass, drums.

@testable import G2Core
@testable import G2EditorCore
import XCTest

@MainActor
final class LoopPartsTests: XCTestCase {
    /// ClkGen → SeqNote → oscillator and envelope → output.
    private func makeState(restart: Bool = true, destination: Int = 0) throws -> (PatchState, seq: Int, clock: Int, env: Int) {
        let state = PatchState()
        state.undoManager.groupsByEvent = false
        state.undoManager.beginUndoGrouping()
        let osc = try XCTUnwrap(state.addModule(typeID: 7, area: .voice)), env = try XCTUnwrap(state.addModule(typeID: 20, area: .voice))
        let clock = try XCTUnwrap(state.addModule(typeID: 68, area: .voice)), seq = try XCTUnwrap(state.addModule(typeID: 121, area: .voice))
        let out = try XCTUnwrap(state.addModule(typeID: 4, area: .voice))
        cable(state, clock, "1/16", seq, "Clk")
        if restart { cable(state, clock, "Sync", seq, "Rst") }
        cable(state, seq, "Note", osc, "Pitch")
        cable(state, seq, "Trig", env, "Gate")
        cable(state, osc, "Out", env, "In")
        cable(state, env, "Out", out, "InL")
        state.slots[0].setParameter(moduleID: out, paramIndex: 0, value: destination, in: .voice, variation: 0)
        for step in stride(from: 0, to: 16, by: 4) {
            state.setParameter(moduleID: seq, paramIndex: 16 + step, value: 1, area: .voice)
        }
        state.undoManager.endUndoGrouping()
        state.undoManager.removeAllActions()
        return (state, seq, clock, env)
    }

    private func cable(_ state: PatchState, _ from: Int, _ output: String, _ to: Int, _ input: String) {
        state.addCable(G2Cable(fromModule: from, fromConnector: jack(state, from, output, input: false), toModule: to,
                               toConnector: jack(state, to, input, input: true), color: .yellow, area: .voice))
    }

    private func jack(_ state: PatchState, _ id: Int, _ name: String, input: Bool) -> Int {
        let def = ModuleDatabase.module(id: state.patch.voiceModules.first { $0.id == id }!.typeID)!
        return (input ? def.inputs : def.outputs).firstIndex { $0.name == name }!
    }

    private func isFed(_ state: PatchState, _ id: Int, _ input: String, by source: Int, _ output: String) -> Bool {
        state.feeder(of: id, input: jack(state, id, input, input: true), slot: 0, area: .voice)
            .map { $0.module == source && $0.output == jack(state, source, output, input: false) } ?? false
    }

    private func module(_ state: PatchState, _ label: String) throws -> G2Module {
        try XCTUnwrap(state.patch.voiceModules.first { $0.label == label }, label)
    }

    private func touch(_ state: PatchState, _ seq: Int) throws -> SequencerTouch {
        try XCTUnwrap(state.sequencerTouch(slot: 0, area: .voice, sequencerID: seq))
    }

    // MARK: Accents

    func testAnAccentLaneIsCabledAndChangesNothingYet() throws {
        let (state, seq, clock, env) = try makeState(), before = state.patch
        XCTAssertNil(try touch(state, seq).lane)
        let lane = try XCTUnwrap(state.addTouchLane(slot: 0, area: .voice, sequencerID: seq, label: "Accent Lead"))
        XCTAssertTrue(isFed(state, env, "AM", by: lane, "Val"))
        XCTAssertTrue(isFed(state, seq, "Trig", by: lane, "Trig"))
        XCTAssertTrue(isFed(state, lane, "Clk", by: clock, "1/16"))
        XCTAssertTrue(isFed(state, lane, "Rst", by: clock, "Sync"))
        let values = try module(state, "Accent Lead").parameterVariations
        for variation in 0 ..< G2Patch.initVariation {
            XCTAssertEqual(Array(values[variation][0 ..< 32]), Array(repeating: 127, count: 16) + Array(repeating: 0, count: 16))
        }
        let touch = try touch(state, seq)
        XCTAssertEqual([touch.lane == lane, touch.setsStrength, touch.ties, touch.isDirect], [true, true, true, true])
        XCTAssertEqual(state.touchRefusal(slot: 0, area: .voice, sequencerID: seq), .noEnvelope, "only once")
        state.undoManager.undo()
        XCTAssertEqual(state.patch, before)
        XCTAssertFalse(state.undoManager.canUndo)
        state.undoManager.redo()
        XCTAssertEqual(try self.touch(state, seq), touch)
    }

    func testAnAccentLaneIsAsLongAsItsChain() throws {
        let (state, seq, _, env) = try makeState()
        state.addSequencerPart(slot: 0, area: .voice, sequencerID: seq)
        let before = state.patch
        let lane = try XCTUnwrap(state.addTouchLane(slot: 0, area: .voice, sequencerID: seq, label: "Accent Lead"))
        let parts = state.sequencerParts(slot: 0, area: .voice, sequencerID: lane)
        XCTAssertEqual(parts.count, 2)
        XCTAssertTrue(isFed(state, env, "AM", by: parts[1], "Val"))
        XCTAssertTrue(isFed(state, seq, "Trig", by: parts[1], "Trig"), "the first module of the chain takes the ties")
        XCTAssertTrue(SequencerChain.chains(in: state.patch, area: .voice).allSatisfy(\.isSound))
        XCTAssertTrue(try touch(state, seq).ties)
        state.undoManager.undo()
        XCTAssertEqual(state.patch, before)
    }

    func testWithoutAResetBothStartWithTheClock() throws {
        let (state, seq, clock, _) = try makeState(restart: false)
        let lane = try XCTUnwrap(state.addTouchLane(slot: 0, area: .voice, sequencerID: seq, label: "Accent Lead"))
        XCTAssertTrue(isFed(state, seq, "Rst", by: clock, "ClkActive"))
        XCTAssertTrue(isFed(state, lane, "Rst", by: clock, "ClkActive"))
    }

    func testARowOfBarsTheUserMadeIsNotAnAccentLane() throws {
        let (state, seq, _, env) = try makeState()
        state.undoManager.beginUndoGrouping()
        let own = try XCTUnwrap(state.addModule(typeID: PatchState.chanceLevelTypeID, area: .voice))
        cable(state, own, "Val", env, "AM")
        state.undoManager.endUndoGrouping()
        XCTAssertNil(try touch(state, seq).lane)
        XCTAssertEqual(state.touchRefusal(slot: 0, area: .voice, sequencerID: seq), .noEnvelope)
    }

    func testTiesNeedAnEnvelopeThatStaysOpen() throws {
        let (state, seq, _, env) = try makeState(), touch = try touch(state, seq)
        let sustain = try XCTUnwrap(ModuleDatabase.module(id: 20)?.paramNames.firstIndex(of: "Sustain"))
        for (level, isHeld) in [(100, true), (32, true), (10, false)] {
            state.slots[0].setParameter(moduleID: env, paramIndex: sustain, value: level, in: .voice, variation: 0)
            XCTAssertEqual(touch.sustains(in: Dictionary(uniqueKeysWithValues: state.patch.voiceModules.map { ($0.id, $0) })), isHeld)
        }
    }

    func testTiesFollowTheStepsOfTheirSequencer() throws {
        let (state, seq, _, _) = try makeState()
        let lane = try XCTUnwrap(state.addTouchLane(slot: 0, area: .voice, sequencerID: seq, label: "Accent Lead"))
        for step in [0, 1, 4, 5, 8] {
            state.slots[0].setParameter(moduleID: lane, paramIndex: 16 + step, value: 1, in: .voice, variation: 0)
        }
        var gates = (0 ..< 16).map { $0 % 4 == 0 }
        func following(_ gates: [Bool], played: Int = 16) -> [Int: [Int: Int]] {
            state.touchFollowing(slot: 0, area: .voice, sequencerID: seq, gates: gates, played: played)
        }
        XCTAssertEqual(following(gates), [:])
        gates[4] = false
        XCTAssertEqual(following(gates), [lane: [20: 0, 21: 0]], "the note they held is gone")
        let length = try XCTUnwrap(SequencerLayout(typeID: PatchState.chanceLevelTypeID)?.lengthIndex)
        XCTAssertEqual(following(Array(gates.prefix(12)))[lane]?[length], 11, "as long as the sequencer")
    }

    // MARK: Bass and drums

    func testBassIsSilentUntilALoopFillsIt() throws {
        let (state, seq, clock, _) = try makeState(), before = state.patch
        let bass = try XCTUnwrap(state.addLoopBass(slot: 0, area: .voice, following: seq))
        XCTAssertEqual(try module(state, "Bass").id, bass)
        XCTAssertTrue(isFed(state, bass, "Clk", by: clock, "1/16"))
        XCTAssertTrue(isFed(state, bass, "Rst", by: clock, "Sync"))
        for values in try module(state, "Bass").parameterVariations.prefix(G2Patch.initVariation) {
            XCTAssertEqual(Array(values[16 ..< 32]), Array(repeating: 0, count: 16))
        }
        // The rest of the patch is as it was.
        for old in before.voiceModules {
            XCTAssertEqual(state.patch.voiceModules.first { $0.id == old.id }?.parameterVariations, old.parameterVariations)
        }
        XCTAssertNil(state.touchRefusal(slot: 0, area: .voice, sequencerID: bass), "accents fit it")
        XCTAssertTrue(try touch(state, bass).sustains(in: Dictionary(uniqueKeysWithValues: state.patch.voiceModules.map { ($0.id, $0) })))
        state.undoManager.undo()
        XCTAssertEqual(state.patch, before)
        XCTAssertFalse(state.undoManager.canUndo)
    }

    /// Some patches restart everything from Link of one sequencer. A new one on it would look like a chain cabled wrong.
    func testARestartFromAnotherSequencerMakesNoChain() throws {
        let (state, seq, clock, _) = try makeState(restart: false)
        state.undoManager.beginUndoGrouping()
        let drums = try XCTUnwrap(state.addModule(typeID: PatchState.drumSequencerTypeID, area: .voice))
        cable(state, clock, "1/16", drums, "Clk")
        cable(state, seq, "Link", drums, "Rst")
        state.undoManager.endUndoGrouping()
        let bass = try XCTUnwrap(state.addLoopBass(slot: 0, area: .voice, following: drums))
        XCTAssertEqual(state.faultySequencerChains(slot: 0, area: .voice), [])
        XCTAssertTrue(isFed(state, bass, "Clk", by: clock, "1/16"))
        XCTAssertTrue(isFed(state, bass, "Rst", by: clock, "ClkActive"))
    }

    func testBassCanHaveThirtyTwoSteps() throws {
        let (state, seq, _, _) = try makeState()
        state.addSequencerPart(slot: 0, area: .voice, sequencerID: seq)
        let bass = try XCTUnwrap(state.addLoopBass(slot: 0, area: .voice, following: seq, parts: 2))
        XCTAssertEqual(state.sequencerParts(slot: 0, area: .voice, sequencerID: bass).count, 2)
        XCTAssertTrue(SequencerChain.chains(in: state.patch, area: .voice).allSatisfy(\.isSound))
        XCTAssertTrue(state.sequencerPatternLoops(slot: 0, area: .voice, sequencerID: bass))
    }

    func testChordsFollowTheRowAboveTheSteps() throws {
        let (state, seq, clock, _) = try makeState(), before = state.patch
        let lines = SequenceVoicing.lines(for: [0, 5, 2, 6, 0, 5, 2, nil], steps: 32, scale: .naturalMinor, root: 9)
        let voices = try XCTUnwrap(state.addLoopChords(slot: 0, area: .voice, following: seq, parts: 2, lines: [lines, nil, lines]))
        XCTAssertEqual(voices.count, 3)
        for (voice, id) in voices.enumerated() {
            let first = try module(state, "Chord \(voice + 1)"), oscillator = try module(state, "Chord Osc \(voice + 1)")
            XCTAssertEqual(first.id, id)
            XCTAssertTrue(isFed(state, id, "Clk", by: clock, "1/16"))
            XCTAssertTrue(isFed(state, id, "Rst", by: clock, "Sync"))
            let parts = state.sequencerParts(slot: 0, area: .voice, sequencerID: id)
            XCTAssertEqual(parts.count, 2)
            // The notes of a chain come out of its last module.
            XCTAssertTrue(isFed(state, oscillator.id, "Pitch", by: parts[1], "Note"))
            if voice == 0 { XCTAssertTrue(try isFed(state, module(state, "Chord Env").id, "Gate", by: parts[1], "Trig")) }
            for (part, module) in parts.enumerated() {
                let values = try XCTUnwrap(state.patch.voiceModules.first { $0.id == module }).parameterVariations
                XCTAssertEqual(Array(values[0][0 ..< 16]), Array(lines.notes[voice][part * 16 ..< part * 16 + 16]))
                XCTAssertEqual(Array(values[0][16 ..< 32]), lines.gates[part * 16 ..< part * 16 + 16].map { $0 ? 1 : 0 })
                XCTAssertEqual(Array(values[1][16 ..< 32]), Array(repeating: 0, count: 16), "no chords there: silent")
                XCTAssertEqual(values[2], values[0])
            }
        }
        // The rhythms of the chords set these by name later on.
        let envelope = try module(state, SequenceVoicing.Sound.envelopeLabel), names = ModuleDatabase.module(id: envelope.typeID)?.paramNames ?? []
        for sound in SequenceVoicing.Sound.all {
            XCTAssertTrue(sound.envelope.keys.allSatisfy(names.contains))
        }
        for (name, value) in SequenceVoicing.Sound.held.envelope {
            XCTAssertEqual(try envelope.parameters[XCTUnwrap(names.firstIndex(of: name))], value, name)
        }
        state.undoManager.undo()
        XCTAssertEqual(state.patch, before)
        XCTAssertFalse(state.undoManager.canUndo)
    }

    func testOnlyTheMissingDrumsAreAdded() throws {
        for roles in [SequenceLoopRole.drums, [.snare, .hat], [.kick], [.hat]] {
            let (state, seq, clock, _) = try makeState(), before = state.patch
            let first = try XCTUnwrap(state.addLoopDrums(slot: 0, area: .voice, following: seq, roles: roles))
            XCTAssertTrue(isFed(state, first, "Clk", by: clock, "1/16"))
            for role in SequenceLoopRole.drums {
                XCTAssertEqual(state.patch.voiceModules.contains { $0.label == role.rawValue }, roles.contains(role), "\(roles) \(role)")
            }
            XCTAssertEqual(state.patch.voiceModules.filter { $0.typeID == PatchState.drumSequencerTypeID }.count, (roles.count + 1) / 2)
            let mixer = try module(state, "Drum Mix").id, out = try module(state, "Drum Out").id
            for input in roles.indices {
                XCTAssertNotNil(state.feeder(of: mixer, input: input, slot: 0, area: .voice))
            }
            XCTAssertTrue(isFed(state, out, "InR", by: mixer, "Out"))
            state.undoManager.undo()
            XCTAssertEqual(state.patch, before)
        }
    }

    func testPartsPlayWhereThePatchPlays() throws {
        for destination in [0, 1, 2] {
            let (state, seq, _, _) = try makeState(destination: destination)
            state.addLoopBass(slot: 0, area: .voice, following: seq)
            XCTAssertEqual(try module(state, "Bass Out").parameters[0], destination == 1 ? 1 : 0)
        }
    }

    func testAFullPatchIsLeftAlone() throws {
        let (state, seq, _, _) = try makeState()
        state.undoManager.beginUndoGrouping()
        while state.loopBassRefusal(slot: 0, area: .voice, following: seq) == nil {
            XCTAssertNotNil(state.addModule(typeID: 7, area: .voice))
        }
        state.undoManager.endUndoGrouping()
        let before = state.patch
        XCTAssertEqual(state.loopBassRefusal(slot: 0, area: .voice, following: seq), .tooHeavy)
        XCTAssertNil(state.addLoopBass(slot: 0, area: .voice, following: seq))
        XCTAssertEqual(state.patch, before)
    }

    /// An idea tried in the same click as the modules it plays on: Back takes away the idea, the modules stay.
    func testBackLeavesTheModulesAddedInTheSameClick() throws {
        let (state, seq, _, _) = try makeState(), before = state.patch
        state.undoManager.groupsByEvent = true
        let bass = try XCTUnwrap(state.addLoopBass(slot: 0, area: .voice, following: seq)), added = state.patch
        state.startNewUndoStep()
        let audition = SequenceAudition()
        audition.show([.init(slot: 0, area: .voice, moduleID: bass): [16: 1]], in: state)
        XCTAssertNotEqual(state.patch, added)
        audition.back(in: state)
        XCTAssertEqual(state.patch, added)
        state.undoManager.undo()
        XCTAssertEqual(state.patch, before)
    }

    /// Each part alone would fit, but not all of them.
    func testSeveralPartsAreWeighedTogether() throws {
        let (state, seq, _, _) = try makeState()
        let bass = try XCTUnwrap(state.addLoopBass(slot: 0, area: .voice, following: seq))
        XCTAssertNil(state.loopStepsRefusal(slot: 0, area: .voice, sequencerIDs: [seq, bass]))
        state.undoManager.beginUndoGrouping()
        // Quickly near the limit, then in small steps.
        while G2PatchLoad.estimate(area: .voice, patch: state.patch).cyclesPercent < 92 {
            XCTAssertNotNil(state.addModule(typeID: 7, area: .voice))
        }
        while state.loopStepsRefusal(slot: 0, area: .voice, sequencerIDs: [seq, bass]) == nil {
            XCTAssertNotNil(state.addModule(typeID: PatchState.chanceLevelTypeID, area: .voice))
        }
        state.undoManager.endUndoGrouping()
        XCTAssertNil(state.sequencerPartRefusal(slot: 0, area: .voice, sequencerID: seq))
    }

    // MARK: Several variations at once

    func testReplacingVariationsIsOneStepAndOneMessageEach() throws {
        let (state, seq, _, _) = try makeState(), before = state.patch
        var sent: [[Int]] = []
        state.onVariationDump = { sent.append($2) }
        var new = state.patch
        for variation in 0 ..< 8 {
            new.setParameter(moduleID: seq, paramIndex: 0, value: 50 + variation, in: .voice, variation: variation)
        }
        state.undoManager.beginUndoGrouping()
        state.replaceVariations(Array(0 ..< 8), with: new, slot: 0, actionName: "Make a Song")
        state.undoManager.endUndoGrouping()
        XCTAssertEqual(state.patch.voiceModules.first { $0.id == seq }?.parameters[0], 50)
        state.undoManager.undo()
        XCTAssertEqual(state.patch, before)
        XCTAssertEqual(sent, [Array(0 ..< 8), Array(0 ..< 8)])
    }
}
