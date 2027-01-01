// SequenceLoopTouch.swift
// How the notes of a loop are played: some louder, some flowing into the next one. It comes from the seeds of the part,
// but from draws of its own, so the notes stay the same with it or without it.
// → [[Docs/ui/sequence-editor-redesign]] "Make a loop"

import Foundation

public extension SequenceLoop {
    /// One entry for every step of the line.
    struct Touch: Equatable, Sendable {
        /// Notes that are louder; a rest has none.
        public var accents: [Bool]
        /// Steps that hold the note until the next step: over the rests after it, or straight into another note.
        public var ties: [Bool]

        /// How loud each step is, 0…127. A rest keeps the strength of the note it may still hold.
        public func strengths(of line: [Int?]) -> [Int] {
            func strength(_ step: Int) -> Int {
                accents[step] ? Self.loud : Self.soft
            }
            var last = line.lastIndex { $0 != nil }.map(strength) ?? Self.soft
            return line.indices.map { step in
                if line[step] != nil { last = strength(step) }
                return last
            }
        }

        public static let loud = 127
        public static let soft = 84
    }
}

extension SequenceLoop {
    /// `figure` = the steps after which the line repeats itself: the same places are louder each time.
    func touch(_ line: [Int?], part: Part, figure: Int) -> Touch {
        let spec = self[part]
        var random = SequenceSeed(spec.seed, idea: Part.allCases.count + (part == .bass ? 0 : 1))
        let places = (0 ..< figure).map { _ in
            (accent: Double.random(in: 0 ..< 1, using: &random), tie: Double.random(in: 0 ..< 1, using: &random))
        }
        let between = 0.2 + spec.recipe.syncopation * 0.4
        var touch = Touch(accents: line.map { _ in false }, ties: line.map { _ in false })
        var single = 0
        for start in stride(from: 0, to: line.count, by: figure) {
            let steps = start ..< min(start + figure, line.count)
            let played = steps.filter { line[$0] != nil }
            guard !played.isEmpty else { continue }
            // The top of the line is louder more often than the rest.
            let top = played.compactMap { line[$0] }.max()
            func wish(_ step: Int) -> Double {
                places[step - start].accent - (step % 4 == 0 ? 0.55 : between) - (line[step] == top ? 0.2 : 0)
            }
            let ranked = played.sorted { (wish($0), $0) < (wish($1), $1) }
            // One accent at least, and never on every note: an accent needs something softer beside it. Of figures with
            // a single note every other one is loud.
            if played.count == 1 { single += 1 }
            let least = played.count == 1 && single % 2 == 0 ? 0 : 1, most = max(least, played.count / 2)
            for step in ranked.prefix(max(least, min(most, ranked.filter { wish($0) < 0 }.count))) {
                touch.accents[step] = true
            }
            for (index, step) in played.enumerated() {
                let isLast = index == played.count - 1
                let next = isLast ? steps.upperBound - 1 : played[index + 1], gap = next - step
                guard gap > 0, gap <= Self.longestTie, let note = line[step] else { continue }
                // Small intervals flow; a leap or the same note again is mostly struck anew.
                let interval = isLast ? 0 : abs((line[next] ?? note) - note)
                let flows = isLast ? 0.5 : interval == 0 ? 0.1 : interval <= 4 ? 0.5 : 0.25
                if places[step - start].tie < flows {
                    for held in step ..< next {
                        touch.ties[held] = true
                    }
                }
            }
        }
        return touch
    }

    /// Steps a note is held for at most.
    static let longestTie = 4
}

/// Ties hold the gate of a note open. Where no note is open, a tie would play one that the steps do not have.
public enum SequenceTies {
    /// The ties that may stay. `ties` can be shorter than the pattern and then goes round with it.
    public static func valid(_ ties: [Bool], gates: [Bool]) -> [Bool] {
        guard !ties.isEmpty, !gates.isEmpty else { return ties }
        var result = ties
        // Taking one away can leave the next one without its note.
        var isOpen = false
        for step in gates.indices {
            let place = step % ties.count
            isOpen = result[place] && (gates[step] || isOpen)
            if result[place], !isOpen { result[place] = false }
        }
        guard gates.count > ties.count, result != ties else { return result }
        return valid(result, gates: gates)
    }
}
