// SequenceLoop.swift
// Make a loop: chords, drums, bass and a melody that belong together. A loop is a few numbers — a seed, a style and a
// mood for each part — and `rendered` turns them into steps, always the same ones, so one part can be made anew while
// the rest stays.
//
// The melody is a phrase: a motif of eight steps, the motif again, the motif changed, and an ending with a rest.
// Pure functions, like `SequencePattern`; the window writes the result as ordinary steps.
// → [[Docs/ui/sequence-editor-redesign]] "Make a loop"

import Foundation

public struct SequenceLoop: Equatable, Sendable {
    public enum Part: String, CaseIterable, Identifiable, Sendable {
        case melody = "Melody", bass = "Bass", drums = "Drums", chords = "Chords"

        public var id: String {
            rawValue
        }
    }

    /// What can be made anew: a part, or one side of the melody.
    public enum Renewal: Equatable, Sendable {
        case part(Part)
        /// Another rhythm for the same notes, and other notes in the same rhythm.
        case melodyRhythm, melodyNotes

        public var part: Part {
            if case let .part(part) = self { part } else { .melody }
        }
    }

    public struct Spec: Codable, Equatable, Sendable {
        public var seed: Int
        /// The notes of the melody have a seed of their own.
        public var tune: Int
        /// `nil` = the mood gives the rhythm too.
        public var style: SequenceLoopStyle?
        public var mood: SequenceHarmony.Mood
        /// Calmer or busier, −2…3.
        public var busy = 0
        /// Octaves up or down, −1…1.
        public var octave = 0

        public init(style: SequenceLoopStyle?, mood: SequenceHarmony.Mood, using generator: inout some RandomNumberGenerator) {
            seed = Self.newSeed(&generator)
            tune = Self.newSeed(&generator)
            self.style = style
            self.mood = mood
        }

        static func newSeed(_ generator: inout some RandomNumberGenerator) -> Int {
            Int.random(in: 0 ..< 1 << 31, using: &generator)
        }

        var recipe: SequenceLoopRecipe {
            style.map(SequenceLoopRecipe.init(style:)) ?? SequenceLoopRecipe(mood: mood)
        }
    }

    public static let busyRange = -2 ... 3
    public static let octaveRange = -1 ... 1
    /// A melody phrase: one of the four lines above the steps.
    public static let phraseSteps = 8

    private var specs: [Part: Spec]
    public var root: Int
    public var scale: MusicalScale
    /// 16 or 32.
    public var steps: Int
    /// The lowest key note of the bass and of the melody.
    public var bassBase: Int
    public var melodyBase: Int
    /// Chords that are there already, one for every four steps; `nil` = the loop has its own.
    public var givenChords: [SequenceChord]?

    public init(style: SequenceLoopStyle?, mood: SequenceHarmony.Mood, root: Int, scale: MusicalScale, steps: Int,
                bassBase: Int, melodyBase: Int, using generator: inout some RandomNumberGenerator)
    {
        specs = Part.allCases.reduce(into: [:]) { $0[$1] = Spec(style: style, mood: mood, using: &generator) }
        self.root = root
        self.scale = scale
        self.steps = steps
        self.bassBase = bassBase
        self.melodyBase = melodyBase
    }

    /// A loop from a file; one with a part missing is no loop.
    init(specs: [Part: Spec], root: Int, scale: MusicalScale, steps: Int, bassBase: Int, melodyBase: Int, givenChords: [SequenceChord]?) throws {
        guard Set(specs.keys) == Set(Part.allCases) else { throw CocoaError(.coderReadCorrupt) }
        self.specs = specs
        self.root = root
        self.scale = scale
        self.steps = steps
        self.bassBase = bassBase
        self.melodyBase = melodyBase
        self.givenChords = givenChords
    }

    public subscript(part: Part) -> Spec {
        get { specs[part]! }
        set { specs[part] = newValue }
    }

    // MARK: Register

    /// The key note a bass of about this height stands on, and the one 14 semitones under the middle of a melody: a loop
    /// stays where the patch had its notes.
    public static func bassBase(for average: Int, root: Int) -> Int {
        keyNote(near: average - 5, root: root)
    }

    public static func melodyBase(for average: Int, root: Int) -> Int {
        keyNote(near: average - 14, root: root)
    }

    /// Low enough that everything above it stays a MIDI note.
    private static func keyNote(near note: Int, root: Int) -> Int {
        let notes = (0 ... 84).filter { $0 % 12 == root }
        return notes.min { (abs($0 - note), $0) < (abs($1 - note), $1) } ?? root
    }

