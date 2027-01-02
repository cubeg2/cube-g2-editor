// PasteAcrossNordsTests.swift
// Dwa Nordy = dwa `PatchState`. Moduły skopiowane z jednego wchodzą do drugiego z wartościami,
// kolorem i kablami, a zmiana rusza tylko ten, do którego się wkleja.

@testable import G2Core
@testable import G2EditorCore
import XCTest

@MainActor
final class PasteAcrossNordsTests: XCTestCase {
    func testModulesPastedIntoAnotherNordTouchOnlyThatNord() throws {
        let source = PatchState()
        source.startEmpty()
        source.addModule(typeID: 7, area: .voice, column: 0, row: 0)
        source.addModule(typeID: 4, area: .voice, column: 0, row: 5)
        let copied = source.patch.modules(in: .voice)
        XCTAssertEqual(copied.count, 2)

        let target = PatchState()
        target.startEmpty()
        target.addModule(typeID: 7, area: .voice, column: 0, row: 0)
        target.selectedSlot = 2

        var sentBySource = 0
        var sentByTarget: [Int] = []
        source.onLiveStructureChange = { _, _ in sentBySource += 1 }
        target.onLiveStructureChange = { slot, _ in sentByTarget.append(slot) }

        var values = copied[0].parameters
        values[0] = 99
        let content = G2ClipboardContent(
            modules: copied.enumerated().map { index, module in
                .init(typeID: module.typeID, column: module.column, row: module.row,
                      parameters: index == 0 ? values : module.parameters,
                      parameterVariations: module.parameterVariations, modes: module.modes,
                      label: module.label, color: 5, originalID: module.id)
            },
            cables: [.init(fromModule: copied[0].id, fromConnector: 0,
                           toModule: copied[1].id, toConnector: 0, cableColor: 1)]
        )
        // Schowek systemowy niesie JSON — tą samą drogą idzie między oknami.
        let pasted = try JSONDecoder().decode(G2ClipboardContent.self, from: JSONEncoder().encode(content))
        let ids = target.pasteModules(pasted, area: .voice, column: 1, row: 3)

        let modules = target.patch.modules(in: .voice)
        XCTAssertEqual(ids.count, 2)
        XCTAssertEqual(modules.count, 2, "Slot C był pusty")
        XCTAssertEqual(modules.first { $0.typeID == 7 }?.parameters.first, 99)
        XCTAssertTrue(modules.allSatisfy { $0.color == 5 })
        let cable = try XCTUnwrap(target.patch.cables(in: .voice).first)
        XCTAssertEqual(Set([cable.fromModule, cable.toModule]), ids)

        XCTAssertEqual(sentByTarget, [2])
        XCTAssertEqual(sentBySource, 0)
        XCTAssertEqual(source.patch.modules(in: .voice), copied)
        XCTAssertEqual(target.slots[0].modules(in: .voice).count, 1)

        target.undoManager.undo()
        XCTAssertTrue(target.patch.modules(in: .voice).isEmpty)
        XCTAssertEqual(source.patch.modules(in: .voice), copied)
    }

    /// ⌘C in slot A, ⌘V in slot C of the same G2, in both areas.
    func testModulesGoFromSlotToSlot() throws {
        for area in [PatchArea.voice, .fx] {
            let state = PatchState()
            state.startEmpty()
            state.addModule(typeID: 7, area: area, column: 0, row: 0)
            state.addModule(typeID: 7, area: area, column: 0, row: 5)
            let original = state.patch.modules(in: area)
            let content = try XCTUnwrap(G2ClipboardContent.make(modules: original, cables: [],
                                                                ids: Set(original.map(\.id))))
            state.selectedSlot = 2
            XCTAssertEqual(state.pasteModules(content, area: area, column: 2, row: 1).count, 2)

            let copies = state.slots[2].modules(in: area)
            XCTAssertEqual(copies.map(\.parameterVariations), original.map(\.parameterVariations))
            XCTAssertEqual(copies.map(\.column), [2, 2])
            XCTAssertEqual(state.slots[0].modules(in: area), original)
        }
    }
}
