// SequenceAuditionTests.swift
// Trying ideas out in the Sequence Editor: heard at once, one ⌘Z, Back puts the old pattern back.

import G2Core
@testable import G2EditorCore
import XCTest

@MainActor
final class SequenceAuditionTests: XCTestCase {
    private let target = SequenceAudition.Target(slot: 0, area: .voice, moduleID: 1)
    private let other = SequenceAudition.Target(slot: 0, area: .voice, moduleID: 2)

    private func makeState() -> PatchState {
        var patch = G2Patch()
        patch.voiceModules = [1, 2].map { id in
            var module = G2Module(id: id, typeID: 121, area: .voice)
            module.parameters = Array(repeating: 60, count: 34)
            module.parameterVariations = Array(repeating: module.parameters, count: 9)
            return module
        }
        let state = PatchState()
        state.loadFromDevice(patches: [patch])
        state.undoManager.groupsByEvent = false
        return state
    }

    private func grouped(_ state: PatchState, _ work: () -> Void) {
        state.undoManager.beginUndoGrouping()
        work()
        state.undoManager.endUndoGrouping()
    }

    private func steps(_ state: PatchState, _ id: Int = 1) -> [Int] {
        Array(state.slots[0].modules(in: .voice).first { $0.id == id }!.parameters.prefix(4))
    }

    func testIdeasReplaceEachOtherAndBackRestoresAll() {
        let state = makeState()
        let audition = SequenceAudition()
        grouped(state) { audition.show([target: [0: 70, 1: 71]], in: state) }
        XCTAssertEqual(steps(state), [70, 71, 60, 60])
        audition.show([target: [2: 72], other: [3: 73]], in: state)
        XCTAssertEqual(steps(state), [60, 60, 72, 60], "the first idea is gone")
        XCTAssertEqual(steps(state, 2), [60, 60, 60, 73])
        let parameters = state.slots[0].modules(in: .voice)[0].parameters
        XCTAssertEqual(Array(audition.original(parameters, of: target).prefix(4)), [60, 60, 60, 60])

        audition.back(in: state)
        XCTAssertFalse(audition.isActive)
        XCTAssertEqual(steps(state), [60, 60, 60, 60])
        XCTAssertEqual(steps(state, 2), [60, 60, 60, 60])
        XCTAssertFalse(state.undoManager.canUndo, "Back leaves nothing to undo")
    }

    func testKeptIdeasAreOneUndo() {
        let state = makeState()
        let audition = SequenceAudition()
        grouped(state) { audition.show([target: [0: 70]], in: state) }
        audition.show([target: [1: 71]], in: state)
        audition.show([target: [2: 72]], in: state)
        audition.keep(in: state)
        XCTAssertFalse(audition.isActive)
        XCTAssertEqual(steps(state), [60, 60, 72, 60])
        state.undoManager.undo()
        XCTAssertEqual(steps(state), [60, 60, 60, 60])
        XCTAssertFalse(state.undoManager.canUndo)
        state.undoManager.redo()
        XCTAssertEqual(steps(state), [60, 60, 72, 60])
    }

    func testUndoDuringAnAuditionEndsIt() {
        let state = makeState()
        let audition = SequenceAudition()
        grouped(state) { audition.show([target: [0: 70]], in: state) }
        state.undoManager.undo()
        XCTAssertFalse(audition.isActive)
        XCTAssertEqual(steps(state), [60, 60, 60, 60])
    }

    /// A knob turned while an idea plays: Back takes the idea away and leaves the knob.
    /// What belongs to an idea (its chords) comes back with Redo, also when it was only being tried.
    func testRedoOfAnIdeaThatWasOnlyTriedBringsItsOwnThingsBack() {
        for usesBack in [false, true] {
            let state = makeState(), audition = SequenceAudition()
            let chords = Chords()
            grouped(state) { audition.show([target: [0: 70]], in: state) }
            audition.onUndo { state.undoManager.registerUndo(withTarget: chords) { $0.set("idea", state.undoManager) } }
            if usesBack { audition.back(in: state) } else { state.undoManager.undo() }
            XCTAssertEqual(steps(state), [60, 60, 60, 60])
            XCTAssertEqual(chords.now, "pattern")
            for _ in 0 ..< 2 {
                state.undoManager.redo()
                XCTAssertEqual(steps(state), [70, 60, 60, 60])
                XCTAssertEqual(chords.now, "idea")
                state.undoManager.undo()
                XCTAssertEqual(steps(state), [60, 60, 60, 60])
                XCTAssertEqual(chords.now, "pattern")
            }
        }
    }

