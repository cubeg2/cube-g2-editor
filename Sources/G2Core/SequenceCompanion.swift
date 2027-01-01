// SequenceCompanion.swift
// A second melody made for one that is there: it listens to the notes and to the rhythm of the other one.
// How well the two go together is counted from the steps between them, on the chords above; how it sounds is for the ear.
// → [[Docs/ui/sequence-editor-redesign]] "Druga melodia do pierwszej"

import Foundation

public struct SequenceCompanion: Sendable {
    public enum Style: String, CaseIterable, Identifiable, Sendable {
        case harmony = "Second voice", answer = "In the gaps", echo = "Echo", counter = "Counter line", calm = "Calm background"

        public var id: String {
            rawValue
        }

        /// For the tooltip — English.
        public var summary: String {
            switch self {
            case .harmony: "Goes along with the other melody a third, fifth or sixth away, in the same rhythm"
            case .answer: "Plays only where the other melody rests, with pieces of its tune"
            case .echo: "The other melody again, a few steps later"
            case .counter: "A line of its own: down when the other one goes up, with fewer notes"
            case .calm: "A few notes of the chords under the other melody"
            }
        }
    }

    public enum Height: Int, CaseIterable, Identifiable, Sendable {
        case lower = -1, same = 0, higher = 1

        public var id: Int {
            rawValue
        }

        public var title: String {
            switch self {
            case .lower: "Lower"
            case .same: "Same"
            case .higher: "Higher"
            }
        }
    }

    public struct Line: Equatable, Sendable {
        public var notes: [Int]
        public var gates: [Bool]
    }

    /// The other melody, a note for every step it plays; it goes round.
    let leader: [Int?]
    let chords: [SequenceChord?]
    let scale: MusicalScale
    let root: Int
    /// Where the steps of both start under the chords.
    let firstStep: Int

    /// Without chords above the steps it finds ones for the melody and keeps to those.
    public init(leader: [Int?], chords: [SequenceChord?], scale: MusicalScale, root: Int, steps: Int, firstStep: Int = 0) {
        self.leader = leader
        self.scale = scale
        self.root = root
        self.firstStep = firstStep
        let places = SequenceHarmony.span(ofSteps: steps, from: firstStep)
        let isEmpty = !places.contains { chords.indices.contains($0) && chords[$0] != nil }
        self.chords = isEmpty && leader.contains { $0 != nil }
            ? Array(repeating: nil, count: places.lowerBound) + SequenceHarmony.chords(under: [leader], steps: steps, scale: scale, root: root) : chords
    }

    // MARK: Reading

    private func heard(at step: Int) -> Int? {
        leader[((step % leader.count) + leader.count) % leader.count]
    }

    /// The note that still rings: the last one that started.
    private func ringing(at step: Int) -> Int? {
        (0 ..< leader.count).lazy.compactMap { heard(at: step - $0) }.first
    }

    private func tones(at step: Int) -> Set<Int>? {
        SequenceHarmony.chord(above: step + firstStep, of: chords).map { Set(SequenceHarmony.pitchClasses(of: $0, scale: scale, root: root)) }
    }

    private func isInScale(_ note: Int) -> Bool {
        scale.contains(note, root: root)
    }

    /// Thirds, fourths, fifths, sixths and octaves; seconds, sevenths and the tritone rub.
    static func isSmooth(_ first: Int, _ second: Int) -> Bool {
        [0, 3, 4, 5, 7, 8, 9].contains(abs(first - second) % 12)
    }

    private static func isBeat(_ step: Int) -> Bool {
        step % SequenceHarmony.stepsPerChord == 0
    }

    /// The note nearest to `goal` that fits here: smooth with the other melody, on the beat one of the chord. Of the scale,
    /// or of a chord from outside it.
    private func fitted(_ goal: Int, at step: Int, avoiding other: Int?) -> Int {
        let tones = tones(at: step), choices = (max(0, goal - 9) ... min(127, goal + 9)).filter { isInScale($0) || tones?.contains($0 % 12) == true }
        func cost(_ note: Int) -> Double {
            var cost = Double(abs(note - goal))
            if let other {
                if note == other { cost += 5 }
                if !Self.isSmooth(note, other) { cost += 9 }
            }
            if let tones, SequenceTension(note: note, chord: tones) != .rest {
                cost += Self.isBeat(step) ? 9 : SequenceTension(note: note, chord: tones) == .tense ? 2 : 0
            }
            return cost
        }
        return choices.min { (cost($0), $0) < (cost($1), $1) } ?? goal
    }

    // MARK: Making

