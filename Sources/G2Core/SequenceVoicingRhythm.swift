// SequenceVoicingRhythm.swift
// The ways + Chord sound can play its chords: when they are struck, or which note comes when.
// → [[Docs/ui/sequence-editor-redesign]] "Play"

import Foundation

public extension SequenceVoicing {
    /// The submenus of Play.
    enum RhythmGroup: String, CaseIterable, Sendable {
        case steady = "Steady", syncopated = "Syncopated", latin = "Latin and African", arpeggio = "Arpeggio"

        public var rhythms: [Rhythm] {
            Rhythm.allCases.filter { $0.group == self }
        }
    }

    /// When the chords sound. The way is read back from the steps, so no two of them may give the same ones.
    enum Rhythm: String, CaseIterable, Identifiable, Sendable {
        // Steady
        case held = "Held", beat = "On the beat", pulse = "Pulse", half = "Half beats", offbeat = "Offbeat"
        case longOffbeat = "Long offbeat", after = "After the beat", before = "Before the beat", ducked = "Ducked"
        // Syncopated
        case push = "Three–three–two", dotted = "Dotted", gallop = "Long and short", shortLong = "Short and long"
        case charleston = "Charleston", housePiano = "House piano", stabs = "Stabs", twoStep = "Two-step", dub = "Dub chords"
        case trance = "Trance gate", rolling = "Rolling gate", five = "Five across", seven = "Seven across"
        // Latin and African
        case clave = "Son clave", claveBack = "Son clave 2–3", rumba = "Rumba clave", rumbaBack = "Rumba clave 2–3"
        case bossa = "Bossa nova", gahu = "Gahu", shiko = "Shiko"
        // Arpeggios
        case arpUp = "Arpeggio up", arpDown = "Arpeggio down", arpUpDown = "Up and down", arpDownUp = "Down and up"
        case arpTurns = "Up, then down", arpZigzag = "Zigzag up", arpZigzagDown = "Zigzag down", arpOutsideIn = "Outside in"
        case arpInsideOut = "Inside out", arpBroken = "Broken chord", arpLow = "Lowest in between", arpHigh = "Highest in between"
        case arpWide = "Wide", arpRest = "Three and a rest", arpAfter = "After the beat, up", arpMixed = "Mixed order"

        public var id: String {
            rawValue
        }

        public var group: RhythmGroup {
            switch self {
            case .held, .beat, .pulse, .half, .offbeat, .longOffbeat, .after, .before, .ducked: .steady
            case .push, .dotted, .gallop, .shortLong, .charleston, .housePiano, .stabs, .twoStep, .dub, .trance, .rolling, .five,
                 .seven: .syncopated
            case .clave, .claveBack, .rumba, .rumbaBack, .bossa, .gahu, .shiko: .latin
            case .arpUp, .arpDown, .arpUpDown, .arpDownUp, .arpTurns, .arpZigzag, .arpZigzagDown, .arpOutsideIn, .arpInsideOut,
                 .arpBroken, .arpLow, .arpHigh, .arpWide, .arpRest, .arpAfter, .arpMixed: .arpeggio
            }
        }

        var isArpeggio: Bool {
            group == .arpeggio
        }

