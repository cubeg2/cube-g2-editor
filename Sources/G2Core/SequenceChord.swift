// SequenceChord.swift
// One chord above the steps of the Sequence Editor. Most are degrees of the scale, so a progression works in every
// key; the richer ones and those from outside the scale say what they are made of.
// → [[Docs/ui/sequence-editor-redesign]] "Podpowiedź akordu"

import Foundation

public enum SequenceChord: Hashable, Codable, Sendable {
    /// Every other note of the scale, from this degree (0 = the key note).
    case degree(Int)
    /// The same with a seventh on top.
    case seventh(Int)
    /// A chord of this type whatever the scale; its root stands `above` semitones over the key note.
    case built(ChordType, above: Int)
    /// Two chords in the place of one, two steps each: the second one leads on to the next place.
    indirect case pair(SequenceChord, SequenceChord)

    /// What sounds in this place: one chord, or two of half the length.
    public var halves: [SequenceChord] {
        if case let .pair(first, last) = self { return first.halves.prefix(1) + last.halves.suffix(1) }
        return [self]
    }

    public var first: SequenceChord {
        halves[0]
    }

    public var last: SequenceChord {
        halves[halves.count - 1]
    }

    public var isPair: Bool {
        halves.count > 1
    }

    /// Two chords as one place; the same one twice is simply that chord.
    public static func joined(_ first: SequenceChord, _ last: SequenceChord) -> SequenceChord {
        first == last ? first : .pair(first, last)
    }

    /// With one of its two chords changed; without one of them (`nil`) the other has the whole place, and a single chord
    /// is changed as a whole.
    public func replacing(half: Int, with new: SequenceChord?) -> SequenceChord? {
        guard isPair else { return new }
        guard let new else { return half == 0 ? last : first }
        return half == 0 ? .joined(new, last) : .joined(first, new)
    }

    /// The degree it stands on (of two chords the first one), or `nil` when it is not written in degrees.
    public var degree: Int? {
        switch self {
        case let .degree(degree), let .seventh(degree): degree
        case .built: nil
        case let .pair(first, _): first.degree
        }
    }

    /// Degrees inside a scale with fewer notes.
    func inside(_ scale: MusicalScale) -> SequenceChord {
        let count = SequenceHarmony.degreeCount(of: scale)
        return switch self {
        case let .degree(degree): .degree(degree % count)
        case let .seventh(degree): .seventh(degree % count)
        case .built: self
        case let .pair(first, last): .joined(first.inside(scale), last.inside(scale))
        }
    }

    /// Numbers a file may hold.
    var isSound: Bool {
        switch self {
        case let .degree(degree), let .seventh(degree): degree >= 0
        case let .built(_, above): (0 ..< 12).contains(above)
        case .pair: halves.count == 2 && halves.allSatisfy { !$0.isPair && $0.isSound }
        }
    }

    /// The nearest chord of the scale at or under its root, for versions that know only degrees.
    public func plainDegree(in scale: MusicalScale) -> Int {
        guard case let .built(_, above) = first else { return degree ?? 0 }
        return SequenceArpeggio.degreeScale(scale).intervals.prefix(SequenceHarmony.degreeCount(of: scale)).lastIndex { $0 <= above } ?? 0
    }
}

public extension SequenceHarmony {
    /// The chord that sounds above a step (from 0).
    static func chord(above step: Int, of chords: [SequenceChord?]) -> SequenceChord? {
        let place = step / stepsPerChord
        guard chords.indices.contains(place), let chord = chords[place] else { return nil }
        return step % stepsPerChord < stepsPerChord / 2 ? chord.first : chord.last
    }

