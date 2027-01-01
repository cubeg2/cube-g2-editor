// PatchFindTests.swift
// Edit ▸ Find in Patch: which modules are found and how Enter walks through them.

import G2Core
@testable import G2EditorCore
import XCTest

@MainActor
final class PatchFindTests: XCTestCase {
    private func module(_ id: Int, type: Int, label: String = "", column: Int = 0, row: Int = 0,
                        area: PatchArea = .voice) -> G2Module
    {
        var module = G2Module(id: id, typeID: type, area: area)
        module.label = label
        module.column = column
        module.row = row
        return module
    }

    /// OscB = 7, 2-Out = 4.
    private var patch: G2Patch {
        var patch = G2Patch()
        patch.voiceModules = [
            module(1, type: 7, label: "Lead", column: 1, row: 0),
            module(2, type: 7, label: "Basś", column: 0, row: 9),
            module(3, type: 4, label: "Main Out", column: 0, row: 2),
        ]
        patch.fxModules = [module(1, type: 4, label: "Lead FX", area: .fx)]
        return patch
    }

    private func found(_ text: String) -> [String] {
        PatchFind.matches(of: text, in: patch).map { "\($0.area == .voice ? "V" : "F")\($0.moduleID)" }
    }

    func testFindsOwnNamesAndTypeNamesInReadingOrder() {
        XCTAssertEqual(found("lead"), ["V1", "F1"])
        XCTAssertEqual(found("OSCB"), ["V2", "V1"], "column by column")
        XCTAssertEqual(found("2-out"), ["V3", "F1"])
        XCTAssertEqual(found("bass"), ["V2"], "accents do not matter")
        XCTAssertEqual(found("oscb lead"), ["V1"], "every word has to match")
        XCTAssertEqual(found("nothing here"), [])
        XCTAssertEqual(found("  "), [])
    }

    func testEnterWalksThroughTheMatchesAndShowsTheirArea() {
        let view = CanvasViewState()
        view.setFindText("lead", in: patch)
        XCTAssertNil(view.find, "the bar is closed")

        view.openFind()
        view.setFindText("lead", in: patch)
        XCTAssertEqual(view.find?.current, .init(area: .voice, moduleID: 1))
        view.findNext(in: patch)
        XCTAssertEqual(view.find?.current, .init(area: .fx, moduleID: 1))
        XCTAssertEqual(view.visibleAreas, [.fx], "the area with the module comes on screen")
        view.findNext(in: patch)
        XCTAssertEqual(view.find?.current, .init(area: .voice, moduleID: 1), "round and round")
        view.findNext(forward: false, in: patch)
        XCTAssertEqual(view.find?.current?.area, .fx)

        view.setFindText("zzz", in: patch)
        XCTAssertNil(view.find?.current)
        view.closeFind()
        XCTAssertNil(view.find)
    }

    func testTypingStaysInTheAreaOnScreen() {
        let view = CanvasViewState()
        view.showOnly(.fx)
        view.openFind()
        view.setFindText("lead", in: patch)
        XCTAssertEqual(view.find?.current, .init(area: .fx, moduleID: 1))
        XCTAssertEqual(view.visibleAreas, [.fx])
    }

    func testTheOnlyMatchIsShownAgain() {
        let view = CanvasViewState()
        view.openFind()
        view.setFindText("main", in: patch)
        let jumps = view.find?.jumps ?? 0
        view.findNext(in: patch)
        XCTAssertEqual(view.find?.current, .init(area: .voice, moduleID: 3))
        XCTAssertEqual(view.find?.jumps, jumps + 1)
    }
}
