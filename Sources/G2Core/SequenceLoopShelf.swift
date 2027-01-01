// SequenceLoopShelf.swift
// The loops marked with a star, in one file next to the app's settings. A loop is a few numbers, not steps, so it plays
// in any patch: that patch gives the key note, the height and the length.
// → [[Docs/ui/sequence-editor-redesign]] "Make a loop"

import Foundation

public struct SequenceLoopFavourite: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var loop: SequenceLoop
}

public struct SequenceLoopShelf: Codable, Equatable, Sendable {
    /// The newest first.
    public private(set) var favourites: [SequenceLoopFavourite] = []

    /// The file stays small, and nobody looks through more.
    public static let most = 200

    public init() {}

    /// The same music, wherever it was made.
    public func favourite(like loop: SequenceLoop) -> SequenceLoopFavourite? {
        favourites.first { $0.loop.isSameMusic(as: loop) }
    }

    /// On the shelf, or off it.
    public mutating func toggle(_ loop: SequenceLoop) {
        if let old = favourite(like: loop) {
            favourites.removeAll { $0.id == old.id }
        } else {
            favourites.insert(.init(id: UUID(), loop: loop), at: 0)
            favourites = Array(favourites.prefix(Self.most))
        }
    }

    // MARK: File

    /// `…/Application Support/G2Editor/SequenceLoops.json`.
    public static var defaultURL: URL? {
        SequenceUserLibrary.defaultURL?.deletingLastPathComponent().appendingPathComponent("SequenceLoops.json")
    }

    /// `nil` = the file is there but cannot be read, so it must not be written over.
    public static func load(from url: URL? = defaultURL) -> SequenceLoopShelf? {
        guard let url, FileManager.default.fileExists(atPath: url.path) else { return SequenceLoopShelf() }
        guard let data = try? Data(contentsOf: url), let file = try? JSONDecoder().decode(ShelfFile.self, from: data) else { return nil }
        var shelf = SequenceLoopShelf()
        shelf.favourites = file.favourites.compactMap(\.favourite).filter(\.loop.isSound)
        return shelf
    }

    public func write(to url: URL? = defaultURL) throws {
        guard let url else { return }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(self).write(to: url, options: .atomic)
    }
}

// MARK: - A loop in a file

extension SequenceLoop.Part: Codable, CodingKeyRepresentable {}
extension MusicalScale: Codable {}
extension SequenceLoopStyle: Codable {}
extension SequenceHarmony.Mood: Codable {}

extension SequenceLoop: Codable {
    private enum Key: String, CodingKey {
        case parts, root, scale, steps, bassBase, melodyBase, chords, richChords
    }

    public init(from decoder: Decoder) throws {
        let file = try decoder.container(keyedBy: Key.self)
        try self.init(specs: file.decode([Part: Spec].self, forKey: .parts), root: file.decode(Int.self, forKey: .root),
                      scale: file.decode(MusicalScale.self, forKey: .scale), steps: file.decode(Int.self, forKey: .steps),
                      bassBase: file.decode(Int.self, forKey: .bassBase), melodyBase: file.decode(Int.self, forKey: .melodyBase),
                      givenChords: file.decodeIfPresent([SequenceChord].self, forKey: .richChords)
                          ?? file.decodeIfPresent([Int].self, forKey: .chords)?.map(SequenceChord.degree))
    }

    public func encode(to encoder: Encoder) throws {
        var file = encoder.container(keyedBy: Key.self)
        try file.encode(parts, forKey: .parts)
        try file.encode(root, forKey: .root)
        try file.encode(scale, forKey: .scale)
        try file.encode(steps, forKey: .steps)
        try file.encode(bassBase, forKey: .bassBase)
        try file.encode(melodyBase, forKey: .melodyBase)
        // As degrees for older versions; the chords themselves only when degrees do not say it all.
        let degrees = givenChords?.map { $0.plainDegree(in: scale) }
        try file.encodeIfPresent(degrees, forKey: .chords)
        if givenChords != degrees?.map(SequenceChord.degree) { try file.encodeIfPresent(givenChords, forKey: .richChords) }
    }

    private var parts: [Part: Spec] {
        Part.allCases.reduce(into: [:]) { $0[$1] = self[$1] }
    }

    /// The same seeds, styles and chords; key note, height and length belong to the patch.
    func isSameMusic(as other: SequenceLoop) -> Bool {
        parts == other.parts && givenChords == other.givenChords
    }

    /// Everything inside the ranges the rest of the code counts on: a file can be edited by hand.
    var isSound: Bool {
        (0 ..< 12).contains(root) && [16, 32].contains(steps) && (0 ... 84).contains(bassBase) && (0 ... 84).contains(melodyBase)
            && givenChords.map { !$0.isEmpty && $0.count <= SequenceHarmony.mostChords && $0.allSatisfy(\.isSound) } ?? true
            && Part.allCases.allSatisfy { Self.busyRange.contains(self[$0].busy) && Self.octaveRange.contains(self[$0].octave) }
    }
}

/// The file as it is read: one damaged entry does not take the others with it.
private struct ShelfFile: Decodable {
    let favourites: [ShelfEntry]
}

private struct ShelfEntry: Decodable {
    let favourite: SequenceLoopFavourite?

    init(from decoder: Decoder) throws {
        favourite = try? SequenceLoopFavourite(from: decoder)
    }
}
