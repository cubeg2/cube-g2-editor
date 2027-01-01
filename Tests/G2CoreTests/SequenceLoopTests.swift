// SequenceLoopTests.swift
// Make a loop: every style with every mood gives parts that fit together, and one part can be made anew alone.

@testable import G2Core
import XCTest

final class SequenceLoopTests: XCTestCase {
    private static let styles: [SequenceLoopStyle?] = [nil] + SequenceLoopStyle.allCases.map { $0 }

    private func loop(_ style: SequenceLoopStyle?, _ mood: SequenceHarmony.Mood, seed: Int, root: Int = 9, scale: MusicalScale? = nil,
                      steps: Int = 32) -> SequenceLoop
    {
        var random = SequenceSeed(seed)
        return SequenceLoop(style: style, mood: mood, root: root, scale: scale ?? mood.loopScale, steps: steps,
                            bassBase: SequenceLoop.bassBase(for: 38, root: root), melodyBase: SequenceLoop.melodyBase(for: 71, root: root),
                            using: &random)
    }

    /// `check` with every style, mood, length and amount.
    private func everyLoop(_ check: (SequenceLoop, SequenceLoop.Rendered, String) -> Void) {
        for style in Self.styles {
            for mood in SequenceHarmony.Mood.allCases {
                for steps in [16, 32] {
                    for busy in [-2, 0, 3] {
                        for seed in 0 ..< 8 {
                            var loop = loop(style, mood, seed: seed, root: seed, steps: steps)
                            for part in SequenceLoop.Part.allCases {
                                loop[part].busy = busy
                            }
                            check(loop, loop.rendered(), "\(style?.rawValue ?? "Free") \(mood) \(steps) steps, busy \(busy), seed \(seed)")
                        }
                    }
                }
            }
        }
    }

    func testNotesFitTheScaleAndTheBeatFitsTheChord() {
        everyLoop { loop, result, name in
            XCTAssertEqual(result.melody.count, loop.steps, name)
            XCTAssertEqual(result.bass.count, loop.steps, name)
            XCTAssertEqual(result.chords.count, loop.steps / 4, name)
            for (step, note) in result.melody.enumerated() {
                guard let note else { continue }
                XCTAssertTrue(loop.scale.contains(note, root: loop.root), name)
                XCTAssertTrue((loop.melodyBase + 7 ... loop.melodyBase + 36).contains(note), name)
                let chord = result.chords[step / 4]
                if step % 4 == 0 {
                    XCTAssertTrue(SequenceHarmony.pitchClasses(of: chord, scale: loop.scale, root: loop.root).contains(note % 12), name)
                }
            }
            for note in result.bass.compactMap({ $0 }) {
                XCTAssertTrue(loop.scale.contains(note, root: loop.root), name)
                XCTAssertTrue((loop.bassBase ... loop.bassBase + 23).contains(note), name)
            }
        }
    }

    func testNoPartOfNotesFallsSilent() {
        everyLoop { _, result, name in
            XCTAssertTrue(result.melody.contains { $0 != nil }, name)
            XCTAssertTrue(result.bass.contains { $0 != nil }, name)
        }
    }

    func testTiesNeverPlayANoteOfTheirOwnAndAccentsHaveSomethingSofterBesideThem() {
        everyLoop { _, result, name in
            for (line, touch) in [(result.bass, result.bassTouch), (result.melody, result.melodyTouch)] {
                let gates = line.map { $0 != nil }
                XCTAssertEqual(SequenceTies.valid(touch.ties, gates: gates), touch.ties, name)
                XCTAssertTrue(touch.accents.contains(true), name)
                XCTAssertTrue(zip(touch.accents, gates).allSatisfy { !$0 || $1 }, name)
                if gates.filter({ $0 }).count > 3 { XCTAssertNotEqual(touch.accents, gates, name) }
                XCTAssertFalse(touch.ties[line.count - 1], "\(name): the end does not run into the start")
                let strengths = touch.strengths(of: line)
                for step in gates.indices where gates[step] {
                    XCTAssertEqual(strengths[step], touch.accents[step] ? 127 : 84, name)
                }
            }
        }
    }

