// RepeatedModuleIDTests.swift
// Plik z dwoma modułami o tym samym numerze (konwersje G1→G2, np. MetalicLeadEdge.pch2:
// 135 modułów, 127 numerów) otwierał się, a przesunięcie modułu zamykało edytor (#229).

@testable import G2Core
import XCTest

final class RepeatedModuleIDTests: XCTestCase {
    /// Kolumna: moduł 1, drugi moduł 1 pod nim, moduł 2 pod spodem.
    private func patch() -> G2Patch {
        var patch = G2Patch()
        var row = 0
        for id in [1, 1, 2] {
            var module = G2Module(id: id, typeID: 7, area: .voice)
            module.row = row
            row += ModuleDatabase.module(id: 7)?.height ?? 2
            patch.add(module: module)
        }
        return patch
    }

    private func assertNoOverlaps(_ patch: G2Patch, line: UInt = #line) {
        var tidy = patch
        tidy.removeOverlaps()
        XCTAssertEqual(tidy.voiceModules.map(\.row), patch.voiceModules.map(\.row), "moduły na siebie zachodzą", line: line)
    }

    func testMovingModulesKeepsEveryModule() {
        var moved = patch()
        moved.moveModules([1], columns: 1, rows: 0, in: .voice)
        XCTAssertEqual(moved.voiceModules.map(\.id), [1, 1, 2])
        XCTAssertEqual(moved.voiceModules.map(\.column), [1, 1, 0])
        assertNoOverlaps(moved)
    }

    /// Rozsuwanie szukało modułu po numerze, więc bez padu kręciłoby się w kółko:
    /// ruszało pierwszy moduł o tym numerze, a kolizja drugiego zostawała.
    func testMovingOntoTheRepeatedNumbersFinishes() {
        for push in [G2Patch.PushDirection.down, .up] {
            var moved = patch()
            moved.moveModule(moduleID: 2, newColumn: 0, newRow: 1, in: .voice, push: push)
            XCTAssertEqual(moved.voiceModules.map(\.id), [1, 1, 2])
            assertNoOverlaps(moved)
        }
    }

    func testMutatorReadsThePatch() {
        var patch = patch()
        for index in patch.voiceModules.indices {
            patch.voiceModules[index].parameters = [64, 64]
            patch.voiceModules[index].parameterVariations = Array(repeating: [64, 64], count: 9)
        }
        let genome = G2MutatorGenome(patch: patch)
        XCTAssertFalse(G2Mutator.individual(from: patch, variation: 0, genome: genome).values.isEmpty)
        XCTAssertFalse(G2Mutator.chromosome(of: patch, variation: 0, genome: genome).isEmpty)
    }
}
