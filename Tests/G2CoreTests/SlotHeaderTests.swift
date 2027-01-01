import G2Core
@testable import G2EditorCore
import Observation
import XCTest

/// Nagłówek slotu ma budzić pasy TYLKO wtedy, gdy zmieni się coś, co pokazują —
/// ruch gałki w module nie może ich dotykać (zmierzone 2026-09-21: to była jedna
/// z przyczyn „gałka nie kręci się płynnie").
@MainActor
final class SlotHeaderTests: XCTestCase {
    private func makeState() -> PatchState {
        var module = G2Module(id: 1, typeID: 1, area: .voice)
        // Wariacje różne od siebie: przy identycznych pierwszy ruch gałki rozdziela je
        // i słusznie zmienia przystanki fadera wariacji w nagłówku (`faderStops`).
        module.parameterVariations = (0 ..< 9).map { [10 + $0] }
        module.parameters = module.parameterVariations[0]
        var patch = G2Patch()
        patch.name = "Init"
        patch.voiceModules = [module]
        let state = PatchState()
        state.slots = [patch]
        return state
    }

    /// Czy odczyt nagłówka slotu został unieważniony przez `mutate`.
    private func headersInvalidated(on state: PatchState, slot: Int = 0, by mutate: () -> Void) -> Bool {
        // `onChange` jest `@Sendable`, a tu wszystko dzieje się synchronicznie na głównym wątku.
        nonisolated(unsafe) var fired = false
        withObservationTracking {
            _ = state.header(slot: slot)
        } onChange: {
            fired = true
        }
        mutate()
        return fired
    }

    func testHeaderFollowsSlotsAlsoWhenMutatedInPlace() {
        let state = makeState()
        XCTAssertEqual(state.header(slot: 0).name, "Init")
        state.slots[0].name = "Bass"
        XCTAssertEqual(state.header(slot: 0).name, "Bass")
        state.slots = [G2Patch(), G2Patch()]
        XCTAssertEqual(state.slotCount, 2)
        XCTAssertEqual(state.header(slot: 7), .empty)
    }

    func testKnobMoveDoesNotWakeTheHeaderButNameChangeDoes() {
        let state = makeState()
        XCTAssertFalse(headersInvalidated(on: state) {
            state.setParameter(moduleID: 1, paramIndex: 0, value: 42, area: .voice)
        })
        XCTAssertEqual(state.patch.voiceModules[0].parameters[0], 42)
        XCTAssertTrue(headersInvalidated(on: state) {
            state.setPatchName("Lead", slot: 0)
        })
        XCTAssertEqual(state.header(slot: 0).name, "Lead")
    }

    /// With slots in windows a morph of slot A woke the bars of all four (2026-12-31).
    func testAChangeWakesOnlyTheHeaderOfItsSlot() {
        let state = makeState()
        state.slots = [state.patch, state.patch]
        XCTAssertFalse(headersInvalidated(on: state, slot: 1) { state.setMorphDial(0, value: 40, slot: 0) })
        XCTAssertTrue(headersInvalidated(on: state, slot: 0) { state.setMorphDial(0, value: 50, slot: 0) })
    }

    func testAHeaderComesBackWithItsSlot() {
        let state = makeState()
        let patch = state.patch
        state.slots = [patch, patch]
        state.slots = [patch]
        XCTAssertEqual(state.header(slot: 1), .empty)
        state.slots = [patch, patch]
        XCTAssertEqual(state.header(slot: 1).name, "Init")
    }

    func testTheCanvasDoesNotCareAboutMorphPositions() {
        let state = makeState()
        let before = state.patch
        state.setMorphDial(0, value: 40, slot: 0)
        XCTAssertNotEqual(before, state.patch)
        XCTAssertTrue(before.looksTheSame(as: state.patch))
        state.setParameter(moduleID: 1, paramIndex: 0, value: 42, area: .voice)
        XCTAssertFalse(before.looksTheSame(as: state.patch))
    }

    func testHeaderCarriesWhatTheSlotBarShows() {
        let state = makeState()
        state.setPatchSetting(.patchVolume, value: 99, slot: 0)
        state.setMorphDial(2, value: 64, slot: 0)
        state.selectVariation(3, slot: 0)
        let header = state.header(slot: 0)
        XCTAssertEqual(header.activeVariation, 3)
        XCTAssertEqual(header.morphDials.count, G2Morph.count)
        XCTAssertEqual(header.knobPageUsed.count, G2KnobPages.pageCount)
        // Ustawienia są per wariacja — po przełączeniu na 3 głośność i morf wracają do wartości tej wariacji.
        XCTAssertEqual(header.patchVolume, state.patchSetting(.patchVolume, slot: 0))
        XCTAssertEqual(header.morphDials[2], state.patch.morphDial(2, in: 3))
    }
}
