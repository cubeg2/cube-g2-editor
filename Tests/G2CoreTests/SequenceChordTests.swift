// SequenceChordTests.swift
// Chords with more colour, which chord goes well where, and the three voices that play them.

@testable import G2Core
import XCTest

/// `0` in a list of chords = the chord on the key note.
extension SequenceChord: ExpressibleByIntegerLiteral {
    public init(integerLiteral value: Int) {
        self = .degree(value)
    }
}

final class SequenceChordTests: XCTestCase {
    private let names = ["C", "C♯", "D", "D♯", "E", "F", "F♯", "G", "G♯", "A", "A♯", "B"]
    private let minor = MusicalScale.naturalMinor, a = 9

    private func name(_ chord: SequenceChord, _ scale: MusicalScale = .naturalMinor, root: Int = 9) -> String {
        SequenceHarmony.chordName(chord, scale: scale, root: root) { names[$0] }
    }

    private func hints(after: SequenceChord?, before: SequenceChord? = nil, count: Int = 4) -> [SequenceChordHint] {
        SequenceHarmony.hints(among: (0 ..< 7).map(SequenceChord.degree), after: after, before: before, scale: minor, root: a, count: count)
    }

    func testRicherAndOutsideChordsHaveNames() {
        XCTAssertEqual((0 ..< 7).map { name(.seventh($0)) }, ["Am7", "Bm7♭5", "Cmaj7", "Dm7", "Em7", "Fmaj7", "G7"])
        XCTAssertEqual(name(.built(.major, above: 7)), "E")
        XCTAssertEqual(name(.built(.sus4, above: 0)), "Asus4")
        let richer = SequenceHarmony.richerChords(in: minor, root: a).map { name($0) }
        XCTAssertEqual(richer, ["Am7", "Bm7♭5", "Cmaj7", "Dm7", "Em7", "Fmaj7", "G7", "Asus2", "Asus4", "Dsus2", "Dsus4", "Esus4"])
        let outside = SequenceHarmony.outsideChords(of: minor).map { name($0) }
        XCTAssertTrue(outside.contains("E") && outside.contains("A♯"))
        XCTAssertFalse(outside.contains("Em") || outside.contains("F"), "those are in the scale")
    }

    func testChordsOfEveryScaleHaveNotesAndNames() {
        for scale in MusicalScale.allCases {
            let degrees = 0 ..< SequenceHarmony.degreeCount(of: scale)
            let all = degrees.map(SequenceChord.degree) + degrees.map(SequenceChord.seventh) + SequenceHarmony.richerChords(in: scale, root: 5)
                + SequenceHarmony.outsideChords(of: scale)
            for chord in all {
                let notes = SequenceHarmony.pitchClasses(of: chord, scale: scale, root: 5)
                XCTAssertEqual(Set(notes).count, notes.count, "\(scale.title) \(chord)")
                XCTAssertTrue(notes.allSatisfy { (0 ..< 12).contains($0) }, scale.title)
                XCTAssertFalse(name(chord, scale, root: 5).isEmpty)
                let voices = SequenceVoicing.voicing(of: chord, near: nil, scale: scale, root: 5)
                XCTAssertEqual(voices, voices.sorted())
                XCTAssertTrue(voices.allSatisfy { notes.contains($0 % 12) && SequenceVoicing.range.contains($0) }, "\(scale.title) \(chord)")
            }
            let hints = SequenceHarmony.hints(among: all, after: all[0], before: all.last, scale: scale, root: 5, count: 4)
            XCTAssertEqual(hints.first?.strength, 3, scale.title)
        }
    }

    // MARK: Hints

    func testHintsListenToAMelody() {
        func best(under melody: [Int?]) -> [SequenceChord] {
            SequenceHarmony.hints(among: (0 ..< 7).map(SequenceChord.degree), after: 0, before: nil, under: melody, scale: minor, root: a, count: 4).map(\.chord)
        }
        // For each chord of the scale but the one before it: a melody of its own notes brings it to the top.
        for degree in 1 ..< 7 {
            let notes = SequenceHarmony.pitchClasses(of: .degree(degree), scale: minor, root: a).map { Optional($0 + 60) }
            XCTAssertEqual(best(under: notes + [nil]).first, .degree(degree))
        }
        XCTAssertEqual(best(under: [nil, nil, nil, nil]), hints(after: 0).map(\.chord), "rests change nothing")
    }

