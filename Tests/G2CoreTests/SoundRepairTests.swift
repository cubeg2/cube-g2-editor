// SoundRepairTests.swift
// „Repair sound", „Clean" i składowe Timbre: co który suwak rusza, a czego nie.

@testable import G2Core
@testable import G2EditorCore
import MutatorCore
import XCTest

@MainActor
final class SoundRepairTests: XCTestCase {
    /// Patch z modułów i kabli „Nazwa.Wyjście → Nazwa.Wejście"; numery modułów od 1.
    private struct Bench {
        var patch = G2Patch()
        private var ids: [String: (id: Int, def: ModuleDef)] = [:]

        mutating func add(_ label: String, _ type: String, _ values: [String: Int] = [:]) throws {
            let def = try XCTUnwrap(ModuleDatabase.module(shortName: type))
            let id = ids.count + 1
            var module = G2Module(id: id, typeID: def.id, area: .voice)
            module.parameters = def.paramNames.map { values[$0] ?? ($0 == "Active" || $0 == "Kbt" ? 1 : 0) }
            module.parameterVariations = Array(repeating: module.parameters, count: 10)
            patch.voiceModules.append(module)
            ids[label] = (id, def)
        }

        mutating func wire(_ from: String, _ output: String, _ to: String, _ input: String) throws {
            let source = try XCTUnwrap(ids[from]), target = try XCTUnwrap(ids[to])
            try patch.voiceCables.append(G2Cable(
                fromModule: source.id, fromConnector: XCTUnwrap(source.def.outputs.firstIndex { $0.name == output }),
                toModule: target.id, toConnector: XCTUnwrap(target.def.inputs.firstIndex { $0.name == input }),
                color: .red, area: .voice
            ))
        }

        func key(_ label: String, _ param: String) throws -> G2Individual.Key {
            let entry = try XCTUnwrap(ids[label])
            return try G2Individual.Key(area: .voice, moduleID: entry.id,
                                        paramIndex: XCTUnwrap(entry.def.paramNames.firstIndex(of: param)))
        }

        var sound: G2Individual {
            G2Mutator.individual(from: patch, variation: 0, genome: G2MutatorGenome(patch: patch))
        }

        func repaired(_ kind: G2SoundRepair.Kind, _ amount: Double = 1) -> G2Individual {
            G2SoundRepair(patch: patch, sound: sound).apply(.init([kind: amount]))
        }
    }

    /// Dwa oscylatory i szum w mikserze, filtr, delay i LFO na filtrze.
    private func bench() throws -> Bench {
        var bench = Bench()
        try bench.add("Osc", "OscB", ["FreqCoarse": 64, "FreqFine": 64, "FmAmount": 110])
        try bench.add("Osc2", "OscB", ["FreqCoarse": 65, "FreqFine": 100])
        try bench.add("Noise", "Noise")
        try bench.add("Mix", "Mix4-1B", ["Lev1": 100, "Lev2": 90, "Lev3": 80])
        try bench.add("Drive", "Overdrive", ["Amount": 100])
        try bench.add("Flt", "FltClassic", ["Freq": 100, "Res": 90, "PitchMod": 80])
        try bench.add("Lfo", "LfoA", ["Rate": 60])
        try bench.add("Delay", "DelayA", ["DryWet": 70, "FB": 120])
        try bench.add("Out", "2-Out")
        try bench.wire("Osc2", "Out", "Osc", "FmMod")
        try bench.wire("Osc", "Out", "Mix", "In1")
        try bench.wire("Osc2", "Out", "Mix", "In2")
        try bench.wire("Noise", "Out", "Mix", "In3")
        try bench.wire("Mix", "Out", "Drive", "In")
        try bench.wire("Drive", "Out", "Flt", "In")
        try bench.wire("Lfo", "Out", "Flt", "PitchVar")
        try bench.wire("Flt", "Out", "Delay", "In")
        try bench.wire("Delay", "Out", "Out", "InL")
        return bench
    }

    private func changed(_ bench: Bench, _ kind: G2SoundRepair.Kind) -> Set<G2Individual.Key> {
        let (before, after) = (bench.sound, bench.repaired(kind))
        return Set(before.values.keys.filter { before[$0] != after[$0] })
    }