    func testTiesWithoutAnOpenNoteGoAway() {
        func valid(_ ties: String, _ gates: String) -> String {
            String(SequenceTies.valid(ties.map { $0 == "=" }, gates: gates.map { $0 == "x" }).map { $0 ? "=" : "." })
        }
        XCTAssertEqual(valid("==..=.=.", "x...x..."), "==..=...")
        XCTAssertEqual(valid("==..", "...."), "....")
        XCTAssertEqual(valid(".===", "x..."), "....", "a tie after a note that is not held")
        XCTAssertEqual(valid("==..", "x...x..."), "==..", "a short row goes round")
        XCTAssertEqual(valid("==..", "x......."), "....", "it would play a note the second time")
        XCTAssertEqual(valid("===.", "x...xx.."), "===.")
        XCTAssertEqual(valid("===.", "xx...x.."), ".==.", "the first step has no note the second time")
    }

    // MARK: Song

    /// Every set of rows a patch can have.
    private static let sets: [Set<SequenceLoopRole>] = (1 ..< 32).map { bits in
        Set(SequenceLoopRole.allCases.enumerated().filter { bits >> $0.offset & 1 == 1 }.map(\.element))
    }

    func testEverySectionIsHeardWhateverThePatchHas() {
        for style in Self.styles {
            for seed in 0 ..< 3 {
                let loop = loop(style, SequenceHarmony.Mood.allCases[seed % 5], seed: seed, steps: seed % 2 == 0 ? 16 : 32), own = loop.rendered()
                for roles in Self.sets where roles.contains(where: own.plays) {
                    for section in SequenceLoop.Section.allCases {
                        let score = loop.score(of: section, for: roles)
                        XCTAssertTrue(roles.contains { !score.rests.contains($0) && score.result.plays($0) },
                                      "\(style?.rawValue ?? "Free") \(section) \(roles.map(\.rawValue)) seed \(seed)")
                    }
                }
            }
        }
    }

    func testTheSectionsOfASong() {
        let all = Set(SequenceLoopRole.allCases)
        for seed in 0 ..< 30 {
            let loop = loop(.house, .dark, seed: seed), own = loop.rendered()
            func score(_ section: SequenceLoop.Section) -> SequenceLoop.SectionScore {
                loop.score(of: section, for: all)
            }
            XCTAssertEqual(score(.main), .init(loop: loop, result: own, rests: []))
            XCTAssertEqual(score(.second).result.kick, own.kick)
            XCTAssertNotEqual(score(.second).result.melody, own.melody)
            XCTAssertEqual(score(.second).result.melody.map { $0 != nil }, own.melody.map { $0 != nil })
            XCTAssertEqual(score(.second), score(.second), "the same song every time")
            XCTAssertEqual(score(.pause).rests, [.kick, .snare, .hat])
            XCTAssertEqual(Array(score(.build).result.snare.suffix(4)), [true, true, true, true])
            for section in SequenceLoop.Section.allCases {
                XCTAssertEqual(score(section).result.chords, own.chords, "one harmony for the whole song")
            }
        }
    }

    func testAPatchWithOnlyAMelodyStillHasASong() {
        let loop = loop(.house, .calm, seed: 4), own = loop.rendered()
        let intro = loop.score(of: .intro, for: [.melody]), outro = loop.score(of: .outro, for: [.melody])
        XCTAssertFalse(intro.rests.contains(.melody))
        XCTAssertLessThan(intro.result.melody.compactMap { $0 }.count, own.melody.compactMap { $0 }.count)
        XCTAssertNotEqual(intro.result.melody, outro.result.melody)
    }

    // MARK: Favourites

    func testAFavouriteComesBackFromTheFileTheSame() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("loops-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertEqual(SequenceLoopShelf.load(from: url), SequenceLoopShelf(), "no file yet")
        var shelf = SequenceLoopShelf(), first = loop(.acid, .tense, seed: 1), second = loop(nil, .calm, seed: 2, steps: 16)
        first[.bass].busy = 2
        second.givenChords = [0, 3, 4, 0]
        shelf.toggle(first)
        shelf.toggle(second)
        try shelf.write(to: url)
        let read = try XCTUnwrap(SequenceLoopShelf.load(from: url))
        XCTAssertEqual(read, shelf)
        XCTAssertEqual(read.favourites.map(\.loop), [second, first], "the newest first")
        XCTAssertEqual(read.favourites[1].loop.rendered(), first.rendered())
    }

