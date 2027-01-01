// SequenceVoicing.swift
// The chords above the steps as three voices that can be heard: each voice goes to its nearest note of the next chord,
// so a chord flows into the other instead of jumping.
// → [[Docs/ui/sequence-editor-redesign]] "+ Chord sound"

import Foundation

public enum SequenceVoicing {
    public static let voices = 3
    /// Where the voices stay: over a bass, under most of a melody.
    static let range = 52 ... 71

    /// "Chord 1"…: the names by which the window knows the sequencers of the voices again.
    public static func label(ofVoice voice: Int) -> String {
        "Chord \(voice + 1)"
    }

    /// The steps of the voices.
    public struct Lines: Equatable, Sendable {
        /// Notes of every step, voice by voice, the lowest first.
        public var notes: [[Int]]
        public var gates: [Bool]

        public init(notes: [[Int]], gates: [Bool]) {
            self.notes = notes
            self.gates = gates
        }
    }

    /// What the sound of the voices has to do so that a rhythm can be heard: short chords need a short end, and each note
    /// of an arpeggio a beginning of its own.
    public struct Sound: Hashable, Sendable {
        /// The steps that follow each other are one long note; otherwise each of them starts anew.
        public let isGate: Bool
        /// EnvADSR parameters by name.
        public let envelope: [String: Int]

        private init(isGate: Bool, _ attack: Int, _ decay: Int, _ sustain: Int, _ release: Int) {
            self.isGate = isGate
            envelope = ["Attack": attack, "Decay": decay, "Sustain": sustain, "Release": release]
        }

        public static let held = Sound(isGate: true, 24, 70, 100, 60)
        static let short = Sound(isGate: true, 6, 62, 100, 36)
        static let plucked = Sound(isGate: false, 3, 60, 100, 40)
        /// A sound with other settings was changed by the user and stays.
        public static let all = [held, short, plucked]
        public static let envelopeLabel = "Chord Env"

        public static func of(_ rhythm: Rhythm) -> Sound {
            rhythm == .held ? held : rhythm.isArpeggio ? plucked : short
        }
    }

    /// How the voices play the chords.
    public struct Style: Hashable, Sendable {
        public var rhythm: Rhythm
        /// The middle voice goes up an octave, so the notes lie further apart. An arpeggio is doubled an octave to both sides.
        public var isOpen: Bool
        /// −1, 0 or 1.
        public var octave: Int

        public init(rhythm: Rhythm = .held, isOpen: Bool = false, octave: Int = 0) {
            self.rhythm = rhythm
            self.isOpen = isOpen
            self.octave = octave
        }

        public static let standard = Style()
        public static let octaves = -1 ... 1

        static let all = Rhythm.allCases.flatMap { rhythm in
            [false, true].flatMap { isOpen in [0, 1, -1].map { Style(rhythm: rhythm, isOpen: isOpen, octave: $0) } }
        }
    }

    /// `chords` one for every four steps; `nil` = the voices rest there. Held, the same chord again goes on sounding; before
    /// another one, and before the pattern starts again, the voices breathe for a step.
    public static func lines(for chords: [SequenceChord?], steps: Int, scale: MusicalScale, root: Int, style: Style = .standard) -> Lines {
        let shown = (0 ..< steps).map { SequenceHarmony.chord(above: $0, of: chords) }
        let gates = gates(of: chords, shown: shown, rhythm: style.rhythm)
        // A rest keeps the notes before it, so a sound that still rings does not change its pitch.
        var last: [Int]?, held: [Int]?
        var played = shown.indices.map { step -> [Int]? in
            guard let chord = shown[step] else { return held }
            if step == 0 || shown[step - 1] != chord {
                last = voicing(of: chord, near: last, scale: scale, root: root)
            }
            held = style.rhythm.isArpeggio ? arpeggio(at: step, of: chords, scale: scale, root: root, style: style) ?? held : last.map { spread($0, style) }
            return held
        }
        if !style.rhythm.isArpeggio { ringOn(&played, gates: gates) }
        // Rests at the start keep the notes the pattern ended with.
        let ending = held ?? [57, 60, 64]
        return Lines(notes: (0 ..< voices).map { voice in played.map { ($0 ?? ending)[voice] } }, gates: gates)
    }