    func testNotesOfAMelodyInAChord() {
        func held(_ melody: [Int?]) -> [Int]? {
            SequenceHarmony.held(of: melody, by: 0, scale: minor, root: a).map { [$0.notes, $0.all] }
        }
        XCTAssertEqual(held([69, 71, nil, 60]), [2, 3])
        XCTAssertNil(held([nil, nil]))
    }

    /// E G B under the third place: most fillings take the chord of those notes there, few do without the melody.
    func testFillTheRestListensToAMelody() {
        let melody: [Int?] = Array(repeating: nil, count: 8) + [64, 67, 71, 64] + [nil, nil, nil, nil]
        func hits(under melody: [Int?]) -> Int {
            (1 ... 40).count { seed in
                var random = SequenceSeed(seed)
                let row = SequenceHarmony.continued([0, nil, nil, nil], under: melody, scale: minor, root: a, using: &random)
                return row[2] == 4
            }
        }
        XCTAssertGreaterThan(hits(under: melody), 20, "every click is another try, so not always")
        XCTAssertGreaterThan(hits(under: melody), hits(under: []) * 2)
    }

    func testAfterTheFifthDegreeHomeIsTheBest() {
        let after = hints(after: 4)
        XCTAssertEqual(after.first?.chord, 0)
        XCTAssertEqual(after.first?.reason, .home)
        XCTAssertEqual(after.first?.strength, 3)
        XCTAssertGreaterThan(after[0].strength, after[1].strength)
    }

    func testARestlessChordGoesHomeOrUpAStep() {
        let after = hints(after: 1).map(\.chord)
        XCTAssertTrue(after.prefix(2).contains(0), "\(after)")
        XCTAssertTrue(after.contains(2), "B° opens into C")
    }

    func testTheChordBeforeIsNotProposedAgain() {
        for chord in 0 ..< 7 {
            XCTAssertFalse(hints(after: .degree(chord), count: 7).contains { $0.chord == .degree(chord) })
            XCTAssertFalse(hints(after: .seventh(chord), count: 7).contains { $0.chord == .degree(chord) }, "nor without its seventh")
        }
    }

    func testTheNextChordCounts() throws {
        func rank(_ chord: SequenceChord, before next: SequenceChord?) throws -> Int {
            try XCTUnwrap(hints(after: 5, before: next, count: 7).firstIndex { $0.chord == chord })
        }
        XCTAssertLessThan(try rank(4, before: 0), try rank(4, before: nil), "Em goes up in the list when Am comes next")
        XCTAssertEqual(hints(after: nil).first?.chord, 0, "a pattern starts at home")
        XCTAssertEqual(hints(after: 0, before: 2, count: 7).first { $0.chord == 6 }?.reason, .leadsOn, "G leads on to C")
    }

    func testTheStrongPullFromOutsideTheScaleIsFound() {
        let outside = SequenceHarmony.hints(among: SequenceHarmony.outsideChords(of: minor), after: 3, before: 0, scale: minor, root: a, count: 5)
        XCTAssertEqual(outside.first?.chord, .built(.major, above: 7), "E before Am")
        XCTAssertEqual(outside.first?.reason, .buildsUp)
    }

    // MARK: Chords for a melody, and the rest of a row

    func testChordsAreFoundUnderAMelody() {
        // A C E · F A C · C E G · G B D over their roots, in C major.
        let line = [57, 60, 64, 60, 65, 69, 72, 69, 60, 64, 67, 64, 67, 71, 74, 71].map(Optional.some)
        let bass = [45, nil, 45, nil, 41, nil, 41, nil, 48, nil, 48, nil, 43, nil, 43, nil]
        XCTAssertEqual(SequenceHarmony.chords(under: [line, bass], steps: 16, scale: .major, root: 0), [5, 3, 0, 4])
        XCTAssertEqual(SequenceHarmony.chords(under: [], steps: 32, scale: .major, root: 0).count, 8, "nothing played: still chords")
    }

