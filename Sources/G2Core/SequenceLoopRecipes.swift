// SequenceLoopRecipes.swift
// The recipes behind Make a loop: a style lays the drums, the bass figure, the tempo and the density of the melody
// over a mood, which gives the scale, the chords and the leaps.
//
// Where they come from: general tutorials on drum patterns and bass lines per genre, and music theory for the moods;
// what has no source is said in the document.
// → [[Docs/ui/sequence-editor-redesign]] "Make a loop"

import Foundation

/// A genre of electronic music, as far as a sequencer can tell: drums, bass, tempo.
public enum SequenceLoopStyle: String, CaseIterable, Identifiable, Sendable {
    case techno = "Techno", house = "House", acid = "Acid", electro = "Electro", trance = "Trance"
    case dubTechno = "Dub techno", drumAndBass = "Drum & bass", synthwave = "Synthwave", loFi = "Lo-fi", ambient = "Ambient"

    public var id: String {
        rawValue
    }
}

/// What a part of a loop is made from.
struct SequenceLoopRecipe {
    /// Steps of 16 that play; one of the sets is chosen.
    var kick: [[Int]]
    var snare: [[Int]]
    var hat: [[Int]]
    /// Eight steps: r = the root of the chord, o = its octave, f = its fifth, . = a rest.
    var bass: [String]
    /// How often (0…1) the bass walks to the next chord on the last step before it.
    var lead: Double
    /// Notes of the melody in eight steps.
    var notes: Int
    /// 0…1: how readily the melody plays between the beats.
    var syncopation: Double
    var tempo: Int
    /// Percent, 50 = straight.
    var swing = 50
}

extension SequenceLoopRecipe {
    private static let four = [0, 4, 8, 12], clap = [4, 12], offbeats = [2, 6, 10, 14]
    private static let eighths = Array(stride(from: 0, to: 16, by: 2)), sixteenths = Array(0 ..< 16)

    init(style: SequenceLoopStyle) {
        switch style {
        case .techno:
            self.init(kick: [Self.four], snare: [[], [12], Self.clap, [7, 15], [3, 11]],
                      hat: [Self.offbeats, Self.eighths, Self.sixteenths, [2, 6, 7, 10, 14, 15]],
                      bass: ["rrrrrrrr", ".rrr.rrr", "rrrrrrro", "..rr..rr", "rrrfrrrr"],
                      lead: 0.1, notes: 3, syncopation: 0.35, tempo: 132)
        case .house:
            self.init(kick: [Self.four], snare: [Self.clap, [4, 12, 15], [4, 7, 12]],
                      hat: [Self.offbeats, Self.eighths, [0, 2, 4, 6, 7, 8, 10, 12, 14], [2, 6, 7, 10, 14, 15]],
                      bass: ["r..r..r.", "..r..r.r", "r.rr..o.", "..rr..rf"],
                      lead: 0.4, notes: 4, syncopation: 0.6, tempo: 124, swing: 54)
        case .acid:
            self.init(kick: [Self.four], snare: [Self.clap, [12], []], hat: [Self.offbeats, Self.eighths, Self.sixteenths],
                      bass: ["rror.rfo", "r.rro.rr", "rrorrfro", "ro.rr.or"],
                      lead: 0.3, notes: 2, syncopation: 0.5, tempo: 128)
        case .electro:
            self.init(kick: [[0, 6, 10, 13], [0, 3, 6, 10], [0, 6], [0, 6, 10]], snare: [Self.clap],
                      hat: [Self.eighths, Self.sixteenths, [0, 2, 3, 4, 6, 8, 10, 11, 12, 14], [0, 2, 3, 6, 7, 8, 10, 12, 14, 15]],
                      bass: ["r..r..o.", "r.rr..r.", "r..rr.o."],
                      lead: 0.3, notes: 4, syncopation: 0.45, tempo: 126)
        case .trance:
            self.init(kick: [Self.four], snare: [Self.clap, []],
                      hat: [Self.offbeats, Self.eighths, Self.sixteenths, [2, 3, 6, 7, 10, 11, 14, 15]],
                      bass: [".rrr.rrr", "..r...r.", "..rr..rr", ".rro.rro"],
                      lead: 0.1, notes: 6, syncopation: 0.35, tempo: 138)
        case .dubTechno:
            self.init(kick: [Self.four], snare: [[], [12], Self.clap], hat: [Self.offbeats, [2, 6, 10, 13, 14], [6, 14]],
                      bass: ["r.....r.", "r..r....", "..r....."],
                      lead: 0, notes: 2, syncopation: 0.85, tempo: 126)
        case .drumAndBass:
            self.init(kick: [[0, 10], [0, 2, 10], [0, 10, 14]], snare: [Self.clap],
                      hat: [Self.eighths, [0, 2, 4, 6, 7, 8, 9, 10, 12, 14], Self.offbeats],
                      bass: ["r.......", "r.....r.", "r...r..."],
                      lead: 0.4, notes: 3, syncopation: 0.35, tempo: 174)
        case .synthwave:
            self.init(kick: [[0, 8], Self.four, [0, 8, 10]], snare: [Self.clap], hat: [Self.eighths, Self.offbeats, Self.sixteenths],
                      bass: ["r.r.r.r.", "rrrrrrrr", "..r.r.r.", "r.o.r.o."],
                      lead: 0.2, notes: 4, syncopation: 0.15, tempo: 100)
        case .loFi:
            self.init(kick: [[0, 3, 10], [0, 10], [0, 6, 10], [0, 8]], snare: [Self.clap],
                      hat: [Self.eighths, Self.four, [0, 2, 4, 6, 8, 10, 11, 12, 14]],
                      bass: ["r..r....", "r.....f.", "r....r.."],
                      lead: 0.4, notes: 3, syncopation: 0.4, tempo: 82, swing: 60)
        case .ambient:
            self.init(kick: [[], [0]], snare: [[]], hat: [[], [6], [6, 14]], bass: ["r.......", "r...f..."],
                      lead: 0, notes: 2, syncopation: 0.2, tempo: 74)
        }
    }

