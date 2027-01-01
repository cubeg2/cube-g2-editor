// ModuleSearchTests.swift
// Add Module (key M): which modules a few letters find, and in what order.

import G2Core
import XCTest

final class ModuleSearchTests: XCTestCase {
    private func names(_ text: String, recent: [Int] = [], in area: PatchArea = .voice) -> [String] {
        ModuleSearch.results(for: text, recent: recent, in: area).map(\.shortName)
    }

    private func id(_ name: String) throws -> Int {
        try XCTUnwrap(ModuleDatabase.module(shortName: name)).id
    }

    func testTheShortNameComesFirst() {
        XCTAssertEqual(names("oscb").first, "OscB")
        XCTAssertEqual(names("noise").first, "Noise", "the exact name before NoiseGate and OscNoise")
        XCTAssertTrue(names("noise").contains("OscNoise"))
        XCTAssertEqual(names("s&h").first, "S&H")
        XCTAssertTrue(names("mix").prefix(10).allSatisfy { $0.hasPrefix("Mix") })
    }

    func testSignsAndSpacesDoNotMatter() {
        XCTAssertEqual(names("2out").first, "2-Out")
        XCTAssertEqual(names("flt nord").first, "FltNord")
        XCTAssertEqual(names("FLTNORD").first, "FltNord")
        XCTAssertEqual(names("nord").first, "FltNord")
        XCTAssertEqual(names("sample hold").first, "S&H", "words of the full name")
    }

    func testRecentModulesWinAmongEqualMatches() throws {
        let recent = try [id("OscD"), id("FltNord")]
        XCTAssertEqual(names("osc", recent: recent).first, "OscD")
        XCTAssertEqual(names("oscb", recent: recent).first, "OscB", "but not over a better match")
        XCTAssertEqual(Array(names("", recent: recent).prefix(2)), ["OscD", "FltNord"])
        XCTAssertEqual(names("", recent: recent).count, ModuleDatabase.all.count - 1, "all but Fx-In")
    }

    func testOnlyModulesTheAreaTakes() {
        XCTAssertFalse(names("fx-in").contains("Fx-In"))
        XCTAssertEqual(names("fx-in", in: .fx).first, "Fx-In")
        XCTAssertEqual(names("qqq"), [])
    }
}