    /// `idea` 0…11 are different ways to do it, the first is the plainest; later ones mix them by chance. `nil` = the other melody plays nothing.
    public func line(_ style: Style, steps: Int, height: Height, idea: Int, using generator: inout some RandomNumberGenerator) -> Line? {
        let played = leader.compactMap { $0 }
        guard !played.isEmpty, steps > 0 else { return nil }
        let middle = (played.min()! + played.max()!) / 2 + 12 * height.rawValue
        var notes: [Int?] = switch style {
        case .harmony: harmony(steps, height, idea, &generator)
        case .answer: answer(steps, height, idea, &generator)
        case .echo: echo(steps, height, idea, &generator)
        case .counter: counter(steps, middle, idea, &generator)
        case .calm: calm(steps, middle, idea, &generator)
        }
        if notes.allSatisfy({ $0 == nil }) { notes = counter(steps, middle, idea, &generator) }
        // A rest keeps the note before it: a sound that still rings does not change its pitch.
        var last = notes.compactMap { $0 }.last ?? middle
        let filled = notes.map { note -> Int in
            last = note ?? last
            return min(127, max(0, last))
        }
        return Line(notes: filled, gates: notes.map { $0 != nil })
    }

    /// The note `count` notes of the scale away.
    private func moved(_ note: Int, by count: Int) -> Int {
        let pool = (0 ... 127).filter(isInScale)
        guard let place = pool.indices.min(by: { (abs(pool[$0] - note), $0) < (abs(pool[$1] - note), $1) }) else { return note }
        return pool[min(pool.count - 1, max(0, place + count))]
    }

    private func harmony(_ steps: Int, _ height: Height, _ idea: Int, _ generator: inout some RandomNumberGenerator) -> [Int?] {
        // How far, in notes of the scale, over each chord in turn: a third, a sixth, a fifth, a tenth, and two of them mixed.
        let ways = [[2], [5], [4], [9], [2], [5], [2, 5], [5, 4], [2, 5], [4, 2], [3], [7]]
        let isMixed = idea >= ways.count
        let far = isMixed ? (0 ..< 4).map { _ in [2, 5, 4, 3, 9].randomElement(using: &generator) ?? 2 } : ways[idea]
        let isThin = isMixed ? Int.random(in: 0 ..< 3, using: &generator) == 0 : [4, 5, 8, 9].contains(idea)
        let sign = height == .same ? (idea % 2 == 0 ? -1 : 1) : height.rawValue
        return (0 ..< steps).map { step in
            guard let note = heard(at: step), !isThin || step % 2 == 0 else { return nil }
            let way = far[step / SequenceHarmony.stepsPerChord % far.count], distance = height == .same && way > 5 ? 2 : way
            return fitted(moved(note, by: sign * distance), at: step, avoiding: note)
        }
    }

    private func answer(_ steps: Int, _ height: Height, _ idea: Int, _ generator: inout some RandomNumberGenerator) -> [Int?] {
        // Pieces of the tune, moved into the gaps: the shifts that find most room come first.
        let shifts = [8, 4, 6, 2, 10, 12, 3, 5].filter { $0 < max(steps, leader.count) }.map { shift in
            (shift: shift, room: (0 ..< steps).filter { heard(at: $0) == nil && heard(at: $0 - shift) != nil }.count)
        }
        .filter { $0.room > 0 }.sorted { $0.room > $1.room }
        guard !shifts.isEmpty else { return Array(repeating: nil, count: steps) }
        let round = idea / shifts.count, shift = shifts[idea % shifts.count].shift, isMirrored = round % 2 == 1 || idea % 6 == 5
        // With few shifts to choose from, the same ones come again higher or lower.
        let moves = [0, 2, -2, 4, -3][round / 2 % 5]
        let known = leader.compactMap { $0 }, middle = known.reduce(0, +) / known.count
        var notes: [Int?] = (0 ..< steps).map { step in
            guard heard(at: step) == nil, let note = heard(at: step - shift) else { return nil }
            let goal = moved(isMirrored ? 2 * middle - note : note, by: moves) + 12 * height.rawValue
            // The note before the gap still rings.
            return fitted(goal, at: step, avoiding: ringing(at: step))
        }
        // An answer comes to rest: its last note belongs to the chord.
        if let end = notes.lastIndex(where: { $0 != nil }), let note = notes[end], let tones = tones(at: end) {
            notes[end] = (max(0, note - 6) ... min(127, note + 6)).filter { tones.contains($0 % 12) }.min { (abs($0 - note), $0) < (abs($1 - note), $1) } ?? note
        }
        // With a lot of room not every gap has to be filled.
        let count = notes.compactMap { $0 }.count
        guard count > 6, idea % 2 == 1 else { return notes }
        return notes.enumerated().map { step, note in step % 2 == 1 && Bool.random(using: &generator) ? nil : note }
    }

