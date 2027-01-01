import G2Core
@testable import G2EditorCore
import XCTest

/// The right-click menu of a sequencer: another name, and the whole sequencer out.
@MainActor
final class SequencerCardTests: XCTestCase {
    /// ClkGen → SeqNote → oscillator and envelope, and a second SeqNote on the same clock.
    private func makeState() throws -> (PatchState, seq: Int, other: Int, clock: Int, osc: Int, env: Int) {
        let state = PatchState()
        state.undoManager.groupsByEvent = false
        state.undoManager.beginUndoGrouping()
        let osc = try XCTUnwrap(state.addModule(typeID: 7, area: .voice)), env = try XCTUnwrap(state.addModule(typeID: 20, area: .voice))
        let clock = try XCTUnwrap(state.addModule(typeID: 68, area: .voice))
        let seq = try XCTUnwrap(state.addModule(typeID: 121, area: .voice)), other = try XCTUnwrap(state.addModule(typeID: 121, area: .voice))
        for id in [seq, other] {
            cable(state, clock, "1/16", id, "Clk")
            cable(state, clock, "Sync", id, "Rst")
        }
        cable(state, seq, "Note", osc, nil)
        cable(state, seq, "Trig", env, "Gate")
        state.undoManager.endUndoGrouping()
        state.undoManager.removeAllActions()
        return (state, seq, other, clock, osc, env)
    }

    /// `input` `nil` = the first one.
    private func cable(_ state: PatchState, _ from: Int, _ output: String, _ to: Int, _ input: String?) {
        func def(_ id: Int) -> ModuleDef {
            ModuleDatabase.module(id: state.patch.voiceModules.first { $0.id == id }!.typeID)!
        }
        state.addCable(G2Cable(fromModule: from, fromConnector: def(from).outputs.firstIndex { $0.name == output }!, toModule: to,
                               toConnector: input.map { name in def(to).inputs.firstIndex { $0.name == name }! } ?? 0, color: .yellow, area: .voice))
    }

    private func ids(_ state: PatchState) -> Set<Int> {
        Set(state.patch.voiceModules.map(\.id))
    }

    private func label(_ state: PatchState, _ id: Int) -> String? {
        state.patch.voiceModules.first { $0.id == id }?.label
    }

    func testDeleteTakesTheChainAndWhatWorksForItAlone() throws {
        let (state, seq, other, clock, osc, env) = try makeState()
        let trig = try XCTUnwrap(ModuleDatabase.module(id: 121)?.outputs.firstIndex { $0.name == "Trig" })
        XCTAssertNotNil(state.addSequencerPart(slot: 0, area: .voice, sequencerID: seq))
        XCTAssertNotNil(state.addTouchLane(slot: 0, area: .voice, sequencerID: seq, label: "Accent lane"))
        XCTAssertNotNil(state.addChanceLane(slot: 0, area: .voice, sequencerID: seq, trigOutput: trig))
        state.addKeyQuantizers(slot: 0, keeping: [0, 2, 4, 5, 7, 9, 11])
        XCTAssertGreaterThan(ids(state).count, 9)
        let full = state.patch
        let gone = state.deleteSequencer(slot: 0, area: .voice, sequencerID: seq)
        XCTAssertEqual(ids(state), [osc, env, clock, other])
        XCTAssertEqual(gone, Set(full.voiceModules.map(\.id)).subtracting(ids(state)))
        XCTAssertEqual(state.undoManager.undoActionName, "Delete Sequencer")
        state.undoManager.undo()
        XCTAssertEqual(state.patch, full)
    }

    func testDeleteLeavesTheOtherSequencerPlaying() throws {
        let (state, seq, other, clock, osc, env) = try makeState()
        state.deleteSequencer(slot: 0, area: .voice, sequencerID: other)
        XCTAssertEqual(ids(state), [osc, env, clock, seq])
        XCTAssertEqual(state.patch.voiceCables.count, 4)
    }

