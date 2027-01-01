@testable import G2Core
@testable import G2EditorCore
import XCTest

/// "Keep in key on the G2": KeyQuant modules behind the note sequencers.
@MainActor
final class KeyQuantizerTests: XCTestCase {
    private let aMinor: Set<Int> = [9, 11, 0, 2, 4, 5, 7]
    private let dMinor: Set<Int> = [2, 4, 5, 7, 9, 10, 0]

    private func type(_ name: String) -> Int {
        ModuleDatabase.all.first { $0.shortName == name }!.id
    }

    private func makeState() -> PatchState {
        let state = PatchState()
        state.undoManager.groupsByEvent = false
        return state
    }

    private func build(_ state: PatchState, _ body: () -> Void) {
        state.undoManager.beginUndoGrouping()
        body()
        state.undoManager.endUndoGrouping()
        state.undoManager.removeAllActions()
    }

    private func add(_ name: String, to state: PatchState) -> Int {
        state.addModule(typeID: type(name), area: .voice)!
    }

    private func cable(_ state: PatchState, _ from: Int, _ output: String, _ to: Int, _ input: String, color: CableColor = .blue) {
        let modules = state.patch.voiceModules
        func def(_ id: Int) -> ModuleDef {
            ModuleDatabase.module(id: modules.first { $0.id == id }!.typeID)!
        }
        state.addCable(G2Cable(fromModule: from, fromConnector: def(from).outputs.firstIndex { $0.name == output }!, toModule: to,
                               toConnector: def(to).inputs.firstIndex { $0.name == input }!, color: color, area: .voice))
    }

    private func feeds(_ state: PatchState, _ from: Int, _ to: Int, _ input: String) -> Bool {
        let target = state.patch.voiceModules.first { $0.id == to }!
        let index = ModuleDatabase.module(id: target.typeID)!.inputs.firstIndex { $0.name == input }!
        return G2SignalGraph(patch: state.patch, area: .voice).edges.contains { $0.fromModule == from && $0.toModule == to && $0.toInput == index }
    }

    private func quantizers(_ state: PatchState) -> [G2Module] {
        state.patch.voiceModules.filter { $0.typeID == KeyQuantizer.typeID }
    }

    // MARK: Keys

    func testKeysStartAtE() throws {
        let values = KeyQuantizer.values(keeping: [4, 9])
        XCTAssertEqual(values[0], 127)
        XCTAssertEqual(values[1], 0)
        let def = try XCTUnwrap(ModuleDatabase.module(id: KeyQuantizer.typeID))
        XCTAssertEqual(Set(values.filter { $0.key > 1 && $0.value == 1 }.map { def.paramNames[$0.key] }), ["E", "A"])
        let parameters = (0 ..< def.paramNames.count).map { KeyQuantizer.values(keeping: aMinor)[$0]! }
        XCTAssertEqual(KeyQuantizer.pitchClasses(in: parameters), aMinor)
    }

    func testTheKeyInUseStaysWhenTheNotesFit() {
        XCTAssertEqual(MusicalScale.naturalMinor.pitchClasses(root: 9), aMinor)
        let same = MusicalScale.matching(aMinor, root: 0, scale: .major)
        XCTAssertEqual(same?.root, 0)
        XCTAssertEqual(same?.scale, .major)
        let other = MusicalScale.matching(dMinor, root: 9, scale: .naturalMinor)
        XCTAssertEqual(other?.root, 2)
        XCTAssertEqual(other?.scale, .naturalMinor)
        XCTAssertNil(MusicalScale.matching([0, 1, 2], root: 0, scale: .major))
        for scale in MusicalScale.allCases {
            let found = MusicalScale.matching(scale.pitchClasses(root: 5), root: 0, scale: .chromatic)
            XCTAssertEqual(found.map { $0.scale.pitchClasses(root: $0.root) }, scale.pitchClasses(root: 5))
        }
    }

    // MARK: Adding and removing