    func testTheRestSuitsTheFirstChord() {
        for seed in 0 ..< 40 {
            var random = SequenceSeed(seed)
            let four = SequenceHarmony.continued([3, nil, nil, nil], scale: minor, root: a, using: &random)
            XCTAssertEqual(four[0], 3)
            XCTAssertFalse(four.contains(nil))
            XCTAssertGreaterThan(Set(four).count, 1, "not one chord all the way")
            let mine = SequenceHarmony.continued([nil, 5, nil, 6], scale: minor, root: a, using: &random)
            XCTAssertEqual([mine[1], mine[3]], [5, 6], "chosen chords stay")
            XCTAssertFalse(mine.contains(nil))
            let again = SequenceHarmony.continued(four, scale: minor, root: a, using: &random)
            XCTAssertEqual(again[0], 3)
            let long = SequenceHarmony.continued([0] + Array(repeating: nil, count: 15), scale: minor, root: a, using: &random)
            XCTAssertTrue(stride(from: 0, to: 16, by: 4).allSatisfy { Set(long[$0 ..< $0 + 4]).count == 1 }, "a long row changes four times")
            let rich = SequenceHarmony.continued([.seventh(0), nil, nil, nil], scale: minor, root: a, using: &random)
            XCTAssertTrue(rich.allSatisfy { if case .seventh = $0 { true } else { false } }, "sevenths go on with sevenths")
        }
        var random = SequenceSeed(1)
        XCTAssertEqual(SequenceHarmony.continued([nil, nil], scale: minor, root: a, using: &random), [nil, nil])
    }

    // MARK: Voices

    func testVoicesMoveLittle() {
        let lines = SequenceVoicing.lines(for: [0, 5, 2, 6], steps: 16, scale: minor, root: a)
        for (step, next) in [(0, 4), (4, 8), (8, 12)] {
            let way = lines.notes.map { abs($0[next] - $0[step]) }
            XCTAssertLessThanOrEqual(way.reduce(0, +), 6, "\(way)")
        }
        for (place, chord) in [0, 5, 2, 6].enumerated() {
            let notes = Set(lines.notes.map { $0[place * 4] % 12 })
            XCTAssertEqual(notes, Set(SequenceHarmony.pitchClasses(of: .degree(chord), scale: minor, root: a)))
        }
    }

    func testVoicesBreatheBeforeAnotherChordAndRestWithoutOne() {
        let lines = SequenceVoicing.lines(for: [0, 0, 3, nil], steps: 16, scale: minor, root: a)
        XCTAssertEqual(lines.gates.map { $0 ? 1 : 0 }, [1, 1, 1, 1, 1, 1, 1, 0, 1, 1, 1, 0, 0, 0, 0, 0])
        XCTAssertEqual(lines.notes[0][12], lines.notes[0][11], "a sound that rings on keeps its pitch")
        let one = SequenceVoicing.lines(for: [0, 0, 0, 0], steps: 16, scale: minor, root: a)
        XCTAssertEqual(one.gates.filter { !$0 }.count, 1, "one breath before it starts again")
        XCTAssertFalse(SequenceVoicing.lines(for: [nil, nil], steps: 16, scale: minor, root: a).gates.contains(true))
    }

    func testChordsAreReadBackFromTheirVoices() {
        let chords: [SequenceChord?] = [0, .seventh(3), nil, .built(.major, above: 7), 5, 5, 6, .built(.sus4, above: 0)]
        let lines = SequenceVoicing.lines(for: chords, steps: 32, scale: minor, root: a)
        let read = SequenceVoicing.chords(in: lines, scale: minor, root: a)
        XCTAssertEqual(read.map { $0 == nil }, chords.map { $0 == nil })
        XCTAssertEqual(SequenceVoicing.lines(for: read, steps: 32, scale: minor, root: a), lines, "whatever their names, they sound the same")
        XCTAssertEqual(Array(read.prefix(2)), Array(chords.prefix(2)))
    }

