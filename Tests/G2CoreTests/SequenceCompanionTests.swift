// SequenceCompanionTests.swift — a second melody for one that is there.

@testable import G2Core
import XCTest

final class SequenceCompanionTests: XCTestCase {
    private let tune: [Int?] = [69, nil, 72, nil, 76, 74, nil, nil, 65, nil, 69, nil, 72, nil, nil, nil]
    private let chords: [SequenceChord?] = [.degree(0), .degree(0), .degree(5), .degree(5)]

    private func companion(_ leader: [Int?]? = nil, chords: [SequenceChord?]? = nil, steps: Int = 16) -> SequenceCompanion {
        SequenceCompanion(leader: leader ?? tune, chords: chords ?? self.chords, scale: .naturalMinor, root: 9, steps: steps)
    }

    private func line(_ style: SequenceCompanion.Style, _ height: SequenceCompanion.Height = .lower, idea: Int = 0, seed: Int = 1, steps: Int = 16,
                      of companion: SequenceCompanion? = nil) -> SequenceCompanion.Line?
    {
        var random = SequenceSeed(seed, idea: idea)
        return (companion ?? self.companion(steps: steps)).line(style, steps: steps, height: height, idea: idea, using: &random)
    }

    func testEveryIdeaStaysInTheScaleAndSitsOnTheChordOnTheBeat() throws {
        for style in SequenceCompanion.Style.allCases {
            for height in SequenceCompanion.Height.allCases {
                for idea in 0 ..< 30 {
                    let made = try XCTUnwrap(line(style, height, idea: idea)), name = "\(style) \(height) \(idea)"
                    XCTAssertEqual(made.notes.count, 16, name)
                    XCTAssertTrue(made.gates.contains(true), name)
                    for step in 0 ..< 16 where made.gates[step] {
                        let note = made.notes[step]
                        XCTAssertTrue(MusicalScale.naturalMinor.contains(note, root: 9), "\(name) step \(step)")
                        if step % 4 == 0 {
                            let tones = SequenceHarmony.pitchClasses(of: chords[step / 4]!, scale: .naturalMinor, root: 9)
                            XCTAssertTrue(tones.contains(note % 12), "\(name) step \(step)")
                        }
                    }
                    XCTAssertEqual(made, line(style, height, idea: idea), "the same idea twice")
                }
            }
        }
    }

    func testTwelveIdeasDiffer() {
        for style in SequenceCompanion.Style.allCases {
            for height in SequenceCompanion.Height.allCases {
                let ideas = SequenceIdeas.different({ line(style, height, idea: $0) }, isIdea: { _ in true }, areSame: ==)
                XCTAssertEqual(ideas.count, 12, "\(style) \(height)")
                for (index, idea) in ideas.enumerated() {
                    XCTAssertFalse(ideas.dropFirst(index + 1).contains(idea), "\(style) \(height)")
                }
            }
        }
    }

    func testTheSecondVoiceHasTheRhythmOfTheFirstAndRunsSmoothlyBesideIt() throws {
        for height in [SequenceCompanion.Height.lower, .higher] {
            for idea in 0 ..< 4 {
                let made = try XCTUnwrap(line(.harmony, height, idea: idea))
                XCTAssertEqual(made.gates, tune.map { $0 != nil })
                for (step, note) in tune.enumerated() {
                    guard let note else { continue }
                    XCTAssertTrue(SequenceCompanion.isSmooth(made.notes[step], note), "idea \(idea) step \(step): \(made.notes[step]) and \(note)")
                    XCTAssertNotEqual(made.notes[step], note)
                    XCTAssertEqual((made.notes[step] - note).signum(), height.rawValue)
                }
            }
        }
    }

    func testTheAnswerPlaysOnlyInTheGaps() throws {
        for idea in 0 ..< 30 {
            let made = try XCTUnwrap(line(.answer, idea: idea))
            XCTAssertTrue(zip(made.gates, tune).allSatisfy { !$0 || $1 == nil }, "idea \(idea)")
        }
        // No gaps: it still plays something.
        let full = companion(tune.map { $0 ?? 69 })
        XCTAssertTrue(try XCTUnwrap(line(.answer, of: full)).gates.contains(true))
    }

    func testTheEchoIsTheTuneLater() throws {
        XCTAssertEqual(try XCTUnwrap(line(.echo)).gates, (0 ..< 16).map { tune[($0 + 13) % 16] != nil })
    }

    /// Notes of the tune ring on over its rests, so what plays there has to go with them too. The two melodies of `Trills_DZLW`.
    func testTheAnswerAndTheEchoGoWithTheNoteThatStillRings() throws {
        let tune: [Int?] = [60, 57, nil, 57, nil, 45, 57, nil, 71, nil, nil, 69, nil, 60, 64, nil,
                            86, nil, nil, 81, nil, nil, 81, nil, 92, nil, 68, 92, 77, nil, 84, 86]
        let free = SequenceCompanion(leader: tune, chords: [], scale: .naturalMinor, root: 9, steps: 32)
        for style in [SequenceCompanion.Style.answer, .echo] {
            var smooth = 0, all = 0
            for idea in 0 ..< 12 {
                let made = try XCTUnwrap(line(style, idea: idea, steps: 32, of: free))
                for step in 0 ..< 32 where made.gates[step] {
                    let ringing = try XCTUnwrap((0 ..< 32).lazy.compactMap { tune[(step - $0 + 32) % 32] }.first)
                    all += 1
                    if SequenceCompanion.isSmooth(made.notes[step], ringing) { smooth += 1 }
                }
            }
            XCTAssertGreaterThanOrEqual(Double(smooth), 0.97 * Double(all), "\(style): \(smooth) of \(all)")
        }
    }

    func testTheCalmOneHasFewNotesAndTheCounterLineFewerThanTheTune() throws {
        XCTAssertLessThanOrEqual(try XCTUnwrap(line(.calm)).gates.filter { $0 }.count, 4)
        let count = tune.compactMap { $0 }.count
        XCTAssertLessThan(try XCTUnwrap(line(.counter)).gates.filter { $0 }.count, count)
    }

    func testAShortTuneGoesRoundAndMissingChordsAreFound() throws {
        let long = try XCTUnwrap(line(.harmony, steps: 32))
        XCTAssertEqual(Array(long.gates.prefix(16)), Array(long.gates.suffix(16)))
        let free = companion(chords: [nil, nil, nil, nil])
        XCTAssertFalse(free.chords.contains(nil))
        XCTAssertNil(line(.harmony, of: companion([nil, nil, nil])), "nothing to listen to")
    }
}