    func testAStarGoesOnAndOffAndKnowsTheLoopInAnotherPatch() {
        var shelf = SequenceLoopShelf(), loop = loop(.acid, .tense, seed: 1)
        shelf.toggle(loop)
        loop.root = 3
        loop.melodyBase = 63
        loop.steps = 16
        XCTAssertNotNil(shelf.favourite(like: loop))
        var other = loop
        other[.drums].busy += 1
        XCTAssertNil(shelf.favourite(like: other))
        shelf.toggle(loop)
        XCTAssertTrue(shelf.favourites.isEmpty)
    }

    func testADamagedFileIsNotTakenForAnEmptyOne() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("loops-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("not json".utf8).write(to: url)
        XCTAssertNil(SequenceLoopShelf.load(from: url))
        // One entry from a newer version, one with a root that is no key.
        var shelf = SequenceLoopShelf(), wrong = loop(.house, .dark, seed: 9)
        wrong.root = 40
        shelf.toggle(loop(.house, .dark, seed: 8))
        shelf.toggle(wrong)
        try shelf.write(to: url)
        let text = try String(contentsOf: url, encoding: .utf8).replacingOccurrences(of: "\"favourites\" : [", with: "\"favourites\" : [ {\"new\": 1},")
        try Data(text.utf8).write(to: url)
        XCTAssertEqual(SequenceLoopShelf.load(from: url)?.favourites.map(\.loop), [loop(.house, .dark, seed: 8)])
    }

    func testTheMelodyRepeatsItsMotifAndEndsWithARest() {
        for seed in 0 ..< 40 {
            let result = loop(.house, .dark, seed: seed).rendered()
            XCTAssertEqual(result.phrases, [.motif, .again, .change, .ending])
            let played = result.melody.map { $0 != nil }
            XCTAssertEqual(Array(played[0 ..< 8]), Array(played[8 ..< 16]), "the same rhythm again")
            XCTAssertNil(result.melody[31])
        }
        XCTAssertEqual(loop(.house, .dark, seed: 1, steps: 16).rendered().phrases, [.motif, .ending])
    }

    func testAnotherPartLeavesTheOthersAlone() {
        for seed in 0 ..< 30 {
            var random = SequenceSeed(seed)
            let old = loop(.techno, .dark, seed: seed), before = old.rendered()
            func renewed(_ renewal: SequenceLoop.Renewal) -> SequenceLoop.Rendered {
                old.renewed(renewal, style: .techno, mood: .dark, using: &random).rendered()
            }
            let drums = renewed(.part(.drums))
            XCTAssertFalse(drums.sounds(like: before, in: .part(.drums)))
            XCTAssertEqual([drums.bass, drums.melody], [before.bass, before.melody])
            let rhythm = renewed(.melodyRhythm)
            XCTAssertNotEqual(rhythm.melody.prefix(8).map { $0 != nil }, before.melody.prefix(8).map { $0 != nil })
            XCTAssertEqual(rhythm.bass, before.bass)
            let notes = renewed(.melodyNotes)
            XCTAssertEqual(notes.melody.map { $0 != nil }, before.melody.map { $0 != nil }, "the rhythm stays")
            XCTAssertNotEqual(notes.melody, before.melody)
        }
    }

    func testAKnownPartIsNotOfferedAgain() {
        var random = SequenceSeed(3), loop = loop(.techno, .dark, seed: 3)
        var known = [loop.rendered()]
        for _ in 0 ..< 6 {
            loop = loop.renewed(.part(.drums), style: .techno, mood: .dark, known: known, using: &random)
            let result = loop.rendered()
            XCTAssertFalse(known.contains { $0.sounds(like: result, in: .part(.drums)) })
            known.append(result)
        }
    }

