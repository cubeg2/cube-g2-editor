// MorphOverviewTests.swift
// What the Morphs window shows: rows per morph, ranges, the value now, the count of 25.

@testable import G2Core
import XCTest

final class MorphOverviewTests: XCTestCase {
    /// Two FltClassic modules in Voice and one in FX, all parameters at 40.
    private func makePatch() -> G2Patch {
        var patch = G2Patch()
        func module(_ id: Int, _ area: PatchArea) -> G2Module {
            var module = G2Module(id: id, typeID: 92, area: area)
            module.parameterVariations = (0 ... 8).map { _ in [40, 40, 40, 40, 0, 1] }
            module.parameters = module.parameterVariations[0]
            return module
        }
        patch.voiceModules = [module(2, .voice), module(3, .voice)]
        patch.fxModules = [module(1, .fx)]
        patch.voiceModules[0].label = "Flt1"
        return patch
    }

    private func set(_ patch: inout G2Patch, morph: Int, module: Int = 2, param: Int = 0,
                     location: UInt8 = 1, range: Int)
    {
        XCTAssertTrue(patch.setMorphRange(variation: 0, location: location, moduleID: module,
                                          paramIndex: param, morph: morph, range: range))
    }

    func testRowsOfEachMorph() {
        var patch = makePatch()
        set(&patch, morph: 0, range: 30)
        set(&patch, morph: 0, module: 1, location: 0, range: 5)
        set(&patch, morph: 6, param: 3, range: -20)

        let overview = G2MorphOverview(patch: patch)
        XCTAssertEqual(overview.rows.map(\.count), [2, 0, 0, 0, 0, 0, 1, 0])
        XCTAssertEqual(overview.rows[0].map(\.area), [.voice, .fx], "Voice stands above FX")
        XCTAssertEqual(overview.rows[0][0].moduleName, "Flt1")
        XCTAssertEqual(overview.rows[0][0].parameterName,
                       G2ParameterText.name(moduleTypeID: 92, paramIndex: 0))
        XCTAssertEqual(overview.rows[0][0].end, 70)
        XCTAssertEqual(overview.rows[6][0].end, 20)
        XCTAssertEqual(overview.rows[0][0].endText,
                       G2ParameterText.value(paramIndex: 0, value: 70, module: patch.voiceModules[0]))
    }

    func testParameterUnderSeveralMorphsCountsOnceAndAddsThemUp() {
        var patch = makePatch()
        set(&patch, morph: 0, range: 40)
        set(&patch, morph: 1, range: 20)
        set(&patch, morph: 1, module: 3, range: 10)
        patch.setMorphDial(0, in: 0, value: 127)
        patch.setMorphDial(1, in: 0, value: 64)

        let overview = G2MorphOverview(patch: patch)
        XCTAssertEqual(overview.parameterCount, 2)
        XCTAssertEqual(overview.rows[0][0].morphCount, 2)
        XCTAssertEqual(overview.rows[0][0].current, 90, "40 + 40 + half of 20")
        XCTAssertEqual(overview.rows[1][0].current, 90, "the same parameter, the same value")
        XCTAssertEqual(overview.rows[1][1].morphCount, 1)
        XCTAssertEqual(overview.rows[1][1].current, 45)
    }

    func testRangeStopsAtTheEndOfTheScale() {
        var patch = makePatch()
        set(&patch, morph: 2, range: 120)
        patch.setMorphDial(2, in: 0, value: 127)
        let row = G2MorphOverview(patch: patch).rows[2][0]
        XCTAssertEqual(row.end, 127)
        XCTAssertEqual(row.current, 127)
    }

    /// Range 0 removes the assignment, so a drag across the knob's own value skips it.
    func testDraggingTheEndNeverGivesRangeZero() {
        var patch = makePatch()
        set(&patch, morph: 0, range: 30)
        let row = G2MorphOverview(patch: patch).rows[0][0]
        XCTAssertEqual(row.range(endingAt: 90), 50)
        XCTAssertEqual(row.range(endingAt: -5), -40)
        XCTAssertEqual(row.range(endingAt: 300), 87)
        XCTAssertNil(row.range(endingAt: 40))
    }

    func testPatchSettingAndMissingModuleHaveRowsToo() {
        var patch = makePatch()
        patch.morphAssignments[0] = [
            G2MorphAssignment(location: 2, moduleID: G2PatchSetting.glideTime.module,
                              paramIndex: G2PatchSetting.glideTime.param, morph: 3, range: 10),
            G2MorphAssignment(location: 1, moduleID: 99, paramIndex: 4, morph: 3, range: 10),
        ]
        let overview = G2MorphOverview(patch: patch)
        XCTAssertEqual(overview.rows[3].map(\.moduleName), ["Module 99", "Patch"])
        XCTAssertEqual(overview.rows[3][1].parameterName, G2PatchSetting.glideTime.label)
        XCTAssertNil(overview.rows[3][1].area)
        XCTAssertEqual(overview.parameterCount, 2)
    }
}
