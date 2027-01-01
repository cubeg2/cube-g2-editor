// SequencePolishTests.swift
// Help for a melody the user has: Polish, Answer, Rests and a drawn line.

@testable import G2Core
import XCTest

final class SequencePolishTests: XCTestCase {
    /// A minor over Am, F, C, G unless told otherwise; `nil` = a rest.
    private func melody(_ line: [Int?], chords: [SequenceChord?] = [0, 5, 2, 6]) -> SequenceMelody {
        SequenceMelody(notes: line.map { $0 ?? 60 }, gates: line.map { $0 != nil }, scale: .naturalMinor, root: 9, chords: chords)
    }

    private let rest: Int? = nil

    func testAGoodMelodyStaysAsItIs() {
        let good = melody([69, nil, 71, 72, 72, nil, 69, nil, 67, nil, 64, nil, 67, nil, nil, nil], chords: [0, 5, 2, 6])
        let result = good.polished()
        XCTAssertEqual(result.fixes, [:])
        XCTAssertEqual(result.notes, good.notes)
    }

    func testEachWeakSpotIsMendedAndNamed() {
        // C♯ is not in the scale, B on F clashes on the beat, the leap up is 17, the end is not home.
        let weak = melody([69, 73, 72, nil, 76, nil, 72, nil, 72, nil, 89, nil, 72, nil, nil, 71], chords: [0, 5, 2, 0])
        let result = weak.polished()
        XCTAssertEqual(result.fixes, [.offScale: 1, .clash: 1, .leap: 1, .ending: 1])
        XCTAssertTrue([72, 74].contains(result.notes[1]))
        XCTAssertEqual(SequenceTension(note: result.notes[4], chord: [5, 9, 0]), .rest)
        XCTAssertEqual(result.notes[10], 77, "the same note an octave lower")
        XCTAssertEqual(result.notes[15] % 12, 9)
        XCTAssertEqual([0, 2, 6, 8, 12].map { result.notes[$0] }, [69, 72, 72, 72, 72], "the rest of the melody stays")
        let again = SequenceMelody(notes: result.notes, gates: weak.gates, scale: weak.scale, root: weak.root, chords: weak.chords)
        XCTAssertEqual(again.polished().fixes, [:], "nothing left to mend")
    }

    func testLockedStepsAndRestsAreNotTouched() {
        let weak = melody([69, 73, 72, nil, 76, nil, nil, 71], chords: [0, 5])
        let result = weak.polished(locked: [1, 4, 7])
        XCTAssertEqual(result.notes, weak.notes)
        XCTAssertEqual(result.fixes, [:])
    }

    func testANoteOfAChordFromOutsideTheScaleIsNoMistake() {
        let melody = melody([68, nil, 71, nil, 69, nil, nil, nil], chords: [.built(.major, above: 7), 0])
        XCTAssertEqual(melody.polished().fixes, [:])
    }

    func testPolishWithoutChordsMendsTheScaleAndTheEnd() {
        let result = melody([69, 70, 71, 74], chords: []).polished()
        XCTAssertEqual(result.fixes, [.offScale: 1, .ending: 1])
        XCTAssertEqual(result.notes[3] % 12, 9)
    }

    /// Polish is safe on anything: it settles, and what it leaves is in the scale.
    func testPolishSettlesOnAnyMelody() {
        var random = SequenceSeed(11)
        for _ in 0 ..< 400 {
            let line = (0 ..< 16).map { _ in Bool.random(using: &random) ? Int.random(in: 36 ... 96, using: &random) : rest }
            var melody = melody(line, chords: (0 ..< 4).map { _ in .degree(Int.random(in: 0 ..< 7, using: &random)) })
            for _ in 0 ..< 3 {
                melody.notes = melody.polished().notes
            }
            XCTAssertEqual(melody.polished().notes, melody.notes, "\(line)")
            for step in 0 ..< 16 where melody.gates[step] {
                XCTAssertTrue(MusicalScale.naturalMinor.contains(melody.notes[step], root: 9))
            }
        }
    }

    // MARK: Answer

    func testTheAnswerRepeatsTheQuestionAndEndsAtHome() throws {
        let question = melody([69, nil, 71, 72, nil, nil, 69, nil, 80, 81, 82, 83, 84, 85, 86, 87], chords: [0, 0, 0, 0])
        let result = try XCTUnwrap(question.answered())
        XCTAssertEqual(Array(result.gates[8...]), Array(question.gates[..<8]))
        XCTAssertEqual(Array(result.notes[8 ..< 12]), [69, 60, 71, 72])
        XCTAssertEqual(result.notes[14] % 12, 9, "home")
        XCTAssertNotEqual(result.notes[6] % 12, 9, "the question ends open")
        XCTAssertEqual(Array(result.notes[..<6]), Array(question.notes[..<6]))
        XCTAssertNil(melody([69, 70, 71]).answered())
        XCTAssertNil(melody([nil, nil, nil, nil, 69, 70, 71, 72]).answered(), "no question")
    }

    func testTheAnswerStandsOnItsOwnChords() throws {
        let result = try XCTUnwrap(melody([69, nil, nil, nil, 72, nil, 71, nil] + Array(repeating: nil, count: 8), chords: [0, 5, 6, 0]).answered())
        XCTAssertTrue([7, 11, 2].contains(result.notes[8] % 12), "G")
        XCTAssertTrue([9, 0, 4].contains(result.notes[12] % 12), "Am")
    }

    // MARK: Rests

    func testRestsTakeTheWeakestNotesFirst() {
        let full = melody(Array(repeating: 69, count: 16))
        XCTAssertEqual(full.thinned(percent: 0), full.gates)
        let half = full.thinned(percent: 50)
        XCTAssertEqual(half.indices.filter { half[$0] }, [0, 2, 4, 6, 8, 10, 12, 14])
        XCTAssertEqual(full.thinned(percent: 100).indices.filter { full.thinned(percent: 100)[$0] }, [0], "the first note stays")
        var before = 16
        for percent in stride(from: 0, through: 90, by: 10) {
            let count = full.thinned(percent: percent).filter { $0 }.count
            XCTAssertLessThanOrEqual(count, before)
            before = count
        }
    }

    // MARK: Line

    func testNotesFollowTheLine() {
        let melody = melody(Array(repeating: 60, count: 16))
        let rise = melody.following(SequenceShape.rise.line(count: 16), in: 57 ... 81)
        XCTAssertTrue(zip(rise, rise.dropFirst()).allSatisfy { $1 >= $0 - 2 }, "at most a step back, to a note of the chord: \(rise)")
        XCTAssertEqual(rise.first, 57)
        XCTAssertEqual(rise.last, 81)
        for (step, note) in rise.enumerated() {
            XCTAssertTrue(MusicalScale.naturalMinor.contains(note, root: 9))
            if step % 4 == 0, let chord = melody.chords[step / 4] {
                XCTAssertTrue(SequenceHarmony.pitchClasses(of: chord, scale: .naturalMinor, root: 9).contains(note % 12))
            }
        }
        for shape in SequenceShape.allCases {
            XCTAssertTrue(shape.line(count: 32).allSatisfy { (0 ... 1).contains($0) }, shape.rawValue)
        }
    }
}