    /// A chord struck right before the next one still rings when that one comes: its notes stay until the next one is struck.
    private static func ringOn(_ played: inout [[Int]?], gates: [Bool]) {
        let span = SequenceHarmony.stepsPerChord, before = played
        for first in stride(from: 0, to: played.count, by: span) {
            let ringing = (first + played.count - 1) % played.count
            guard gates[ringing] else { continue }
            for step in (first ..< min(first + span, played.count)).prefix(while: { !gates[$0] }) {
                played[step] = before[ringing]
            }
        }
    }

    private static func gates(of chords: [SequenceChord?], shown: [SequenceChord?], rhythm: Rhythm) -> [Bool] {
        let span = SequenceHarmony.stepsPerChord, mask = rhythm.steps
        return shown.indices.map { step in
            guard shown[step] != nil else { return false }
            let place = step / span, isPair = chords[place]?.isPair == true
            if rhythm.isArpeggio { return figure(of: rhythm, at: place, isPair: isPair)[step % span] != nil }
            if let mask {
                // Two chords in one place are both struck, whatever the rhythm.
                return isPair ? step % 2 == 0 : mask[step % mask.count]
            }
            return step + 1 < shown.count && shown[step + 1] == shown[step]
        }
    }

    private static func spread(_ notes: [Int], _ style: Style) -> [Int] {
        (style.isOpen ? [notes[0], notes[2], notes[1] + 12] : notes).map { $0 + 12 * style.octave }.sorted()
    }

    /// What an arpeggio plays over the four steps at `place`. Two chords there get two notes each, both of them without a rest.
    private static func figure(of rhythm: Rhythm, at place: Int, isPair: Bool) -> [Int?] {
        let whole = rhythm.figure(at: place)
        guard isPair else { return whole }
        let notes = whole.compactMap(\.self)
        return notes[0] > notes[notes.count - 1] ? [1, 0, 1, 0] : [0, 1, 0, 1]
    }

    /// From the root upwards, each note of the chord over the one before it.
    private static func rising(_ chord: SequenceChord, scale: MusicalScale, root: Int) -> [Int] {
        let tones = SequenceHarmony.pitchClasses(of: chord, scale: scale, root: root)
        var line = [arpeggioBase + ((tones[0] - arpeggioBase) % 12 + 12) % 12]
        for index in 1 ..< arpeggioReach {
            let before = line[index - 1]
            line.append(before + 1 + ((tones[index % tones.count] - before - 1) % 12 + 12) % 12)
        }
        return line
    }

    /// `nil` = the arpeggio rests on this step.
    private static func arpeggio(at step: Int, of chords: [SequenceChord?], scale: MusicalScale, root: Int, style: Style) -> [Int]? {
        let span = SequenceHarmony.stepsPerChord, place = step / span
        guard let isPair = chords[place]?.isPair, let chord = SequenceHarmony.chord(above: step, of: chords),
              let index = figure(of: style.rhythm, at: place, isPair: isPair)[step % span] else { return nil }
        let note = rising(chord, scale: scale, root: root)[index] + 12 * style.octave
        return style.isOpen ? [note - 12, note, note + 12] : [note, note, note]
    }

    private static let arpeggioBase = 52
    /// How many notes upwards an arpeggio can ask for.
    private static let arpeggioReach = 5

    // MARK: Reading back

    private static func known(in scale: MusicalScale, root: Int) -> [SequenceChord] {
        (0 ..< SequenceHarmony.degreeCount(of: scale)).map(SequenceChord.degree)
            + SequenceHarmony.richerChords(in: scale, root: root) + SequenceHarmony.outsideChords(of: scale)
    }

    /// The chords that voices play, read back from their steps: a patch file keeps the voices, not the names of the
    /// chords. `nil` = a rest, or notes that make no chord known here.
    public static func chords(in lines: Lines, scale: MusicalScale, root: Int) -> [SequenceChord?] {
        func tones(_ notes: [Int]) -> [Int] {
            Set(notes.map { $0 % 12 }).sorted()
        }
        let span = SequenceHarmony.stepsPerChord, half = span / 2
        let looks = known(in: scale, root: root).map { ($0, tones(voicing(of: $0, near: nil, scale: scale, root: root))) }
        func chord(at step: Int) -> SequenceChord? {
            let seen = tones(lines.notes.map { $0[step] })
            return looks.first { $0.1 == seen }?.0
        }
        return (0 ..< lines.gates.count / span).map { place in
            let first = place * span, last = first + span - 1
            guard lines.gates[first ... last].contains(true) else { return nil }
            // The chord before may still ring at the start, so the last step says which one it is. Two in a place are both struck.
            guard lines.gates[first], lines.gates[first + half], lines.notes.contains(where: { $0[first] != $0[last] }) else { return chord(at: last) }
            guard let start = chord(at: first), let end = chord(at: last) else { return nil }
            return .joined(start, end)
        }
    }