    /// The notes of a chord as pitch classes, its root first. A scale of four notes or fewer is itself the chord, and
    /// one of nine or more (where every other note is a cluster) takes a plain triad. Of two chords in a place these are
    /// the notes of the first; `chord(above:of:)` finds the one a step stands under.
    static func pitchClasses(of chord: SequenceChord, scale: MusicalScale, root: Int) -> [Int] {
        let chord = chord.first
        if case let .built(type, above) = chord { return type.intervals.map { ($0 + above + root) % 12 } }
        let intervals = SequenceArpeggio.degreeScale(scale).intervals
        let count = intervals.count, degree = chord.degree ?? 0
        let position = ((degree % count) + count) % count
        func at(_ index: Int) -> Int {
            (intervals[index % count] + root) % 12
        }
        if count <= 4 { return (0 ..< count).map { at(position + $0) } }
        var isSeventh = false
        if case .seventh = chord { isSeventh = true }
        if count >= 9 {
            let start = intervals[position]
            func holds(_ interval: Int) -> Bool {
                intervals.contains((start + interval) % 12)
            }
            let seventh = isSeventh ? [10, 11].first(where: holds) : nil
            return ([0, holds(3) ? 3 : 4, 7] + [seventh].compactMap { $0 }).map { (start + $0 + root) % 12 }
        }
        let triad = [0, 2, 4].map { at(position + $0) }
        let seventh = at(position + 6)
        return isSeventh && !triad.contains(seventh) ? triad + [seventh] : triad
    }

    /// "Am", "B♭", "G°", "Cmaj7"… — the root's name (from `noteName`) and the quality.
    static func chordName(_ chord: SequenceChord, scale: MusicalScale, root: Int, noteName: (Int) -> String) -> String {
        if chord.isPair { return chord.halves.map { chordName($0, scale: scale, root: root, noteName: noteName) }.joined(separator: "–") }
        let notes = pitchClasses(of: chord, scale: scale, root: root)
        let intervals = notes.map { ($0 - notes[0] + 12) % 12 }
        guard notes.count >= 3 else { return noteName(notes[0]) + (notes.count == 2 ? "5" : "") }
        if case .degree = chord {} else if notes.count > 3 {
            if let type = ChordType.recognize(intervals) { return noteName(notes[0]) + type.suffix }
        }
        let quality = switch (intervals[1], intervals[2]) {
        case (3, 7): "m"
        case (4, 7): ""
        case (3, 6): "°"
        case (4, 8): "+"
        case (4, 6): "(♭5)"
        case (5, 7): "sus4"
        case (2, 7): "sus2"
        default: " open"
        }
        return noteName(notes[0]) + quality
    }

    /// Every note of the chord inside `range`, ascending.
    static func tones(of chord: SequenceChord, scale: MusicalScale, root: Int, in range: ClosedRange<Int>) -> [Int] {
        let notes = Set(pitchClasses(of: chord, scale: scale, root: root))
        return range.filter { notes.contains($0 % 12) }
    }

    /// The chords of the scale with more colour: sevenths that have a name, and suspended ones on its settled degrees.
    static func richerChords(in scale: MusicalScale, root: Int) -> [SequenceChord] {
        let sevenths = (0 ..< degreeCount(of: scale)).map(SequenceChord.seventh).filter { chord in
            let notes = pitchClasses(of: chord, scale: scale, root: root)
            return notes.count == 4 && ChordType.recognize(notes.map { ($0 - notes[0] + 12) % 12 }) != nil
        }
        let intervals = SequenceArpeggio.degreeScale(scale).intervals
        let suspended = [0, 5, 7].filter(intervals.contains).flatMap { above in
            [ChordType.sus2, .sus4].map { SequenceChord.built($0, above: above) }
        }
        .filter { chord in pitchClasses(of: chord, scale: scale, root: 0).allSatisfy(intervals.contains) }
        return sevenths + suspended
    }
}

// MARK: - Which chord goes well here

/// A chord proposed for a place in the row, and why.
public struct SequenceChordHint: Equatable, Sendable {
    public enum Reason: Equatable, Sendable {
        case home, buildsUp, leadsOn, restless, smooth, brighter, darker, gentle, bold
    }

    public let chord: SequenceChord
    /// 1…3, against the best one.
    public let strength: Int
    public let reason: Reason

