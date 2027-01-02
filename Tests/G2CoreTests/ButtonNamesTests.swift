// ButtonNamesTests.swift
// Names on the buttons of mixers, switches and constants: read, written, sent, undone.

@testable import G2Core
@testable import G2EditorCore
import XCTest

final class ButtonNamesTests: XCTestCase {
    /// Mix4-1C of a factory patch.
    private func entry(_ names: [(Int, String)]) -> [UInt8] {
        names.flatMap { parameter, name in
            [1, 8, UInt8(parameter)] + Array(name.utf8) + Array(repeating: 0, count: 7 - name.utf8.count)
        }
    }

    func testNamesOfAMixerAreReadAndWrittenAsTheyWere() throws {
        let content = entry([(4, "Osc1Lev"), (5, "Kick"), (6, ""), (7, "Ch 4")])
        let names = try XCTUnwrap(G2ButtonNames(typeID: 123, content: content))
        XCTAssertEqual((4 ... 7).map { names.names(of: $0) }, [["Osc1Lev"], ["Kick"], [""], ["Ch 4"]])
        XCTAssertNil(names.names(of: 0))
        XCTAssertEqual(names.content, content)
    }

    func testEveryTypeStartsWithThePrintedNames() throws {
        XCTAssertEqual(G2ButtonNames(typeID: 123)?.names(of: 5), ["Ch 2"])
        XCTAssertEqual(G2ButtonNames(typeID: 79)?.names(of: 0), ["In 1", "In 2", "In 3", "In 4"])
        XCTAssertNil(G2ButtonNames(typeID: 7))
        for definition in ModuleDatabase.all where G2ButtonNames.hasNames(typeID: definition.id) {
            let names = try XCTUnwrap(G2ButtonNames(typeID: definition.id), definition.shortName)
            XCTAssertEqual(G2ButtonNames(typeID: definition.id, content: names.content), names, definition.shortName)
            for parameter in 0 ..< definition.paramNames.count {
                for name in names.names(of: parameter) ?? [] { XCTAssertFalse(name.isEmpty, definition.shortName) }
            }
        }
    }

    func testBrokenEntriesKeepWhatCanBeRead() throws {
        let content = Array(entry([(4, "Kick"), (5, "Snare")]).dropLast(3))
        let names = try XCTUnwrap(G2ButtonNames(typeID: 123, content: content))
        XCTAssertEqual((4 ... 7).map { names.names(of: $0) }, [["Kick"], ["Ch 2"], ["Ch 3"], ["Ch 4"]])
        XCTAssertEqual(G2ButtonNames(typeID: 100, content: [1, 200, 0, 5]), G2ButtonNames(typeID: 100))
    }

    func testNamesAreCutToWhatFits() {
        XCTAssertEqual(G2ButtonNames.clean("  Bassdrum 1"), "Bassdru")
        XCTAssertEqual(G2ButtonNames.clean("Łąka"), "Laka")
    }

    @MainActor
    private func state(typeID: Int) throws -> (PatchState, Int) {
        let state = PatchState()
        state.newPatch()
        let id = try XCTUnwrap(state.addModule(typeID: typeID, area: .voice, column: 0, row: 0))
        state.undoManager.removeAllActions()
        return (state, id)
    }

    @MainActor
    private func name(_ state: PatchState, _ id: Int, _ parameter: Int) -> [String]? {
        guard let module = state.patch.voiceModules.first(where: { $0.id == id }) else { return nil }
        return state.patch.buttonNames(of: module, in: .voice)?.names(of: parameter)
    }

    @MainActor
    func testEditNameGoesToTheG2AndCanBeUndone() throws {
        let (state, id) = try state(typeID: 123)
        let before = state.patch
        state.setButtonName("HiHat", moduleID: id, paramIndex: 5, position: 0, area: .voice)
        XCTAssertEqual(name(state, id, 5), ["HiHat"])
        XCTAssertEqual(name(state, id, 4), ["Ch 1"])
        let sent = G2PatchDiff.between(before, state.patch).labelsToWrite
        XCTAssertEqual(sent.map(\.moduleID), [id])
        let named = state.patch
        state.undoManager.undo()
        XCTAssertEqual(name(state, id, 5), ["Ch 2"])
        XCTAssertEqual(G2PatchDiff.between(named, state.patch).labelsToWrite.count, 1, "the G2 gets the old name")
        state.undoManager.redo()
        XCTAssertEqual(name(state, id, 5), ["HiHat"])
        state.setButtonName("", moduleID: id, paramIndex: 5, position: 0, area: .voice)
        XCTAssertEqual(name(state, id, 5), ["Ch 2"])
    }

    @MainActor
    func testOnePositionOfASwitch() throws {
        let (state, id) = try state(typeID: 79)
        state.setButtonName("Saw", moduleID: id, paramIndex: 0, position: 2, area: .voice)
        XCTAssertEqual(name(state, id, 0), ["In 1", "In 2", "Saw", "In 4"])
        let module = try XCTUnwrap(state.patch.voiceModules.first { $0.id == id })
        let options = G2ParameterText.buttonOptions(moduleTypeID: 79, paramIndex: 0,
                                                    names: state.patch.buttonNames(of: module, in: .voice))
        XCTAssertEqual(options?.text(for: 2), "Saw")
    }

    @MainActor
    func testReplacedModuleKeepsNamesOrDropsTheEntry() throws {
        var patch = G2Patch()
        patch.voiceModules = [G2Module(id: 3, typeID: 123, area: .voice)]
        patch.setLabelContent(entry([(4, "Kick"), (5, "Snare"), (6, "Ch 3"), (7, "HiHat")]), moduleID: 3, in: .voice)
        var mixer = patch
        mixer.voiceModules[0] = G2Module(id: 3, typeID: 194, area: .voice)
        mixer.carryButtonNames(moduleID: 3, from: 123, in: .voice)
        let names = try XCTUnwrap(mixer.buttonNames(of: mixer.voiceModules[0], in: .voice))
        XCTAssertEqual([names.names(of: 1), names.names(of: 3)], [["Kick"], ["Snare"]])
        var other = patch
        other.voiceModules[0] = G2Module(id: 3, typeID: 7, area: .voice)
        other.carryButtonNames(moduleID: 3, from: 123, in: .voice)
        XCTAssertNil(other.labelContent(moduleID: 3, in: .voice))
    }

    /// Every name in the factory patches comes back from our writing byte for byte.
    func testFactoryNamesSurvive() throws {
        let folder = NSHomeDirectory()
            + "/Developer/G2-reference/Ptches pch2 i prf2/nordmodulareditor.com/patches/G2 Factory presets"
        let files = (FileManager.default.enumerator(atPath: folder)?.allObjects as? [String] ?? [])
            .filter { $0.hasSuffix(".pch2") || $0.hasSuffix(".prf2") }
        try XCTSkipIf(files.isEmpty, "No reference patches")
        var read = 0
        for file in files {
            for patch in (try? PatchParser.parse(url: URL(fileURLWithPath: folder + "/" + file))) ?? [] {
                for area in PatchArea.allCases {
                    for module in patch.modules(in: area) {
                        guard let names = patch.buttonNames(of: module, in: area),
                              let content = patch.labelContent(moduleID: module.id, in: area) else { continue }
                        read += 1
                        let again = G2ButtonNames(typeID: module.typeID, content: names.content)
                        XCTAssertEqual(again, names, file)
                        XCTAssertEqual(names.content.count, content.count, file)
                    }
                }
            }
        }
        XCTAssertGreaterThan(read, 2500)
    }
}
