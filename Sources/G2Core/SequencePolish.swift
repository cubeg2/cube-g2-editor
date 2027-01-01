// SequencePolish.swift
// Help for a melody the user already has: mend its weak spots, answer its first half, take notes away, and turn a drawn
// line into notes. Each of them keeps as much of the melody as it can.
//
// Pure functions over value arrays, like `SequencePattern`; the window plays the result as an idea.
// → [[Docs/ui/sequence-editor-redesign]] "Twoja melodia"

import Foundation

/// A melody and what it stands on.
public struct SequenceMelody: Equatable, Sendable {
    /// Notes and on/off steps, the same number of both.
    public var notes: [Int]
    public var gates: [Bool]
    public var scale: MusicalScale
    public var root: Int
    /// One for every four steps, from the first step of `notes`; `nil` = none there.
    public var chords: [SequenceChord?]

    public init(notes: [Int], gates: [Bool], scale: MusicalScale, root: Int, chords: [SequenceChord?]) {
        self.notes = notes
        self.gates = gates
        self.scale = scale
        self.root = root
        self.chords = chords
    }

    /// What Polish mends.
    public enum Fix: String, CaseIterable, Sendable {
        case offScale, clash, leap, ending

        /// For the line under the button — English.
        public func text(_ count: Int) -> String {
            switch self {
            case .offScale: count == 1 ? "a note outside the scale" : "\(count) notes outside the scale"
            case .clash: count == 1 ? "a clash with the chord" : "\(count) clashes with the chords"
            case .leap: count == 1 ? "a big leap" : "\(count) big leaps"
            case .ending: "the ending"
            }
        }
    }

    // MARK: Reading

    private var played: [Int] {
        notes.indices.filter { gates[$0] }
    }

    private func chord(at step: Int) -> SequenceChord? {
        SequenceHarmony.chord(above: step, of: chords)
    }

    private func tones(at step: Int) -> Set<Int>? {
        chord(at: step).map { Set(SequenceHarmony.pitchClasses(of: $0, scale: scale, root: root)) }
    }

    /// The nearest note that `isGood`; of two equally near ones the one closer to `goal`.
    private static func nearest(to note: Int, toward goal: Int, where isGood: (Int) -> Bool) -> Int {
        let near: [Int] = (max(0, note - 12) ... min(127, note + 12)).filter(isGood)
        return SequenceHarmony.nearest(to: note, in: near, middle: goal)
    }

    private var middle: Int {
        let heard = played.map { notes[$0] }
        return ((heard.min() ?? 60) + (heard.max() ?? 60)) / 2
    }

    /// The key note where the last chord has it (or where there is none), else the nearest note of that chord.
    private func home(near note: Int, at step: Int, toward goal: Int) -> Int {
        let tones = tones(at: step)
        if tones?.contains(root) != false { return Self.nearest(to: note, toward: goal) { $0 % 12 == root } }
        return Self.nearest(to: note, toward: goal) { tones?.contains($0 % 12) == true }
    }

    // MARK: Polish

    /// Bigger than this is a leap nobody sings; an octave is fine.
    private static let widest = 9

    /// The melody with its weak spots mended, and how many of each there were. Rests stay rests, and steps in `locked`
    /// are never touched.
    public func polished(locked: Set<Int> = []) -> (notes: [Int], fixes: [Fix: Int]) {
        var melody = self
        var kinds: [Int: Fix] = [:]
        let steps = played, goal = middle
        func set(_ step: Int, _ note: Int, _ fix: Fix) {
            guard !locked.contains(step), melody.notes[step] != note else { return }
            melody.notes[step] = note
            // One fix a note: what was wrong first is what the user is told.
            if kinds[step] == nil { kinds[step] = fix }
        }
        for step in steps {
            let note = notes[step], tones = tones(at: step)
            // A borrowed chord brings notes the scale does not have.
            guard !scale.contains(note, root: root), tones?.contains(note % 12) != true else { continue }
            set(step, Self.nearest(to: note, toward: goal) { scale.contains($0, root: root) }, .offScale)
        }
        // A half tone beside the chord hurts on the beat, and where the note is left hanging before a rest.
        for (index, step) in steps.enumerated() {
            guard let tones = tones(at: step) else { continue }
            let next = index + 1 < steps.count ? steps[index + 1] : notes.count
            guard step % SequenceHarmony.stepsPerChord == 0 || next - step > 2,
                  SequenceTension(note: melody.notes[step], chord: tones) == .tense else { continue }
            let neighbour = index > 0 ? melody.notes[steps[index - 1]] : goal
            set(step, Self.nearest(to: melody.notes[step], toward: neighbour) { tones.contains($0 % 12) }, .clash)
        }
        for (index, step) in steps.enumerated().dropFirst() {
            let before = melody.notes[steps[index - 1]], note = melody.notes[step], size = abs(note - before)
            guard size > Self.widest, size != 12 else { continue }
            // The same note in a nearer octave keeps the melody what it was.
            let octaves = stride(from: note % 12, through: 127, by: 12)
            set(step, octaves.min { (abs($0 - before), abs($0 - note)) < (abs($1 - before), abs($1 - note)) } ?? note, .leap)
        }
        if let last = steps.last, steps.count > 1 {
            let before = melody.notes[steps[steps.count - 2]]
            let ends = tones(at: last).map { $0.contains(melody.notes[last] % 12) && ($0.contains(root) == false || melody.notes[last] % 12 == root) }
                ?? (melody.notes[last] % 12 == root)
            if !ends { set(last, home(near: melody.notes[last], at: last, toward: before), .ending) }
        }
        return (melody.notes, kinds.values.reduce(into: [:]) { $0[$1, default: 0] += 1 })
    }