    /// Plain words for the list — English. `home` and `next` are names of chords.
    public func text(home: String, next: String?) -> String {
        switch reason {
        case .home: "comes home"
        case .buildsUp: "builds up, wants \(home) next"
        case .leadsOn: next.map { "leads on to \($0)" } ?? "a natural step"
        case .restless: "restless, wants to move on"
        case .smooth: "smooth, shares two notes"
        case .brighter: "opens up, brighter"
        case .darker: "turns darker"
        case .gentle: "a gentle step, shares a note"
        case .bold: "a bold step, shares no note"
        }
    }
}

public extension SequenceHarmony {
    /// The chords of `candidates` that go best between `previous` and `next` (`nil` = nothing there), the best first.
    /// Counted from what they share, how the root moves, and where the tension goes; how it sounds is for the ear. With a
    /// `melody` (what it plays at this place, `nil` = a rest) a chord that holds its notes comes before one that only
    /// moves well.
    static func hints(among candidates: [SequenceChord], after previous: SequenceChord?, before next: SequenceChord?, under melody: [Int?] = [],
                      scale: MusicalScale, root: Int, count: Int) -> [SequenceChordHint]
    {
        let home = ChordShape(.degree(0), scale: scale, root: root), before = previous.map { ChordShape($0.last, scale: scale, root: root) }
        let after = next.map { ChordShape($0, scale: scale, root: root) }
        let rated = candidates.enumerated().map { place, chord -> (place: Int, chord: SequenceChord, shape: ChordShape, score: Double) in
            let shape = ChordShape(chord, scale: scale, root: root)
            // With nothing before it a pattern starts at home, or not far from it.
            let into = before.map { $0.flow(to: shape, home: home) } ?? (shape.isSame(as: home) ? 5 : home.flow(to: shape, home: home))
            let onwards = after.map { shape.flow(to: $0, home: home) * 0.7 } ?? 0
            return (place, chord, shape, into + onwards + shape.fit(under: melody) * ChordShape.melodyWeight)
        }
        .filter { before?.isSame(as: $0.shape) != true }
        .sorted { ($0.score, $1.place) > ($1.score, $0.place) }
        guard let best = rated.first?.score else { return [] }
        return rated.prefix(count).map { item in
            let behind = best - item.score
            return SequenceChordHint(chord: item.chord, strength: behind < 0.6 ? 3 : behind < 1.4 ? 2 : 1,
                                     reason: item.shape.reason(after: before, before: after, home: home))
        }
    }

    /// How many of the notes `melody` plays belong to `chord`; `nil` when it only rests.
    static func held(of melody: [Int?], by chord: SequenceChord, scale: MusicalScale, root: Int) -> (notes: Int, all: Int)? {
        let notes = melody.compactMap { $0 }, tones = pitchClasses(of: chord, scale: scale, root: root)
        return notes.isEmpty ? nil : (notes.filter { SequenceTension(note: $0, chord: tones) == .rest }.count, notes.count)
    }

    /// Triads with a note the scale does not have.
    static func outsideChords(of scale: MusicalScale) -> [SequenceChord] {
        let intervals = SequenceArpeggio.degreeScale(scale).intervals
        return (0 ..< 12).flatMap { above in [ChordType.major, .minor].map { SequenceChord.built($0, above: above) } }
            .filter { chord in !pitchClasses(of: chord, scale: scale, root: 0).allSatisfy(intervals.contains) }
    }
}

/// A chord as its neighbours hear it.
private struct ChordShape {
    let notes: Set<Int>
    let bottom: Int
    let isMajor: Bool
    /// No clean fifth over the root: it does not rest.
    let isUnstable: Bool

    init(_ chord: SequenceChord, scale: MusicalScale, root: Int) {
        let notes = SequenceHarmony.pitchClasses(of: chord, scale: scale, root: root)
        self.notes = Set(notes)
        bottom = notes[0]
        isMajor = self.notes.contains((notes[0] + 4) % 12)
        isUnstable = notes.count > 2 && !self.notes.contains((notes[0] + 7) % 12)
    }

    /// With a seventh or without.
    func isSame(as other: ChordShape) -> Bool {
        bottom == other.bottom && (notes.isSubset(of: other.notes) || other.notes.isSubset(of: notes))
    }

    /// Against the way a chord moves: a melody that clashes outweighs the best step there is.
    static let melodyWeight = 7.0