    // MARK: Another one

    /// The loop with something made anew. Another seed can give the same steps, so it is tried until they differ from
    /// those in `known`.
    public func renewed(_ renewal: Renewal, style: SequenceLoopStyle?, mood: SequenceHarmony.Mood, known: [Rendered] = [],
                        using generator: inout some RandomNumberGenerator) -> SequenceLoop
    {
        var new = self
        let known = known + [rendered()]
        if case let .part(part) = renewal {
            new[part].style = style
            new[part].mood = mood
        }
        for _ in 0 ..< 60 {
            if renewal != .melodyNotes { new[renewal.part].seed = Spec.newSeed(&generator) }
            if renewal != .melodyRhythm { new[renewal.part].tune = Spec.newSeed(&generator) }
            let result = new.rendered()
            if !known.contains(where: { $0.sounds(like: result, in: renewal) }) { break }
        }
        return new
    }

    // MARK: Steps

    public struct Rendered: Equatable, Sendable {
        /// One for every four steps.
        public var chords: [SequenceChord]
        public var kick: [Bool]
        public var snare: [Bool]
        public var hat: [Bool]
        /// `nil` = a rest.
        public var bass: [Int?]
        public var melody: [Int?]
        /// How they are played, where the patch has a row for it.
        public var bassTouch: Touch
        public var melodyTouch: Touch
        /// What every eight steps of the melody are.
        public var phrases: [Phrase]

        func sounds(like other: Rendered, in renewal: Renewal) -> Bool {
            switch renewal {
            case .part(.chords): chords == other.chords
            case .part(.drums): kick == other.kick && snare == other.snare && hat == other.hat
            case .part(.bass): bass == other.bass
            case .part(.melody), .melodyNotes: melody == other.melody
            case .melodyRhythm: melody.prefix(phraseSteps).map { $0 != nil } == other.melody.prefix(phraseSteps).map { $0 != nil }
            }
        }
    }

    public enum Phrase: String, Sendable {
        case motif = "Motif", again = "Repeat", change = "Change", ending = "Ending"
    }

    public func rendered() -> Rendered {
        let chords = progression
        let drums = drums()
        let melody = melody(over: chords), bass = bass(over: chords)
        return Rendered(chords: chords, kick: drums.kick, snare: drums.snare, hat: drums.hat, bass: bass, melody: melody.notes,
                        bassTouch: touch(bass, part: .bass, figure: SequencerLayout.steps),
                        melodyTouch: touch(melody.notes, part: .melody, figure: Self.phraseSteps), phrases: melody.phrases)
    }

    private func generator(_ part: Part, _ seed: Int) -> SequenceSeed {
        SequenceSeed(seed, idea: Part.allCases.firstIndex(of: part) ?? 0)
    }

    /// Four chords, each for a quarter of the loop.
    private var progression: [SequenceChord] {
        let count = SequenceHarmony.degreeCount(of: scale), positions = steps / SequenceHarmony.stepsPerChord
        if let givenChords, !givenChords.isEmpty { return (0 ..< positions).map { givenChords[$0 % givenChords.count].inside(scale) } }
        var random = generator(.chords, self[.chords].seed)
        let degrees = pick(self[.chords].mood.loopProgressions, &random)
        return (0 ..< positions).map { .degree((degrees[$0 * degrees.count / positions] - 1) % count) }
    }

    private func pick<Element>(_ list: [Element], _ random: inout SequenceSeed) -> Element {
        list[Int.random(in: 0 ..< list.count, using: &random)]
    }

    private func chance(_ random: inout SequenceSeed) -> Double {
        Double.random(in: 0 ..< 1, using: &random)
    }

    // MARK: Notes of the scale by number

    /// Without a scale (Chromatic) there are no chords to build, so it counts as major.
    private var intervals: [Int] {
        SequenceArpeggio.degreeScale(scale).intervals
    }

    /// Note number `degree` of the scale, counted from `base`; negative ones lie under it.
    private func note(_ degree: Int, from base: Int) -> Int {
        let intervals = intervals, count = intervals.count
        let octave = Int((Double(degree) / Double(count)).rounded(.down))
        return base + 12 * octave + intervals[degree - octave * count]
    }

    private func isTone(_ degree: Int, of chord: Set<Int>) -> Bool {
        chord.contains(((note(degree, from: root) % 12) + 12) % 12)
    }