    func testOneKeyQuantForAllPitchInputsOfASequencer() throws {
        let state = makeState()
        var ids: [Int] = []
        build(state) {
            ids = [add("SeqNote", to: state), add("OscB", to: state), add("OscB", to: state), add("EnvD", to: state), add("LevMult", to: state)]
            cable(state, ids[0], "Note", ids[1], "Pitch", color: .red)
            cable(state, ids[0], "Note", ids[2], "Pitch")
            cable(state, ids[0], "Trig", ids[3], "Trig")
            cable(state, ids[0], "Note", ids[4], "Mod")
        }
        let before = state.patch
        XCTAssertFalse(state.keyQuantizerRoutes(slot: 0, area: .voice).isComplete)
        state.addKeyQuantizers(slot: 0, keeping: aMinor)
        let quantizer = try XCTUnwrap(quantizers(state).first)
        XCTAssertEqual(quantizers(state).count, 1)
        XCTAssertTrue(feeds(state, ids[0], quantizer.id, "In"))
        XCTAssertTrue(feeds(state, quantizer.id, ids[1], "Pitch"))
        XCTAssertTrue(feeds(state, quantizer.id, ids[2], "Pitch"))
        XCTAssertTrue(feeds(state, ids[0], ids[3], "Trig"))
        XCTAssertTrue(feeds(state, ids[0], ids[4], "Mod")) // not a pitch: stays as it was
        XCTAssertFalse(feeds(state, ids[0], ids[1], "Pitch"))
        XCTAssertEqual(state.patch.voiceCables.first { $0.toModule == ids[1] }?.color, .red)
        for variation in 0 ..< G2Patch.initVariation {
            XCTAssertEqual(KeyQuantizer.pitchClasses(in: quantizer.parameterVariations[variation]), aMinor)
        }
        XCTAssertTrue(state.keyQuantizerRoutes(slot: 0, area: .voice).isComplete)

        // Nothing more to add.
        state.addKeyQuantizers(slot: 0, keeping: aMinor)
        XCTAssertEqual(quantizers(state).count, 1)

        let added = state.patch
        state.removeKeyQuantizers(slot: 0)
        XCTAssertTrue(quantizers(state).isEmpty)
        XCTAssertTrue(feeds(state, ids[0], ids[1], "Pitch"))
        XCTAssertTrue(feeds(state, ids[0], ids[2], "Pitch"))
        XCTAssertEqual(state.patch.voiceCables.first { $0.toModule == ids[1] }?.color, .red)
        XCTAssertEqual(state.patch.voiceCables.count, before.voiceCables.count)

        state.undoManager.undo()
        XCTAssertEqual(Set(state.patch.voiceCables.map(\.toModule)), Set(added.voiceCables.map(\.toModule)))
        XCTAssertEqual(quantizers(state).count, 1)
        state.undoManager.undo()
        XCTAssertTrue(quantizers(state).isEmpty)
        XCTAssertTrue(feeds(state, ids[0], ids[1], "Pitch"))
    }

    /// #261: the cables reached the G2 first and the keys one by one, so it played wrong notes for seconds. Now one
    /// change with the module, its keys and its cables, and the running pattern is not started again.
    func testItGoesToTheG2AsOneChangeWithItsKeys() throws {
        let state = makeState()
        build(state) {
            let ids = [add("SeqNote", to: state), add("OscB", to: state)]
            cable(state, ids[0], "Note", ids[1], "Pitch")
        }
        var sent: [G2Patch] = []
        state.onLiveStructureChange = { _, patch in sent.append(patch) }
        state.onLiveParameterChange = { _, _, _, _, _, _ in XCTFail("the keys belong to the new module") }
        state.onClockRestart = { _, _, _, _ in XCTFail("the pattern goes on") }
        let before = state.patch

        state.addKeyQuantizers(slot: 0, keeping: aMinor)
        XCTAssertEqual(sent.count, 1)
        let quantizer = try XCTUnwrap(sent.first?.voiceModules.first { $0.typeID == KeyQuantizer.typeID })
        XCTAssertEqual(KeyQuantizer.pitchClasses(in: quantizer.parameters), aMinor)
        XCTAssertEqual(sent.first?.voiceCables.count, 2)
        let kept = state.patch
        state.undoManager.undo()
        XCTAssertEqual(state.patch, before)
        state.undoManager.redo()
        XCTAssertEqual(state.patch, kept)

        sent = []
        state.removeKeyQuantizers(slot: 0)
        XCTAssertEqual(sent.count, 1)
        XCTAssertTrue(quantizers(state).isEmpty)
        state.undoManager.undo()
        XCTAssertEqual(state.patch, kept)
    }

