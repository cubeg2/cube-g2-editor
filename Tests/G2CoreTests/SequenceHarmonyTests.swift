// SequenceHarmonyTests.swift
// Chords over the steps, the ideas of the Create side and the scale list.

@testable import G2Core
import XCTest

final class SequenceHarmonyTests: XCTestCase {
    private let names = ["C", "C♯", "D", "D♯", "E", "F", "F♯", "G", "G♯", "A", "A♯", "B"]

    private func chord(_ degree: Int, _ scale: MusicalScale, root: Int = 0) -> String {
        SequenceHarmony.chordName(.degree(degree), scale: scale, root: root) { names[$0] }
    }

    func testChordNames() {
        XCTAssertEqual((0 ..< 7).map { chord($0, .major) }, ["C", "Dm", "Em", "F", "G", "Am", "B°"])
        XCTAssertEqual(chord(0, .naturalMinor, root: 9), "Am")
        XCTAssertEqual(chord(0, .rootAndFifth), "C5")
    }

    func testEveryScaleHasChords() {
        XCTAssertEqual(MusicalScale.allCases.count, 94)
        XCTAssertEqual(MusicalScale.Group.allCases.flatMap(\.scales).count, 94, "every scale is in one group")
        for scale in MusicalScale.allCases {
            for degree in 0 ..< SequenceHarmony.degreeCount(of: scale) {
                let notes = SequenceHarmony.pitchClasses(of: .degree(degree), scale: scale, root: 5)
                XCTAssertFalse(notes.isEmpty, scale.title)
                XCTAssertTrue(notes.allSatisfy { (0 ..< 12).contains($0) }, scale.title)
                XCTAssertEqual(Set(notes).count, notes.count, "\(scale.title) degree \(degree)")
            }
            for progression in SequenceHarmony.progressions {
                XCTAssertEqual(progression.degrees.count, SequenceHarmony.chordCount)
                let count = SequenceHarmony.degreeCount(of: scale)
                XCTAssertTrue(progression.degrees(in: scale).allSatisfy { (0 ..< count).contains($0) }, scale.title)
            }
        }
        XCTAssertEqual(Set(SequenceHarmony.progressions.map(\.id)).count, SequenceHarmony.progressions.count)
        XCTAssertEqual(Set(SequenceHarmony.progressions.map(\.degrees)).count, SequenceHarmony.progressions.count, "no row twice")
        XCTAssertEqual(SequenceHarmony.ProgressionGroup.allCases.flatMap(\.progressions).map(\.id), SequenceHarmony.progressions.map(\.id))
    }

    /// 12 modules in a row are 48 chords; there was room for 32, so the row was empty from step 129 on.
    func testEveryPartOfALongChainHasItsChords() {
        XCTAssertEqual(SequenceHarmony.span(ofSteps: 16, from: 0), 0 ..< 4)
        XCTAssertEqual(SequenceHarmony.span(ofSteps: 16, from: 144), 36 ..< 40)
        XCTAssertEqual(SequenceHarmony.span(ofSteps: 192, from: 0), 0 ..< 48)
        XCTAssertEqual(SequenceHarmony.span(ofSteps: 2, from: 0), 0 ..< 1)
        let longest = SequencerLayout.mostSteps
        XCTAssertEqual(SequenceHarmony.span(ofSteps: longest, from: 0), 0 ..< SequenceHarmony.mostChords)
        XCTAssertEqual(SequenceHarmony.span(ofSteps: 16, from: longest - 16).upperBound, SequenceHarmony.mostChords)
    }

    func testChordsMoveNotesFarDownTheChain() {
        var chords = [SequenceChord?](repeating: nil, count: SequenceHarmony.mostChords)
        chords[37] = 0
        let notes = Array(repeating: 61, count: 192)
        let fitted = SequenceHarmony.fitted(notes, to: chords, from: Array(repeating: nil, count: chords.count),
                                            scale: .major, root: 0, middle: 60)
        XCTAssertEqual(notes.indices.filter { fitted[$0] != 61 }, Array(148 ..< 152))
    }

    /// The whole of 12 modules with Rhythm open crashed the editor: the even spread ended at step 128.
    func testRhythmIdeasTakeAChainOfAnyLength() {
        var generator = SystemRandomNumberGenerator()
        for steps in [16, 128, 192, SequencerLayout.mostSteps] {
            let gates = SequenceIdeas.rhythm(current: Array(repeating: 1, count: steps), length: steps, hits: steps / 2,
                                             change: 100, idea: 0, using: &generator)
            XCTAssertEqual(gates.count, steps)
            XCTAssertEqual(gates.filter { $0 != 0 }.count, steps / 2)
        }
    }

    func testAnEvenRhythmOf192StepsIsRecognised() {
        let found = EuclideanRhythm.recognize(EuclideanRhythm.pattern(hits: 77, steps: 192, rotation: 1))
        XCTAssertEqual(found?.hits, 77)
        XCTAssertEqual(found?.rotation, 1)
    }

