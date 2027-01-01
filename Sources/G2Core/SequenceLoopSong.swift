// SequenceLoopSong.swift
// A song from one loop: eight sections for the eight variations of a patch. A section is the loop with some parts
// resting, calmer or busier — never something of its own, so all of them fit together.
// → [[Docs/ui/sequence-editor-redesign]] "Make a loop"

import Foundation

public extension SequenceLoop {
    /// In the order of the variations.
    enum Section: String, CaseIterable, Identifiable, Sendable {
        case intro = "Intro", groove = "Groove", main = "Main", second = "Main 2"
        case pause = "Break", build = "Build", peak = "Peak", outro = "Outro"

        public var id: String {
            rawValue
        }

        /// What is heard in it, for the help text.
        public var summary: String {
            switch self {
            case .intro: "calm kick and hats"
            case .groove: "drums and bass, no melody"
            case .main: "the loop as you hear it now"
            case .second: "the loop with another tune in the melody"
            case .pause: "no drums, a sparse bass"
            case .build: "no bass, a snare roll at the end"
            case .peak: "everything a little busier"
            case .outro: "calm drums and bass"
            }
        }

        var rests: Set<SequenceLoopRole> {
            switch self {
            case .intro: [.bass, .melody, .snare]
            case .groove: [.melody]
            case .main, .second, .peak: []
            case .pause: [.kick, .snare, .hat]
            case .build: [.bass]
            case .outro: [.melody, .snare]
            }
        }

        /// Calmer or busier, part by part.
        func busy(_ part: Part) -> Int {
            switch (self, part) {
            case (_, .chords), (.groove, _), (.main, _), (.second, _), (.pause, .melody), (.build, .melody): 0
            case (.intro, _), (.outro, _): -1
            case (.pause, _): -2
            case (.build, _), (.peak, _): 1
            }
        }
    }

    /// A section worked out.
    struct SectionScore: Equatable, Sendable {
        public var loop: SequenceLoop
        public var result: Rendered
        /// These have notes but do not play them.
        public var rests: Set<SequenceLoopRole>
    }

    /// `roles` = what the patch has rows for. At least one of them is always heard.
    func score(of section: Section, for roles: Set<SequenceLoopRole>) -> SectionScore {
        var loop = self
        for part in Part.allCases {
            loop[part].busy = Self.clamped(self[part].busy + section.busy(part), to: Self.busyRange)
        }
        if section == .second { loop = otherTune }
        var score = SectionScore(loop: loop, result: loop.rendered(), rests: section.rests)
        if section == .build { score.result.rollSnare() }
        func isHeard(_ role: SequenceLoopRole) -> Bool {
            roles.contains(role) && !score.rests.contains(role) && score.result.plays(role)
        }
        guard !SequenceLoopRole.allCases.contains(where: isHeard) else { return score }
        // Everything this patch has would rest: one part plays on, calmly, so the sections still differ.
        let order: [SequenceLoopRole] = section == .pause ? [.melody, .bass, .hat, .kick, .snare] : [.melody, .bass, .kick, .hat, .snare]
        guard let role = order.first(where: { roles.contains($0) && score.result.plays($0) })
            ?? order.first(where: { roles.contains($0) && rendered().plays($0) }) else { return score }
        loop = section == .outro && role == .melody ? otherTune : self
        loop[role.part].busy = Self.clamped(self[role.part].busy - (section == .groove ? 1 : 2), to: Self.busyRange)
        score.loop = loop
        score.result = loop.rendered()
        // Calmer hats can fall silent.
        if !score.result.plays(role) {
            score.loop = self
            score.result = rendered()
        }
        score.rests.remove(role)
        return score
    }

    /// The same rhythm and chords, another tune — always the same other one.
    private var otherTune: SequenceLoop {
        var random = SequenceSeed(self[.melody].tune, idea: Section.allCases.count)
        return renewed(.melodyNotes, style: nil, mood: self[.melody].mood, using: &random)
    }

    private static func clamped(_ value: Int, to range: ClosedRange<Int>) -> Int {
        min(max(value, range.lowerBound), range.upperBound)
    }
}

public extension SequenceLoop.Rendered {
    func plays(_ role: SequenceLoopRole) -> Bool {
        steps(of: role).contains(true)
    }

    /// Which steps play.
    func steps(of role: SequenceLoopRole) -> [Bool] {
        switch role {
        case .bass: bass.map { $0 != nil }
        case .melody: melody.map { $0 != nil }
        case .kick: kick
        case .snare: snare
        case .hat: hat
        }
    }

    /// Whether a role plays the same steps, notes and accents as in `other`.
    func isSame(as other: Self, in role: SequenceLoopRole) -> Bool {
        switch role {
        case .bass: bass == other.bass && bassTouch == other.bassTouch
        case .melody: melody == other.melody && melodyTouch == other.melodyTouch
        case .kick, .snare, .hat: steps(of: role) == other.steps(of: role)
        }
    }

    /// The snare gets faster towards the end, and the kick leaves the last beat to it.
    internal mutating func rollSnare() {
        let count = snare.count, bar = SequencerLayout.steps
        for step in count - bar ..< count {
            let left = count - step
            snare[step] = left <= 4 || (left <= 8 && step % 2 == 0) || step % 4 == 0
            if left <= 4 { kick[step] = false }
        }
    }
}