    private final class Chords {
        var now = "pattern"
        func set(_ new: String, _ undoManager: UndoManager) {
            let old = now
            now = new
            undoManager.registerUndo(withTarget: self) { $0.set(old, undoManager) }
        }
    }

    func testBackLeavesAnEditMadeMeanwhile() {
        let state = makeState()
        let audition = SequenceAudition()
        grouped(state) { audition.show([target: [0: 70]], in: state) }
        grouped(state) { state.setParameter(slot: 0, moduleID: 2, paramIndex: 0, value: 99, area: .voice) }
        grouped(state) { audition.back(in: state) }
        XCTAssertEqual(steps(state), [60, 60, 60, 60])
        XCTAssertEqual(steps(state, 2)[0], 99)
    }

    func testKeepWithEditAllGoesIntoEveryVariation() {
        let state = makeState()
        let audition = SequenceAudition()
        state.toggleEditAllVariations(slot: 0)
        grouped(state) { audition.show([target: [0: 70]], in: state) }
        grouped(state) { audition.keep(in: state) }
        let module = state.slots[0].modules(in: .voice)[0]
        XCTAssertTrue((0 ..< 8).allSatisfy { module.parameterVariations[$0][0] == 70 })
    }

    func testAnotherPatchEndsTheAudition() {
        let state = makeState()
        let audition = SequenceAudition()
        grouped(state) { audition.show([target: [0: 70]], in: state) }
        XCTAssertTrue(audition.isActive)
        state.undoManager.removeAllActions()
        XCTAssertFalse(audition.isActive)
        audition.back(in: state)
        XCTAssertEqual(steps(state), [70, 60, 60, 60], "nothing is written into the new patch")
    }

    func testBackLeavesStepsChangedByOtherMeans() {
        let state = makeState()
        let audition = SequenceAudition()
        grouped(state) { audition.show([target: [0: 70, 1: 71]], in: state) }
        grouped(state) { state.setParameter(slot: 0, moduleID: 1, paramIndex: 1, value: 90, area: .voice) }
        grouped(state) { audition.back(in: state) }
        XCTAssertEqual(steps(state), [60, 90, 60, 60])
    }

    private func firstSteps(_ state: PatchState) -> [Int] {
        state.slots[0].modules(in: .voice)[0].parameterVariations.prefix(8).map { $0[0] }
    }

    /// The other variations have notes of their own; they never heard the idea.
    private func makeStateWithOwnNotes() -> PatchState {
        let state = makeState()
        for variation in 0 ..< 8 {
            state.slots[0].setParameter(moduleID: 1, paramIndex: 0, value: 50 + variation, in: .voice, variation: variation)
        }
        return state
    }

    func testBackAndUndoWithEditAllLeaveTheOtherVariations() {
        let state = makeStateWithOwnNotes(), old = firstSteps(state)
        let audition = SequenceAudition()
        state.toggleEditAllVariations(slot: 0)
        grouped(state) { audition.show([target: [0: 70]], in: state) }
        grouped(state) { audition.back(in: state) }
        XCTAssertEqual(firstSteps(state), old)

        grouped(state) { audition.show([target: [0: 70]], in: state) }
        state.undoManager.undo()
        XCTAssertEqual(firstSteps(state), old)

        grouped(state) { audition.show([target: [0: 70]], in: state) }
        grouped(state) { audition.keep(in: state) }
        XCTAssertEqual(firstSteps(state), Array(repeating: 70, count: 8))
        while state.undoManager.canUndo { state.undoManager.undo() }
        XCTAssertEqual(firstSteps(state), old)
    }

    /// The G2 changes its variation without a step of undo in between.
    func testUndoFromAnotherVariationBringsTheOldPatternBack() {
        let state = makeStateWithOwnNotes(), old = firstSteps(state)
        let audition = SequenceAudition()
        grouped(state) { audition.show([target: [0: 70]], in: state) }
        audition.keep(in: state)
        state.slots[0].setActiveVariation(3)
        state.undoManager.undo()
        XCTAssertEqual(firstSteps(state), old)
        XCTAssertEqual(state.slots[0].activeVariation, 3)
    }
}
