// WorldRhythm.swift
// Rhythms known by name, grouped by where they come from. "x" plays, "." rests; the length is the rhythm's own, 16 steps
// at most (one sequencer module). Every one is written down in a source, named beside its group; those of the drums are
// single lines (a bell, claps, the low strokes), not whole arrangements.
// → [[Docs/ui/sequence-editor-redesign]] "Rytmy świata"

import Foundation

public struct WorldRhythm: Identifiable, Sendable {
    public enum Region: String, CaseIterable, Identifiable, Sendable {
        case basic = "Basic grooves", cuba = "Cuba and the Caribbean", brazil = "Brazil", westAfrica = "West Africa",
             centralAfrica = "Central and southern Africa", northAfrica = "Arab world and Sahara", turkey = "Turkey and Persia",
             balkans = "Balkans", spain = "Spain (flamenco)", india = "India", northEurope = "Ireland and Scandinavia", poland = "Poland", dance = "Jamaica and club",
             pieces = "Famous pieces"

        public var id: String {
            rawValue
        }
    }

    public let name: String
    public let region: Region
    public let steps: [Bool]
    /// What it is, in a few words — English.
    public let detail: String

    public var id: String {
        region.rawValue + name
    }

    public var hits: Int {
        steps.filter { $0 }.count
    }

    private init(_ name: String, _ region: Region, _ steps: String, _ detail: String) {
        self.name = name
        self.region = region
        self.steps = steps.map { $0 == "x" }
        self.detail = detail
    }

    public static func rhythms(of region: Region) -> [WorldRhythm] {
        all.filter { $0.region == region }
    }

