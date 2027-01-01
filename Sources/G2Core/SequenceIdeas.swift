// SequenceIdeas.swift
// What the Create side of the Sequence Editor proposes: twelve rhythms or twelve melodies made from the pattern as it
// is, and the orbit that draws two rows of values at once.
//
// Pure functions over value arrays, like `SequencePattern`. The window shows the results as small pictures and
// writes the chosen one as ordinary step values.
// → [[Docs/ui/sequence-editor-redesign]] "Skąd pomysły"

import Foundation

/// The same numbers for the same seed, so a set of ideas stays put while the window redraws.
public struct SequenceSeed: RandomNumberGenerator, Sendable {
    private var state: UInt64

    public init(_ seed: Int, idea: Int = 0) {
        state = UInt64(bitPattern: Int64(seed)) &* 0x9E37_79B9_7F4A_7C15 &+ UInt64(idea) &* 0xBF58_476D_1CE4_E5B9
    }

    public mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var mixed = state
        mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
        mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
        return mixed ^ (mixed >> 31)
    }
}

/// How a melody idea moves.
public enum SequenceNoteStyle: String, CaseIterable, Identifiable, Sendable {
    case likeNow = "Like now", walk = "Walk", motif = "Motif", arpeggio = "Arpeggio", acid = "Acid", pedal = "Pedal", shape = "Shape"

    public var id: String {
        rawValue
    }

    /// Tooltip text — English.
    public var help: String {
        switch self {
        case .likeNow: "Uses the notes of the pattern and the moves between them"
        case .walk: "Small steps along the scale"
        case .motif: "A short figure of four notes, repeated"
        case .arpeggio: "The chord, note after note"
        case .acid: "Mostly the low note, with jumps"
        case .pedal: "The low note returns on every other step"
        case .shape: "Draw a line; the melody goes where it goes"
        }
    }
}

public enum SequenceIdeas {
    public static let count = 12
    /// How many are made at most to find `count` that all differ.
    static let attempts = count * 5

    /// The first `count` ideas that differ from each other. `make` gets the number of the attempt; `isIdea` = it changes
    /// something.
    public static func different<Idea>(_ make: (Int) -> Idea?, isIdea: (Idea) -> Bool, areSame: (Idea, Idea) -> Bool) -> [Idea] {
        var found: [Idea] = []
        for attempt in 0 ..< attempts where found.count < count {
            guard let idea = make(attempt), isIdea(idea), !found.contains(where: { areSame($0, idea) }) else { continue }
            found.append(idea)
        }
        return found
    }

    /// What the melodies are made of. `chords` are those above the steps, one to four of them (`nil` = no chord: the whole scale).
    public struct Material: Sendable {
        public var range: ClosedRange<Int>
        public var scale: MusicalScale
        public var root: Int
        public var chords: [SequenceChord?]
        /// Where the steps start under the chords (a later part of a long pattern).
        public var firstStep: Int
        /// The line of Shape, 0…1 for every step.
        public var line: [Double] = []

        public init(range: ClosedRange<Int>, scale: MusicalScale, root: Int, chords: [SequenceChord?], firstStep: Int = 0) {
            self.range = range
            self.scale = scale
            self.root = root
            self.chords = chords
            self.firstStep = firstStep
        }

        /// The notes allowed anywhere in the range.
        var pool: [Int] {
            let notes = scale.notes(in: range, root: root)
            return notes.isEmpty ? [scale.snapped(range.lowerBound, root: root)] : notes
        }

        var chordsFromFirstStep: [SequenceChord?] {
            Array(chords.dropFirst(firstStep / SequenceHarmony.stepsPerChord))
        }

        /// The notes that fit the chord above `step`, or the pool when there is no chord.
        func tones(at step: Int) -> [Int] {
            guard let chord = SequenceHarmony.chord(above: step + firstStep, of: chords) else { return pool }
            let notes = SequenceHarmony.tones(of: chord, scale: scale, root: root, in: range)
            return notes.isEmpty ? pool : notes
        }
    }

    /// Idea `idea` for the on/off row: `change` percent of the played steps are taken from an even spread of about
    /// `hits` hits, the rest stay. Steps after `length` stay.
    public static func rhythm(current: [Int], length: Int, hits: Int, change: Int, idea: Int,
                              using generator: inout some RandomNumberGenerator) -> [Int]
    {
        let steps = max(1, min(current.count, length))
        let offsets = [0, -2, 2, -1, 1, 3, -3, 4, 0, -4, 5, 2]
        let wanted = max(1, min(steps, hits + offsets[idea % offsets.count]))
        let even = EuclideanRhythm.pattern(hits: wanted, steps: steps,
                                           rotation: Int.random(in: 0 ..< steps, using: &generator))
        return current.enumerated().map { step, gate in
            guard step < steps, Int.random(in: 0 ..< 100, using: &generator) < change else { return gate }
            return even[step] ? 1 : 0
        }
    }

