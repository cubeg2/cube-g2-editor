// SequenceHarmony.swift
// Chords for the Sequence Editor: four of them over the 16 steps, written as degrees of the chosen scale, so
// a progression works in every key. A note sequencer follows them by moving each note to the nearest note of
// the chord above it.
//
// Pure functions over value arrays, like `SequencePattern`: nothing is added to the patch, the window writes
// the result as ordinary step values.
// → [[Docs/ui/sequence-editor-redesign]] "Progresje akordów"

import Foundation

public enum SequenceHarmony {
    /// One chord lasts this many steps.
    public static let stepsPerChord = 4
    public static let chordCount = SequencerLayout.steps / stepsPerChord
    /// The chords of the longest chain there can be.
    public static let mostChords = SequencerLayout.mostSteps / stepsPerChord

    /// The places of the chords above `steps` steps, of which the first is number `firstStep` (from 0).
    public static func span(ofSteps steps: Int, from firstStep: Int) -> Range<Int> {
        let first = firstStep / stepsPerChord
        return first ..< first + max(1, steps / stepsPerChord)
    }

    /// Neighbours with the same chord, together: where a chord has no room for its name, the group shows it once.
    public static func runs(of chords: [SequenceChord?]) -> [Range<Int>] {
        var runs: [Range<Int>] = []
        for (place, chord) in chords.enumerated() {
            if let last = runs.last, chords[last.lowerBound] == chord {
                runs[runs.count - 1] = last.lowerBound ..< place + 1
            } else {
                runs.append(place ..< place + 1)
            }
        }
        return runs
    }

    /// Degrees a chord can be built on: the notes of the scale, seven at most. The chromatic scale has no degrees,
    /// so its chords are those of major.
    public static func degreeCount(of scale: MusicalScale) -> Int {
        min(SequenceArpeggio.degreeScale(scale).intervals.count, 7)
    }

    /// The note of `tones` nearest to `note`; of two equally near ones the one closer to `middle`, so a melody that
    /// is moved again and again does not drift away.
    public static func nearest(to note: Int, in tones: [Int], middle: Int) -> Int {
        tones.min { lhs, rhs in
            (abs(lhs - note), abs(lhs - middle), lhs) < (abs(rhs - note), abs(rhs - middle), rhs)
        } ?? note
    }

    /// The pattern moved onto `chords` (`nil` = no chord there). Only steps under a chord that differs from `old`
    /// move, so choosing one chord leaves the rest of the melody alone.
    public static func fitted(_ notes: [Int], to chords: [SequenceChord?], from old: [SequenceChord?], scale: MusicalScale, root: Int,
                              middle: Int) -> [Int]
    {
        notes.enumerated().map { step, note in
            guard let chord = chord(above: step, of: chords), chord != self.chord(above: step, of: old) else { return note }
            let range = max(0, note - 12) ... min(127, note + 12)
            return nearest(to: note, in: tones(of: chord, scale: scale, root: root, in: range), middle: middle)
        }
    }

    // MARK: Progressions

    public struct Progression: Identifiable, Sendable {
        /// Degrees as musicians count them, from 1.
        public let name: String
        public let style: String
        /// Degrees from 0, one per chord.
        public let degrees: [Int]
        public let group: ProgressionGroup

        public var id: String {
            name + style
        }

        init(_ style: String, _ numbers: [Int], _ group: ProgressionGroup) {
            name = numbers.map(String.init).joined(separator: "–")
            self.style = style
            degrees = numbers.map { $0 - 1 }
            self.group = group
        }

        /// The degrees inside a scale with fewer notes than the progression reaches.
        public func degrees(in scale: MusicalScale) -> [Int] {
            degrees.map { $0 % SequenceHarmony.degreeCount(of: scale) }
        }
    }

    /// The submenus of Ready row.
    public enum ProgressionGroup: String, CaseIterable, Sendable {
        case songs = "Songs", club = "Dark and hypnotic", moods = "Modes and moods", jazz = "Jazz, soul and blues"

        public var progressions: [Progression] {
            SequenceHarmony.progressions.filter { $0.group == self }
        }
    }

