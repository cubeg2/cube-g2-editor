// SequenceLoopRole.swift
// Which part of a loop each row of steps plays. Guessed from its name and from what it is cabled to; the window lets
// the user choose something else.
// → [[Docs/ui/sequence-editor-redesign]] "Make a loop"

import Foundation

public enum SequenceLoopRole: String, CaseIterable, Identifiable, Sendable {
    case bass = "Bass", melody = "Melody", kick = "Kick", snare = "Snare", hat = "Hat"

    public var id: String {
        rawValue
    }

    public static let notes: [SequenceLoopRole] = [.bass, .melody]
    public static let drums: [SequenceLoopRole] = [.kick, .snare, .hat]

    public var part: SequenceLoop.Part {
        switch self {
        case .bass: .bass
        case .melody: .melody
        case .kick, .snare, .hat: .drums
        }
    }

    /// Words in the names people give to modules.
    private var words: [String] {
        switch self {
        case .bass: ["bass", "sub"]
        case .melody: ["melod", "lead", "arp"]
        case .kick: ["kick", "bassdrum", "bass drum", "bd"]
        case .snare: ["snare", "clap", "rim", "sd"]
        case .hat: ["hat", "hh", "cymb", "ride", "shaker"]
        }
    }

    /// A row of steps as far as guessing needs it.
    public struct Lane: Sendable {
        /// Its name and the modules it is cabled to.
        let words: String
        /// `nil` = a drum row.
        let averageNote: Int?

        public init(words: String, averageNote: Int?) {
            self.words = words.lowercased()
            self.averageNote = averageNote
        }
    }

    /// A part for each lane, every part once; `nil` = it plays none. Names count first. Of the note lanes left, the
    /// lowest is the bass and the highest the melody; the drum rows left get what is missing, in order.
    /// `chosen` comes from the user, by position; the parts in it are taken.
    public static func guessed(for lanes: [Lane], chosen: [Int: SequenceLoopRole?] = [:]) -> [SequenceLoopRole?] {
        var result = lanes.indices.map { chosen[$0] ?? nil }
        var open = lanes.indices.filter { chosen[$0] == nil }
        func give(_ role: SequenceLoopRole, to index: Int?) {
            guard let index, !result.contains(role) else { return }
            result[index] = role
            open.removeAll { $0 == index }
        }
        for (roles, isNote) in [(notes, true), (drums, false)] {
            func left() -> [Int] {
                open.filter { (lanes[$0].averageNote != nil) == isNote }
            }
            for role in roles {
                give(role, to: left().first { index in role.words.contains { lanes[index].words.contains($0) } })
            }
            if isNote {
                let byHeight = left().sorted { (lanes[$0].averageNote ?? 0, $0) < (lanes[$1].averageNote ?? 0, $1) }
                // One note sequencer alone is the melody.
                if byHeight.count > 1 || result.contains(.melody) { give(.bass, to: byHeight.first) }
                give(.melody, to: left().max { (lanes[$0].averageNote ?? 0, $1) < (lanes[$1].averageNote ?? 0, $0) })
            } else {
                for role in roles where !result.contains(role) {
                    give(role, to: left().first)
                }
            }
        }
        return result
    }
}
