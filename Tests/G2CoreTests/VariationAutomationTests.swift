// VariationAutomationTests.swift
// Fader wariacji z DAW-a: przez wszystkie wariacje albo między dwiema, zawsze to samo brzmienie
// w tym samym miejscu linii, bez undo i bez ruszania zapisanych wariacji → [[Docs/ui/variations]].

import G2Core
@testable import G2EditorCore
import XCTest

@MainActor
final class VariationAutomationTests: XCTestCase {
    private let buffer = G2Patch.mutatorVariation

    /// Wariacja `v` ma morf 1 na `v * 10`, morf 2 wszędzie na 20 i wariacje od `copiesFrom` jako kopie poprzedniej.
    private func makeState(copiesFrom: Int = 8, slots count: Int = 1) -> PatchState {
        var patch = G2Patch()
        patch.ensureRuntimeVariations()
        for variation in 0 ..< 8 {
            patch.variationSettings[variation].morphDials[0] = min(variation, copiesFrom - 1) * 10
            patch.variationSettings[variation].morphDials[1] = 20
        }
        let state = PatchState()
        state.slots = Array(repeating: patch, count: count)
        state.markSavedInDevice(.patch)
        return state
    }

    private func automate(_ state: PatchState, _ values: [(Int, Double)], slot: Int = 0) {
        for (id, value) in values {
            PluginAutomation.apply(state, slot: slot, id: id, value: value)
        }
    }