    private func echo(_ steps: Int, _ height: Height, _ idea: Int, _ generator: inout some RandomNumberGenerator) -> [Int?] {
        let delays = [3, 2, 4, 6, 1, 8]
        // First the same notes, then a third higher, then by chance.
        let shift = idea < delays.count ? 0 : idea < 2 * delays.count ? 2 : Int.random(in: -4 ... 4, using: &generator)
        return (0 ..< steps).map { step in
            guard let note = heard(at: step - delays[idea % delays.count]) else { return nil }
            return fitted(moved(note, by: shift) + 12 * height.rawValue, at: step, avoiding: ringing(at: step))
        }
    }

    private func counter(_ steps: Int, _ middle: Int, _ idea: Int, _ generator: inout some RandomNumberGenerator) -> [Int?] {
        let busy = (0 ..< steps).filter { heard(at: $0) != nil }.count
        let hits = max(2, min(steps, (busy * [6, 5, 8, 4, 7, 3][idea % 6] + 5) / 10))
        // Where the other one rests there is room; on the beat it is good to stand.
        let draws = (0 ..< steps).map { step -> (step: Int, weight: Double) in
            let weight = (heard(at: step) == nil ? 1.5 : 0) + (step % 4 == 0 ? 1.6 : step % 2 == 0 ? 0.8 : 0)
            return (step, weight + Double.random(in: 0 ..< 1.6, using: &generator))
        }
        let chosen = Set(draws.sorted { ($0.weight, $1.step) > ($1.weight, $0.step) }.prefix(hits).map(\.step))
        let pool = (max(0, middle - 9) ... min(127, middle + 9)).filter(isInScale)
        var last = middle, before: Int?
        return (0 ..< steps).map { step in
            guard chosen.contains(step) else { return nil }
            let other = ringing(at: step), way = other.flatMap { now in before.map { (now - $0).signum() } } ?? 0
            let tones = tones(at: step)
            let costs = pool.map { note -> (note: Int, cost: Double) in
                let size = abs(note - last)
                var cost = abs(Double(size) - 2.5) * 0.6 + Double(abs(note - middle)) * 0.12 + Double.random(in: 0 ..< 1.5, using: &generator)
                if size == 0 { cost += 1.5 }
                if way != 0, (note - last).signum() == way { cost += 2 }
                if let other, !Self.isSmooth(note, other) { cost += heard(at: step) != nil || Self.isBeat(step) ? 8 : 2 }
                if let tones, SequenceTension(note: note, chord: tones) != .rest { cost += Self.isBeat(step) ? 8 : 1 }
                return (note, cost)
            }
            let note = costs.min { ($0.cost, $0.note) < ($1.cost, $1.note) }?.note ?? last
            (last, before) = (note, other)
            return note
        }
    }

    private func calm(_ steps: Int, _ middle: Int, _ idea: Int, _ generator: inout some RandomNumberGenerator) -> [Int?] {
        let span = SequenceHarmony.stepsPerChord, gap = [4, 8, 4, 8, 2, 16][idea % 6], start = [0, 0, 2, 4, 0, 0][idea % 6]
        let isMixed = idea >= 12
        // First around the middle, then from a higher or a lower note, then by chance.
        var last = middle + (isMixed ? Int.random(in: -8 ... 8, using: &generator) : [0, 0, 4, -4, 0, 5, 6, -6, -5, 5, 7, -7][idea])
        return (0 ..< steps).map { step in
            let isNew = step % span == 0 && tones(at: step) != tones(at: max(0, step - 1))
            guard (step - start) >= 0, (step - start) % gap == 0 || (isNew && start == 0) else { return nil }
            if isMixed, step > 0 { last = middle + (last - middle) / 2 + Int.random(in: -6 ... 6, using: &generator) }
            // Always a note of the chord, the nearest to the one before: the line hardly moves.
            let own = tones(at: step) ?? [root]
            let choices = (max(0, last - 7) ... min(127, last + 7)).filter { own.contains($0 % 12) }
            let other = ringing(at: step)
            last = choices.min { lhs, rhs in
                func cost(_ note: Int) -> Int {
                    abs(note - last) + (other.map { Self.isSmooth(note, $0) } == false ? 4 : 0) + abs(note - middle) / 4
                }
                return (cost(lhs), lhs) < (cost(rhs), rhs)
            } ?? last
            return last
        }
    }
}