    func testEverySliderMovesOnlyItsKnobs() throws {
        let bench = try bench()
        XCTAssertEqual(changed(bench, .denoise),
                       try [bench.key("Mix", "Lev3"), bench.key("Osc", "FmAmount"), bench.key("Delay", "FB")])
        XCTAssertEqual(changed(bench, .soften),
                       try [bench.key("Drive", "Amount"), bench.key("Flt", "Res"), bench.key("Flt", "Freq")])
        XCTAssertEqual(changed(bench, .tune), try [bench.key("Osc2", "FreqFine"), bench.key("Osc2", "FreqCoarse")])
        XCTAssertEqual(changed(bench, .dry), try [bench.key("Delay", "DryWet")])
        XCTAssertEqual(changed(bench, .calm), try [bench.key("Flt", "PitchMod")])
    }

    func testAmountIsAShareOfTheWay() throws {
        let bench = try bench()
        let level = try bench.key("Mix", "Lev3")
        XCTAssertEqual(bench.repaired(.denoise, 0), bench.sound)
        XCTAssertEqual(try XCTUnwrap(bench.repaired(.denoise, 0.5)[level]), 40, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(bench.repaired(.denoise)[level]), 0, accuracy: 0.001)
    }

    /// Patch z samego szumu nie milknie, a szum przez „śpiewający" filtr to głos.
    func testNoiseThatIsTheVoiceStays() throws {
        var only = Bench()
        try only.add("Noise", "Noise")
        try only.add("Mix", "Mix4-1B", ["Lev1": 100])
        try only.add("Out", "2-Out")
        try only.wire("Noise", "Out", "Mix", "In1")
        try only.wire("Mix", "Out", "Out", "InL")
        XCTAssertEqual(only.repaired(.denoise), only.sound)

        var pipe = Bench()
        try pipe.add("Osc", "OscB")
        try pipe.add("Noise", "Noise")
        try pipe.add("Flt", "FltClassic", ["Freq": 60, "Res": 115])
        try pipe.add("Mix", "Mix4-1B", ["Lev1": 100, "Lev2": 100])
        try pipe.add("Out", "2-Out")
        try pipe.wire("Noise", "Out", "Flt", "In")
        try pipe.wire("Flt", "Out", "Mix", "In1")
        try pipe.wire("Osc", "Out", "Mix", "In2")
        try pipe.wire("Mix", "Out", "Out", "InL")
        XCTAssertEqual(try pipe.repaired(.denoise)[pipe.key("Mix", "Lev1")], 100)
    }

    /// Szum w pętli z opóźnieniem to struna: poziom powrotu zostaje, a obok oscylator.
    func testNoiseInADelayLoopIsAString() throws {
        var bench = Bench()
        try bench.add("Osc", "OscB")
        try bench.add("Noise", "Noise")
        try bench.add("Mix", "Mix4-1B", ["Lev1": 100, "Lev2": 100])
        try bench.add("Dly", "DlySingleA", ["Time": 20])
        try bench.add("Sum", "Mix4-1B", ["Lev1": 100, "Lev2": 100])
        try bench.add("Out", "2-Out")
        try bench.wire("Noise", "Out", "Mix", "In1")
        try bench.wire("Dly", "Out", "Mix", "In2")
        try bench.wire("Mix", "Out", "Dly", "In")
        try bench.wire("Dly", "Out", "Sum", "In1")
        try bench.wire("Osc", "Out", "Sum", "In2")
        try bench.wire("Sum", "Out", "Out", "InL")
        XCTAssertEqual(try bench.repaired(.denoise)[bench.key("Sum", "Lev1")], 100)
    }

    /// Pogłos na wysyłce ścisza się w mikserze, bo jego DryWet na zero dałby drugi czysty dźwięk.
    func testDryTurnsDownAReturnChannel() throws {
        var bench = Bench()
        try bench.add("Osc", "OscB")
        try bench.add("Rev", "Reverb", ["DryWet": 127])
        try bench.add("Mix", "Mix4-1B", ["Lev1": 100, "Lev2": 90])
        try bench.add("Out", "2-Out")
        try bench.wire("Osc", "Out", "Mix", "In1")
        try bench.wire("Osc", "Out", "Rev", "InL")
        try bench.wire("Rev", "OutL", "Mix", "In2")
        try bench.wire("Mix", "Out", "Out", "InL")
        let dry = bench.repaired(.dry)
        XCTAssertEqual(try dry[bench.key("Rev", "DryWet")], 127)
        XCTAssertEqual(try dry[bench.key("Mix", "Lev1")], 100)
        XCTAssertEqual(try dry[bench.key("Mix", "Lev2")], 0)
    }

