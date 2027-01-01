// ModuleNameTests.swift
// Nazwy modułów z literami spoza ASCII (#231): plik z „Renbäck_Torbjörn" tracił nazwę po
// otwarciu i zapisie, a „Głośny" wpisany w edytorze ginął po ponownym otwarciu.

@testable import G2Core
@testable import G2EditorCore
import XCTest

@MainActor
final class ModuleNameTests: XCTestCase {
    private func renamed(_ label: String) throws -> PatchState {
        let state = PatchState()
        state.startEmpty()
        let id = try XCTUnwrap(state.addModule(typeID: 7, area: .voice, column: 0, row: 0))
        state.renameModule(moduleID: id, label: label, area: .voice)
        return state
    }

    private func saved(_ patch: G2Patch) throws -> Data {
        try PatchParser.saveAll(originalData: PatchParser.emptyPatchFile, patches: [patch])
    }

    private func reopened(_ data: Data) throws -> String? {
        try PatchParser.parseFile(data: data).patches.first?.voiceModules.first?.label
    }

    /// 16 znaków, dwa spoza ASCII: w UTF-8 to 18 bajtów, w pliku Clavii równo 16.
    func testLatin1NameSurvivesSaveAndOpen() throws {
        let name = "Renbäck_Torbjörn"
        let data = try saved(renamed(name).slots[0])
        XCTAssertNotNil(try data.range(of: XCTUnwrap(name.data(using: .isoLatin1))), "bajty jak w plikach Clavii")
        XCTAssertEqual(try reopened(data), name)
        let again = try saved(XCTUnwrap(PatchParser.parseFile(data: data).patches.first))
        XCTAssertEqual(again, data, "drugi zapis nic nie zmienia")
    }

    /// Każdy bajt nazwy z pliku wraca do pliku, także ten bez kształtu na ekranie.
    func testEveryNameByteFromAFileSurvives() throws {
        let bytes: [UInt8] = [0x41, 0x80, 0x92, 0xA0, 0xE4, 0xFF]
        let name = try XCTUnwrap(String(bytes: bytes, encoding: .isoLatin1))
        var patch = try renamed("x").slots[0]
        patch.voiceModules[0].label = name
        XCTAssertEqual(try reopened(saved(patch)), name)
        XCTAssertEqual(G2UsbProtocol.claviaString(name), bytes + [0], "tak samo na kablu")
    }

    /// Liter spoza ISO-Latin1 plik nie pomieści: zostaje najbliższa łacińska, a czego się nie
    /// da zamienić, to spacja — jak przy nazwie patcha. Od razu na ekranie, nie dopiero w pliku.
    func testCharactersOutsideLatin1AreReplacedWhenTyped() throws {
        for (typed, expected) in [("Głośny", "Glosny"), ("Żółw", "Zólw"), ("A🎹B", "A B"),
                                  ("abcdefghijklmnopqrst", "abcdefghijklmnop"), ("a\u{0308}", "ä"), ("", "")]
        {
            let state = try renamed(typed)
            XCTAssertEqual(state.slots[0].voiceModules[0].label, expected)
            XCTAssertEqual(try reopened(saved(state.slots[0])) ?? "", expected)
        }
    }
}