    /// The G2 can hold the notes to any scale, so a loop has to work in all of them.
    func testEveryScaleWorks() {
        for scale in MusicalScale.allCases {
            for mood in SequenceHarmony.Mood.allCases {
                let loop = loop(.trance, mood, seed: 5, root: 4, scale: scale), result = loop.rendered()
                XCTAssertTrue(result.melody.compactMap { $0 }.allSatisfy { SequenceArpeggio.degreeScale(scale).contains($0, root: 4) }, scale.title)
                XCTAssertTrue(result.chords.allSatisfy { ($0.degree ?? 99) < SequenceHarmony.degreeCount(of: loop.scale) }, scale.title)
            }
        }
    }

    func testALoopStaysInTheRegisterOfThePatch() {
        for average in [5, 36, 60, 96, 127] {
            let bass = SequenceLoop.bassBase(for: average, root: 9), melody = SequenceLoop.melodyBase(for: average, root: 9)
            XCTAssertEqual([bass % 12, melody % 12], [9, 9])
            XCTAssertTrue(bass + 23 <= 127 && melody >= 0)
        }
        XCTAssertEqual(SequenceLoop.bassBase(for: 38, root: 9), 33)
        // A loop that was kept is read as the same register, so loops made one after another do not drift.
        for seed in 0 ..< 30 {
            let loop = loop(.house, .dark, seed: seed), bass = loop.rendered().bass.compactMap { $0 }
            let average = bass.reduce(0, +) / bass.count
            XCTAssertLessThanOrEqual(abs(SequenceLoop.bassBase(for: average, root: 9) - loop.bassBase), 12)
        }
    }

    func testChordsThatAreThereStay() {
        var loop = loop(.techno, .dark, seed: 2)
        loop.givenChords = [0, 0, 5, 5, 3, 3, 4, 4]
        XCTAssertEqual(loop.rendered().chords, [0, 0, 5, 5, 3, 3, 4, 4])
        let bass = loop.rendered().bass
        loop.givenChords = Array(repeating: 0, count: 8)
        XCTAssertNotEqual(loop.rendered().bass, bass, "the bass follows them")
    }

    func testWhoPlaysWhat() {
        func note(_ words: String, _ average: Int) -> SequenceLoopRole.Lane {
            .init(words: words, averageNote: average)
        }
        func drum(_ words: String) -> SequenceLoopRole.Lane {
            .init(words: words, averageNote: nil)
        }
        XCTAssertEqual(SequenceLoopRole.guessed(for: [note("Seq 1", 70), note("Seq 2", 40)]), [.melody, .bass])
        XCTAssertEqual(SequenceLoopRole.guessed(for: [note("Seq 1", 40), note("Bass", 70)]), [.melody, .bass])
        XCTAssertEqual(SequenceLoopRole.guessed(for: [note("Seq", 40)]), [.melody])
        XCTAssertEqual(SequenceLoopRole.guessed(for: [note("a", 40), note("b", 50), note("c", 70)]), [.bass, nil, .melody])
        XCTAssertEqual(SequenceLoopRole.guessed(for: [drum("HiHat · Trig"), drum("Osc1 · Sync"), drum("BD · Trig")]), [.hat, .snare, .kick])
        XCTAssertEqual(SequenceLoopRole.guessed(for: [drum("Env1"), drum("Env2"), drum("Env3"), drum("Env4")]), [.kick, .snare, .hat, nil])
        // What was chosen by hand stays, and its part is taken.
        XCTAssertEqual(SequenceLoopRole.guessed(for: [note("a", 40), note("b", 70)], chosen: [0: .melody]), [.melody, .bass])
        XCTAssertEqual(SequenceLoopRole.guessed(for: [note("a", 40), note("b", 70)], chosen: [0: nil]), [nil, .melody])
    }

    func testTension() {
        let minor = [9, 0, 4] // A minor
        XCTAssertEqual([69, 71, 72, 74, 76, 77, 79].map { SequenceTension(note: $0, chord: minor) },
                       [.rest, .tense, .rest, .leaning, .rest, .tense, .leaning])
    }
}