    /// The second sequencer and its extra steps got the clock through the inputs of the first one.
    func testDeletePassesTheClockOnToTheNextSequencer() throws {
        let (state, seq, other, clock, _, _) = try makeState()
        let jacks = try XCTUnwrap(ModuleDatabase.module(id: 121)?.inputs), clk = try XCTUnwrap(jacks.firstIndex { $0.name == "Clk" })
        state.undoManager.beginUndoGrouping()
        for cable in state.patch.voiceCables where cable.toModule == other && cable.toConnector == clk {
            state.removeCable(cable)
        }
        state.addCable(G2Cable(fromModule: other, fromConnector: clk, toModule: seq, toConnector: clk, color: .yellow, area: .voice, sourceIsOutput: false))
        state.undoManager.endUndoGrouping()
        let before = state.patch
        state.deleteSequencer(slot: 0, area: .voice, sequencerID: seq)
        XCTAssertTrue(G2SignalGraph(patch: state.patch, area: .voice).edges.contains { $0.fromModule == clock && $0.toModule == other && $0.toInput == clk })
        state.undoManager.undo()
        XCTAssertEqual(state.patch, before)
    }

    /// #278: the sequencer came back at step 1 in the middle of the others and ran beside them until the next Sync, up to
    /// 32 beats later. They start together then, and after its first 16 steps are gone too. Deleting it leaves the
    /// others alone.
    func testSequencersOnSyncStartTogetherAfterAChange() throws {
        let (state, seq, _, clock, _, _) = try makeState()
        XCTAssertNotNil(state.addSequencerPart(slot: 0, area: .voice, sequencerID: seq))
        var restarts: [Int] = []
        state.onClockRestart = { _, _, module, _ in restarts.append(module) }
        state.deleteSequencer(slot: 0, area: .voice, sequencerID: seq)
        XCTAssertEqual(restarts, [])
        state.undoManager.undo()
        XCTAssertEqual(restarts, [clock])
        state.removeSequencerPart(slot: 0, area: .voice, sequencerID: seq, at: 0)
        XCTAssertEqual(restarts, [clock, clock])
        state.undoManager.undo()
        XCTAssertEqual(restarts, [clock, clock, clock])
    }

    /// Its bars may drive a filter by hand: that goes on without the notes.
    func testDeleteKeepsAnAccentLaneCabledByHand() throws {
        for cabled in [false, true] {
            let (state, seq, _, _, osc, _) = try makeState()
            state.renameSequencer(slot: 0, area: .voice, sequencerID: seq, to: "Lead")
            let lane = try XCTUnwrap(state.addAccentLane(slot: 0, area: .voice, sequencerID: seq, label: PatchState.accentLabel(sequencerName: "Lead")))
            if cabled {
                state.undoManager.beginUndoGrouping()
                cable(state, lane, "Val", osc, nil)
                state.undoManager.endUndoGrouping()
            }
            state.deleteSequencer(slot: 0, area: .voice, sequencerID: seq)
            XCTAssertEqual(ids(state).contains(lane), cabled)
        }
    }

    func testRenameTakesTheAccentLaneAlong() throws {
        let (state, seq, _, _, _, _) = try makeState()
        state.renameSequencer(slot: 0, area: .voice, sequencerID: seq, to: "Lead")
        let lane = try XCTUnwrap(state.addAccentLane(slot: 0, area: .voice, sequencerID: seq, label: PatchState.accentLabel(sequencerName: "Lead")))
        let before = state.patch
        state.renameSequencer(slot: 0, area: .voice, sequencerID: seq, to: "Bass")
        XCTAssertEqual(label(state, seq), "Bass")
        XCTAssertEqual(label(state, lane), "Accent Bass")
        state.undoManager.undo()
        XCTAssertEqual(state.patch, before)
    }

    /// #276: with the word Accent a name of ten letters is longer than a patch keeps.
    func testTheAccentLaneOfALongNameIsFound() throws {
        let (state, seq, _, _, _, _) = try makeState()
        state.renameSequencer(slot: 0, area: .voice, sequencerID: seq, to: "Melody upstairs")
        let label = PatchState.accentLabel(sequencerName: "Melody upstairs")
        let lane = try XCTUnwrap(state.addAccentLane(slot: 0, area: .voice, sequencerID: seq, label: label))
        XCTAssertEqual(state.accentLaneID(slot: 0, area: .voice, label: label), lane)
    }

    func testTwoSequencersOfOneNameLeaveTheLaneAlone() throws {
        let (state, seq, other, _, _, _) = try makeState()
        for id in [seq, other] {
            state.renameSequencer(slot: 0, area: .voice, sequencerID: id, to: "Lead")
        }
        let lane = try XCTUnwrap(state.addAccentLane(slot: 0, area: .voice, sequencerID: seq, label: "Accent Lead"))
        state.renameSequencer(slot: 0, area: .voice, sequencerID: other, to: "Bass")
        XCTAssertEqual(label(state, lane), "Accent Lead")
    }
}
