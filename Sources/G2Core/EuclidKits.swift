// EuclidKits.swift
// Create ▸ Rhythm ▸ Kit: the ready sets of rhythms for several sequencers at once.
// → [[Docs/ui/sequence-editor-redesign]] "Kit"

import Foundation

public extension EuclidKit {
    enum Group: String, CaseIterable, Sendable {
        case club = "Club", broken = "Broken beats", world = "World", odd = "Odd and drifting"

        public var kits: [EuclidKit] {
            EuclidKit.all.filter { $0.group == self }
        }
    }

    private static let fourFloor = Part("kick", 4), clap = Part("clap", 2, rotation: 4), snare = Part("snare", 2, rotation: 4)
    private static let hat = Part("hat", 8), offbeatHat = Part("offbeat hat", 4, rotation: 2)

    static let all: [EuclidKit] = club + broken + world + odd

    private static let club: [EuclidKit] = [
        EuclidKit(name: "House", parts: [fourFloor, clap, offbeatHat, Part("shaker", 11)], group: .club),
        EuclidKit(name: "Deep house", parts: [fourFloor, clap, offbeatHat, Part("rim", at: [3, 6, 11, 14])], group: .club),
        EuclidKit(name: "Disco", parts: [fourFloor, snare, offbeatHat, Part("16th hat", 16)], group: .club),
        EuclidKit(name: "Techno", parts: [fourFloor, clap, Part("16th hat", 8, rotation: 1), Part("perc", 5)], group: .club),
        EuclidKit(name: "Minimal techno", parts: [fourFloor, Part("clap", 1, rotation: 12), offbeatHat, Part("click", at: [3, 9, 14])], group: .club),
        EuclidKit(name: "Dub techno", parts: [fourFloor, Part("chord", at: [3, 6, 11]), offbeatHat, Part("rim", at: [7, 15])], group: .club),
        EuclidKit(name: "Hypnotic techno", parts: [fourFloor, Part("low perc", at: [3, 6, 9, 12, 15]), offbeatHat, Part("high perc", 7, rotation: 2)],
                  group: .club),
        EuclidKit(name: "Trance", parts: [fourFloor, Part("bass", at: [2, 3, 6, 7, 10, 11, 14, 15]), offbeatHat, clap], group: .club),
        EuclidKit(name: "Psytrance", parts: [fourFloor, Part("bass", at: [1, 2, 3, 5, 6, 7, 9, 10, 11, 13, 14, 15]), offbeatHat, clap], group: .club),
        EuclidKit(name: "EBM", parts: [fourFloor, snare, Part("16th bass", 16), Part("metal", at: [2, 3, 10, 11])], group: .club),
    ]

    private static let broken: [EuclidKit] = [
        EuclidKit(name: "Breakbeat", parts: [Part("kick", 3), snare, hat, Part("perc", 5, rotation: 2)], group: .broken),
        EuclidKit(name: "Electro", parts: [Part("kick", at: [0, 6, 10]), snare, hat, Part("cowbell", at: [3, 7, 11, 14])], group: .broken),
        EuclidKit(name: "Drum & bass", parts: [Part("kick", at: [0, 10]), snare, hat, Part("ghost snare", at: [7, 9, 15])], group: .broken),
        EuclidKit(name: "Jungle", parts: [Part("kick", at: [0, 2, 10, 11]), Part("snare", at: [4, 7, 9, 12, 15]), hat, Part("ride", 4)], group: .broken),
        EuclidKit(name: "UK garage", parts: [Part("kick", at: [0, 10]), snare, offbeatHat, Part("shuffled hat", at: [3, 7, 9, 15])], group: .broken),
        EuclidKit(name: "Dubstep", parts: [Part("kick", at: [0, 6]), Part("snare", 1, rotation: 8), Part("hat", 6), Part("perc", at: [3, 11, 14])],
                  group: .broken),
        EuclidKit(name: "Trap", parts: [Part("kick", at: [0, 7, 10]), Part("snare", 1, rotation: 8), hat, Part("open hat", 1, rotation: 14)],
                  group: .broken),
        EuclidKit(name: "Hip-hop", parts: [Part("kick", at: [0, 7, 10]), snare, hat, Part("open hat", 1, rotation: 14)], group: .broken),
        EuclidKit(name: "Footwork", parts: [Part("kick", 6), Part("clap", 1, rotation: 12), offbeatHat, Part("tom", at: [2, 5, 7, 10, 13, 15])],
                  group: .broken),
        EuclidKit(name: "Half-time", parts: [Part("kick", 2), Part("snare", 1, rotation: 8), hat, Part("perc", 3, rotation: 3)], group: .broken),
        EuclidKit(name: "Rock", parts: [Part("kick", at: [0, 8, 10]), snare, hat, Part("open hat", 1, rotation: 14)], group: .broken),
    ]