    /// A melody in `style`: `change` percent of the played steps get a new note, the rest stay.
    public static func notes(_ style: SequenceNoteStyle, current: [Int], length: Int, material: Material, change: Int,
                             using generator: inout some RandomNumberGenerator) -> [Int]
    {
        let steps = max(1, min(current.count, length))
        let pool = material.pool
        let figure = (0 ..< 4).map { _ in Int.random(in: 0 ..< 5, using: &generator) }
        let learned = style == .likeNow
            ? SequenceGenerator.markov.notes(count: steps, current: current, length: steps, range: 0 ... 127,
                                             scale: material.scale, root: material.root, using: &generator) : []
        let drawn = style == .shape
            ? SequenceMelody(notes: current, gates: current.map { _ in true }, scale: material.scale, root: material.root,
                             chords: material.chordsFromFirstStep).following(material.line, in: material.range) : []
        var position = Int.random(in: 0 ..< pool.count, using: &generator)
        return current.enumerated().map { step, old in
            guard step < steps else { return old }
            let tones = material.tones(at: step)
            let next: Int
            switch style {
            case .likeNow:
                next = learned[step]
            case .walk:
                position = max(0, min(pool.count - 1, position + Int.random(in: -2 ... 2, using: &generator)))
                // The first step of every beat lands on the chord.
                next = step % 4 == 0
                    ? SequenceHarmony.nearest(to: pool[position], in: tones, middle: pool[pool.count / 2]) : pool[position]
            case .motif:
                next = tones[figure[step % 4] % tones.count]
            case .arpeggio:
                next = tones[step % tones.count]
            case .acid:
                let draw = Int.random(in: 0 ..< 100, using: &generator)
                next = draw < 55 ? tones[0] : draw < 78 ? tones[min(1, tones.count - 1)] : tones[tones.count - 1]
            case .shape:
                next = drawn[step]
            case .pedal:
                next = step % 2 == 0 ? tones[0] : pool.randomElement(using: &generator) ?? tones[0]
            }
            return Int.random(in: 0 ..< 100, using: &generator) < change ? next : old
        }
    }

    /// An arpeggio over the chords above the steps: every step takes its own chord, in `direction` over `octaves`.
    /// `chord` (notes) replaces them with one chord for the whole pattern; `start` shifts where the figure begins, `paces` are those of the chords in turn.
    public static func arpeggio(current: [Int], length: Int, material: Material, chord: [Int]?,
                                direction: ArpeggioDirection, octaves: Int, start: Int, paces: [ArpeggioPace] = [.plain],
                                using generator: inout some RandomNumberGenerator) -> [Int]
    {
        let steps = max(1, min(current.count, length))
        var lines: [Int: [Int]] = [:]
        return current.enumerated().map { step, old in
            guard step < steps else { return old }
            let place = (step + material.firstStep) / SequenceHarmony.stepsPerChord
            let isLate = (step + material.firstStep) % SequenceHarmony.stepsPerChord >= SequenceHarmony.stepsPerChord / 2
            let isPair = material.chords.indices.contains(place) && material.chords[place]?.isPair == true
            // Two chords in one place are two lines.
            let position = chord == nil ? place * 2 + (isPair && isLate ? 1 : 0) : 0
            if lines[position] == nil {
                let octave = material.range.lowerBound ... min(127, material.range.lowerBound + 11)
                var low = material
                low.range = octave
                let notes = chord ?? low.tones(at: step)
                lines[position] = SequenceArpeggio.steps(chord: notes, direction: direction, octaves: octaves,
                                                         count: SequencerLayout.steps * 2, using: &generator)
            }
            guard let line = lines[position], !line.isEmpty else { return old }
            return line[(paces[place % paces.count].place(step) + start) % line.count]
        }
    }

    /// One closed path read as two rows of values (left–right and up–down), 0…127. `width` and `height` are the
    /// reach from the middle, `turns` how often it goes round in `count` steps, `start` where it begins (in steps).
    public static func orbit(width: Int, height: Int, turns: Int, start: Int,
                             count: Int = SequencerLayout.steps) -> (x: [Int], y: [Int])
    {
        let points = (0 ..< count).map { step -> (Int, Int) in
            let angle = (Double(step * turns) + Double(start)) / Double(max(1, count)) * 2 * Double.pi
            // From three turns on the vertical movement runs at another speed, so the path is a figure, not a circle.
            let x = 64 + Double(width) * cos(angle)
            let y = 64 + Double(height) * sin(angle * (turns > 2 ? 1.5 : 1))
            return (max(0, min(127, Int(x.rounded()))), max(0, min(127, Int(y.rounded()))))
        }
        return (points.map(\.0), points.map(\.1))
    }
}