    private func waitUntil(_ what: String, _ condition: () -> Bool) async throws {
        for _ in 0 ..< 200 where !condition() {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(condition(), what)
    }

    func testFadeThroughAllVariations() async throws {
        let state = makeState()
        automate(state, [(31, 2.5 / 7)])
        try await waitUntil("half way from 3 to 4") { state.slots[0].morphDial(0, in: buffer) == 25 }
        XCTAssertEqual(state.slots[0].activeVariation, buffer)
        XCTAssertEqual(state.slots[0].morphDial(0, in: 2), 20)
        XCTAssertEqual(PluginAutomation.snapshot(state, slot: 0)[PluginAutomation.fade]?.text, "3 → 4 50 %")
        XCTAssertFalse(state.undoManager.canUndo)
        XCTAssertFalse(state.hasUnsavedChanges)
        // Linia stanęła na przystanku: gra zwykła wariacja.
        automate(state, [(31, 1)])
        try await waitUntil("variation 8") { state.slots[0].activeVariation == 7 }
        XCTAssertFalse(state.isVariationFading(slot: 0))
        XCTAssertFalse(state.undoManager.canUndo)
        XCTAssertFalse(state.hasUnsavedChanges)
    }

    func testCopiesAreSkippedAsUnderTheMouse() async throws {
        let state = makeState(copiesFrom: 3)
        automate(state, [(31, 0.75)])
        try await waitUntil("half way from 2 to 3") { state.slots[0].morphDial(0, in: buffer) == 15 }
    }

    /// Nowa para w tej samej paczce co położenie: nie odzywa się na chwilę w starym miejscu.
    func testNewPairAndPositionTogetherPlayOnlyTheResult() async throws {
        let state = makeState()
        var heard: [Int] = []
        state.onMutatorAudition = { _, patch, variation in heard.append(patch.morphDial(0, in: variation)) }
        state.onVariationChange = { _, variation in heard.append(variation * 10) }
        automate(state, [(32, 1), (33, 1), (34, 4), (31, 1)])
        try await waitUntil("variation 5") { state.slots[0].activeVariation == 4 }
        heard = []
        automate(state, [(33, 4), (34, 6), (31, 0)])
        try await waitUntil("still variation 5") { !state.isVariationFading(slot: 0) }
        XCTAssertEqual(state.slots[0].activeVariation, 4)
        XCTAssertFalse(heard.contains(60), "\(heard)")
    }

    func testSettingsAloneDoNotChangeTheSound() async throws {
        let state = makeState()
        automate(state, [(31, 1)])
        try await waitUntil("variation 8") { !state.isVariationFading(slot: 0) && state.slots[0].activeVariation == 7 }
        state.selectVariation(2, slot: 0)
        automate(state, [(32, 1), (33, 5), (34, 6)])
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertEqual(state.slots[0].activeVariation, 2)
    }

    /// Przycisk wariacji stawia fader wtyczki na jej przystanku, a nowa para zaczyna od grającej wariacji.
    func testTheFaderFollowsTheVariationButtons() async throws {
        let state = makeState()
        automate(state, [(32, 1), (33, 1), (34, 4), (31, 1)])
        try await waitUntil("variation 5") { state.slots[0].activeVariation == 4 && !state.isVariationFading(slot: 0) }
        // Shift-klik w 7 w oknie wtyczki: wariacja, tryb, From, To.
        automate(state, [(0, 4), (32, 1), (33, 4), (34, 6)])
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertEqual(state.slots[0].activeVariation, 4, "choosing the pair is silent")
        XCTAssertEqual(PluginAutomation.snapshot(state, slot: 0)[PluginAutomation.fade]?.value, 0)
        XCTAssertEqual(PluginAutomation.snapshot(state, slot: 0)[PluginAutomation.fade]?.text, "5")
        automate(state, [(0, 2), (32, 0)])
        XCTAssertEqual(PluginAutomation.snapshot(state, slot: 0)[PluginAutomation.fade]?.value ?? 0, 2.0 / 7, accuracy: 1e-9)
        automate(state, [(31, 2.5 / 7)])
        try await waitUntil("half way from 3 to 4") { state.slots[0].morphDial(0, in: buffer) == 25 }
    }

    /// Ten sam punkt linii brzmi tak samo, z której strony by nie przyszła: przełączniki trzyma niższy przystanek.
    func testTheSamePlaceSoundsTheSameFromBothSides() async throws {
        let state = makeState()
        automate(state, [(31, 1)])
        try await waitUntil("variation 8") { state.slots[0].activeVariation == 7 }
        automate(state, [(31, 2.5 / 7)])
        try await waitUntil("from above") { state.slots[0].morphDial(0, in: buffer) == 25 }
        XCTAssertEqual(state.activeVariationFader(slot: 0)?.switchStop, 2)
        automate(state, [(31, 0)])
        try await waitUntil("variation 1") { state.slots[0].activeVariation == 0 }
        automate(state, [(31, 2.5 / 7)])
        try await waitUntil("from below") { state.slots[0].morphDial(0, in: buffer) == 25 }
        XCTAssertEqual(state.activeVariationFader(slot: 0)?.switchStop, 2)
    }

    /// Morf 2 jest wszędzie taki sam, więc przejście go nie rusza — druga linia automatyki gra dalej.
    func testAnotherAutomationLineKeepsItsKnob() async throws {
        let state = makeState()
        automate(state, [(31, 0.5 / 7)])
        try await waitUntil("fading") { state.slots[0].morphDial(0, in: buffer) == 5 }
        automate(state, [(2, 90)])
        automate(state, [(31, 1.0 / 7)])
        try await waitUntil("on variation 2") { state.slots[0].morphDial(0, in: buffer) == 10 }
        XCTAssertEqual(state.slots[0].morphDial(1, in: buffer), 90)
        try await waitUntil("the line stopped") { !state.isVariationFading(slot: 0) }
        XCTAssertEqual(state.slots[0].morphDial(1, in: state.slots[0].activeVariation), 90)
        XCTAssertEqual(state.slots[0].morphDial(1, in: 1), 20)
    }

    /// Dwa sloty naraz; slot, na którym Nord nie stoi, dostaje całe zrzuty, nie kolejkę różnic.
    func testTwoSlotsFadeAtOnce() async throws {
        let state = makeState(slots: 4)
        var batches: [Int] = []
        var dumps: [Int] = []
        state.onLiveParameterBatch = { slot, _, _ in batches.append(slot) }
        state.onPatchSettingChange = { slot, _, _, _, _ in batches.append(slot) }
        state.onMutatorAudition = { slot, _, _ in dumps.append(slot) }
        for step in 1 ... 5 {
            automate(state, [(31, Double(step) / 35)])
            automate(state, [(31, Double(step) / 35)], slot: 2)
            try await Task.sleep(for: .milliseconds(40))
        }
        try await waitUntil("both on variation 2") {
            state.slots[0].activeVariation == 1 && state.slots[2].activeVariation == 1
        }
        XCTAssertTrue(batches.contains(0))
        XCTAssertFalse(batches.contains(2))
        XCTAssertGreaterThan(dumps.filter { $0 == 2 }.count, 2)
        XCTAssertEqual(state.slots[1].activeVariation, 0)
    }
}
