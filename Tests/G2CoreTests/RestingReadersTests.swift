import G2Core
@testable import G2EditorCore
import Observation
import XCTest

/// Windows that show much of the patch wait for a turning knob to rest; the canvas does not
/// (`PatchState.readingAtRest`).
@MainActor
final class RestingReadersTests: XCTestCase {
    private let oscillator = 7
    private let sequencer = 121

    private func makeState() throws -> (PatchState, knob: Int, steps: Int) {
        let state = PatchState()
        let knob = try XCTUnwrap(state.addModule(typeID: oscillator, area: .voice))
        let steps = try XCTUnwrap(state.addModule(typeID: sequencer, area: .voice))
        return (state, knob, steps)
    }

    /// Whether the change woke a view that waits, and one that does not.
    private func woken(_ state: PatchState, by change: () -> Void) -> (resting: Bool, other: Bool) {
        nonisolated(unsafe) var resting = false
        nonisolated(unsafe) var other = false
        withObservationTracking { _ = PatchState.readingAtRest { state.slots.count } } onChange: { resting = true }
        withObservationTracking { _ = state.slots.count } onChange: { other = true }
        change()
        return (resting, other)
    }

    private func turn(_ state: PatchState, _ module: Int, to value: Int) {
        state.turningKnob(of: [module], slot: 0, area: .voice) {
            state.setParameter(moduleID: module, paramIndex: 0, value: value, area: .voice)
        }
    }

    func testATurningKnobWakesOnlyTheCanvas() throws {
        let (state, knob, _) = try makeState()
        let result = woken(state) { turn(state, knob, to: 11) }
        XCTAssertFalse(result.resting)
        XCTAssertTrue(result.other)
        XCTAssertEqual(PatchState.readingAtRest { state.slots[0].voiceModules[0].parameters[0] }, 11, "reads are never stale")
    }

    /// Until 2026-12-31 a turning morph rebuilt the Sequence Editor for every value: 48 frames a second instead of 60.
    func testKnobsOutsideTheModulesWaitToo() throws {
        let (state, knob, _) = try makeState()
        let volume = G2PatchSetting.patchVolume
        let dawKnob = PluginAutomation.KnobTarget(
            kind: .parameter(.voice, moduleID: knob, paramIndex: 0), module: "", parameter: "", value: 0, maxValue: 127, text: ""
        )
        let turns: [(String, () -> Void)] = [
            ("morph", { state.setMorphDial(0, value: 40) }),
            ("morph played by hand", { state.playMorphDial(0, value: 41, slot: 0) }),
            ("morph on the G2", { state.applyDeviceSetting(slot: 0, moduleID: 1, paramIndex: 0, value: 42, variation: 0) }),
            ("volume", { state.setPatchSetting(volume, value: 43) }),
            ("volume on the G2", { state.applyDeviceSetting(slot: 0, moduleID: volume.module, paramIndex: volume.param,
                                                            value: 44, variation: 0) }),
            ("a knob from a DAW", { PluginAutomation.set(dawKnob, state: state, slot: 0, value: 0.35) }),
        ]
        for (name, turn) in turns {
            let result = woken(state, by: turn)
            XCTAssertFalse(result.resting, name)
            XCTAssertTrue(result.other, name)
        }
    }

    func testAStepAndAnyOtherChangeWakeAtOnce() throws {
        let (state, knob, steps) = try makeState()
        XCTAssertTrue(woken(state) { turn(state, steps, to: 11) }.resting)
        XCTAssertTrue(woken(state) {
            state.setParameter(moduleID: knob, paramIndex: 0, value: 12, area: .voice)
        }.resting)
        XCTAssertTrue(woken(state) { state.setPatchName("Lead", slot: 0) }.resting)
    }

    func testAKnobAtRestWakesTheWaitingViewsOnce() async throws {
        let (state, knob, _) = try makeState()
        let before = state.restRevision
        for value in 20 ..< 30 { turn(state, knob, to: value) }
        XCTAssertEqual(state.restRevision, before)
        for _ in 0 ..< 100 where state.restRevision == before {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(state.restRevision, before + 1)
        try await Task.sleep(for: PatchState.knobRestTime * 2)
        XCTAssertEqual(state.restRevision, before + 1)
    }
}