    private static let world: [EuclidKit] = [
        EuclidKit(name: "Reggaeton style", parts: [fourFloor, Part("snare", 3, 8), hat, Part("perc", 5, rotation: 1)], group: .world),
        EuclidKit(name: "Salsa", parts: [Part("clave", at: [0, 3, 6, 10, 12]), Part("bass", at: [6, 12]), Part("bell", 4), Part("shaker", 16)], group: .world),
        EuclidKit(name: "Bossa nova", parts: [Part("kick", at: [0, 6, 8, 14]), Part("rim", at: [0, 3, 6, 10, 13]), hat, Part("shaker", 16)], group: .world),
        EuclidKit(name: "Samba", parts: [
            Part("kick", at: [0, 3, 4, 7, 8, 11, 12, 15]), Part("low drum", 2, rotation: 4), Part("tambourine", at: [0, 2, 5, 7, 9, 12, 14]), Part("shaker", 16),
        ], group: .world),
        EuclidKit(name: "Afro-Cuban (polymeter)", parts: [Part("tresillo", 3, 8), Part("clave", 5), Part("bell", 7, 12), Part("shaker", 9)], group: .world),
        EuclidKit(name: "West African 12/8", parts: [
            Part("bell", at: [0, 2, 4, 5, 7, 9, 11], 12), Part("low drum", 2, 12), Part("shaker", 4, 12), Part("high drum", at: [2, 3, 8, 9], 12),
        ], group: .world),
        EuclidKit(name: "Balkan 7/8", parts: [Part("kick", 1, 14), Part("clap", at: [6, 10], 14), Part("hat", 7, 14), Part("perc", at: [3, 9, 13], 14)],
                  group: .world),
    ]

    private static let odd: [EuclidKit] = [
        EuclidKit(name: "Waltz", parts: [Part("kick", 1, 12), Part("snare", at: [4, 8], 12), Part("hat", 6, 12), Part("perc", at: [3, 10], 12)], group: .odd),
        EuclidKit(name: "Five beats", parts: [Part("kick", at: [0, 6], 10), Part("clap", at: [4, 8], 10), Part("hat", 5, 10), Part("perc", 3, 10, rotation: 1)],
                  group: .odd),
        EuclidKit(name: "Three against four", parts: [Part("four", 4, 12), Part("three", 3, 12), Part("six", 6, 12), Part("two", 2, 12, rotation: 3)], group: .odd),
        EuclidKit(name: "Polymeter 3 · 4 · 5 · 7", parts: [Part("part 1", 1, 3), Part("part 2", 1, 4), Part("part 3", 2, 5), Part("part 4", 3, 7)], group: .odd),
        EuclidKit(name: "Polymeter 5 · 7 · 9 · 11", parts: [Part("part 1", 3, 5), Part("part 2", 3, 7), Part("part 3", 4, 9), Part("part 4", 5, 11)], group: .odd),
        EuclidKit(name: "Slow drift", parts: [Part("part 1", 1, 16), Part("part 2", 1, 15), Part("part 3", 2, 13), Part("part 4", 1, 11)], group: .odd),
    ]
}