    /// The nearest note of the scale that belongs to the chord; of two, the lower one.
    private func nearest(_ degree: Int, in chord: Set<Int>) -> Int {
        for distance in 0 ... intervals.count {
            if isTone(degree - distance, of: chord) { return degree - distance }
            if isTone(degree + distance, of: chord) { return degree + distance }
        }
        return degree
    }

    private func tones(_ chord: SequenceChord) -> Set<Int> {
        Set(SequenceHarmony.pitchClasses(of: chord, scale: scale, root: root))
    }

    /// The note of the scale just under the root of a chord.
    private func under(_ chord: SequenceChord) -> Int {
        let bottom = SequenceHarmony.pitchClasses(of: chord, scale: scale, root: root)[0]
        return (1 ... 12).map { (bottom - $0 + 12) % 12 }.first { intervals.contains(($0 - root + 12) % 12) } ?? bottom
    }

    private func chord(at step: Int, of chords: [SequenceChord]) -> SequenceChord {
        SequenceHarmony.chord(above: step % steps, of: chords) ?? .degree(0)
    }

    // MARK: Drums

    private func drums() -> (kick: [Bool], snare: [Bool], hat: [Bool]) {
        var random = generator(.drums, self[.drums].seed)
        let recipe = self[.drums].recipe, busy = self[.drums].busy, bar = SequencerLayout.steps
        let kick = pick(recipe.kick, &random), snare = pick(recipe.snare, &random), hat = pick(recipe.hat, &random)
        let fill = chance(&random) < 0.7 && !snare.isEmpty
        let more = EuclideanRhythm.pattern(hits: min(bar, hat.count + max(0, busy) * 3), steps: bar)
        var result = (kick: [Bool](), snare: [Bool](), hat: [Bool]())
        for step in 0 ..< steps {
            let place = step % bar
            result.kick.append(kick.contains(place) && (busy > -2 || step % 8 == 0))
            result.snare.append(snare.contains(place))
            let on = hat.contains(place)
            // Calmer keeps the hats of the offbeats.
            result.hat.append(busy > 0 ? on || more[place] : busy < 0 ? on && place / 2 % 2 == 1 : on)
        }
        if fill {
            result.snare[steps - 1] = true
            if busy >= 0 { result.snare[steps - 3] = true }
        }
        return result
    }

    // MARK: Bass

    private func bass(over chords: [SequenceChord]) -> [Int?] {
        var random = generator(.bass, self[.bass].seed)
        let recipe = self[.bass].recipe, busy = self[.bass].busy
        let figure = Array(pick(recipe.bass, &random)), other = Array(pick(recipe.bass, &random))
        let leads = chance(&random) < recipe.lead
        let draws = figure.map { _ in chance(&random) }
        /// The lowest note of the chord inside the octave above the base.
        func low(_ pitchClass: Int) -> Int {
            bassBase + ((pitchClass - root) % 12 + 12) % 12
        }
        return (0 ..< steps).map { step in
            let place = step % figure.count
            let now = steps > SequencerLayout.steps && step / figure.count == 3 ? other : figure
            var sign = now[place]
            if sign == ".", busy > 0, draws[place] < Double(busy) * 0.28 { sign = "r" }
            // The first note of the figure always stays, or a sparse one would fall silent.
            if place != now.firstIndex(where: { $0 != "." }), busy < 0, draws[place] < Double(-busy) * 0.35 { sign = "." }
            let chord = chord(at: step, of: chords), next = self.chord(at: step + 1, of: chords)
            if leads, next != chord, sign != "r" {
                return low(under(next))
            }
            let tones = SequenceHarmony.pitchClasses(of: chord, scale: scale, root: root)
            let bottom = low(tones[0])
            switch sign {
            case "r": return bottom
            case "o": return bottom + 12
            case "f": return bottom + ((tones[min(2, tones.count - 1)] - tones[0]) % 12 + 12) % 12
            default: return nil
            }
        }
    }

    // MARK: Melody

