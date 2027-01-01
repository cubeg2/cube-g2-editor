// SequencePatternMap.swift
// Which module and step stands in each column of the Sequence Editor: one part of a pattern, the whole pattern of
// chained modules, or a shorter pattern repeated beside a longer one.
// → [[Docs/ui/sequencer-chains]]

import Foundation

public struct SequencePatternMap: Equatable, Sendable {
    public struct Column: Hashable, Sendable {
        public let part: Int
        public let step: Int

        public init(part: Int, step: Int) {
            self.part = part
            self.step = step
        }
    }

    public enum Scope: Hashable, Sendable {
        case part(Int)
        case whole
    }

    /// Played steps of each part, one for a sequencer on its own.
    public let lengths: [Int]

    public init(lengths: [Int]) {
        self.lengths = lengths
    }

    public var total: Int {
        lengths.reduce(0, +)
    }

    /// Steps of the pattern before a part.
    public func start(of part: Int) -> Int {
        lengths.prefix(part).reduce(0, +)
    }

    /// The columns of a view. A part shows all steps of its module; in the whole pattern only the last part has
    /// steps after its end, so the steps that play stand next to each other.
    public func columns(_ scope: Scope) -> [Column] {
        switch scope {
        case let .part(part): (0 ..< SequencerLayout.steps).map { Column(part: part, step: $0) }
        case .whole: lengths.indices.flatMap { part in
                (0 ..< (part == lengths.count - 1 ? SequencerLayout.steps : lengths[part])).map { Column(part: part, step: $0) }
            }
        }
    }

    /// How many columns of a view play, counted from the left.
    public func played(_ scope: Scope) -> Int {
        switch scope {
        case let .part(part): lengths[part]
        case .whole: total
        }
    }

    /// Position in the pattern of the first column of a view.
    public func start(of scope: Scope) -> Int {
        switch scope {
        case let .part(part): start(of: part)
        case .whole: 0
        }
    }

    /// What plays at the positions `start ..< start + count` of a longer pattern: this one, over and over.
    public func repeated(from start: Int, count: Int) -> [Column] {
        let played = lengths.enumerated().flatMap { part, length in (0 ..< length).map { Column(part: part, step: $0) } }
        guard !played.isEmpty else { return [] }
        return (start ..< start + count).map { played[$0 % played.count] }
    }
}