    // MARK: A loop with such chords

    func testALoopPlaysOverAnyChordAndGoesThroughAFile() throws {
        var random = SequenceSeed(4)
        var loop = SequenceLoop(style: .house, mood: .dark, root: a, scale: minor, steps: 16, bassBase: 33, melodyBase: 57, using: &random)
        loop.givenChords = [.degree(0), .seventh(3), .built(.major, above: 7), .degree(0)]
        let result = loop.rendered()
        XCTAssertEqual(result.chords, loop.givenChords)
        let data = try JSONEncoder().encode(loop)
        XCTAssertEqual(try JSONDecoder().decode(SequenceLoop.self, from: data), loop)
        let file = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(file["chords"] as? [Int], [0, 3, 4, 0], "an older version reads the nearest degrees")
        loop.givenChords = [0, 3, 4, 0]
        let plain = try XCTUnwrap(try JSONSerialization.jsonObject(with: JSONEncoder().encode(loop)) as? [String: Any])
        XCTAssertNil(plain["richChords"])
    }

    // MARK: Two chords in one place

    func testTwoChordsInOnePlaceTakeTwoStepsEach() {
        let chords: [SequenceChord?] = [.pair(.degree(0), .degree(4)), nil]
        XCTAssertEqual((0 ..< 5).map { SequenceHarmony.chord(above: $0, of: chords) }, [.degree(0), .degree(0), .degree(4), .degree(4), nil])
        XCTAssertEqual(SequenceChord.joined(.degree(2), .degree(2)), .degree(2))
        // A C E over the first two steps, E G B over the others.
        XCTAssertEqual(SequenceHarmony.fitted([62, 62, 62, 62], to: chords, from: [nil], scale: minor, root: a, middle: 62), [60, 60, 64, 64])
        // Only the half that changes moves.
        XCTAssertEqual(SequenceHarmony.fitted([62, 62, 62, 62], to: chords, from: [.degree(0)], scale: minor, root: a, middle: 62), [62, 62, 64, 64])
    }

    func testAPassingChordIsNeitherOfItsNeighbours() {
        for from in 0 ..< 7 {
            for to in 0 ..< 7 {
                let found = SequenceHarmony.passingChords(from: .degree(from), to: .degree(to), scale: minor, root: a)
                XCTAssertFalse(found.isEmpty)
                XCTAssertFalse(found.contains(.degree(from)) || found.contains(.degree(to)))
            }
        }
    }

    // MARK: Bold and locked

    func testBoldnessLetsInOtherChordsAndStrictKeepsTheScale() {
        var random = SequenceSeed(3)
        var isRich = false, isOutside = false
        for _ in 0 ..< 60 {
            let safe = SequenceHarmony.continued([.degree(0), nil, nil, nil], scale: minor, root: a, using: &random)
            XCTAssertTrue(safe.allSatisfy { if case .degree = $0 { true } else { false } })
            let bold = SequenceHarmony.continued([.degree(0), nil, nil, nil], boldness: 100, scale: minor, root: a, using: &random)
            let strict = SequenceHarmony.continued([.degree(0), nil, nil, nil], boldness: 100, strict: true, scale: minor, root: a, using: &random)
                + SequenceHarmony.coloured([0, 3, 4, 0], boldness: 100, strict: true, scale: minor, root: a, using: &random)
            isRich = isRich || strict.contains { if case .degree = $0 { false } else { true } }
            func isIn(_ chord: SequenceChord?) -> Bool {
                SequenceHarmony.pitchClasses(of: chord!, scale: minor, root: a).allSatisfy { minor.contains($0, root: a) }
            }
            isOutside = isOutside || !bold.allSatisfy(isIn)
            XCTAssertTrue(strict.allSatisfy(isIn))
        }
        XCTAssertTrue(isRich && isOutside)
        XCTAssertEqual(SequenceHarmony.coloured([0, 5, 2, 6], boldness: 0, scale: minor, root: a, using: &random), [0, 5, 2, 6])
    }

