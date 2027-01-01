// WorldRhythmTests.swift — the rhythms known by name.

@testable import G2Core
import XCTest

final class WorldRhythmTests: XCTestCase {
    private func steps(_ name: String) -> String? {
        WorldRhythm.all.first { $0.name == name }.map { $0.steps.map { $0 ? "x" : "." }.joined() }
    }

    func testEveryRhythmFitsOneModuleAndHasItsOwnName() {
        XCTAssertGreaterThan(WorldRhythm.all.count, 80)
        XCTAssertEqual(Set(WorldRhythm.all.map(\.id)).count, WorldRhythm.all.count)
        for rhythm in WorldRhythm.all {
            XCTAssertTrue((3 ... SequencerLayout.steps).contains(rhythm.steps.count), rhythm.name)
            XCTAssertGreaterThan(rhythm.hits, 0, rhythm.name)
            XCTAssertFalse(rhythm.detail.isEmpty, rhythm.name)
        }
        for region in WorldRhythm.Region.allCases {
            let own = WorldRhythm.rhythms(of: region)
            XCTAssertGreaterThan(own.count, 1, region.rawValue)
            XCTAssertEqual(Set(own.map(\.steps)).count, own.count, "\(region.rawValue): two names, one rhythm")
        }
        XCTAssertEqual(WorldRhythm.Region.allCases.flatMap(WorldRhythm.rhythms).map(\.id), WorldRhythm.all.map(\.id), "the arrows follow the menu")
    }

    /// Lengths written beside a rhythm ("2 + 2 + 3") are those between its strokes.
    func testGroupsMatchTheStrokes() {
        for rhythm in WorldRhythm.all where rhythm.detail.contains(" + ") {
            let groups = rhythm.detail.split(separator: ",")[0].components(separatedBy: " + ").compactMap(Int.init)
            let strokes = rhythm.steps.indices.filter { rhythm.steps[$0] } + [rhythm.steps.count]
            XCTAssertEqual(zip(strokes, strokes.dropFirst()).map { $1 - $0 }, groups, rhythm.name)
        }
    }

    func testTheFiveStrokeTimelinesOfToussaint() {
        let onsets = ["Shiko": [0, 4, 6, 10, 12], "Son clave 3–2": [0, 3, 6, 10, 12], "Soukous": [0, 3, 6, 10, 11],
                      "Rumba clave": [0, 3, 7, 10, 12], "Bossa nova": [0, 3, 6, 10, 13], "Gahu": [0, 3, 6, 10, 14]]
        for (name, places) in onsets {
            XCTAssertEqual(steps(name), (0 ..< 16).map { places.contains($0) ? "x" : "." }.joined(), name)
        }
        for name in ["Bembé", "Bembé, second", "Tonada", "Tambú", "Yoruba", "Ashanti, Mpre", "Asaadua", "Soli", "Sorsonet", "Bemba"] {
            XCTAssertEqual(steps(name)?.count, 12, name)
            XCTAssertEqual(steps(name)?.filter { $0 == "x" }.count, 7, name)
        }
    }
}