    func testNeighboursWithTheSameChordShareAName() {
        XCTAssertEqual(SequenceHarmony.runs(of: [0, 0, 3, nil, nil, 3]), [0 ..< 2, 2 ..< 3, 3 ..< 5, 5 ..< 6])
        XCTAssertEqual(SequenceHarmony.runs(of: []), [])
    }

    func testFittingMovesOnlyUnderAChangedChord() {
        let notes = Array(repeating: 61, count: 16)
        let fitted = SequenceHarmony.fitted(notes, to: [0, 3, nil, nil], from: [nil, 3, nil, nil],
                                            scale: .major, root: 0, middle: 64)
        XCTAssertEqual(Array(fitted[0 ..< 4]), [60, 60, 60, 60], "C# goes to the nearest note of C")
        XCTAssertEqual(Array(fitted[4...]), Array(repeating: 61, count: 12))
    }

    func testRandomChords() {
        for seed in 0 ..< 40 {
            var generator = SequenceSeed(seed)
            XCTAssertEqual(SequenceHarmony.randomChords(journey: 0, tension: 50, scale: .major, using: &generator), [0, 0, 0, 0])
            let chords = SequenceHarmony.randomChords(journey: 100, tension: 50, scale: .minorPentatonic, using: &generator)
            XCTAssertTrue(chords.allSatisfy { (0 ..< 5).contains($0) })
            XCTAssertTrue(zip(chords, chords.dropFirst()).allSatisfy { $0 != $1 }, "journey 100 changes every time")
        }
    }

    func testIdeasStayInsideLengthScaleAndRange() {
        let current = Array(repeating: 1, count: 16)
        var material = SequenceIdeas.Material(range: 48 ... 72, scale: .minorPentatonic, root: 2, chords: [0, 2, nil, 9])
        material.line = SequenceShape.wave.line(count: 12)
        for style in SequenceNoteStyle.allCases {
            var generator = SequenceSeed(7)
            let notes = SequenceIdeas.notes(style, current: current, length: 12, material: material, change: 100, using: &generator)
            XCTAssertEqual(Array(notes[12...]), [1, 1, 1, 1], "\(style) leaves the steps that do not play")
            if style != .likeNow {
                XCTAssertTrue(notes[..<12].allSatisfy { (48 ... 72).contains($0) }, "\(style)")
                XCTAssertTrue(notes[..<12].allSatisfy { MusicalScale.minorPentatonic.contains($0, root: 2) }, "\(style)")
            }
            XCTAssertEqual(SequenceIdeas.notes(style, current: current, length: 12, material: material, change: 0,
                                               using: &generator), current, "\(style): change 0 changes nothing")
        }
    }

    func testRhythmIdeas() {
        var generator = SequenceSeed(3)
        let empty = Array(repeating: 0, count: 16)
        let gates = SequenceIdeas.rhythm(current: empty, length: 8, hits: 3, change: 100, idea: 0, using: &generator)
        XCTAssertEqual(gates.reduce(0, +), 3)
        XCTAssertEqual(Array(gates[8...]), Array(repeating: 0, count: 8))
        XCTAssertEqual(SequenceIdeas.rhythm(current: gates, length: 8, hits: 5, change: 0, idea: 1, using: &generator), gates)
    }

    func testArpeggioFollowsTheChords() {
        var generator = SequenceSeed(1)
        let material = SequenceIdeas.Material(range: 60 ... 84, scale: .major, root: 0, chords: [0, 3, 4, 0])
        let notes = SequenceIdeas.arpeggio(current: Array(repeating: 0, count: 16), length: 16, material: material,
                                           chord: nil, direction: .up, octaves: 1, start: 0, using: &generator)
        XCTAssertEqual(Array(notes[0 ..< 4]), [60, 64, 67, 60])
        XCTAssertTrue(notes[4 ..< 8].allSatisfy { [5, 9, 0].contains($0 % 12) }, "F over the second chord")
    }

    func testOrbit() {
        let circle = SequenceIdeas.orbit(width: 40, height: 20, turns: 1, start: 0)
        XCTAssertEqual(circle.x[0], 104)
        XCTAssertEqual(circle.y[0], 64)
        XCTAssertEqual(circle.x[8], 24)
        XCTAssertEqual(circle.y[4], 84)
        let still = SequenceIdeas.orbit(width: 0, height: 0, turns: 4, start: 3)
        XCTAssertEqual(Set(still.x + still.y), [64])
    }

    func testSeedsRepeat() {
        var first = SequenceSeed(5, idea: 2), second = SequenceSeed(5, idea: 2), other = SequenceSeed(5, idea: 3)
        XCTAssertEqual(first.next(), second.next())
        XCTAssertNotEqual(first.next(), other.next())
    }
}
