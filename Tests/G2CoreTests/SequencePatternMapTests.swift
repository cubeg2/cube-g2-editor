import Foundation
@testable import G2Core
import XCTest

/// Patterns of more than 16 steps in the Sequence Editor: which module and step stands in which column.
final class SequencePatternMapTests: XCTestCase {
    private typealias Column = SequencePatternMap.Column

    func testAPartShowsTheStepsOfItsModule() {
        let map = SequencePatternMap(lengths: [16, 12])
        XCTAssertEqual(map.total, 28)
        XCTAssertEqual(map.columns(.part(1)), (0 ..< 16).map { Column(part: 1, step: $0) })
        XCTAssertEqual(map.start(of: .part(1)), 16)
        XCTAssertEqual(map.played(.part(1)), 12)
        XCTAssertEqual(map.played(.part(0)), 16)
    }

    func testTheWholePatternPutsPlayedStepsNextToEachOther() {
        // Chains made by hand may have a short module in the middle.
        let map = SequencePatternMap(lengths: [8, 12])
        let columns = map.columns(.whole)
        XCTAssertEqual(columns.count, 24)
        XCTAssertEqual(columns[7], Column(part: 0, step: 7))
        XCTAssertEqual(columns[8], Column(part: 1, step: 0))
        XCTAssertEqual(columns.last, Column(part: 1, step: 15))
        XCTAssertEqual(map.played(.whole), 20)
    }

    func testAShorterPatternGoesRoundBesideALongerOne() {
        let map = SequencePatternMap(lengths: [16])
        let second = map.repeated(from: 16, count: 16)
        XCTAssertEqual(second, map.columns(.part(0)))
        XCTAssertEqual(SequencePatternMap(lengths: [8]).repeated(from: 0, count: 32)[17], Column(part: 0, step: 1))
        XCTAssertEqual(SequencePatternMap(lengths: []).repeated(from: 0, count: 4), [])
    }

    // MARK: Ideas for long patterns

    func testRhythmsReachOverAllParts() {
        let rhythm = EuclideanRhythm.pattern(hits: 5, steps: 32, rotation: 3)
        XCTAssertEqual(rhythm.count, 32)
        XCTAssertEqual(rhythm.filter { $0 }.count, 5)
        XCTAssertEqual(EuclideanRhythm.recognize(rhythm)?.hits, 5)
        XCTAssertEqual(EuclidGroup.span(ofLengths: [48, 16]), 48)
    }

    func testChordsForAllParts() {
        var generator = SequenceSeed(1, idea: 0)
        XCTAssertEqual(SequenceHarmony.randomChords(journey: 70, tension: 30, scale: .naturalMinor, count: 8, using: &generator).count, 8)
    }

    func testMelodyOfALaterPartFollowsItsOwnChords() {
        // Steps 17–20 stand under the fifth chord (A minor: degree 0), whatever the first four are.
        let chords: [SequenceChord?] = [3, 3, 3, 3, 0, 0, 0, 0]
        let material = SequenceIdeas.Material(range: 57 ... 69, scale: .naturalMinor, root: 9, chords: chords, firstStep: 16)
        var generator = SequenceSeed(1, idea: 0)
        let notes = SequenceIdeas.notes(.arpeggio, current: Array(repeating: 60, count: 16), length: 16, material: material, change: 100,
                                        using: &generator)
        let allowed = Set(SequenceHarmony.pitchClasses(of: 0, scale: .naturalMinor, root: 9))
        XCTAssertTrue(notes.allSatisfy { allowed.contains($0 % 12) }, "\(notes)")
    }

    func testOrbitGoesRoundOnceOverAnyNumberOfSteps() {
        let long = SequenceIdeas.orbit(width: 60, height: 60, turns: 1, start: 0, count: 32)
        let short = SequenceIdeas.orbit(width: 60, height: 60, turns: 1, start: 0)
        XCTAssertEqual(long.x[16], short.x[8])
        XCTAssertEqual(long.x.count, 32)
    }

    func testLongPatternsAreSavedWhole() {
        var library = SequenceUserLibrary()
        let long = library.save(name: "Long", category: .notes, values: Array(0 ..< 32), gates: Array(repeating: 1, count: 32), length: 28)
        XCTAssertEqual(long?.values, Array(0 ..< 32))
        XCTAssertEqual(long?.length, 28)
        let short = library.save(name: "Short", category: .notes, values: [1, 2], gates: [1], length: 40)
        XCTAssertEqual(short?.values.count, 16)
        XCTAssertEqual(short?.length, 16)
    }
}