    func testLockedChordsStayWhenAFullRowIsMadeAnew() {
        var random = SequenceSeed(5), seen: Set<[SequenceChord?]> = []
        for _ in 0 ..< 30 {
            let new = SequenceHarmony.continued([0, 5, 2, 6], locked: [1, 3], scale: minor, root: a, using: &random)
            XCTAssertEqual([new[1], new[3]], [5, 6])
            seen.insert(new)
        }
        XCTAssertGreaterThan(seen.count, 3)
        XCTAssertTrue(seen.contains { $0[0] != 0 }, "without a lock the first one may go too")
    }

    // MARK: How the chords are played

    func testEveryWayOfPlayingIsReadBack() throws {
        let rows: [[SequenceChord?]] = [[0, 5, 2, 6], [0, 0, 3, nil], [.pair(0, 4), 5, .pair(3, 6), 0], [.seventh(0), .built(.major, above: 7), 5, 5]]
        for chords in rows {
            for style in SequenceVoicing.Style.all {
                let lines = SequenceVoicing.lines(for: chords, steps: 16, scale: minor, root: a, style: style), name = "\(style) \(chords)"
                XCTAssertTrue(lines.notes.joined().allSatisfy { (24 ... 104).contains($0) }, name)
                let read = try XCTUnwrap(SequenceVoicing.read(lines, scale: minor, root: a), name)
                XCTAssertEqual(SequenceVoicing.lines(for: read.chords, steps: 16, scale: minor, root: a, style: read.style), lines, name)
                // Two chords in a place are struck the same way in most rhythms, and a rest hides where some of them differ.
                if !chords.contains(where: { $0?.isPair != false }) { XCTAssertEqual(read.style, style, name) }
                // Dm and G downwards are the very notes of G7.
                if !style.rhythm.isArpeggio { XCTAssertEqual(read.chords.map { $0?.isPair }, chords.map { $0?.isPair }, name) }
            }
        }
        var strange = SequenceVoicing.lines(for: rows[0], steps: 16, scale: minor, root: a)
        strange.notes[0][3] += 1
        XCTAssertNil(SequenceVoicing.read(strange, scale: minor, root: a), "changed by hand")
    }

    /// With a chord of its own in every place, each way of playing gives steps no other one gives.
    func testNoTwoWaysOfPlayingAreTheSame() throws {
        let scales: [(MusicalScale, Int)] = [(.naturalMinor, 9), (.harmonicMinor, 9), (.phrygianDominant, 4), (.major, 0), (.minorPentatonic, 2)]
        for (scale, root) in scales {
            let plain = (0 ..< SequenceHarmony.degreeCount(of: scale)).map(SequenceChord.degree)
            let all = plain + SequenceHarmony.richerChords(in: scale, root: root) + SequenceHarmony.outsideChords(of: scale)
            // Two names of the same notes, as Asus4 and Dsus2, cannot be told apart.
            var seen: Set<Set<Int>> = []
            let different = all.filter { seen.insert(Set(SequenceHarmony.pitchClasses(of: $0, scale: scale, root: root))).inserted }
            for first in stride(from: 0, to: different.count, by: 4) {
                let chords: [SequenceChord?] = (0 ..< 4).map { different[(first + $0) % different.count] }
                for rhythm in SequenceVoicing.Rhythm.allCases {
                    let style = SequenceVoicing.Style(rhythm: rhythm), name = "\(rhythm) \(scale) \(first)"
                    let lines = SequenceVoicing.lines(for: chords, steps: 16, scale: scale, root: root, style: style)
                    let read = try XCTUnwrap(SequenceVoicing.read(lines, scale: scale, root: root), name)
                    XCTAssertEqual(read.style, style, name)
                    XCTAssertEqual(SequenceVoicing.lines(for: read.chords, steps: 16, scale: scale, root: root, style: style), lines, name)
                }
            }
        }
    }

