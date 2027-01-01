// SequenceChordShelf.swift
// Rows of chords put aside to compare, and those marked with a star, which stay for all patches. Chords are written in
// degrees, so a row plays in the key and scale of the patch that is open.
// → [[Docs/ui/sequence-editor-redesign]] "Rzędy na próbę"

import Foundation

public struct SequenceChordShelf: Codable, Equatable, Sendable {
    public struct Row: Codable, Equatable, Identifiable, Sendable {
        public var id: UUID
        /// One for every four steps, `nil` = none there.
        public var chords: [SequenceChord?]

        /// The row over `count` places: a shorter one goes round, a longer one is cut.
        public func spread(over count: Int) -> [SequenceChord?] {
            (0 ..< count).map { chords[$0 % chords.count] }
        }
    }

    /// The newest first; without a star they are gone when the app quits.
    public private(set) var tries: [Row] = []
    /// Those with a star, the newest first.
    public private(set) var kept: [Row] = []

    /// Nobody compares more.
    public static let mostTries = 8
    public static let mostKept = 200

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case kept
    }

    /// The row that holds just these chords.
    public func row(like chords: [SequenceChord?]) -> Row? {
        (kept + tries).first { $0.chords == chords }
    }

    /// Puts a row aside. Nothing happens when it is there already, or has no chord.
    public mutating func putAside(_ chords: [SequenceChord?]) {
        guard chords.contains(where: { $0 != nil }), row(like: chords) == nil else { return }
        tries.insert(Row(id: UUID(), chords: chords), at: 0)
        tries = Array(tries.prefix(Self.mostTries))
    }

    /// The star: on the shelf for good, or back among the tries.
    public mutating func toggleStar(_ id: UUID) {
        if let place = tries.firstIndex(where: { $0.id == id }) {
            kept.insert(tries.remove(at: place), at: 0)
            kept = Array(kept.prefix(Self.mostKept))
        } else if let place = kept.firstIndex(where: { $0.id == id }) {
            tries.insert(kept.remove(at: place), at: 0)
        }
    }

    public mutating func remove(_ id: UUID) {
        tries.removeAll { $0.id == id }
        kept.removeAll { $0.id == id }
    }

    // MARK: File

    /// `…/Application Support/G2Editor/SequenceChords.json`.
    public static var defaultURL: URL? {
        SequenceUserLibrary.defaultURL?.deletingLastPathComponent().appendingPathComponent("SequenceChords.json")
    }

    /// `nil` = the file is there but cannot be read, so it must not be written over.
    public static func load(from url: URL? = defaultURL) -> SequenceChordShelf? {
        guard let url, FileManager.default.fileExists(atPath: url.path) else { return SequenceChordShelf() }
        guard let data = try? Data(contentsOf: url), let file = try? JSONDecoder().decode(ChordFile.self, from: data) else { return nil }
        var shelf = SequenceChordShelf()
        shelf.kept = file.kept.compactMap(\.row).filter { row in
            row.chords.contains { $0 != nil } && row.chords.count <= SequenceHarmony.mostChords && row.chords.allSatisfy { $0?.isSound ?? true }
        }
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

/// The file as it is read: one damaged row does not take the others with it.
private struct ChordFile: Decodable {
    struct Entry: Decodable {
        let row: SequenceChordShelf.Row?

        init(from decoder: Decoder) throws {
            row = try? SequenceChordShelf.Row(from: decoder)
        }
    }

    let kept: [Entry]
}