    /// Without a style the mood gives the rhythm too.
    init(mood: SequenceHarmony.Mood) {
        /// `hits` spread evenly over 16 steps, from three places.
        func hats(_ hits: Int) -> [[Int]] {
            (0 ..< 3).map { rotation in
                let pattern = EuclideanRhythm.pattern(hits: hits, steps: 16, rotation: rotation)
                return pattern.indices.filter { pattern[$0] }
            }
        }
        switch mood {
        case .dark:
            self.init(kick: [Self.four, Self.four + [14], [0, 3, 8, 11]], snare: [Self.clap], hat: hats(8),
                      bass: ["r..r..r.", "r.r..r.o", "..r...r.", "r..rr..f"], lead: 0.4, notes: 4, syncopation: 0.3, tempo: 122)
        case .hypnotic:
            self.init(kick: [Self.four], snare: [[12], Self.clap, [7, 15]], hat: hats(10),
                      bass: ["r.rr.rr.", "..r...r.", ".rr.rr.o", "r.o.r.o."], lead: 0.15, notes: 3, syncopation: 0.65, tempo: 128)
        case .tense:
            self.init(kick: [Self.four, [0, 3, 6, 10, 12], [0, 6, 8, 14]], snare: [Self.clap, [4, 11, 12]], hat: hats(12),
                      bass: ["rrrrrrrr", "r.rrr.rr", "r..r.rr.", "rrorrror"], lead: 0.6, notes: 5, syncopation: 0.5, tempo: 134)
        case .alien:
            self.init(kick: [[0, 5, 10], [0, 6, 9], [0, 3, 10, 13]], snare: [[8], [4, 13], [7]], hat: hats(7),
                      bass: ["r..o..r.", "r....f.o", ".r..r..f"], lead: 0.3, notes: 4, syncopation: 0.6, tempo: 112)
        case .calm:
            self.init(kick: [[0, 8], [0, 7, 8], [0, 10]], snare: [Self.clap, [12]], hat: hats(4),
                      bass: ["r.......", "r...f...", "r.....f."], lead: 0.25, notes: 3, syncopation: 0.12, tempo: 92)
        }
    }
}

/// The tempo and the swing a loop was made for.
public struct SequenceLoopTempo: Equatable, Sendable {
    public let bpm: Int
    /// Percent, 50 = straight.
    public let swing: Int

    public init(style: SequenceLoopStyle?, mood: SequenceHarmony.Mood) {
        let recipe = style.map(SequenceLoopRecipe.init(style:)) ?? SequenceLoopRecipe(mood: mood)
        bpm = recipe.tempo
        swing = recipe.swing
    }
}

public extension SequenceHarmony.Mood {
    /// The scale a loop in this mood is written in.
    var loopScale: MusicalScale {
        switch self {
        case .dark: .naturalMinor
        case .hypnotic: .dorian
        case .tense: .phrygian
        case .alien: .hungarianMinor
        case .calm: .major
        }
    }
}

extension SequenceHarmony.Mood {
    /// Four chords each, as degrees from 1.
    var loopProgressions: [[Int]] {
        switch self {
        case .dark: [[1, 6, 3, 7], [1, 6, 4, 5], [1, 1, 6, 7], [1, 7, 6, 7], [1, 4, 6, 5]]
        case .hypnotic: [[1, 1, 1, 1], [1, 1, 7, 7], [1, 4, 1, 4], [1, 1, 4, 1]]
        case .tense: [[1, 2, 1, 7], [1, 2, 3, 2], [1, 1, 2, 2], [1, 6, 2, 1]]
        case .alien: [[1, 2, 1, 6], [1, 6, 7, 1], [1, 1, 2, 1], [1, 3, 2, 1]]
        case .calm: [[1, 5, 6, 4], [1, 6, 4, 5], [4, 1, 5, 6], [1, 3, 4, 1], [6, 4, 1, 5]]
        }
    }

    /// How often (0…1) the melody leaps instead of going to a neighbour.
    var loopLeaps: Double {
        switch self {
        case .dark: 0.15
        case .hypnotic: 0.08
        case .tense: 0.2
        case .alien: 0.42
        case .calm: 0.18
        }
    }
}