    private func melody(over chords: [SequenceChord]) -> (notes: [Int?], phrases: [Phrase]) {
        let spec = self[.melody], recipe = spec.recipe, eight = Self.phraseSteps
        var random = generator(.melody, spec.seed), tune = generator(.melody, spec.tune)
        let count = max(1, min(eight - 1, recipe.notes + spec.busy))
        let (rhythm, changedRhythm) = rhythms(count, syncopation: recipe.syncopation, &random)

        /// The tune, note after note: mostly to the next note of the scale; a leap is followed by a step back.
        func line() -> [Int] {
            var place = 0, last = 0
            return (0 ..< eight).map { _ in
                let now = place, draw = chance(&tune), direction = chance(&tune) < 0.5 ? -1 : 1, size = chance(&tune)
                var move = abs(last) > 2 ? -last.signum()
                    : draw < 0.2 ? 0 : draw < 0.2 + spec.mood.loopLeaps ? direction * (size < 0.5 ? 3 : 4) : direction * (size < 0.75 ? 1 : 2)
                if abs(place + move) > 4 { move = -move }
                place += move
                last = move
                return now
            }
        }
        let main = line(), other = line(), half = (count + 1) / 2
        let changed = main.indices.map { $0 < half ? main[$0] : max(-5, min(5, main[half - 1] + other[$0 - half + 1])) }
        let lift = [1, 2, 2, 3][Int.random(in: 0 ..< 4, using: &tune)]
        var base = intervals.count + Int.random(in: 0 ..< 4, using: &tune)
        let phrases: [Phrase] = steps > SequencerLayout.steps ? [.motif, .again, .change, .ending] : [.motif, .ending]

        var notes: [Int?] = Array(repeating: nil, count: steps)
        for (index, phrase) in phrases.enumerated() {
            let from = index * eight
            func chord(_ step: Int) -> Set<Int> {
                tones(self.chord(at: from + step, of: chords))
            }
            base = nearest(base, in: chord(0))
            let start = base + (phrase == .change ? lift : 0), shape = phrase == .change ? changed : main
            let played = phrase == .change ? changedRhythm : rhythm
            // An ending stops in the middle of its eight steps, so the loop breathes before it starts again.
            let end = phrase != .ending ? eight : played.contains(6) && !played.contains(4) ? 6 : 4
            for (number, step) in played.enumerated() where step < end {
                // Notes on the beat belong to the chord, those between them only to the scale.
                let degree = start + shape[number]
                notes[from + step] = melodyNote(step % 4 == 0 ? nearest(degree, in: chord(step)) : degree)
            }
            if phrase == .ending {
                // Home, or the nearest note of the last chord when home is not in it.
                let home = Int((Double(start) / Double(intervals.count)).rounded()) * intervals.count
                notes[from + end] = melodyNote(nearest(home, in: chord(end)))
            }
        }
        return (notes, phrases)
    }

    /// Which of eight steps the motif plays, and the same with one note moved, half of the time, for the Change.
    private func rhythms(_ count: Int, syncopation: Double, _ random: inout SequenceSeed) -> (motif: [Int], change: [Int]) {
        // Steps on the beat win more often; those between them with syncopation.
        let weights = [4, 1, 2, 1, 2.6, 1, 2, 1].enumerated().map { $0 % 2 == 1 ? $1 * (0.3 + syncopation * 3) : $1 }
        let draws = weights.enumerated().map { (draw: pow(chance(&random), 1 / $1), step: $0) }
        let motif = draws.sorted { ($0.draw, $1.step) > ($1.draw, $0.step) }.prefix(count).map(\.step).sorted()
        var change = motif
        let free = motif.dropFirst().flatMap { step in [step - 1, step + 1].filter { (1 ..< Self.phraseSteps).contains($0) && !motif.contains($0) }.map { (step, $0) } }
        if chance(&random) < 0.5, !free.isEmpty {
            let move = pick(free, &random)
            change = (motif.filter { $0 != move.0 } + [move.1]).sorted()
        }
        return (motif, change)
    }

    /// Kept within two and a half octaves by moving it an octave.
    private func melodyNote(_ degree: Int) -> Int {
        var note = note(degree, from: melodyBase) + 12 * self[.melody].octave
        while note > min(127, melodyBase + 36) {
            note -= 12
        }
        while note < melodyBase + 7 {
            note += 12
        }
        return note
    }
}

/// How a note sits on the chord under it.
public enum SequenceTension: String, CaseIterable, Identifiable, Sendable {
    /// A note of the chord.
    case rest = "At rest"
    /// A whole tone beside one: it pulls a little.
    case leaning = "Leaning"
    /// A half tone beside one, the sharpest clash: it wants to move there.
    case tense = "Tense"

    public var id: String {
        rawValue
    }

    /// `chord` as pitch classes.
    public init(note: Int, chord: some Sequence<Int>) {
        let distance = chord.map { tone in
            let gap = ((note - tone) % 12 + 12) % 12
            return min(gap, 12 - gap)
        }.min() ?? 0
        self = distance == 0 ? .rest : distance == 1 ? .tense : .leaning
    }
}
