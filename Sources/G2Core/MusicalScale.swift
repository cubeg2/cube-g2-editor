// MusicalScale.swift
// The scales of the Sequence Editor: 94 in nine groups, intervals in semitones from the root. All of them
// live in the twelve semitones, because a KeyQuant module has twelve switches.
// The names of the cases are saved in the settings and used by the plug-in — add new ones, do not rename.
// → [[Docs/ui/sequence-editor-redesign]] "Lista skal"

import Foundation

public enum MusicalScale: String, CaseIterable, Identifiable, Sendable {
    /// Church modes
    case major, dorian, phrygian, lydian, mixolydian, naturalMinor, locrian
    // Minor and major colours
    case harmonicMinor, melodicMinor, harmonicMajor, hungarianMinor, hungarianMajor, neapolitanMinor
    case neapolitanMajor, ukrainianDorian, dorianFlat2, mixolydianFlat6, lydianAugmented, lydianDiminished
    case lydianMinor, locrianNatural6, halfDiminished, ultralocrian, ionianSharp5, lydianSharp2, dorianFlat5
    case phrygianFlat4, mixolydianFlat2, aeolianSharp4
    // Pentatonic and blues
    case majorPentatonic, minorPentatonic, blues, majorBlues, egyptian, ritusen, minorSixPentatonic
    case flatSixPentatonic, mixolydianPentatonic, lydianDominantPentatonic, locrianPentatonic, compositeBlues
    // Japan and Asia
    case hirajoshi, inSen, iwato, kumoi, kumoijoshi, ryukyu, pelog, chinese, malkosRaga, vietnamese, piongio
    case ichikosucho
    // Middle East, Balkans, India
    case phrygianDominant, doubleHarmonic, persian, oriental, arabian, todiRaga, doubleHarmonicLydian, flamenco
    case purviRaga, kafiRaga, spanishEightNote
    // Jazz
    case lydianDominant, altered, bebopDominant, bebopMajor, bebopDorian, minorHexatonic, bebopMinorNatural
    case minorSixDiminished
    // Symmetric and modern
    case wholeTone, halfWholeDiminished, wholeHalfDiminished, augmented, sixToneSymmetric, prometheus
    case prometheusNeapolitan, scriabin, enigmatic, leadingWholeTone, messiaenMode3, messiaenMode4
    case messiaenMode5, messiaenMode6, messiaenMode7
    // Few notes
    case rootAndFifth, minorTriad, majorTriad, sus4, minor7Chord, dominant7Chord
    // All notes
    case chromatic

    /// The groups of the scale list, in the order they are shown.
    public enum Group: String, CaseIterable, Identifiable, Sendable {
        case churchModes = "Church modes"
        case minorAndMajorColours = "Minor and major colours"
        case pentatonicAndBlues = "Pentatonic and blues"
        case japanAndAsia = "Japan and Asia"
        case middleEastBalkansIndia = "Middle East, Balkans, India"
        case jazz = "Jazz"
        case symmetricAndModern = "Symmetric and modern"
        case fewNotes = "Few notes"
        case allNotes = "All notes"

        public var id: String {
            rawValue
        }

        public var scales: [MusicalScale] {
            MusicalScale.allCases.filter { $0.group == self }
        }
    }

    public var id: String {
        rawValue
    }

    /// Name shown in the UI — English.
    public var title: String {
        definition.title
    }

    public var group: Group {
        definition.group
    }

    public var intervals: [Int] {
        definition.intervals
    }