    /// In the order of the menu.
    public static let all: [WorldRhythm] = [
        .init("Four on the floor", .basic, "x...x...x...x...", "every beat"),
        .init("Backbeat", .basic, "....x.......x...", "beats two and four"),
        .init("Offbeat hat", .basic, "..x...x...x...x.", "between the beats"),
        .init("Straight eighths", .basic, "x.x.x.x.x.x.x.x.", "two to a beat"),

        // Wikipedia: Clave, Bell pattern; Toussaint 2002 (clave), 2003 (ternary bells), 2005 (Euclidean).
        .init("Son clave 3–2", .cuba, "x..x..x...x.x...", "the best known clave"),
        .init("Son clave 2–3", .cuba, "..x.x...x..x..x.", "the same, second half first"),
        .init("Rumba clave", .cuba, "x..x...x..x.x...", "the third stroke comes late"),
        .init("Son clave in 12", .cuba, "x.x.x..x.x..", "the clave in 12/8"),
        .init("Rumba clave in 12", .cuba, "x.x..x.x.x..", "the rumba clave in 12/8"),
        .init("Tresillo", .cuba, "x..x..x.", "3 + 3 + 2"),
        .init("Cinquillo", .cuba, "x.xx.xx.", "the tresillo with two more strokes"),
        .init("Bembé", .cuba, "x.x.xx.x.x.x", "the bell of the feast, 12/8"),
        .init("Bembé, second", .cuba, "xx.x.xx.x.x.", "another bell, 12/8"),
        .init("Tonada", .cuba, "x.xx.xx.x.x.", "bell, 12/8"),
        .init("Swing tumbao", .cuba, "x.x", "conga in 6/8, also the cueca"),
        .init("Tambú", .cuba, "x.x.x.xx.x.x", "Curaçao, 12/8"),
        .init("Cumbia, calypso", .cuba, "x.xx", "Colombia and Trinidad"),

        // Toussaint 2002, 2005; Wikipedia: Clave, "Other Brazilian examples".
        .init("Bossa nova", .brazil, "x..x..x...x..x..", "the clave of bossa nova"),
        .init("Bossa nova, turned", .brazil, "x..x..x..x...x..", "another starting place"),
        .init("Samba, partido alto", .brazil, "x.x..x.x.x..x.x.", "seven strokes"),
        .init("Samba bell", .brazil, ".x.x.xx.x.x.x.x.", "starts between the beats"),
        .init("Samba bell, ijexá", .brazil, "xx.x.xx.x.x.x.x.", "starts on the beat"),
        .init("Samba cowbell", .brazil, "x.x.xx.x.x.x.xx.", "nine strokes, also in West Africa"),
        .init("Third surdo", .brazil, "x...x.x.x...xx.x", "the drum that answers"),
        .init("Maracatu", .brazil, "xx.xx.x.x.x.xx.x", "bell"),
        .init("Maracatu, turned", .brazil, "x.x.x.x.xx.xx.x.", "the 2–3 form"),

        // Toussaint 2002, 2003, 2005; Wikipedia: Bell pattern.
        .init("Shiko", .westAfrica, "x...x.x...x.x...", "bell"),
        .init("Gahu", .westAfrica, "x..x..x...x...x.", "Ewe bell, Ghana"),
        .init("Standard bell in 16", .westAfrica, "x..x..xx..x.x..x", "Yoruba, Benin"),
        .init("Standard bell in 12", .westAfrica, "x.x.xx.x.x.x", "the most widespread bell, 12/8"),
        .init("Yoruba", .westAfrica, "x.x.xx.x.xx.", "bell, 12/8"),
        .init("Ashanti, Mpre", .westAfrica, "x.xx.x.xx.x.", "bell, Ghana, 12/8"),
        .init("Asaadua", .westAfrica, "x.x.x.xx.xx.", "bell, 12/8"),
        .init("Soli", .westAfrica, "x.x.x.x.xx.x", "bell, 12/8"),
        .init("Sorsonet", .westAfrica, "xxx.x.x.x.x.", "bell, 12/8"),
        .init("Clapping, Ghana", .westAfrica, "x.x.x.x..x.x.x..", "seven claps"),

        // Toussaint 2002, 2003, 2005.
        .init("Soukous", .centralAfrica, "x..x..x...xx....", "Congo"),
        .init("Central African", .centralAfrica, "x.xx.x.x.xx.x.x.", "nine strokes"),
        .init("Ngbaka-Maibo", .centralAfrica, "x.x.x.xx.x.x.xx.", "bell, Central African Republic"),
        .init("Bemba", .centralAfrica, "x.xx.x.x.xx.", "bell, 12/8"),
        .init("Venda clapping", .centralAfrica, "x..x.x..x.x.", "a children's song, South Africa"),
        .init("Venda drums", .centralAfrica, "x.x.x.xx.", "nine steps, South Africa"),

        // Wikipedia: Dumbek rhythms; organology.net; nagm-nl.com; Toussaint 2005.
        .init("Maqsum", .northAfrica, "xx.xx.x.", "all strokes; baladi and saidi share them"),
        .init("Maqsum, low strokes", .northAfrica, "x...x...", "the dums alone"),
        .init("Maqsum, high strokes", .northAfrica, ".x.x..x.", "the taks alone"),
        .init("Baladi, low strokes", .northAfrica, "xx..x...", "two dums lead"),
        .init("Saidi, low strokes", .northAfrica, "x..xx...", "two dums in the middle"),
        .init("Malfuf", .northAfrica, "x..x..x.", "dum, tak, tak"),
        .init("Ayyub", .northAfrica, "x..xx.x.", "turning, for trance"),
        .init("Nawakhat", .northAfrica, "x.xx.xx", "seven steps"),
        .init("York-Samai", .northAfrica, "xxxxx.", "six steps"),
        .init("Tuareg bendir", .northAfrica, "x.xxxxxx", "frame drum, Libya"),

        // Toussaint 2005 (after Wright: Persian music of the 13th century).
        .init("Aksak, karsilama", .turkey, "x.x.x.x..", "2 + 2 + 2 + 3"),
        .init("Agsag-Samai", .turkey, "x.x.x.x.x", "nine steps"),
        .init("Khafif-e-ramal", .turkey, "x.x..", "Persia, five steps"),
        .init("Al-saghil-al-sani", .turkey, "xx.xx.x.", "Persia, eight steps"),

        // Wikipedia: Bulgarian folk dance; Toussaint 2005. The strokes mark the groups of the bar.
        .init("Rachenitsa", .balkans, "x.x.x..", "2 + 2 + 3"),
        .init("Rachenitsa, four strokes", .balkans, "x.x.x.x", "seven steps"),
        .init("Paydushko", .balkans, "x.x..", "2 + 3"),
        .init("Daychovo", .balkans, "x.x.x.x..", "2 + 2 + 2 + 3"),
        .init("Daychovo, wide", .balkans, "x...x.x..", "4 + 2 + 3"),
        .init("Kopanitsa", .balkans, "x.x.x..x.x.", "2 + 2 + 3 + 2 + 2"),
        .init("Kopanitsa, wide", .balkans, "x...x..x...", "4 + 3 + 4"),
        .init("Krivo Plovdivsko", .balkans, "x.x.x.x..x.x.", "2 + 2 + 2 + 3 + 2 + 2"),
        .init("Buchimish", .balkans, "x.x.x.x.x..x.x.", "2 + 2 + 2 + 2 + 3 + 2 + 2"),
        .init("Romanian dance in 9", .balkans, "x.x.x.xx.", "nine steps"),
        .init("Romanian dance in 5", .balkans, "x.xx.", "five steps"),

        // Wikipedia: Flamenco (accents of the twelve counts, here from count 12); Toussaint 2005 (fandango).
        .init("Bulerías", .spain, "x..x..x.x.x.", "accents of the twelve counts, from 12"),
        .init("Bulerías, second", .spain, "x..x...xx.x.", "the other way to count it"),
        .init("Soleá, alegrías", .spain, "..x..x.x.x.x", "the same accents, from count 1"),
        .init("Seguiriya", .spain, "x.x.x..x..x.", "from count 12"),
        .init("Fandango", .spain, "x..x..x..x..", "loud claps"),
        .init("Tango", .spain, "xx.xx.x.", "eight steps"),

        // Wikipedia: Tala. The strokes mark the sections of the cycle.
        .init("Tintal, claps", .india, "x...x.......x...", "16 beats; the ninth is a silent wave"),
        .init("Jhaptal", .india, "x.x..x.x..", "2 + 3 + 2 + 3"),
        .init("Rupak", .india, "x..x.x.", "3 + 2 + 2"),
        .init("Ektal, claps", .india, "x...x...x.x.", "12 beats"),
        .init("Dhamar", .india, "x....x.x..x...", "5 + 2 + 3 + 4"),
        .init("Adi", .india, "x...x.x.", "4 + 2 + 2, South India"),

        // Wikipedia: Jig, Polska.
        .init("Jig", .northEurope, "x.xx.x", "long and short, 6/8"),
        .init("Polska", .northEurope, "x.......x...", "first and third beat of three"),

        // polishmusic.usc.edu; socalfolkdance.org.
        .init("Polonaise", .poland, "x.xxx.x.x.x.", "three beats of four steps"),
        .init("Oberek", .poland, "xx..x.", "counted one-and, three"),

        // trackslab.com; Wikipedia: One drop rhythm.
        .init("Dembow, snare", .dance, "...x..x....x..x.", "reggaeton, over four on the floor"),
        .init("Dembow, all", .dance, "x..xx.x.x..xx.x.", "kick and snare together"),
        .init("Dancehall kick", .dance, "x..x....x..x....", "with a snare on 7 and 15"),
        .init("One drop", .dance, "........x.......", "reggae: only the third beat"),
        .init("Afrobeats kick", .dance, "x......x..x.....", "with the dembow snare as a rim"),

        // Toussaint 2005 (after Keith).
        .init("Take Five, Mars", .pieces, "x..x.", "Brubeck, Holst"),
        .init("Money", .pieces, "x.x.x..", "Pink Floyd, seven steps"),
        .init("Pictures at an Exhibition", .pieces, "x.x.x.x.x..", "Mussorgsky, eleven steps"),
        .init("Outside Now", .pieces, "x..x..x..x.", "Zappa, eleven steps"),
    ]
}