    func testItStandsAfterWhatMovesTheMelodyAndBeforeTheGlide() throws {
        let state = makeState()
        var ids: [Int] = []
        build(state) {
            ids = [add("SeqNote", to: state), add("SeqNote", to: state), add("LfoC", to: state), add("Mix2-1A", to: state), add("Glide", to: state), add("OscB", to: state)]
            cable(state, ids[0], "Note", ids[1], "Note")
            cable(state, ids[1], "Note", ids[3], "In1")
            cable(state, ids[2], "Out", ids[3], "In2")
            cable(state, ids[3], "Out", ids[4], "In")
            cable(state, ids[4], "Out", ids[5], "Pitch")
        }
        state.addKeyQuantizers(slot: 0, keeping: aMinor)
        let quantizer = try XCTUnwrap(quantizers(state).first)
        XCTAssertEqual(quantizers(state).count, 1)
        XCTAssertTrue(feeds(state, ids[3], quantizer.id, "In"))
        XCTAssertTrue(feeds(state, quantizer.id, ids[4], "In"))
    }

    func testBeforeAMixerWithAnOscillatorInItAndBeforeALevAdd() throws {
        for name in ["Mix2-1A", "LevAdd"] {
            let state = makeState()
            var ids: [Int] = []
            build(state) {
                ids = [add("SeqNote", to: state), add("OscC", to: state), add(name, to: state), add("OscB", to: state)]
                cable(state, ids[0], "Note", ids[2], name == "LevAdd" ? "In" : "In1")
                if name != "LevAdd" { cable(state, ids[1], "Out", ids[2], "In2") }
                cable(state, ids[2], "Out", ids[3], "Pitch")
            }
            state.addKeyQuantizers(slot: 0, keeping: aMinor)
            let quantizer = try XCTUnwrap(quantizers(state).first, name)
            XCTAssertTrue(feeds(state, ids[0], quantizer.id, "In"), name)
            XCTAssertTrue(feeds(state, ids[2], ids[3], "Pitch"), name)
        }
    }

    func testCablesFromInputToInputAreKept() {
        let state = makeState()
        var ids: [Int] = []
        build(state) {
            ids = [add("SeqNote", to: state), add("OscB", to: state), add("OscB", to: state)]
            cable(state, ids[0], "Note", ids[1], "Pitch")
            let pitch = ModuleDatabase.module(id: type("OscB"))!.inputs.firstIndex { $0.name == "Pitch" }!
            state.addCable(G2Cable(fromModule: ids[2], fromConnector: pitch, toModule: ids[1], toConnector: pitch, color: .blue, area: .voice, sourceIsOutput: false))
        }
        XCTAssertTrue(feeds(state, ids[0], ids[2], "Pitch"))
        state.addKeyQuantizers(slot: 0, keeping: aMinor)
        let id = quantizers(state)[0].id
        XCTAssertTrue(feeds(state, id, ids[1], "Pitch"))
        XCTAssertTrue(feeds(state, id, ids[2], "Pitch"))
        XCTAssertFalse(feeds(state, ids[0], ids[2], "Pitch"))
        state.removeKeyQuantizers(slot: 0)
        XCTAssertTrue(feeds(state, ids[0], ids[1], "Pitch"))
        XCTAssertTrue(feeds(state, ids[0], ids[2], "Pitch"))
    }