    private var definition: (group: Group, title: String, intervals: [Int]) {
        switch self {
        case .major: (.churchModes, "Major (Ionian)", [0, 2, 4, 5, 7, 9, 11])
        case .dorian: (.churchModes, "Dorian", [0, 2, 3, 5, 7, 9, 10])
        case .phrygian: (.churchModes, "Phrygian", [0, 1, 3, 5, 7, 8, 10])
        case .lydian: (.churchModes, "Lydian", [0, 2, 4, 6, 7, 9, 11])
        case .mixolydian: (.churchModes, "Mixolydian", [0, 2, 4, 5, 7, 9, 10])
        case .naturalMinor: (.churchModes, "Natural minor (Aeolian)", [0, 2, 3, 5, 7, 8, 10])
        case .locrian: (.churchModes, "Locrian", [0, 1, 3, 5, 6, 8, 10])
        case .harmonicMinor: (.minorAndMajorColours, "Harmonic minor", [0, 2, 3, 5, 7, 8, 11])
        case .melodicMinor: (.minorAndMajorColours, "Melodic minor", [0, 2, 3, 5, 7, 9, 11])
        case .harmonicMajor: (.minorAndMajorColours, "Harmonic major", [0, 2, 4, 5, 7, 8, 11])
        case .hungarianMinor: (.minorAndMajorColours, "Hungarian minor", [0, 2, 3, 6, 7, 8, 11])
        case .hungarianMajor: (.minorAndMajorColours, "Hungarian major", [0, 3, 4, 6, 7, 9, 10])
        case .neapolitanMinor: (.minorAndMajorColours, "Neapolitan minor", [0, 1, 3, 5, 7, 8, 11])
        case .neapolitanMajor: (.minorAndMajorColours, "Neapolitan major", [0, 1, 3, 5, 7, 9, 11])
        case .ukrainianDorian: (.minorAndMajorColours, "Ukrainian Dorian", [0, 2, 3, 6, 7, 9, 10])
        case .dorianFlat2: (.minorAndMajorColours, "Dorian ♭2", [0, 1, 3, 5, 7, 9, 10])
        case .mixolydianFlat6: (.minorAndMajorColours, "Mixolydian ♭6", [0, 2, 4, 5, 7, 8, 10])
        case .lydianAugmented: (.minorAndMajorColours, "Lydian augmented", [0, 2, 4, 6, 8, 9, 11])
        case .lydianDiminished: (.minorAndMajorColours, "Lydian diminished", [0, 2, 3, 6, 7, 9, 11])
        case .lydianMinor: (.minorAndMajorColours, "Lydian minor", [0, 2, 4, 6, 7, 8, 10])
        case .locrianNatural6: (.minorAndMajorColours, "Locrian ♮6", [0, 1, 3, 5, 6, 9, 10])
        case .halfDiminished: (.minorAndMajorColours, "Half-diminished", [0, 2, 3, 5, 6, 8, 10])
        case .ultralocrian: (.minorAndMajorColours, "Ultralocrian", [0, 1, 3, 4, 6, 8, 9])
        case .ionianSharp5: (.minorAndMajorColours, "Ionian ♯5", [0, 2, 4, 5, 8, 9, 11])
        case .lydianSharp2: (.minorAndMajorColours, "Lydian ♯2", [0, 3, 4, 6, 7, 9, 11])
        case .dorianFlat5: (.minorAndMajorColours, "Dorian ♭5", [0, 2, 3, 5, 6, 9, 10])
        case .phrygianFlat4: (.minorAndMajorColours, "Phrygian ♭4", [0, 1, 3, 4, 7, 8, 10])
        case .mixolydianFlat2: (.minorAndMajorColours, "Mixolydian ♭2", [0, 1, 4, 5, 7, 9, 10])
        case .aeolianSharp4: (.minorAndMajorColours, "Aeolian ♯4", [0, 2, 3, 6, 7, 8, 10])
        case .majorPentatonic: (.pentatonicAndBlues, "Major pentatonic", [0, 2, 4, 7, 9])
        case .minorPentatonic: (.pentatonicAndBlues, "Minor pentatonic", [0, 3, 5, 7, 10])
        case .blues: (.pentatonicAndBlues, "Blues", [0, 3, 5, 6, 7, 10])
        case .majorBlues: (.pentatonicAndBlues, "Major blues", [0, 2, 3, 4, 7, 9])
        case .egyptian: (.pentatonicAndBlues, "Egyptian (suspended)", [0, 2, 5, 7, 10])
        case .ritusen: (.pentatonicAndBlues, "Ritusen", [0, 2, 5, 7, 9])
        case .minorSixPentatonic: (.pentatonicAndBlues, "Minor six pentatonic", [0, 3, 5, 7, 9])
        case .flatSixPentatonic: (.pentatonicAndBlues, "Flat six pentatonic", [0, 2, 4, 7, 8])
        case .mixolydianPentatonic: (.pentatonicAndBlues, "Mixolydian pentatonic", [0, 4, 5, 7, 10])
        case .lydianDominantPentatonic: (.pentatonicAndBlues, "Lydian dominant pentatonic", [0, 4, 6, 7, 10])
        case .locrianPentatonic: (.pentatonicAndBlues, "Locrian pentatonic", [0, 3, 5, 6, 10])
        case .compositeBlues: (.pentatonicAndBlues, "Composite blues", [0, 2, 3, 4, 5, 6, 7, 9, 10])
        case .hirajoshi: (.japanAndAsia, "Hirajoshi", [0, 2, 3, 7, 8])
        case .inSen: (.japanAndAsia, "In-sen", [0, 1, 5, 7, 10])
        case .iwato: (.japanAndAsia, "Iwato", [0, 1, 5, 6, 10])
        case .kumoi: (.japanAndAsia, "Kumoi", [0, 2, 3, 7, 9])
        case .kumoijoshi: (.japanAndAsia, "Kumoijoshi (In)", [0, 1, 5, 7, 8])
        case .ryukyu: (.japanAndAsia, "Ryukyu", [0, 4, 5, 7, 11])
        case .pelog: (.japanAndAsia, "Pelog (12-tone)", [0, 1, 3, 7, 8])
        case .chinese: (.japanAndAsia, "Chinese", [0, 4, 6, 7, 11])
        case .malkosRaga: (.japanAndAsia, "Malkos raga", [0, 3, 5, 8, 10])
        case .vietnamese: (.japanAndAsia, "Vietnamese", [0, 3, 5, 7, 8])
        case .piongio: (.japanAndAsia, "Piongio", [0, 2, 5, 7, 9, 10])
        case .ichikosucho: (.japanAndAsia, "Ichikosucho", [0, 2, 4, 5, 6, 7, 9, 11])
        case .phrygianDominant: (.middleEastBalkansIndia, "Phrygian dominant (Hijaz)", [0, 1, 4, 5, 7, 8, 10])
        case .doubleHarmonic: (.middleEastBalkansIndia, "Double harmonic", [0, 1, 4, 5, 7, 8, 11])
        case .persian: (.middleEastBalkansIndia, "Persian", [0, 1, 4, 5, 6, 8, 11])
        case .oriental: (.middleEastBalkansIndia, "Oriental", [0, 1, 4, 5, 6, 9, 10])
        case .arabian: (.middleEastBalkansIndia, "Arabian (Major Locrian)", [0, 2, 4, 5, 6, 8, 10])
        case .todiRaga: (.middleEastBalkansIndia, "Todi raga", [0, 1, 3, 6, 7, 8, 11])
        case .doubleHarmonicLydian: (.middleEastBalkansIndia, "Double harmonic Lydian", [0, 1, 4, 6, 7, 8, 11])
        case .flamenco: (.middleEastBalkansIndia, "Flamenco", [0, 1, 3, 4, 6, 7, 10])
        case .purviRaga: (.middleEastBalkansIndia, "Purvi raga", [0, 1, 4, 5, 6, 7, 8, 11])
        case .kafiRaga: (.middleEastBalkansIndia, "Kafi raga", [0, 3, 4, 5, 7, 9, 10, 11])
        case .spanishEightNote: (.middleEastBalkansIndia, "Spanish eight-note", [0, 1, 3, 4, 5, 7, 8, 10])
        case .lydianDominant: (.jazz, "Lydian dominant", [0, 2, 4, 6, 7, 9, 10])
        case .altered: (.jazz, "Altered", [0, 1, 3, 4, 6, 8, 10])
        case .bebopDominant: (.jazz, "Bebop dominant", [0, 2, 4, 5, 7, 9, 10, 11])
        case .bebopMajor: (.jazz, "Bebop major", [0, 2, 4, 5, 7, 8, 9, 11])
        case .bebopDorian: (.jazz, "Bebop Dorian", [0, 2, 3, 4, 5, 7, 9, 10])
        case .minorHexatonic: (.jazz, "Minor hexatonic", [0, 2, 3, 5, 7, 11])
        case .bebopMinorNatural: (.jazz, "Bebop minor (natural)", [0, 2, 3, 5, 7, 8, 10, 11])
        case .minorSixDiminished: (.jazz, "Minor six diminished", [0, 2, 3, 5, 7, 8, 9, 11])
        case .wholeTone: (.symmetricAndModern, "Whole tone", [0, 2, 4, 6, 8, 10])
        case .halfWholeDiminished: (.symmetricAndModern, "Diminished (half-whole)", [0, 1, 3, 4, 6, 7, 9, 10])
        case .wholeHalfDiminished: (.symmetricAndModern, "Diminished (whole-half)", [0, 2, 3, 5, 6, 8, 9, 11])
        case .augmented: (.symmetricAndModern, "Augmented", [0, 3, 4, 7, 8, 11])
        case .sixToneSymmetric: (.symmetricAndModern, "Six-tone symmetric", [0, 1, 4, 5, 8, 9])
        case .prometheus: (.symmetricAndModern, "Prometheus", [0, 2, 4, 6, 9, 10])
        case .prometheusNeapolitan: (.symmetricAndModern, "Prometheus Neapolitan", [0, 1, 4, 6, 9, 10])
        case .scriabin: (.symmetricAndModern, "Scriabin", [0, 1, 4, 7, 9])
        case .enigmatic: (.symmetricAndModern, "Enigmatic", [0, 1, 4, 6, 8, 10, 11])
        case .leadingWholeTone: (.symmetricAndModern, "Leading whole tone", [0, 2, 4, 6, 8, 10, 11])
        case .messiaenMode3: (.symmetricAndModern, "Messiaen mode 3", [0, 2, 3, 4, 6, 7, 8, 10, 11])
        case .messiaenMode4: (.symmetricAndModern, "Messiaen mode 4", [0, 1, 2, 5, 6, 7, 8, 11])
        case .messiaenMode5: (.symmetricAndModern, "Messiaen mode 5", [0, 1, 5, 6, 7, 11])
        case .messiaenMode6: (.symmetricAndModern, "Messiaen mode 6", [0, 2, 4, 5, 6, 8, 10, 11])
        case .messiaenMode7: (.symmetricAndModern, "Messiaen mode 7", [0, 1, 2, 3, 5, 6, 7, 8, 9, 11])
        case .rootAndFifth: (.fewNotes, "Root and fifth", [0, 7])
        case .minorTriad: (.fewNotes, "Minor triad", [0, 3, 7])
        case .majorTriad: (.fewNotes, "Major triad", [0, 4, 7])
        case .sus4: (.fewNotes, "Sus4", [0, 5, 7])
        case .minor7Chord: (.fewNotes, "Minor 7 chord", [0, 3, 7, 10])
        case .dominant7Chord: (.fewNotes, "Dominant 7 chord", [0, 4, 7, 10])
        case .chromatic: (.allNotes, "Chromatic", [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11])
        }
    }

    /// Is MIDI note `note` in this scale built on `root` (0 = C … 11 = B)?
    public func contains(_ note: Int, root: Int) -> Bool {
        intervals.contains(((note - root) % 12 + 12) % 12)
    }

    /// Nearest note of the scale; on a tie the lower one wins, so snapping is stable.
    public func snapped(_ note: Int, root: Int) -> Int {
        for distance in 0 ... 12 {
            for candidate in [note - distance, note + distance]
                where (0 ... 127).contains(candidate) && contains(candidate, root: root)
            {
                return candidate
            }
        }
        return note
    }

    /// All scale notes inside `range`, ascending.
    public func notes(in range: ClosedRange<Int>, root: Int) -> [Int] {
        range.filter { contains($0, root: root) }
    }
}
