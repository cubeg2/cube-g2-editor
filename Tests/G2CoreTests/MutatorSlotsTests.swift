// MutatorSlotsTests.swift
// Each slot has its own Patch Mutator, as each patch does in the original editor: boxes, focus,
// tree, amount axis, knobs and Quick Locks. Loading a patch empties only that slot's Mutator.

import G2Core
@testable import G2EditorCore
import XCTest

@MainActor
final class MutatorSlotsTests: XCTestCase {
    private let fixtureURL = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appendingPathComponent("Fixtures").appendingPathComponent("test_3osc.pch2")

    private func fixturePatch() throws -> G2Patch {
        try XCTUnwrap(PatchParser.parse(data: Data(contentsOf: fixtureURL)).first)
    }

    private func twoSlots() throws -> PatchState {
        let patch = try fixturePatch()
        let state = PatchState()
        state.undoManager.groupsByEvent = false
        state.slots = [patch, patch, patch, patch]
        return state
    }

    private func step(_ state: PatchState, _ action: () -> Void) {
        state.undoManager.beginUndoGrouping()
        action()
        state.undoManager.endUndoGrouping()
    }

    private var emptyStorage: [G2Individual?] {
        Array(repeating: nil, count: G2Mutator.storageCount)
    }

    private var emptyParents: [G2Individual?] {
        Array(repeating: nil, count: G2Mutator.parentBoxCount)
    }

    func testBreedingInOneSlotLeavesTheOthersEmpty() throws {
        let state = try twoSlots()
        step(state) { state.mutatorMutate() }
        step(state) { state.mutatorStore(.child(2)) }
        let parents = state.mutatorParents
        let storage = state.mutatorStorage

        state.selectedSlot = 1
        XCTAssertEqual(state.mutatorParents, emptyParents)
        XCTAssertEqual(state.mutatorStorage, emptyStorage)
        XCTAssertNil(state.mutatorFocus)
        XCTAssertTrue(state.mutatorTree.isEmpty)

        step(state) { state.mutatorMutate() }
        state.selectedSlot = 0
        XCTAssertEqual(state.mutatorParents, parents)
        XCTAssertEqual(state.mutatorStorage, storage)
        XCTAssertEqual(state.mutatorTree.count, 7)
    }

    func testKnobsAndQuickLocksBelongToTheSlot() throws {
        let state = try twoSlots()
        state.mutatorSettings.crossProbability = 0.9
        state.mutatorLocks = G2MutatorLocks(enabled: 0xFF)

        state.selectedSlot = 1
        XCTAssertEqual(state.mutatorSettings, G2MutatorSettings())
        XCTAssertEqual(state.mutatorLocks, G2MutatorLocks())

        state.selectedSlot = 0
        XCTAssertEqual(state.mutatorSettings.crossProbability, 0.9)
        XCTAssertEqual(state.mutatorLocks, G2MutatorLocks(enabled: 0xFF))
    }

    func testUndoReturnsToTheSlotThatWasBred() throws {
        let state = try twoSlots()
        step(state) { state.mutatorMutate() }
        state.selectedSlot = 1
        step(state) { state.mutatorMutate() }
        let slotB = state.mutatorParents
        state.selectedSlot = 0
        step(state) { state.mutatorStore(.child(1)) }
        state.selectedSlot = 1

        state.undoManager.undo()
        XCTAssertEqual(state.selectedSlot, 0)
        XCTAssertEqual(state.mutatorStorage, emptyStorage)
        state.selectedSlot = 1
        XCTAssertEqual(state.mutatorParents, slotB)
    }

    func testNewPatchEmptiesOnlyThatSlot() throws {
        let state = try twoSlots()
        step(state) { state.mutatorMutate() }
        state.selectedSlot = 1
        step(state) { state.mutatorMutate() }

        step(state) { state.newPatch(inSlot: 1) }
        XCTAssertEqual(state.mutatorParents, emptyParents)
        XCTAssertTrue(state.mutatorTree.isEmpty)
        state.selectedSlot = 0
        XCTAssertEqual(state.mutatorTree.count, 7)
    }

    func testOpeningAFileInOneSlotKeepsTheOtherSlot() throws {
        let state = try twoSlots()
        step(state) { state.mutatorMutate() }

        step(state) { state.load(url: fixtureURL, intoSlot: 1) }
        state.selectedSlot = 0
        XCTAssertEqual(state.mutatorTree.count, 7)
    }

    func testNewPerformanceEmptiesEverySlot() throws {
        let state = try twoSlots()
        step(state) { state.mutatorMutate() }
        state.selectedSlot = 1
        step(state) { state.mutatorMutate() }

        step(state) { state.newPerformance() }
        for slot in 0 ..< PatchState.slotTotal {
            state.selectedSlot = slot
            XCTAssertEqual(state.mutatorParents, emptyParents, "slot \(slot)")
            XCTAssertTrue(state.mutatorTree.isEmpty, "slot \(slot)")
        }
    }

    func testAnotherPatchFromTheSynthEmptiesItsSlot() throws {
        let state = try twoSlots()
        state.selectedSlot = 1
        step(state) { state.mutatorMutate() }

        step(state) { state.replaceSlotFromDevice(slot: 1, patch: state.slots[1], force: true) }
        XCTAssertEqual(state.mutatorTree.count, 7, "the same modules: the same patch read again")

        step(state) { state.replaceSlotFromDevice(slot: 1, patch: G2Patch(), force: true) }
        XCTAssertTrue(state.mutatorTree.isEmpty)
    }

    func testKnobFromTheSynthReachesTheBoxOfItsOwnSlot() throws {
        let state = try twoSlots()
        step(state) { state.mutatorMutate() }
        let module = try XCTUnwrap(state.slots[0].voiceModules.first { !$0.parameters.isEmpty })
        let key = G2Individual.Key(area: .voice, moduleID: module.id, paramIndex: 0)
        let value = state.mutatorParents[0]?[key] == 5 ? 6 : 5
        state.selectedSlot = 1
        step(state) { state.mutatorMutate() }
        let shown = state.mutatorParents

        state.applyDeviceParameter(slot: 0, area: .voice, moduleID: module.id, paramIndex: 0,
                                   value: value, variation: G2Patch.mutatorVariation)

        XCTAssertEqual(state.mutatorParents, shown)
        state.selectedSlot = 0
        XCTAssertEqual(state.mutatorParents[0]?[key], Double(value))
    }

    func testPendingAmountMoveDoesNotFollowToAnotherSlot() async throws {
        let state = try twoSlots()
        step(state) { state.mutatorMutate() }
        state.selectedSlot = 1
        let before = state.slots[1]

        state.selectedSlot = 0
        state.undoManager.beginUndoGrouping()
        state.mutatorAxisSetAmount(0.5)
        state.selectedSlot = 1
        try await Task.sleep(for: PatchState.axisSendInterval * 3)
        state.undoManager.endUndoGrouping()

        XCTAssertEqual(state.slots[1], before)
        XCTAssertEqual(state.mutatorParents, emptyParents)
    }
}