    /// The same for an arpeggio: a chord is known by the way its line goes.
    private static func chords(in lines: Lines, scale: MusicalScale, root: Int, arpeggio: Rhythm) -> [SequenceChord?] {
        let span = SequenceHarmony.stepsPerChord, half = span / 2, line = lines.notes[1]
        let looks = known(in: scale, root: root).map { ($0, rising($0, scale: scale, root: root)) }
        func chord(from first: Int, _ figure: ArraySlice<Int?>) -> SequenceChord? {
            guard figure.enumerated().allSatisfy({ lines.gates[first + $0] == ($1 != nil) }) else { return nil }
            return looks.first { look in
                let ways = Set(figure.enumerated().compactMap { step, index in index.map { line[first + step] - look.1[$0] } })
                return ways.count == 1 && ways.allSatisfy { $0 % 12 == 0 }
            }?.0
        }
        return (0 ..< lines.gates.count / span).map { place in
            let first = place * span, pair = figure(of: arpeggio, at: place, isPair: true)
            if let one = chord(from: first, figure(of: arpeggio, at: place, isPair: false)[...]) { return one }
            guard let start = chord(from: first, pair.prefix(half)), let end = chord(from: first + half, pair.suffix(half)) else { return nil }
            return .joined(start, end)
        }
    }

    /// The chords and the way they are played, when both together give exactly these steps. `nil` = the steps were
    /// changed by hand, or made elsewhere.
    public static func read(_ lines: Lines, scale: MusicalScale, root: Int) -> (chords: [SequenceChord?], style: Style)? {
        let struck = chords(in: lines, scale: scale, root: root)
        for rhythm in Rhythm.allCases {
            let chords = rhythm.isArpeggio ? chords(in: lines, scale: scale, root: root, arpeggio: rhythm) : struck
            let shown = lines.gates.indices.map { SequenceHarmony.chord(above: $0, of: chords) }
            guard gates(of: chords, shown: shown, rhythm: rhythm) == lines.gates else { continue }
            for style in Style.all where style.rhythm == rhythm {
                if Self.lines(for: chords, steps: lines.gates.count, scale: scale, root: root, style: style) == lines { return (chords, style) }
            }
        }
        return nil
    }

    /// Three notes of the chord inside `range`, as near to `previous` as they get. Of four notes the fifth is left out:
    /// it is the one nobody misses.
    static func voicing(of chord: SequenceChord, near previous: [Int]?, scale: MusicalScale, root: Int) -> [Int] {
        var tones = SequenceHarmony.pitchClasses(of: chord, scale: scale, root: root)
        if tones.count > voices { tones = [tones[0], tones[1], tones[tones.count - 1]] }
        while tones.count < voices {
            tones.append(tones[0])
        }
        let places = tones.map { tone in range.filter { $0 % 12 == tone } }
        let middle = (range.lowerBound + range.upperBound) / 2
        var best: (cost: Int, notes: [Int])?
        for first in places[0] {
            for second in places[1] {
                for third in places[2] {
                    let notes = [first, second, third].sorted()
                    let way = previous.map { zip($0, notes).reduce(0) { $0 + abs($1.0 - $1.1) } * 4 } ?? 0
                    let drift = abs(notes.reduce(0, +) / voices - middle)
                    // Two voices on one note are one, a semitone apart they rub; wide ones fall into separate notes.
                    let rub = zip(notes, notes.dropFirst()).reduce(0) { $0 + ($1.1 == $1.0 ? 12 : $1.1 - $1.0 == 1 ? 6 : 0) } + max(0, notes[2] - notes[0] - 12) * 2
                    let cost = way + drift + rub
                    if best.map({ (cost, notes[0]) < ($0.cost, $0.notes[0]) }) ?? true { best = (cost, notes) }
                }
            }
        }
        return best?.notes ?? Array(repeating: middle, count: voices)
    }
}