    /// How a melody sits on this chord: 1 = every note belongs to it, −1 = all of them clash. The first one counts twice.
    func fit(under melody: [Int?]) -> Double {
        var sum = 0.0, all = 0.0
        for (step, note) in melody.enumerated() {
            guard let note else { continue }
            let weight = step == 0 ? 2.0 : 1
            all += weight
            sum += weight * [.rest: 1, .leaning: -0.3, .tense: -1][SequenceTension(note: note, chord: notes), default: 0]
        }
        return all == 0 ? 0 : sum / all
    }

    /// Semitones from this root up to the next one.
    private func move(to other: ChordShape) -> Int {
        (other.bottom - bottom + 12) % 12
    }

    /// The chord a fifth over home, and any other that holds the note just under home with a clash against it.
    private func pulls(to home: ChordShape) -> Bool {
        home.move(to: self) == 7 || (notes.contains((home.bottom + 11) % 12) && notes.contains((home.bottom + 5) % 12))
    }

    /// For each move of the root; a fall of a fifth (five semitones up) is the strongest one there is.
    private static let moves: [Double] = [0.2, 0.2, 0.6, 0.4, 0.3, 1.4, -0.6, 0.7, 0.5, 0.5, 0.7, 0.1]

    func flow(to other: ChordShape, home: ChordShape) -> Double {
        guard !isSame(as: other) else { return 0.6 }
        var flow = [1, 2, 2.2, 1.4][min(3, notes.intersection(other.notes).count)] + Self.moves[move(to: other)]
        if isUnstable, move(to: other) == 1 { flow += 1.5 }
        if other.isSame(as: home) { flow += pulls(to: home) || isUnstable ? 1.7 : 0.5 }
        return other.isUnstable ? flow - 1.5 : flow
    }

    func reason(after previous: ChordShape?, before next: ChordShape?, home: ChordShape) -> SequenceChordHint.Reason {
        if isSame(as: home) { return .home }
        if isUnstable { return .restless }
        if home.move(to: self) == 7 { return .buildsUp }
        if let next, !next.isSame(as: self), move(to: next) == 5 { return .leadsOn }
        guard let previous else { return .gentle }
        let shared = notes.intersection(previous.notes).count
        if shared >= 2 { return .smooth }
        if isMajor != previous.isMajor { return isMajor ? .brighter : .darker }
        return shared == 1 ? .gentle : .bold
    }
}

// MARK: - Chords for a melody

public extension SequenceHarmony {
    /// The chords of the scale that hold most of what `lines` play (`nil` = a rest; a short line goes round again), one
    /// for every four steps, and that follow each other well. The lowest of several lines is the bass: it likes roots.
    static func chords(under lines: [[Int?]], steps: Int, scale: MusicalScale, root: Int) -> [SequenceChord] {
        let lines = lines.filter { line in line.contains { $0 != nil } }
        let choices = (0 ..< degreeCount(of: scale)).map(SequenceChord.degree)
        let shapes = choices.map { ChordShape($0, scale: scale, root: root) }, home = shapes[0]
        func height(_ line: [Int?]) -> Int {
            let notes = line.compactMap { $0 }
            return notes.reduce(0, +) / notes.count
        }
        let bass = lines.count > 1 ? lines.indices.min { height(lines[$0]) < height(lines[$1]) } : nil

        func fit(_ shape: ChordShape, at place: Int) -> Double {
            var sum = 0.0
            for (index, line) in lines.enumerated() {
                for step in 0 ..< stepsPerChord {
                    guard let note = line[(place * stepsPerChord + step) % line.count] else { continue }
                    let weight = step == 0 ? 2.0 : 1
                    switch SequenceTension(note: note, chord: shape.notes) {
                    case .rest: sum += weight * (index == bass && note % 12 == shape.bottom ? 1.6 : 1)
                    case .leaning: sum -= weight * 0.3
                    case .tense: sum -= weight
                    }
                }
            }
            return sum
        }
        /// Staying is easy, so a chord changes only for a reason.
        func way(from: ChordShape, to: ChordShape) -> Double {
            from.isSame(as: to) ? 1 : from.flow(to: to, home: home) * 0.35
        }

        // The best way through all places, not the best chord of each one alone.
        var best = shapes.enumerated().map { (score: fit($1, at: 0) + ($0 == 0 ? 1 : 0), path: [$0]) }
        for place in 1 ..< max(1, steps / stepsPerChord) {
            let before = best
            best = shapes.indices.map { next in
                let ways = before.indices.map { before[$0].score + way(from: shapes[$0], to: shapes[next]) }
                let from = ways.indices.max { (ways[$0], $1) < (ways[$1], $0) } ?? 0
                return (ways[from] + fit(shapes[next], at: place), before[from].path + [next])
            }
        }
        let path = best.max { $0.score < $1.score }?.path ?? []
        return path.map { choices[$0] }
    }
}

