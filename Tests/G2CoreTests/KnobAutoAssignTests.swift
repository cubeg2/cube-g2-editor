// KnobAutoAssignTests.swift
// Auto Assign / Fill Free Pages / Assign Wizard — wybór parametrów i ich strony.
// Zasady → [[Docs/ui/parameter-pages-auto]].

@testable import G2Core
@testable import G2EditorCore
import XCTest

@MainActor
final class KnobAutoAssignTests: XCTestCase {
    private enum ModuleID {
        static let osc = 1, filter = 2, out = 3, env = 5, lfo = 6, loose = 7, env2 = 8
        static let reverb = 10, fxOut = 11
    }

    private enum Page {
        static let a1 = 0, a2 = 1, b1 = 3, c1 = 6, d1 = 9, e1 = 12
    }

    private func def(_ name: String) throws -> ModuleDef {
        try XCTUnwrap(ModuleDatabase.module(shortName: name))
    }

    private func module(_ id: Int, _ name: String, area: PatchArea = .voice, label: String = "") throws -> G2Module {
        let def = try def(name)
        var module = G2Module(id: id, typeID: def.id, area: area)
        module.parameters = def.paramNames.map { _ in 64 }
        module.label = label.isEmpty ? "\(name)1" : label
        return module
    }

    private func cable(_ from: Int, _ to: Int, _ input: Int, area: PatchArea = .voice) -> G2Cable {
        G2Cable(fromModule: from, fromConnector: 0, toModule: to, toConnector: input, color: .red, area: area)
    }

    /// LfoA → OscB → FltNord → 2-Out, EnvADSR → 2-Out; drugi OscB bez kabli; w FX Reverb → 2-Out.
    private func patch(secondEnvLabel: String? = nil) throws -> G2Patch {
        var patch = G2Patch()
        patch.voiceModules = try [module(ModuleID.osc, "OscB"), module(ModuleID.filter, "FltNord"), module(ModuleID.out, "2-Out"),
                                  module(ModuleID.env, "EnvADSR"), module(ModuleID.lfo, "LfoA"), module(ModuleID.loose, "OscB")]
        patch.voiceCables = [cable(ModuleID.lfo, ModuleID.osc, 0), cable(ModuleID.osc, ModuleID.filter, 0),
                             cable(ModuleID.filter, ModuleID.out, 0), cable(ModuleID.env, ModuleID.out, 1)]
        if let secondEnvLabel {
            try patch.voiceModules.append(module(ModuleID.env2, "EnvADSR", label: secondEnvLabel))
            patch.voiceCables.append(cable(ModuleID.env2, ModuleID.filter, 1))
        }
        patch.fxModules = try [module(ModuleID.reverb, "Reverb", area: .fx), module(ModuleID.fxOut, "2-Out", area: .fx)]
        patch.fxCables = [cable(ModuleID.reverb, ModuleID.fxOut, 0, area: .fx)]
        return patch
    }

    private func knobs(of moduleID: Int, area: PatchArea = .voice,
                       in board: [G2KnobAssignment?]) -> [(knob: Int, param: Int)]
    {
        board.indices.compactMap { index in
            guard let knob = board[index], knob.location == area.rawValue, knob.moduleID == moduleID else { return nil }
            return (index, knob.paramIndex)
        }
    }

    private func pages(of moduleID: Int, area: PatchArea = .voice, in board: [G2KnobAssignment?]) -> Set<Int> {
        Set(knobs(of: moduleID, area: area, in: board).map { $0.knob / G2KnobPages.knobsPerPage })
    }

    private func param(_ name: String, of module: String) throws -> Int {
        try XCTUnwrap(def(module).paramNames.firstIndex(of: name))
    }