    public static let progressions: [Progression] = [
        .init("minor pop", [1, 6, 3, 7], .songs),
        .init("pop", [1, 5, 6, 4], .songs),
        .init("pop, from the 6th", [6, 4, 1, 5], .songs),
        .init("pop, from the 4th", [4, 1, 5, 6], .songs),
        .init("pop, home late", [4, 5, 6, 1], .songs),
        .init("classic", [1, 4, 5, 1], .songs),
        .init("fifties", [1, 6, 4, 5], .songs),
        .init("canon", [1, 5, 6, 3], .songs),
        .init("ballad", [1, 3, 4, 5], .songs),
        .init("folk", [1, 4, 1, 5], .songs),
        .init("rock", [1, 5, 4, 5], .songs),
        .init("sad song", [6, 5, 4, 5], .songs),
        .init("epic minor", [1, 6, 7, 1], .songs),
        .init("circle of fifths", [1, 4, 7, 3], .songs),
        .init("Andalusian", [1, 7, 6, 5], .songs),
        .init("Japanese pop", [4, 5, 3, 6], .songs),
        .init("trance, rock", [1, 7, 6, 7], .club),
        .init("uplifting trance", [6, 7, 1, 1], .club),
        .init("trance, from the 4th", [4, 6, 7, 1], .club),
        .init("progressive", [1, 3, 6, 7], .club),
        .init("rising hook", [1, 3, 7, 6], .club),
        .init("one chord", [1, 1, 1, 1], .club),
        .init("two chords, dub", [1, 1, 6, 6], .club),
        .init("two chords, techno", [1, 1, 7, 7], .club),
        .init("two chords, half step", [1, 1, 2, 2], .club),
        .init("two chords, dark", [1, 1, 3, 3], .club),
        .init("two chords, heavy", [1, 1, 5, 5], .club),
        .init("step down at the end", [1, 1, 1, 7], .club),
        .init("half step at the end", [1, 1, 1, 2], .club),
        .init("dark turn at the end", [1, 1, 1, 6], .club),
        .init("slow fall", [1, 7, 6, 6], .club),
        .init("deep house", [1, 4, 5, 4], .club),
        .init("deep house, moving", [1, 5, 1, 4], .club),
        .init("there and back", [1, 6, 1, 7], .club),
        .init("Phrygian", [1, 2, 1, 7], .moods),
        .init("Dorian vamp", [1, 4, 1, 4], .moods),
        .init("Dorian lift", [1, 2, 4, 1], .moods),
        .init("Lydian vamp", [1, 2, 1, 2], .moods),
        .init("Lydian, floating", [1, 2, 3, 2], .moods),
        .init("Mixolydian vamp", [1, 7, 1, 7], .moods),
        .init("Mixolydian rock", [1, 7, 4, 1], .moods),
        .init("Aeolian drift", [1, 6, 1, 6], .moods),
        .init("open thirds", [1, 3, 1, 3], .moods),
        .init("climbing thirds", [1, 3, 5, 7], .moods),
        .init("falling thirds", [1, 6, 4, 2], .moods),
        .init("steps up", [1, 2, 3, 4], .moods),
        .init("steps down", [4, 3, 2, 1], .moods),
        .init("rising fifths", [1, 5, 2, 6], .moods),
        .init("never home", [4, 5, 4, 5], .moods),
        .init("never home, minor", [6, 7, 6, 7], .moods),
        .init("jazz", [2, 5, 1, 1], .jazz),
        .init("jazz turnaround", [1, 6, 2, 5], .jazz),
        .init("jazz, long way home", [3, 6, 2, 5], .jazz),
        .init("bossa", [1, 2, 5, 1], .jazz),
        .init("backdoor", [4, 7, 1, 1], .jazz),
        .init("blues feel", [1, 1, 4, 1], .jazz),
        .init("slow blues", [1, 1, 5, 4], .jazz),
    ]

    /// A starting point for Journey and Tension.
    public enum Mood: String, CaseIterable, Identifiable, Sendable {
        case dark = "Dark", hypnotic = "Hypnotic", tense = "Tense", alien = "Alien", calm = "Calm"

        public var id: String {
            rawValue
        }

        public var journey: Int {
            switch self {
            case .dark: 70
            case .hypnotic: 25
            case .tense: 80
            case .alien: 100
            case .calm: 60
            }
        }

        public var tension: Int {
            switch self {
            case .dark: 35
            case .hypnotic: 20
            case .tense: 80
            case .alien: 60
            case .calm: 0
            }
        }
    }

    /// `count` chords from the root on. `journey` (percent): how often the chord changes. `tension` (percent): how often
    /// it moves to a restless degree (2, 5, 3) instead of a settled one (1, 4, 7, 6).
    public static func randomChords(journey: Int, tension: Int, scale: MusicalScale, count chords: Int = chordCount,
                                    using generator: inout some RandomNumberGenerator) -> [Int]
    {
        let count = degreeCount(of: scale)
        var result = [0]
        while result.count < chords {
            let last = result[result.count - 1]
            guard Int.random(in: 0 ..< 100, using: &generator) < journey else {
                result.append(last)
                continue
            }
            let restless = Int.random(in: 0 ..< 100, using: &generator) < tension
            let choices = Set((restless ? [1, 4, 2] : [0, 3, 6, 5]).map { $0 % count }).subtracting([last]).sorted()
            result.append(choices.randomElement(using: &generator) ?? last)
        }
        return result
    }
}