        /// Plain words for the tooltip — English.
        public var summary: String {
            switch self {
            case .held: "The chord goes on until the next one"
            case .beat: "A short chord on every beat"
            case .pulse: "Short chords, two to a beat"
            case .half: "A chord on every beat, half a beat long"
            case .offbeat: "A short chord between the beats, as in house and trance"
            case .longOffbeat: "A chord between the beats that lasts until the next one"
            case .after: "A short chord right after each beat"
            case .before: "A short chord right before each beat"
            case .ducked: "Silent on the beat, long after it, as if the kick pushed it down"
            case .push: "Short chords that push ahead: three, three and two steps"
            case .dotted: "A chord every three steps, over four beats"
            case .gallop: "One long chord, then short ones"
            case .shortLong: "Short chords, then a long one"
            case .charleston: "On the first beat and right after the second"
            case .housePiano: "Busy chords around the beat, as on a house piano"
            case .stabs: "Three steps apart, with two quick ones at the end"
            case .twoStep: "Around the beat, never on it, as in UK garage"
            case .dub: "A few short chords with room for an echo"
            case .trance: "A long chord cut into short and long pieces"
            case .rolling: "A long chord cut into pieces that roll over the beat"
            case .five: "Five chords spread evenly over four beats"
            case .seven: "Seven chords spread evenly over four beats"
            case .clave: "The son clave of Cuba: three, then two"
            case .claveBack: "The son clave the other way round: two, then three"
            case .rumba: "The rumba clave of Cuba: three, then two"
            case .rumbaBack: "The rumba clave the other way round: two, then three"
            case .bossa: "The clave of bossa nova, from Brazil"
            case .gahu: "The bell of gahu, a dance from Ghana"
            case .shiko: "The bell of shiko, from Nigeria"
            case .arpUp: "The notes of the chord one after the other, upwards"
            case .arpDown: "The notes of the chord one after the other, downwards"
            case .arpUpDown: "Up to the third note and back"
            case .arpDownUp: "Down from the third note and back"
            case .arpTurns: "One chord upwards, the next one downwards"
            case .arpZigzag: "Two notes up, one back"
            case .arpZigzagDown: "Two notes down, one back"
            case .arpOutsideIn: "The lowest, the highest, then the two between"
            case .arpInsideOut: "The two in the middle, then the lowest and the highest"
            case .arpBroken: "Low, high, middle, high, as the left hand on a piano"
            case .arpLow: "The lowest note comes back between the others"
            case .arpHigh: "The highest note comes back between the others"
            case .arpWide: "Every other note, so it reaches over an octave"
            case .arpRest: "Three notes upwards, then a rest"
            case .arpAfter: "A rest on the beat, which leaves room for a kick or a bass, then three notes upwards"
            case .arpMixed: "Another order for every chord, the same each time round"
            }
        }

        /// The steps that sound, over and over; `nil` = the chords themselves say it. At least one in every four, and
        /// never the last of four together with the next one, or two chords would run into each other.
        var steps: [Bool]? {
            let text: String? = switch self {
            case .beat: "x..."
            case .pulse: "x.x."
            case .half: "xx.."
            case .offbeat: "..x."
            case .longOffbeat: "..xx"
            case .after: ".x.."
            case .before: "...x"
            case .ducked: ".xxx"
            case .push: "x..x..x."
            case .dotted: "x..x..x..x..x..."
            case .gallop: "xxx.x.x."
            case .shortLong: "x.x.xxx."
            case .charleston: "x.....x."
            case .housePiano: "x..x.x..x..x.x.."
            case .stabs: "x..x..x..x..x.x."
            case .twoStep: "..x..x....x..x.."
            case .dub: "...x..x....x..x."
            case .trance: "x.xx.xx."
            case .rolling: "xx.x.xx."
            case .five: "x...x..x..x..x.."
            case .seven: "x..x.x.x..x.x.x."
            case .clave: "x..x..x...x.x..."
            case .claveBack: "..x.x...x..x..x."
            case .rumba: "x..x...x..x.x..."
            case .rumbaBack: "..x.x...x..x...x"
            case .bossa: "x..x..x...x..x.."
            case .gahu: "x..x..x...x...x."
            case .shiko: "x...x.x...x.x..."
            default: nil
            }
            return text?.map { $0 == "x" }
        }

        /// The notes of an arpeggio over the chord at `place`, counted from its lowest one; `nil` = a rest.
        func figure(at place: Int) -> [Int?] {
            switch self {
            case .arpDown: [3, 2, 1, 0]
            case .arpUpDown: [0, 1, 2, 1]
            case .arpDownUp: [2, 1, 0, 1]
            case .arpTurns: place % 2 == 0 ? [0, 1, 2, 3] : [3, 2, 1, 0]
            case .arpZigzag: [0, 2, 1, 3]
            case .arpZigzagDown: [3, 1, 2, 0]
            case .arpOutsideIn: [0, 3, 1, 2]
            case .arpInsideOut: [1, 2, 0, 3]
            case .arpBroken: [0, 2, 1, 2]
            case .arpLow: [0, 1, 0, 2]
            case .arpHigh: [0, 3, 1, 3]
            case .arpWide: [0, 2, 4, 2]
            case .arpRest: [0, 1, 2, nil]
            case .arpAfter: [nil, 0, 1, 2]
            case .arpMixed: [[0, 2, 3, 1], [2, 0, 3, 1], [1, 3, 0, 2], [3, 0, 2, 1]][place % 4]
            default: [0, 1, 2, 3]
            }
        }
    }
}
