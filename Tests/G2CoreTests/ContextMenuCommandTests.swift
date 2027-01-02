// ContextMenuCommandTests.swift
// Polecenia, które instrukcja Clavii wiesza pod prawym przyciskiem nad parametrem
// i nad modułem (str. 69–70) oraz w menu Tools (str. 130): przypisania gałek,
// przypisania MIDI CC, „Paste Params" i „Delete Unused Modules".

import G2Core
@testable import G2EditorCore
import XCTest

@MainActor
final class ContextMenuCommandTests: XCTestCase {
    /// EnvADSR (typ 20) — osiem parametrów, więc mieści się dokładnie na jednej stronie.
    private static let envADSR = 20
    /// 2-Out (typ 4) — trzy parametry, moduł z gniazdami.
    private static let output = 4

    private func makeModule(id: Int, typeID: Int, area: PatchArea) -> G2Module {
        var module = G2Module(id: id, typeID: typeID, area: area)
        let defaults = ModuleDefaultsDatabase.defaults(forTypeID: typeID)
        module.parameters = defaults
        module.parameterVariations = Array(repeating: defaults,
                                           count: G2Patch.runtimeVariationCount)
        module.hasParameterEntry = true
        return module
    }

    private func makeState() -> PatchState {
        let state = PatchState()
        state.undoManager.groupsByEvent = false
        var patch = G2Patch()
        patch.voiceModules = [
            makeModule(id: 1, typeID: Self.envADSR, area: .voice),
            makeModule(id: 2, typeID: Self.envADSR, area: .voice),
            makeModule(id: 3, typeID: Self.output, area: .voice),
        ]
        state.slots = [patch]
        return state
    }

    private func undoStep(on state: PatchState, _ action: () -> Void) {
        state.undoManager.beginUndoGrouping()
        action()
        state.undoManager.endUndoGrouping()
    }

    // MARK: - Assign ▸ Page X

    /// Parametr ląduje na PIERWSZEJ WOLNEJ gałce wskazanej strony.
    func testAssignToPagePicksTheFirstFreeKnob() {
        let state = makeState()
        undoStep(on: state) {
            state.assignKnob(toPage: 2, location: PatchArea.voice.rawValue,
                             moduleID: 1, paramIndex: 0)
        }
        XCTAssertEqual(state.knobIndex(location: PatchArea.voice.rawValue,
                                       moduleID: 1, paramIndex: 0),
                       G2KnobPages.knobIndex(page: 2, slot: 0))
    }

    func testClearKnobByParameterRemovesTheAssignment() {
        let state = makeState()
        let location = PatchArea.voice.rawValue
        undoStep(on: state) {
            state.assignKnob(toPage: 0, location: location, moduleID: 1, paramIndex: 0)
        }
        undoStep(on: state) {
            state.clearKnob(location: location, moduleID: 1, paramIndex: 0)
        }
        XCTAssertNil(state.knobIndex(location: location, moduleID: 1, paramIndex: 0))
    }

    /// „Assign ▸ Page X ▸ Multi Column" — wszystkie parametry modułu naraz, a gdy
    /// jedna strona nie starczy, następne (instrukcja, str. 91).
    func testAssignAllParametersSpillsOntoTheNextPage() {
        let state = makeState()
        let location = PatchArea.voice.rawValue
        // Strona A1 zajęta w połowie: cztery gałki idą na inny moduł.
        undoStep(on: state) {
            for index in 0 ..< 4 {
                state.assignKnob(index: G2KnobPages.knobIndex(page: 0, slot: index),
                                 location: location, moduleID: 2, paramIndex: index)
            }
        }

        var assigned = 0
        undoStep(on: state) {
            assigned = state.assignAllParameters(ofModule: 1, area: .voice,
                                                 toPage: 0, global: false)
        }

        XCTAssertEqual(assigned, 6, "OutputType and NR sit under the Shape and Attack knobs")
        let attackToKBAndShape = [1, 2, 3, 4, 6, 0].map {
            state.knobIndex(location: location, moduleID: 1, paramIndex: $0)
        }
        XCTAssertEqual(attackToKBAndShape, [4, 5, 6, 7, 8, 9], "Attack first; four on the rest of A1, two on A2")
    }

    /// xav, 2027-01-02: Resonance ended up on a second page.
    func testAWholeFilterFitsOnOnePage() {
        let state = makeState()
        let fltNord = 51
        state.slots[0].voiceModules.append(makeModule(id: 4, typeID: fltNord, area: .voice))
        undoStep(on: state) {
            XCTAssertEqual(state.assignAllParameters(ofModule: 4, area: .voice, toPage: 9, global: false), 8)
        }
        let knobs = [0, 1, 7, 8, 4, 9, 5, 6].map {
            state.knobIndex(location: PatchArea.voice.rawValue, moduleID: 4, paramIndex: $0)
        }
        XCTAssertEqual(knobs, Array(72 ..< 80), "Freq first, Res and the rest on the same page")
    }