// MARK: - The rest of the chords

public extension SequenceHarmony {
    /// `chords` with the empty places filled so that every step from one to the next goes well, the last one back to the
    /// first included. With nothing empty, only the first chord stays, or those that are `locked`. A long row keeps each
    /// chord for a quarter of it. `boldness` (percent) lets in richer chords and, past a third, some from outside the
    /// scale unless it is `strict`. A `melody` (`nil` = a rest, a short one goes round again) draws the chords to its notes.
    static func continued(_ chords: [SequenceChord?], under melody: [Int?] = [], locked: Set<Int> = [], boldness: Int = 0, strict: Bool = false,
                          scale: MusicalScale, root: Int,
                          using generator: inout some RandomNumberGenerator) -> [SequenceChord?]
    {
        let locks = locked.filter { chords.indices.contains($0) && chords[$0] != nil }
        let isFull = !chords.contains(nil)
        guard let first = isFull && !locks.isEmpty ? locks.min() : chords.firstIndex(where: { $0 != nil }), let start = chords[first] else { return chords }
        let count = chords.count
        // From the first chord on, round to the place before it.
        var fixed = chords.indices.map { chords[(first + $0) % count] }
        if isFull { fixed = fixed.indices.map { $0 == 0 || locks.contains((first + $0) % count) ? fixed[$0] : nil } }
        var isSeventh = false
        if case .seventh = start.first { isSeventh = true }
        let palette = palette(boldness: boldness, strict: strict, scale: scale, root: root, isSeventh: isSeventh)
        let home = ChordShape(.degree(0), scale: scale, root: root), span = max(1, count / chordCount)
        func shape(_ chord: SequenceChord) -> ChordShape {
            ChordShape(chord, scale: scale, root: root)
        }
        /// What a chord gains from the melody over `steps` places from `place` on.
        func fit(_ chord: ChordShape, at place: Int, places: Int = 1) -> Double {
            guard !melody.isEmpty else { return 0 }
            let steps = (place * stepsPerChord ..< (place + places) * stepsPerChord).map { melody[$0 % melody.count] }
            return chord.fit(under: steps) * ChordShape.melodyWeight
        }
        var best: (score: Double, chords: [SequenceChord])?
        // A few walks, and of those the one that goes best: always something else, never something wrong. The bold one
        // takes more of them as they come, and with few places to fill the best one would always be the same.
        let free = fixed.filter { $0 == nil }.count
        for _ in 0 ..< max(1, min(free < 3 ? free : 6, 6 - boldness / 20)) {
            var walk = [start], score = 0.0
            for place in 1 ..< max(1, count) {
                let before = shape(walk[place - 1].last)
                let next: SequenceChord
                if let given = fixed[place] {
                    next = given
                } else if (first + place) % span != 0 {
                    next = walk[place - 1].last
                } else {
                    let ahead = place + 1 < count ? fixed[place + 1] : start, here = (first + place) % count
                    let weights = palette.map { choice -> Double in
                        let shape = shape(choice.chord)
                        let fit = fit(shape, at: here, places: span)
                        guard !shape.isSame(as: before) else { return 0.3 * choice.weight * exp(1.1 * fit) }
                        return choice.weight * exp(1.1 * (fit + before.flow(to: shape, home: home)
                                + (ahead.map { 0.7 * shape.flow(to: ChordShape($0.first, scale: scale, root: root), home: home) } ?? 0)))
                    }
                    var draw = Double.random(in: 0 ..< weights.reduce(0, +), using: &generator)
                    next = palette[weights.firstIndex { weight in
                        draw -= weight
                        return draw < 0
                    } ?? 0].chord
                }
                if !before.isSame(as: shape(next.first)) { score += before.flow(to: shape(next.first), home: home) }
                score += fit(shape(next.first), at: (first + place) % count)
                walk.append(next)
            }
            score += shape(walk[count - 1].last).flow(to: shape(start.first), home: home)
            if best.map({ score > $0.score }) ?? true { best = (score, walk) }
        }
        let walk = best?.chords ?? []
        return chords.indices.map { walk[($0 - first + count) % count] }
    }