    func testAKeyQuantThatMakesItsOwnMelodyIsLeftAlone() {
        let state = makeState()
        build(state) {
            let ids = [add("SeqNote", to: state), add("KeyQuant", to: state), add("OscB", to: state)]
            state.setParameter(moduleID: ids[1], paramIndex: 0, value: 40, area: .voice)
            state.setParameter(moduleID: ids[1], paramIndex: 2, value: 1, area: .voice)
            cable(state, ids[0], "Note", ids[1], "In")
            cable(state, ids[1], "Out", ids[2], "Pitch")
        }
        XCTAssertEqual(state.keepInKeyRefusal(slot: 0), .noPitchCable)
        let before = state.patch
        state.setQuantizedNotes(slot: 0, to: aMinor)
        state.removeKeyQuantizers(slot: 0)
        XCTAssertEqual(state.patch, before)
    }

    func testRefusals() {
        let state = makeState()
        build(state) { _ = add("SeqNote", to: state) }
        XCTAssertEqual(state.keepInKeyRefusal(slot: 0), .noPitchCable)
        XCTAssertEqual(state.keepInKeyRefusal(slot: 1), .otherSlot)
    }

    // MARK: Another scale, longer patterns

    func testAnotherScaleGoesToTheVariationsWithTheSameNotes() {
        let state = makeState()
        build(state) {
            let ids = [add("SeqNote", to: state), add("OscB", to: state)]
            cable(state, ids[0], "Note", ids[1], "Pitch")
        }
        state.addKeyQuantizers(slot: 0, keeping: aMinor)
        let id = quantizers(state)[0].id
        // Variation 3 gets F sharp as well.
        state.writeEverywhere(slot: 0, area: .voice, moduleID: id, values: [:])
        state.slots[0].setParameter(moduleID: id, paramIndex: 4, value: 1, in: .voice, variation: 2)
        var sent: [Int] = []
        state.onLiveParameterChange = { _, _, _, _, value, _ in sent.append(value) }
        state.undoManager.beginUndoGrouping()
        state.setQuantizedNotes(slot: 0, to: dMinor)
        state.undoManager.endUndoGrouping()
        func notes(_ variation: Int) -> Set<Int> {
            KeyQuantizer.pitchClasses(in: quantizers(state)[0].parameterVariations[variation])
        }
        XCTAssertEqual(KeyQuantizer.pitchClasses(in: quantizers(state)[0].parameters), dMinor)
        XCTAssertEqual(notes(0), dMinor)
        XCTAssertEqual(notes(7), dMinor)
        XCTAssertEqual(notes(2), aMinor.union([6]))
        // A minor → D minor: only B goes off and B flat on, in seven variations, the new key first.
        XCTAssertEqual(sent, Array(repeating: 1, count: 7) + Array(repeating: 0, count: 7))
        state.undoManager.undo()
        XCTAssertEqual(notes(0), aMinor)
        XCTAssertEqual(notes(7), aMinor)
        XCTAssertEqual(quantizers(state).count, 1)
    }

    func testALongerPatternKeepsItsKeyQuant() throws {
        let state = makeState()
        var ids: [Int] = []
        build(state) {
            ids = [add("ClkGen", to: state), add("SeqNote", to: state), add("OscB", to: state)]
            cable(state, ids[0], "1/16", ids[1], "Clk", color: .yellow)
            cable(state, ids[1], "Note", ids[2], "Pitch")
        }
        state.addKeyQuantizers(slot: 0, keeping: aMinor)
        let part = try XCTUnwrap(state.addSequencerPart(slot: 0, area: .voice, sequencerID: ids[1]))
        let quantizer = quantizers(state)[0].id
        XCTAssertTrue(feeds(state, part, quantizer, "In"))
        XCTAssertTrue(feeds(state, quantizer, ids[2], "Pitch"))
        XCTAssertTrue(state.keyQuantizerRoutes(slot: 0, area: .voice).isComplete)
        XCTAssertNotNil(state.sequencerChain(slot: 0, area: .voice, containing: part))
    }
}