    /// "(used)" in the Assign menus: the patch and the performance each have pages of their own.
    func testPagesWithAnAssignmentAreMarkedAsUsed() {
        let state = makeState()
        func pages(_ used: [Bool]) -> [Int] {
            used.indices.filter { used[$0] }
        }
        for knob in state.slots[0].knobAssignments.indices {
            state.slots[0].clearKnob(index: knob)
        }
        XCTAssertEqual(pages(state.slots[0].knobPagesUsed), [])
        XCTAssertEqual(pages(state.globalKnobPagesUsed), [])
        undoStep(on: state) { _ = state.assignKnob(toPage: 4, location: 1, moduleID: 1, paramIndex: 0) }
        XCTAssertEqual(pages(state.slots[0].knobPagesUsed), [4])
        XCTAssertEqual(pages(state.globalKnobPagesUsed), [])
        undoStep(on: state) { _ = state.assignGlobalKnob(toPage: 14, location: 1, moduleID: 1, paramIndex: 0) }
        XCTAssertEqual(pages(state.globalKnobPagesUsed), [14])
        undoStep(on: state) { state.clearGlobalKnob(location: 1, moduleID: 1, paramIndex: 0) }
        XCTAssertEqual(pages(state.globalKnobPagesUsed), [])
    }

    /// xav, 2027-01-02: each Mute under the knob of its own channel.
    func testMixerLevelsBringTheirMuteButtons() throws {
        let mixer = try XCTUnwrap(ModuleDatabase.module(shortName: "Mix4-1C"))
        let order = ModuleKnobOrder.parameters(ofModuleType: mixer.id, count: mixer.paramNames.count)
        XCTAssertEqual(order.map { mixer.paramNames[$0] }, ["Lev1", "Lev2", "Lev3", "Lev4", "Pad", "ExpLin"])
        let buttons = order.prefix(4).map {
            ModuleParameterLinks.buttonParameter(moduleTypeID: mixer.id, knobParameter: $0)
                .map { mixer.paramNames[$0] }
        }
        XCTAssertEqual(buttons, ["On1", "On2", "On3", "On4"])
    }

    /// No parameter gets lost: each one has a knob of its own or sits under one.
    func testEveryParameterIsReachable() {
        for module in ModuleDatabase.all where !module.paramNames.isEmpty {
            let order = ModuleKnobOrder.parameters(ofModuleType: module.id, count: module.paramNames.count)
            let under = order.compactMap {
                ModuleParameterLinks.buttonParameter(moduleTypeID: module.id, knobParameter: $0)
            }
            XCTAssertEqual(Set(order).count, order.count, module.shortName)
            XCTAssertEqual(Set(order).union(under), Set(module.paramNames.indices), module.shortName)
        }
    }

    /// Globalne strony performance'u to osobna mapa — przypisanie na jednej nie
    /// pojawia się na drugiej.
    func testGlobalAssignUsesTheSeparatePerformanceMap() {
        let state = makeState()
        let location = PatchArea.voice.rawValue
        undoStep(on: state) {
            state.assignGlobalKnob(toPage: 1, location: location, moduleID: 1, paramIndex: 0)
        }
        XCTAssertEqual(state.globalKnobIndex(location: location, moduleID: 1, paramIndex: 0),
                       G2KnobPages.knobIndex(page: 1, slot: 0))
        XCTAssertNil(state.knobIndex(location: location, moduleID: 1, paramIndex: 0))
    }

    // MARK: - MIDI Controller ▸

    func testAssignAndRemoveMidiController() {
        let state = makeState()
        let location = PatchArea.voice.rawValue
        undoStep(on: state) {
            state.assignMidiController(cc: 20, location: location, moduleID: 1, paramIndex: 0)
        }
        XCTAssertEqual(state.patch.midiController(for: location, moduleID: 1, paramIndex: 0), 20)

        undoStep(on: state) {
            state.clearMidiController(location: location, moduleID: 1, paramIndex: 0)
        }
        XCTAssertNil(state.patch.midiController(for: location, moduleID: 1, paramIndex: 0))
    }

    /// Numery zarezerwowane (tu: Modwheel) odpadają — `G2MidiControllers.isValid`.
    func testReservedControllerNumbersAreRefused() {
        let state = makeState()
        let location = PatchArea.voice.rawValue
        undoStep(on: state) {
            state.assignMidiController(cc: 1, location: location, moduleID: 1, paramIndex: 0)
        }
        XCTAssertNil(state.patch.midiController(for: location, moduleID: 1, paramIndex: 0))
    }

    /// „Assign MIDI to Selection" obsadza wszystkie parametry wskazanych modułów.
    func testAssignMidiToSelectionCoversEveryParameter() {
        let state = makeState()
        let location = PatchArea.voice.rawValue
        undoStep(on: state) {
            state.assignMidiControllers(toModules: [1], area: .voice)
        }
        for index in 0 ..< 8 {
            XCTAssertNotNil(state.patch.midiController(for: location, moduleID: 1,
                                                       paramIndex: index),
                            "parametr \(index) miał dostać CC")
        }
        XCTAssertNil(state.patch.midiController(for: location, moduleID: 2, paramIndex: 0),
                     "moduł spoza zaznaczenia zostaje bez CC")
    }