    /// LFO bez gałki głębokości przy wejściu ścisza się w mikserze po drodze; pętla nie wiesza liczenia.
    func testCalmFindsTheLFOLevelAndLoopsEnd() throws {
        var bench = Bench()
        try bench.add("Osc", "OscB")
        try bench.add("Lfo", "LfoA")
        try bench.add("Env", "Constant", ["Level": 64])
        try bench.add("Mix", "Mix4-1B", ["Lev1": 100, "Lev2": 100, "Lev3": 50])
        try bench.add("Out", "2-Out")
        try bench.wire("Lfo", "Out", "Mix", "In1")
        try bench.wire("Env", "Out", "Mix", "In2")
        try bench.wire("Mix", "Out", "Mix", "In3")
        try bench.wire("Mix", "Out", "Osc", "Pitch")
        try bench.wire("Osc", "Out", "Out", "InL")
        XCTAssertEqual(changed(bench, .calm), try [bench.key("Mix", "Lev1")])
    }

    func testCleanStopsOnlyTheWayToNoise() throws {
        let bench = try bench()
        let genome = G2MutatorGenome(patch: bench.patch)
        let mother = bench.sound
        let level = try bench.key("Mix", "Lev3"), tone = try bench.key("Mix", "Lev1"), res = try bench.key("Flt", "Res")
        var noisy = mother
        for key in [level, tone, res] { noisy[key] = 120 }
        var clean = mother
        clean[level] = 10
        let child = { (sound: G2Individual, amount: Double) in
            G2MutatorAnchoring(patch: bench.patch, genome: genome,
                               anchors: G2MutatorAnchors(knobAssigned: false, clean: amount)).apply(sound, mother: mother)
        }
        XCTAssertEqual(child(noisy, 0), noisy)
        XCTAssertEqual(child(noisy, 1)[level], 80)
        XCTAssertEqual(child(noisy, 1)[res], 90)
        XCTAssertEqual(child(noisy, 1)[tone], 120, "głos zostaje wolny")
        XCTAssertEqual(try XCTUnwrap(child(noisy, 0.5)[level]), 100, accuracy: 0.001)
        XCTAssertEqual(child(clean, 1)[level], 10, "ciszej wolno")
    }

    // MARK: Składowe Timbre

    private func randomized(_ bench: Bench, _ weights: G2MutatorGroupWeights) -> G2Individual {
        var rng = SplitMix64(seed: 5)
        return G2Mutator.randomize(base: bench.sound, genome: G2MutatorGenome(patch: bench.patch),
                                   locks: G2MutatorLocks(enabled: 0xFF), groups: weights, using: &rng)[0]
    }

    func testFullPartsChangeNothingAndZeroStopsOnePart() throws {
        let bench = try bench()
        XCTAssertEqual(randomized(bench, .full), randomized(bench, G2MutatorGroupWeights([:], parts: [.dirt: 1])))
        let held = randomized(bench, G2MutatorGroupWeights([:], parts: [.dirt: 0]))
        for (label, param) in [("Drive", "Amount"), ("Drive", "Shape"), ("Drive", "Type"), ("Osc", "FmAmount")] {
            let key = try bench.key(label, param)
            XCTAssertEqual(held[key], bench.sound[key], "\(label).\(param)")
        }
        let filter = try bench.key("Flt", "Freq")
        XCTAssertNotEqual(held[filter], bench.sound[filter])
        XCTAssertTrue(G2MutatorGroupWeights([:], parts: [.dirt: 0]).hasTrimmedParts)
        XCTAssertFalse(G2MutatorProfile.timbre.weights.hasTrimmedParts)
    }

    func testPanelRemembersPartsAndClean() throws {
        let name = "SoundRepairTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let panels = PanelController(defaults: defaults)
        panels.mutatorPanelSettings.groupWeights[.dirt] = 0.2
        panels.mutatorPanelSettings.anchors.clean = 0.7
        let again = PanelController(defaults: defaults).mutatorPanelSettings
        XCTAssertEqual(again, panels.mutatorPanelSettings)
        XCTAssertEqual(again.groupWeights[.dirt], 0.2)
        XCTAssertEqual(again.anchors.clean, 0.7)
    }

    // MARK: Suwaki w oknie

    private func state() throws -> PatchState {
        let state = PatchState()
        state.slots = try [bench().patch]
        state.mutatorLocks = G2MutatorLocks(enabled: 0xFF)
        state.mutatorPanel = G2MutatorPanelSettings(onlyAudible: false, poolSize: 0)
        return state
    }

    private func repair(_ state: PatchState, _ kind: G2SoundRepair.Kind, _ amount: Double) {
        state.mutatorRepairSetAmount(kind, amount)
        state.mutatorRepairEndGesture()
    }

