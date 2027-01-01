// SendPatchBetweenNordsTests.swift
// Patch ▸ Send Patch to: cały patch w slocie innego Norda i zapis w Nordzie zamiast pliku.

@testable import G2Core
@testable import G2EditorCore
import XCTest

@MainActor
final class SendPatchBetweenNordsTests: XCTestCase {
    private func makeNord(_ name: String) -> PatchState {
        let state = PatchState()
        state.startEmpty()
        state.undoManager.groupsByEvent = false // w teście nie ma pętli zdarzeń
        state.undoManager.beginUndoGrouping()
        defer { state.undoManager.endUndoGrouping() }
        state.addModule(typeID: 7, area: .voice, column: 0, row: 0)
        state.addModule(typeID: 4, area: .fx, column: 0, row: 0)
        state.setPatchName(name, slot: 0)
        return state
    }

    func testWholePatchArrivesUnsavedAndCanBeUndone() {
        let source = makeNord("Bass")
        let target = makeNord("Lead")
        let (sent, before) = (source.slots[0], target.slots)

        target.receivePatch(sent, fileData: nil, intoSlot: 2)

        XCTAssertEqual(target.slots[2], sent)
        XCTAssertEqual(target.selectedSlot, 2)
        XCTAssertEqual([0, 1, 3].map { target.slots[$0] }, [0, 1, 3].map { before[$0] })
        XCTAssertTrue(target.unsavedSlots(among: [2]) == [2], "przy zamykaniu ma paść pytanie")
        XCTAssertFalse(target.canSave(slot: 2), "bez pliku — Save otwiera okno zapisu")
        XCTAssertEqual(source.slots[0], sent)

        target.undoManager.undo()
        XCTAssertEqual(target.slots, before)
        XCTAssertEqual(target.unsavedSlots(among: [2]), [])
    }

    func testCopiesAreIndependent() {
        let source = makeNord("Bass")
        let target = makeNord("Lead")
        target.receivePatch(source.slots[0], fileData: nil, intoSlot: 0)
        target.undoManager.beginUndoGrouping()
        target.addModule(typeID: 4, area: .voice, column: 1, row: 0)
        target.undoManager.endUndoGrouping()
        XCTAssertEqual(source.slots[0].voiceModules.count, 1)
        XCTAssertEqual(target.slots[0].voiceModules.count, 2)
    }

    func testWholePerformanceArrivesUnsavedAndCanBeUndone() throws {
        let source = makeNord("Bass")
        source.undoManager.beginUndoGrouping()
        var settings = G2PerformanceSettings()
        settings.slots[1].enabled = true
        settings.slots[1].hold = true
        settings.slots[1].keyRangeLow = 60
        source.applyPerformanceSettings(settings, name: "Live Set", actionName: "Test")
        source.receivePatch(source.slots[0], fileData: nil, intoSlot: 1)
        source.undoManager.endUndoGrouping()
        let target = makeNord("Lead")
        let (before, name, hadSettings) = (target.slots, target.performanceName, target.hasPerformanceSettings)

        target.receivePerformance(from: source)

        XCTAssertEqual(target.slots, source.slots)
        XCTAssertEqual(target.performance, source.performance)
        XCTAssertEqual(target.performanceName, "Live Set")
        XCTAssertEqual(target.selectedSlot, 1)
        XCTAssertNil(target.performanceFileURL)
        let sent = try PatchParser.parseFile(data: XCTUnwrap(target.performanceFileData))
        XCTAssertEqual(sent.patches.map(\.voiceModules.count), source.slots.map(\.voiceModules.count))
        XCTAssertEqual(sent.performance?.slots[1].keyRangeLow, 60, "zakresy klawiszy jadą razem z resztą")
        XCTAssertEqual(sent.performance?.slots[1].hold, true)
        XCTAssertTrue(target.hasUnsavedChanges, "przy zamykaniu ma paść pytanie")

        target.undoManager.undo()
        XCTAssertEqual(target.slots, before)
        XCTAssertEqual(target.performanceName, name)
        XCTAssertEqual(target.hasPerformanceSettings, hadSettings)
    }

    /// ⌘Z oddaje też tryb Norda, a ponowienie — tryb Performance (pytanie Kuby 2026-12-16).
    func testUndoGivesBackTheModeOfTheG2() {
        let source = makeNord("Bass")
        source.undoManager.beginUndoGrouping()
        source.applyPerformanceSettings(G2PerformanceSettings(), name: "Live Set", actionName: "Test")
        source.undoManager.endUndoGrouping()
        let target = makeNord("Lead")
        var mode = false
        var restored: [Bool?] = []
        target.devicePerformanceMode = { mode }
        target.onDocumentRestore = { restored.append($0) }

        target.receivePerformance(from: source)
        mode = true
        target.undoManager.undo()
        mode = false
        target.undoManager.redo()

        XCTAssertEqual(restored, [false, true])
    }

    func testPatchSavedInTheG2IsNoLongerUnsaved() {
        let state = makeNord("Bass")
        state.receivePatch(state.slots[0], fileData: nil, intoSlot: 1)
        XCTAssertEqual(state.unsavedSlots(among: [0, 1]), [0, 1])
        state.markSavedInDevice(.patch)
        XCTAssertEqual(state.unsavedSlots(among: [0, 1]), [0], "zapisany jest tylko slot z focusem")
        state.markSavedInDevice(.performance)
        XCTAssertFalse(state.hasUnsavedChanges)
    }
}