    func testDeassignAllMidiClearsTheWholeMap() {
        let state = makeState()
        undoStep(on: state) { state.assignMidiControllers(toModules: [1, 2], area: .voice) }
        undoStep(on: state) { state.clearAllMidiControllers() }
        XCTAssertTrue(state.patch.midiControllerAssignments.allSatisfy { $0 == nil })
    }

    // MARK: - Paste Params

    /// Wartości ze schowka lądują na module TEGO SAMEGO typu.
    func testPasteParamsCopiesValuesOntoTheSameType() {
        let state = makeState()
        let source = G2ClipboardContent.ClipModule(
            typeID: Self.envADSR, column: 0, row: 0,
            parameters: [11, 22, 33, 44, 55, 0, 1, 0],
            parameterVariations: [], modes: [], label: "", color: 0, originalID: 99
        )
        let content = G2ClipboardContent(modules: [source], cables: [])

        var pasted = 0
        undoStep(on: state) {
            pasted = state.pasteParameters(content, into: [1, 2], area: .voice)
        }

        XCTAssertEqual(pasted, 2, "jedno źródło obsadza całą zaznaczoną grupę tego typu")
        XCTAssertEqual(state.patch.voiceModules[0].parameters, source.parameters)
        XCTAssertEqual(state.patch.voiceModules[1].parameters, source.parameters)
    }

    /// ⌘C, another variation, ⌘E: each module gets its own values, the first variation stays.
    func testPasteParamsBringsValuesToAnotherVariation() throws {
        let state = makeState()
        let first = [11, 22, 33, 44, 55, 0, 1, 0], second = [1, 2, 3, 4, 5, 1, 0, 1]
        for index in first.indices {
            state.slots[0].setParameter(moduleID: 1, paramIndex: index, value: first[index], in: .voice, variation: 0)
            state.slots[0].setParameter(moduleID: 2, paramIndex: index, value: second[index], in: .voice, variation: 0)
        }
        let content = try XCTUnwrap(G2ClipboardContent.make(modules: state.patch.voiceModules, cables: [], ids: [1, 2]))
        state.slots[0].setActiveVariation(3)
        let untouched = state.patch.voiceModules[0].parameters
        XCTAssertNotEqual(untouched, first)

        undoStep(on: state) { _ = state.pasteParameters(content, into: [2], area: .voice) }

        XCTAssertEqual(state.patch.voiceModules[1].parameters, second, "its own values, not those of module 1")
        XCTAssertEqual(state.patch.voiceModules[0].parameters, untouched, "not selected")
        XCTAssertEqual(state.patch.voiceModules[1].parameterVariations[0], second)
    }

    /// Moduł innego typu zostaje nietknięty.
    func testPasteParamsSkipsOtherTypes() {
        let state = makeState()
        let before = state.patch.voiceModules[2].parameters
        let source = G2ClipboardContent.ClipModule(
            typeID: Self.envADSR, column: 0, row: 0,
            parameters: [11, 22, 33, 44, 55, 0, 1, 0],
            parameterVariations: [], modes: [], label: "", color: 0, originalID: 99
        )

        undoStep(on: state) {
            _ = state.pasteParameters(G2ClipboardContent(modules: [source], cables: []),
                                      into: [3], area: .voice)
        }

        XCTAssertEqual(state.patch.voiceModules[2].parameters, before)
    }

    func testPasteParamsIsUndoable() {
        let state = makeState()
        let before = state.patch.voiceModules[0].parameters
        let source = G2ClipboardContent.ClipModule(
            typeID: Self.envADSR, column: 0, row: 0,
            parameters: [11, 22, 33, 44, 55, 0, 1, 0],
            parameterVariations: [], modes: [], label: "", color: 0, originalID: 99
        )
        undoStep(on: state) {
            _ = state.pasteParameters(G2ClipboardContent(modules: [source], cables: []),
                                      into: [1], area: .voice)
        }
        state.undoManager.undo()

        XCTAssertEqual(state.patch.voiceModules[0].parameters, before)
    }

    // MARK: - Delete Unused Modules

    /// „Unused" to moduł bez jednego kabla — ale tylko taki, który W OGÓLE ma gniazda.
    func testUnusedModulesAreTheOnesWithoutCables() {
        let state = makeState()
        state.slots[0].voiceCables = [
            G2Cable(fromModule: 1, fromConnector: 0, toModule: 3, toConnector: 0,
                    color: .blue, area: .voice, sourceIsOutput: true),
        ]
        XCTAssertEqual(state.unusedModuleIDs(area: .voice), [2])

        undoStep(on: state) { state.deleteUnusedModules(area: .voice) }
        XCTAssertEqual(Set(state.patch.voiceModules.map(\.id)), [1, 3])
    }

    /// Moduł bez gniazd (Name, typ 126) nie jest „nieużywany" — nie da się go podłączyć.
    func testModulesWithoutConnectorsAreNeverUnused() {
        let state = makeState()
        state.slots[0].voiceModules.append(makeModule(id: 4, typeID: 126, area: .voice))
        XCTAssertFalse(state.unusedModuleIDs(area: .voice).contains(4))
    }
}
