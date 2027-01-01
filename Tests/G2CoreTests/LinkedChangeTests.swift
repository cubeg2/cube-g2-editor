// LinkedChangeTests.swift
// One knob set in several selected modules at once (⌘ + drag, Same Value in Selected Modules).

import G2Core
@testable import G2EditorCore
import XCTest

@MainActor
final class LinkedChangeTests: XCTestCase {
    private func makeState() -> PatchState {
        func module(_ id: Int, type: Int, value: Int) -> G2Module {
            var module = G2Module(id: id, typeID: type, area: .voice)
            module.parameters = [value, 5]
            module.parameterVariations = Array(repeating: [value, 5], count: 9)
            module.modes = [0]
            return module
        }
        var patch = G2Patch()
        patch.voiceModules = [module(1, type: 7, value: 10), module(2, type: 7, value: 20),
                              module(3, type: 9, value: 30), module(4, type: 7, value: 40)]
        let state = PatchState()
        state.undoManager.groupsByEvent = false
        state.slots[0] = patch
        return state
    }

    private func values(_ state: PatchState) -> [Int] {
        state.patch.voiceModules.map { $0.parameters[0] }
    }

    private func undoStep(_ state: PatchState, _ action: () -> Void) {
        state.undoManager.beginUndoGrouping()
        action()
        state.undoManager.endUndoGrouping()
    }

    func testOnlySelectedModulesOfTheSameTypeAreLinked() {
        let patch = makeState().patch
        XCTAssertEqual(patch.linkedModules(to: 1, selected: [1, 2, 3], in: .voice), [1, 2])
        XCTAssertEqual(patch.linkedModules(to: 4, selected: [1, 2, 3], in: .voice), [4], "not selected: alone")
        XCTAssertEqual(patch.linkedModules(to: 1, selected: [], in: .voice), [1])
    }

    func testOneValueInSeveralModulesIsOneUndoStep() {
        let state = makeState()
        var sent: [Int] = []
        state.onLiveParameterChange = { _, _, moduleID, _, _, _ in sent.append(moduleID) }

        undoStep(state) { state.setParameter(moduleIDs: [1, 2], paramIndex: 0, value: 99, area: .voice) }
        XCTAssertEqual(values(state), [99, 99, 30, 40])
        XCTAssertEqual(sent, [1, 2], "the G2 hears about each module")
        state.undoManager.undo()
        XCTAssertEqual(values(state), [10, 20, 30, 40])
        XCTAssertFalse(state.undoManager.canUndo)
        state.undoManager.redo()
        XCTAssertEqual(values(state), [99, 99, 30, 40])
    }

    func testAWholeDragIsOneUndoStep() {
        let state = makeState()
        undoStep(state) {
            state.beginParameterGesture()
            for value in [11, 50, 70] {
                state.setParameter(moduleIDs: [1, 2, 4], paramIndex: 0, value: value, area: .voice)
            }
            state.endParameterGesture()
        }
        XCTAssertEqual(values(state), [70, 70, 30, 70])
        state.undoManager.undo()
        XCTAssertEqual(values(state), [10, 20, 30, 40])
        XCTAssertFalse(state.undoManager.canUndo)
    }

    func testModesAreLinkedToo() {
        let state = makeState()
        undoStep(state) { state.setMode(moduleIDs: [1, 4], modeIndex: 0, value: 2, area: .voice) }
        XCTAssertEqual(state.patch.voiceModules.map { $0.modes[0] }, [2, 0, 0, 2])
        state.undoManager.undo()
        XCTAssertEqual(state.patch.voiceModules.map { $0.modes[0] }, [0, 0, 0, 0])
    }
}