    // MARK: Question and answer

    /// The second half says the first one again and ends at home; the first half ends open, so it asks for it.
    /// `nil` = too short, or nothing plays in the first half.
    public func answered() -> SequenceMelody? {
        let half = notes.count / 2
        guard notes.count % 2 == 0, half >= SequenceHarmony.stepsPerChord, let asks = played.last(where: { $0 < half }) else { return nil }
        var melody = self
        for step in 0 ..< half {
            melody.gates[half + step] = gates[step]
            let note = notes[step]
            // On the beat it stands on the chord above it, between the beats it stays what it was.
            guard step % SequenceHarmony.stepsPerChord == 0, chord(at: half + step) != chord(at: step), let tones = tones(at: half + step) else {
                melody.notes[half + step] = note
                continue
            }
            melody.notes[half + step] = Self.nearest(to: note, toward: middle) { tones.contains($0 % 12) }
        }
        melody.notes[half + asks] = home(near: melody.notes[half + asks], at: half + asks, toward: middle)
        // An open end: a note of the chord that is not home.
        if notes[asks] % 12 == root {
            let open = tones(at: asks)?.subtracting([root]) ?? Set([scale.intervals.last { $0 <= 7 } ?? 7, 2].map { ($0 + root) % 12 })
            melody.notes[asks] = Self.nearest(to: notes[asks], toward: notes[asks] + 1) { open.contains($0 % 12) }
        }
        return melody
    }

    // MARK: Rests

    /// The on/off steps with about `percent` of the notes gone, the least important ones first: those between the beats
    /// go before those on them, and the first note stays.
    public func thinned(percent: Int) -> [Bool] {
        let steps = played
        guard let first = steps.first else { return gates }
        /// 0 on the bar, 4 on the smallest steps.
        func weakness(_ step: Int) -> Int {
            [16, 8, 4, 2].firstIndex { step % $0 == 0 } ?? 4
        }
        // Among equals every other one goes, so the holes are spread out.
        let ranked = Dictionary(grouping: steps.filter { $0 != first }, by: weakness).sorted { $0.key > $1.key }.flatMap { _, equal in
            equal.enumerated().sorted { ($0.offset % 2 == 0 ? 1 : 0, $0.offset) < ($1.offset % 2 == 0 ? 1 : 0, $1.offset) }.map(\.element)
        }
        let count = min(ranked.count, Int((Double(steps.count * percent) / 100).rounded()))
        var result = gates
        for step in ranked.prefix(count) {
            result[step] = false
        }
        return result
    }

    // MARK: A drawn line

    /// The melody along `line` (0…1 for every step) between the two ends of `range`: on the beat notes of the chord,
    /// between the beats notes of the scale.
    public func following(_ line: [Double], in range: ClosedRange<Int>) -> [Int] {
        let pool = scale.notes(in: range, root: root)
        guard !pool.isEmpty else { return notes }
        return notes.enumerated().map { step, note in
            guard line.indices.contains(step) else { return note }
            let goal = Double(range.lowerBound) + min(max(line[step], 0), 1) * Double(range.upperBound - range.lowerBound)
            let own = step % SequenceHarmony.stepsPerChord == 0
                ? chord(at: step).map { SequenceHarmony.tones(of: $0, scale: scale, root: root, in: range) } ?? [] : []
            let near = { (lhs: Int, rhs: Int) in (abs(Double(lhs) - goal), lhs) < (abs(Double(rhs) - goal), rhs) }
            return (own.isEmpty ? pool : own).min(by: near) ?? note
        }
    }
}

/// Lines to start from, 0…1 over the pattern.
public enum SequenceShape: String, CaseIterable, Identifiable, Sendable {
    case arch = "Arch", valley = "Valley", rise = "Rise", fall = "Fall", wave = "Wave"

    public var id: String {
        rawValue
    }

    public func line(count: Int) -> [Double] {
        (0 ..< count).map { step in
            let place = Double(step) / Double(max(1, count - 1))
            return switch self {
            case .arch: sin(place * .pi)
            case .valley: 1 - sin(place * .pi)
            case .rise: place
            case .fall: 1 - place
            case .wave: 0.5 + 0.5 * sin(place * 4 * .pi)
            }
        }
    }
}