    func testRhythmsLeaveRoomBeforeTheNextChord() {
        let all = SequenceVoicing.Rhythm.allCases
        XCTAssertEqual(SequenceVoicing.RhythmGroup.allCases.flatMap(\.rhythms), all, "the submenus have them all, in the order of the arrows")
        for rhythm in all {
            XCTAssertEqual(rhythm.isArpeggio || rhythm == .held, rhythm.steps == nil, "\(rhythm)")
            guard let steps = rhythm.steps else { continue }
            XCTAssertTrue(steps.count % 4 == 0 && 16 % steps.count == 0, "\(rhythm)")
            for first in stride(from: 0, to: steps.count, by: 4) {
                XCTAssertTrue(steps[first ..< first + 4].contains(true), "\(rhythm)")
                XCTAssertFalse(steps[first + 3] && steps[(first + 4) % steps.count], "\(rhythm) runs into the next chord")
            }
        }
    }

    /// The end of a note must not jump to the chord that comes next.
    func testAChordThatStillRingsKeepsItsNotes() {
        for rhythm in SequenceVoicing.Rhythm.allCases {
            for chords in [[0, 5, 2, 6], [0, nil, 3, 4], [.pair(0, 4), 5, 2, .pair(3, 6)]] as [[SequenceChord?]] {
                let lines = SequenceVoicing.lines(for: chords, steps: 16, scale: minor, root: a, style: .init(rhythm: rhythm))
                for step in 0 ..< 16 where lines.gates[step] && !lines.gates[(step + 1) % 16] {
                    for voice in lines.notes {
                        XCTAssertEqual(voice[(step + 1) % 16], voice[step], "\(rhythm) \(chords) after step \(step + 1)")
                    }
                }
            }
        }
    }

    func testEveryChordIsStruckInEveryRhythm() {
        for rhythm in SequenceVoicing.Rhythm.allCases {
            let lines = SequenceVoicing.lines(for: [0, .pair(5, 6), 2, 4], steps: 16, scale: minor, root: a, style: .init(rhythm: rhythm))
            for place in 0 ..< 4 {
                XCTAssertTrue(lines.gates[place * 4 ..< place * 4 + 4].contains(true), "\(rhythm) \(place)")
            }
            XCTAssertTrue(lines.gates[4] && lines.gates[6], "\(rhythm): both of the two")
        }
        let up = SequenceVoicing.lines(for: [0], steps: 4, scale: minor, root: a, style: .init(rhythm: .arpUp)).notes[0]
        XCTAssertEqual(up, [57, 60, 64, 69])
    }

    // MARK: Rows to try

    func testRowsPutAsideAndKept() throws {
        var shelf = SequenceChordShelf()
        shelf.putAside([nil, nil])
        XCTAssertTrue(shelf.tries.isEmpty)
        shelf.putAside([0, .pair(5, 4), nil, 6])
        shelf.putAside([0, .pair(5, 4), nil, 6])
        shelf.putAside([0, 3])
        XCTAssertEqual(shelf.tries.count, 2)
        shelf.toggleStar(shelf.tries[1].id)
        XCTAssertEqual(shelf.kept.map(\.chords), [[0, .pair(5, 4), nil, 6]])
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("chords-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: url) }
        try shelf.write(to: url)
        let read = try XCTUnwrap(SequenceChordShelf.load(from: url))
        XCTAssertEqual(read.kept, shelf.kept)
        XCTAssertTrue(read.tries.isEmpty, "tries are for now only")
        XCTAssertEqual(read.kept[0].spread(over: 6).count, 6)
        try Data("nonsense".utf8).write(to: url)
        XCTAssertNil(SequenceChordShelf.load(from: url))
        for _ in 0 ..< 20 {
            shelf.putAside((0 ..< 4).map { _ in .degree(Int.random(in: 0 ..< 1000)) })
        }
        XCTAssertEqual(shelf.tries.count, SequenceChordShelf.mostTries)
    }
}