    private func assertNoParameterTwice(_ board: [G2KnobAssignment?], file: StaticString = #filePath,
                                        line: UInt = #line)
    {
        let keys = board.compactMap { $0 }.map { "\($0.location)/\($0.moduleID)/\($0.paramIndex)" }
        XCTAssertEqual(keys.count, Set(keys).count, "parameter on two knobs", file: file, line: line)
    }

    // MARK: - Auto Assign

    /// Gałka siły modulacji (`FltHP.FreqMod`) idzie na stronę modułu, gdy jej wejście dostaje
    /// sygnał — także przez kabel wejście→wejście — a bez kabla jest pomijana.
    func testModulationKnobIsAssignedOnlyWithASignal() throws {
        let source = 1, filter = 2, output = 3
        var patch = G2Patch()
        patch.voiceModules = try [module(source, "OscB"), module(filter, "FltHP"), module(output, "2-Out")]
        patch.voiceCables = [cable(source, filter, 0), cable(filter, output, 0)]
        let freq = try param("Freq", of: "FltHP"), freqMod = try param("FreqMod", of: "FltHP")

        let without = G2KnobAutoAssign.plan(for: patch, options: .autoAssign)
        XCTAssertEqual(knobs(of: filter, in: without).map(\.param), [freq])

        patch.voiceCables.append(G2Cable(fromModule: filter, fromConnector: 1, toModule: filter, toConnector: 0,
                                         color: .red, area: .voice, sourceIsOutput: false))
        let with = G2KnobAutoAssign.plan(for: patch, options: .autoAssign)
        XCTAssertEqual(knobs(of: filter, in: with).map(\.param), [freq, freqMod])
        XCTAssertEqual(pages(of: filter, in: with), [Page.d1])
        assertNoParameterTwice(with)
    }

    /// OscNoise: parametr 5 to siła modulacji (mała gałka), 6 to szerokość — jak na wyświetlaczu
    /// G2, inaczej niż w pliku Clavii (#242). Bez kabla przypina się tylko szerokość.
    func testNoiseOscillatorWidthNamesMatchTheG2() throws {
        let noise = try def("OscNoise")
        XCTAssertEqual(noise.paramNames[5], "WidthMod")
        XCTAssertEqual(noise.paramNames[6], "Width")
        XCTAssertEqual(ClaviaParameterNames.name(moduleTypeID: noise.id, paramIndex: 5), "Width M")
        XCTAssertEqual(ClaviaParameterNames.name(moduleTypeID: noise.id, paramIndex: 6), "Width")

        var patch = G2Patch()
        patch.voiceModules = try [module(1, "OscNoise"), module(2, "2-Out")]
        patch.voiceCables = [cable(1, 2, 0)]
        let board = G2KnobAutoAssign.plan(for: patch, options: .autoAssign)
        XCTAssertEqual(knobs(of: 1, in: board).map(\.param), [0, 1, 6])
    }

    /// Pełny patch: gałki modulacji biorą tylko miejsce, które zostało po głównych.
    func testModulationKnobsNeverPushOutMainOnes() throws {
        let source = 100, output = 101
        var driven = G2Patch()
        driven.voiceModules = try [module(source, "LfoA"), module(output, "2-Out")]
        for id in 1 ... 50 {
            try driven.voiceModules.append(module(id, "OscB"))
            driven.voiceCables.append(cable(id, output, 0))
        }
        let plain = G2KnobAutoAssign.plan(for: driven, options: .autoAssign)
        driven.voiceCables += (1 ... 50).map { cable(source, $0, 1) }
        driven.voiceCables.append(cable(source, output, 1))
        let full = G2KnobAutoAssign.plan(for: driven, options: .autoAssign)

        let pitchMod = try param("PitchMod", of: "OscB")
        let mainParams = Set(plain.compactMap { $0 }.filter { $0.moduleID != source }.map(\.paramIndex))
        XCTAssertFalse(mainParams.contains(pitchMod))
        XCTAssertFalse(full.contains { $0?.moduleID != source && $0?.paramIndex == pitchMod })
        assertNoParameterTwice(full)
    }

    /// Tabela „gałka modulacji → wejście" zgadza się z układem modułów: mała gałka leży
    /// zawsze tuż przy gnieździe, które skaluje.
    func testModulationInputsMatchTheModuleLayout() {
        let reach: CGFloat = 9 // gniazdo i gałka modulacji dzieli ok. 8 pt
        for (typeID, inputs) in G2AudibilityMap.modulationInputs {
            guard let ui = ModuleUIDatabase.shared.uiDef(forID: typeID) else { continue }
            for (param, input) in inputs {
                guard let knob = ui.knobs.first(where: { $0.codeRef == param }) else {
                    XCTFail("module \(typeID): no knob \(param) in the layout")
                    continue
                }
                // Gniazdo leży na lewo od gałki i niżej niż jej górny brzeg.
                let sockets = ui.inputs.filter { socket in
                    (0 ... reach).contains(knob.xPt - socket.xPt) && (0 ... reach).contains(socket.yPt - knob.yPt)
                }
                XCTAssertEqual(sockets.map(\.codeRef), [input], "module \(typeID), knob \(param)")
            }
        }
    }

    /// Jak w fabryce: każdy moduł na stronie „1" swojej litery, parametry w kolejności z modułu.
    func testEachModuleLandsOnThePageOfItsGroup() throws {
        let board = try G2KnobAutoAssign.plan(for: patch(), options: .autoAssign)
        XCTAssertEqual(pages(of: ModuleID.osc, in: board), [Page.a1])
        XCTAssertEqual(pages(of: ModuleID.lfo, in: board), [Page.b1])
        XCTAssertEqual(pages(of: ModuleID.env, in: board), [Page.c1])
        XCTAssertEqual(pages(of: ModuleID.filter, in: board), [Page.d1])
        XCTAssertEqual(pages(of: ModuleID.reverb, area: .fx, in: board), [Page.e1])

        let envParams = knobs(of: ModuleID.env, in: board).map(\.param)
        XCTAssertEqual(envParams, envParams.sorted(), "parameters keep the module's order")
        let adsr = try ["Attack", "Decay", "Sustain", "Release"].map { try param($0, of: "EnvADSR") }
        XCTAssertEqual(Set(envParams), Set(adsr), "only the main envelope parameters")
        assertNoParameterTwice(board)
    }

    /// Wyjścia (zmiana Destination potrafi uciszyć patch) i moduł bez kabli nie dostają gałek.
    func testOutputsAndUnconnectedModulesAreSkipped() throws {
        let board = try G2KnobAutoAssign.plan(for: patch(), options: .autoAssign)
        XCTAssertTrue(knobs(of: ModuleID.out, in: board).isEmpty)
        XCTAssertTrue(knobs(of: ModuleID.fxOut, area: .fx, in: board).isEmpty)
        XCTAssertTrue(knobs(of: ModuleID.loose, in: board).isEmpty)
    }

    /// Moduł nazwany przez autora jest ważniejszy niż ten sam typ z nazwą domyślną.
    func testNamedModuleComesFirst() throws {
        let board = try G2KnobAutoAssign.plan(for: patch(secondEnvLabel: "AmpEnv"), options: .autoAssign)
        let named = knobs(of: ModuleID.env2, in: board).map(\.knob)
        let plain = knobs(of: ModuleID.env, in: board).map(\.knob)
        XCTAssertFalse(named.isEmpty)
        XCTAssertLessThan(try XCTUnwrap(named.max()), try XCTUnwrap(plain.min()))
    }

    /// Auto Assign zaczyna od pustej mapy — stare przypisanie znika.
    func testAutoAssignReplacesExistingMap() throws {
        var patch = try patch()
        patch.knobAssignments[119] = G2KnobAssignment(location: 1, moduleID: ModuleID.loose, paramIndex: 0)
        let board = G2KnobAutoAssign.plan(for: patch, options: .autoAssign)
        XCTAssertNil(board[119])
    }

    // MARK: - Fill Free Pages

    /// Istniejące przypisanie zostaje na miejscu, a jego parametr nie dostaje drugiej gałki.
    func testFillFreeKeepsExistingAndDoesNotDuplicate() throws {
        var patch = try patch()
        let freq = try param("Freq", of: "FltNord")
        let existing = G2KnobAssignment(location: 1, moduleID: ModuleID.filter, paramIndex: freq)
        patch.knobAssignments[G2KnobPages.knobIndex(page: Page.a1, slot: 7)] = existing
        let board = G2KnobAutoAssign.plan(for: patch, options: .fillFree)
        XCTAssertEqual(board[G2KnobPages.knobIndex(page: Page.a1, slot: 7)], existing)
        XCTAssertEqual(knobs(of: ModuleID.filter, in: board).filter { $0.param == freq }.count, 1)
        XCTAssertFalse(knobs(of: ModuleID.env, in: board).isEmpty, "free pages still get filled")
        assertNoParameterTwice(board)
    }

    // MARK: - Assign Wizard

    /// „Do grania": A1 = filtr, obwiednia, LFO i efekt z różnych modułów, bez dubli na innych stronach.
    func testPlayLivePutsMacrosOnA1() throws {
        let options = G2KnobAutoAssign.Options(purpose: .playLive)
        let board = try G2KnobAutoAssign.plan(for: patch(), options: options)
        let a1 = (0 ..< 8).compactMap { board[G2KnobPages.knobIndex(page: Page.a1, slot: $0)] }
        XCTAssertEqual(a1.count, 8)
        let expected = try [
            (ModuleID.filter, param("Freq", of: "FltNord")), (ModuleID.filter, param("Res", of: "FltNord")),
            (ModuleID.env, param("Attack", of: "EnvADSR")), (ModuleID.env, param("Decay", of: "EnvADSR")),
            (ModuleID.env, param("Release", of: "EnvADSR")), (ModuleID.lfo, param("Rate", of: "LfoA")),
        ]
        for (index, (moduleID, param)) in expected.enumerated() {
            XCTAssertEqual(a1[index].moduleID, moduleID)
            XCTAssertEqual(a1[index].paramIndex, param)
        }
        XCTAssertEqual(a1[6].location, PatchArea.fx.rawValue)
        XCTAssertEqual(a1[6].paramIndex, try param("DryWet", of: "Reverb"))
        XCTAssertEqual(a1[7].moduleID, ModuleID.osc, "the oscillator shape fills the last macro")
        XCTAssertEqual(pages(of: ModuleID.osc, in: board).subtracting([Page.a1]), [Page.a2],
                       "the rest of the oscillator moves to A2")
        assertNoParameterTwice(board)
    }

    func testOnlyChosenGroupsGetKnobs() throws {
        let options = G2KnobAutoAssign.Options(groups: [2])
        let board = try G2KnobAutoAssign.plan(for: patch(), options: options)
        let used = Set(board.indices.filter { board[$0] != nil }.map { $0 / G2KnobPages.knobsPerPage })
        XCTAssertEqual(used, [Page.c1])
    }

    /// Every parameter of OscB: the buttons under the knobs take no places, so one page is enough.
    /// A module with more than eight knobs goes on to the next page of its group.
    func testAllParametersSpillToTheNextPageOfTheGroup() throws {
        let options = G2KnobAutoAssign.Options(depth: .all)
        let osc = try knobs(of: ModuleID.osc, in: G2KnobAutoAssign.plan(for: patch(), options: options))
        XCTAssertEqual(osc.map(\.param), [0, 1, 3, 8, 6, 7, 5, 9])
        XCTAssertEqual(Set(osc.map { $0.knob / G2KnobPages.knobsPerPage }), [Page.a1])

        var mixed = try patch()
        mixed.voiceModules[0] = try module(ModuleID.osc, "MixStereo", label: "Main mix")
        let mixer = knobs(of: ModuleID.osc, in: G2KnobAutoAssign.plan(for: mixed, options: options))
        XCTAssertEqual(mixer.count, 13)
        XCTAssertEqual(Set(mixer.map { $0.knob / G2KnobPages.knobsPerPage }), [Page.a1, Page.a2])
    }

    // MARK: - Sekwencery

    private enum SeqID {
        static let first = 20, second = 21
    }

    /// Patch z dwoma SeqLev podpiętymi do wyjścia.
    private func sequencerPatch() throws -> G2Patch {
        var patch = try patch()
        patch.voiceModules += try [module(SeqID.first, "SeqLev"), module(SeqID.second, "SeqLev", label: "Melody")]
        patch.voiceCables += [cable(SeqID.first, ModuleID.out, 0), cable(SeqID.second, ModuleID.filter, 1)]
        return patch
    }

    /// 16 kroków = dwie pełne strony; przycisk pod gałką kroku (Evnt) dokłada panel sam.
    func testSequencerStepsFillTwoPages() throws {
        let board = try G2KnobAutoAssign.plan(for: sequencerPatch(), options: .autoAssign)
        let steps = knobs(of: SeqID.second, in: board)
        XCTAssertEqual(steps.count, 16)
        XCTAssertEqual(Set(steps.map { $0.knob / G2KnobPages.knobsPerPage }).count, 2)
        let step1 = try param("Seq1Step1", of: "SeqLev")
        XCTAssertNotNil(try ModuleParameterLinks.buttonParameter(moduleTypeID: def("SeqLev").id, knobParameter: step1),
                        "the step knob brings its own button")
    }

    func testSequencersCanBeLeftOut() throws {
        let options = G2KnobAutoAssign.Options(includeSequencers: false)
        let board = try G2KnobAutoAssign.plan(for: sequencerPatch(), options: options)
        XCTAssertTrue(knobs(of: SeqID.first, in: board).isEmpty)
        XCTAssertTrue(knobs(of: SeqID.second, in: board).isEmpty)
        XCTAssertFalse(knobs(of: ModuleID.lfo, in: board).isEmpty, "LFO page B stays")
    }

    /// Kreator pokazuje listę sekwencerów; odznaczony nie dostaje gałek.
    func testChosenSequencersOnly() throws {
        let patch = try sequencerPatch()
        let list = G2KnobAutoAssign.sequencers(in: patch)
        XCTAssertEqual(list.map(\.name), ["SeqLev1", "Melody"])
        let options = G2KnobAutoAssign.Options(excludedModules: [list[0].ref])
        let board = G2KnobAutoAssign.plan(for: patch, options: options)
        XCTAssertTrue(knobs(of: SeqID.first, in: board).isEmpty)
        XCTAssertEqual(knobs(of: SeqID.second, in: board).count, 16)
    }

    /// Same sekwencery, bez części A–E, to też wybór (#243); żaden sekwencer — już nie.
    func testSequencersAloneCanBeAssigned() throws {
        let patch = try sequencerPatch()
        let list = G2KnobAutoAssign.sequencers(in: patch)
        var options = G2KnobAutoAssign.Options(groups: [], excludedModules: [list[0].ref])
        XCTAssertTrue(options.choosesAnything(in: patch))
        let board = G2KnobAutoAssign.plan(for: patch, options: options)
        XCTAssertEqual(knobs(of: SeqID.second, in: board).count, 16)
        XCTAssertEqual(board.compactMap { $0 }.count, 16)

        options.excludedModules = Set(list.map(\.ref))
        XCTAssertFalse(options.choosesAnything(in: patch))
        options.excludedModules = []
        options.includeSequencers = false
        XCTAssertFalse(options.choosesAnything(in: patch))
        XCTAssertFalse(G2KnobAutoAssign.Options(groups: []).choosesAnything(in: G2Patch()))
    }

    // MARK: - Edytor

    /// Jeden ⌘Z cofa całe przypisanie; podgląd liczy to samo, co potem robi przycisk.
    func testStateAppliesPlanAsOneUndoStep() throws {
        let state = PatchState()
        state.undoManager.groupsByEvent = false
        state.slots = try [patch()]
        let preview = try XCTUnwrap(state.knobAutoAssignPreview(.autoAssign))
        state.undoManager.beginUndoGrouping()
        let changed = state.autoAssignKnobs(.autoAssign)
        state.undoManager.endUndoGrouping()
        XCTAssertGreaterThan(changed, 0)
        XCTAssertEqual(changed, preview.changedKnobs)
        XCTAssertEqual(state.slots[0].knobAssignments.compactMap { $0 }.count, preview.assignedKnobs)
        state.undoManager.undo()
        XCTAssertTrue(state.slots[0].knobAssignments.allSatisfy { $0 == nil })
    }

    /// „Clear Selected": zaznaczone gałki znikają, reszta zostaje, ⌘Z przywraca wszystko.
    func testClearSelectedKnobsIsOneUndoStep() throws {
        let state = PatchState()
        state.undoManager.groupsByEvent = false
        state.slots = try [patch()]
        state.undoManager.beginUndoGrouping()
        state.autoAssignKnobs(.autoAssign)
        state.undoManager.endUndoGrouping()
        let full = state.slots[0].knobAssignments
        let a1 = Set((0 ..< 8).map { G2KnobPages.knobIndex(page: 0, slot: $0) })
        state.undoManager.beginUndoGrouping()
        let cleared = state.clearKnobs(a1.union([119]))
        state.undoManager.endUndoGrouping()
        XCTAssertEqual(cleared, a1.filter { full[$0] != nil }.count, "empty knobs do not count")
        XCTAssertTrue(a1.allSatisfy { state.slots[0].knobAssignments[$0] == nil })
        XCTAssertEqual(state.slots[0].knobAssignments.compactMap { $0 }.count,
                       full.compactMap { $0 }.count - cleared)
        state.undoManager.undo()
        XCTAssertEqual(state.slots[0].knobAssignments, full)
    }

    func testGlobalPagesBlockAutoAssign() throws {
        let state = PatchState()
        state.slots = try [patch()]
        state.showsGlobalParameterPages = true
        XCTAssertFalse(state.canAutoAssignKnobs)
        XCTAssertEqual(state.autoAssignKnobs(.autoAssign), 0)
    }
}