    func testSliderIsHeardInTheLitVariationAndSaveSettlesIt() throws {
        let state = try state()
        let box = G2MutatorBox(.variations, 2)
        state.mutatorSetFocus(box)
        let before = state.mutatorIndividual(at: box)
        repair(state, .denoise, 1)
        XCTAssertEqual(state.mutatorRepairAmount(.denoise), 1)
        XCTAssertTrue(state.mutatorDrawsAmount(box))
        XCTAssertEqual(state.mutatorIndividual(at: box), before, "nic nie zapisane")
        XCTAssertNil(state.mutatorAxisShownAmount, "to nie droga Amount")
        repair(state, .dry, 0.5)
        XCTAssertEqual(state.mutatorRepairAmount(.denoise), 1, "suwaki się sumują")

        state.mutatorStoreInPlace()
        XCTAssertNotEqual(state.mutatorIndividual(at: box), before)
        XCTAssertFalse(state.mutatorDrawsAmount(box))
        XCTAssertTrue(state.mutatorLit(box))
        XCTAssertEqual(state.mutatorRepairAmount(.denoise), 0)
        XCTAssertEqual(state.mutatorRepairAmount(.dry), 0)
    }

    func testZeroBringsTheSoundBackAndTemporaryKeepsTheSliders() throws {
        let state = try state()
        let original = state.mutatorHeardSound
        repair(state, .soften, 0.8)
        state.mutatorAxisStore()
        XCTAssertEqual(state.mutatorStorage[0], state.mutatorAmountSound)
        XCTAssertEqual(state.mutatorRepairAmount(.soften), 0.8)
        repair(state, .soften, 0)
        XCTAssertEqual(state.mutatorAmountSound, original)
    }

    func testSavingInMotherChildAndStorage() throws {
        let state = try state()
        state.mutatorMutate()
        for box in [G2MutatorBox.mother, .child(2)] {
            state.mutatorSetFocus(box)
            repair(state, .denoise, 1)
            let heard = state.mutatorAmountSound
            XCTAssertTrue(state.mutatorDrawsAmount(box))
            state.mutatorStoreInPlace()
            XCTAssertEqual(state.mutatorIndividual(at: box), heard)
            XCTAssertEqual(state.mutatorHeardSound, heard)
            XCTAssertEqual(state.mutatorHighlight, box)
            XCTAssertEqual(state.mutatorRepairAmount(.denoise), 0)
        }
    }

    /// Amount jedzie pod włączonym suwakiem naprawy, a klik w inną kratkę zeruje suwaki.
    func testRepairStaysOnTheMovingFaderAndAClickClearsIt() throws {
        let state = try state()
        state.mutatorMutate()
        state.mutatorSetFocus(.child(1))
        state.mutatorAxisSetAmount(0.4)
        state.mutatorAxisEndGesture()
        repair(state, .denoise, 1)
        XCTAssertEqual(state.mutatorAxisShownAmount, 0.4)
        state.mutatorAxisSetAmount(0.6)
        state.mutatorAxisEndGesture()
        XCTAssertEqual(state.mutatorRepairAmount(.denoise), 1)
        let level = try bench().key("Mix", "Lev3")
        XCTAssertEqual(try XCTUnwrap(state.mutatorAmountSound?[level]), 0, accuracy: 0.001)

        state.mutatorSetFocus(.child(3))
        XCTAssertEqual(state.mutatorRepairAmount(.denoise), 0)
        XCTAssertFalse(state.mutatorDrawsAmount(.child(3)))
    }

    func testUndoTakesTheWholeGestureBack() throws {
        let state = try state()
        state.mutatorMutate()
        state.mutatorSetFocus(.child(1))
        while state.undoManager.groupingLevel > 0 { state.undoManager.endUndoGrouping() }
        state.undoManager.groupsByEvent = false
        let before = state.mutatorHeardSound
        state.undoManager.beginUndoGrouping()
        state.mutatorRepairSetAmount(.denoise, 0.3)
        state.mutatorRepairSetAmount(.denoise, 1)
        state.mutatorRepairEndGesture()
        state.undoManager.endUndoGrouping()
        XCTAssertNotEqual(state.mutatorHeardSound, before)
        state.undoManager.undo()
        XCTAssertEqual(state.mutatorRepairAmount(.denoise), 0)
        XCTAssertEqual(state.mutatorHeardSound, before)
        XCTAssertEqual(state.mutatorHighlight, .child(1))
        state.undoManager.redo()
        XCTAssertEqual(state.mutatorRepairAmount(.denoise), 1)
    }
}