    /// The chords to choose from and how gladly each is taken. All richer ones together weigh as much as the plain ones at
    /// 100 percent, and so do those from outside the scale.
    private static func palette(boldness: Int, strict: Bool, scale: MusicalScale, root: Int, isSeventh: Bool) -> [(chord: SequenceChord, weight: Double)] {
        let bold = Double(min(max(boldness, 0), 100)) / 100
        let plain = (0 ..< degreeCount(of: scale)).map { isSeventh ? SequenceChord.seventh($0) : .degree($0) }
        func shared(_ chords: [SequenceChord], _ share: Double) -> [(chord: SequenceChord, weight: Double)] {
            guard share > 0, !chords.isEmpty else { return [] }
            return chords.map { ($0, share * Double(plain.count) / Double(chords.count)) }
        }
        return plain.map { ($0, 1) } + shared(richerChords(in: scale, root: root).filter { !plain.contains($0) }, bold)
            + shared(strict ? [] : outsideChords(of: scale), (bold - 0.35) / 0.65)
    }

    /// `degrees` as chords, some of them with more colour: sevenths and suspended ones on the same degree and, past a third
    /// of `boldness` unless `strict`, chords from outside the scale that go well between their neighbours.
    static func coloured(_ degrees: [Int], boldness: Int, strict: Bool = false, scale: MusicalScale, root: Int,
                         using generator: inout some RandomNumberGenerator) -> [SequenceChord]
    {
        let bold = Double(min(max(boldness, 0), 100)) / 100, richer = richerChords(in: scale, root: root)
        var chords = degrees.map(SequenceChord.degree)
        guard bold > 0 else { return chords }
        for place in chords.indices {
            let draw = Double.random(in: 0 ..< 1, using: &generator), choice = Double.random(in: 0 ..< 1, using: &generator)
            let outside = strict || place == 0 ? 0 : max(0, bold - 0.35) * 0.55
            if draw < outside {
                let hints = hints(among: outsideChords(of: scale), after: chords[place - 1], before: chords[(place + 1) % chords.count],
                                  scale: scale, root: root, count: 4)
                if !hints.isEmpty { chords[place] = hints[Int(choice * Double(hints.count))].chord }
            } else if draw < outside + bold * 0.6 {
                let bottom = pitchClasses(of: chords[place], scale: scale, root: root)[0]
                let same = richer.filter { pitchClasses(of: $0, scale: scale, root: root)[0] == bottom }
                if !same.isEmpty { chords[place] = same[Int(choice * Double(same.count))] }
            }
        }
        return chords
    }

    /// Chords that lead from `chord` to `next` in two steps, the best first: neither of the two themselves.
    static func passingChords(from chord: SequenceChord, to next: SequenceChord?, boldness: Int = 0, strict: Bool = false,
                              scale: MusicalScale, root: Int) -> [SequenceChord]
    {
        let ahead = next.map { ChordShape($0.first, scale: scale, root: root) }
        let candidates = palette(boldness: boldness, strict: strict, scale: scale, root: root, isSeventh: false).map(\.chord)
        return hints(among: candidates, after: chord.first, before: next?.first, scale: scale, root: root, count: candidates.count)
            .map(\.chord).filter { ahead?.isSame(as: ChordShape($0, scale: scale, root: root)) != true }
    }
}
