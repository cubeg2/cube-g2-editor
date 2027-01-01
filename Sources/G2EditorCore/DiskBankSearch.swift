// DiskBankSearch.swift
// Searching the whole patch library: Kuba's has 83 000 files, and going through them name by name took longer than
// typing the next letter. The searched text of all files lies in one block of bytes, made once per list.
// → [[Docs/ui/side-panels]]

import Foundation
import G2Core

/// Name, folder, tags with the English names of their colours (the menu shows those) and category of every file.
/// Neither the case nor the accents of letters matter.
struct DiskBankSearchIndex: Sendable {
    private let text: [UInt8]
    /// Where the text of each file starts, and the end of the last one.
    private let starts: [Int]

    init(_ items: [DiskBankItem]) {
        var text: [UInt8] = []
        text.reserveCapacity(items.count * 96)
        var starts: [Int] = []
        starts.reserveCapacity(items.count + 1)
        for item in items {
            starts.append(text.count)
            var fields = [item.name, item.relativeFolder] + item.tags.flatMap { [$0.name, $0.colorName] }
            if item.category > 0 { fields.append(G2PatchCategory.name(item.category)) }
            // A line break is in no field and in no query, so nothing is found across two fields.
            text.append(contentsOf: Self.folded(fields.joined(separator: "\n") + "\n").utf8)
        }
        starts.append(text.count)
        self.text = text
        self.starts = starts
    }

    /// Positions of the files that contain the text, in their order in the list.
    func positions(of query: String) -> [Int] {
        let wanted = Array(Self.folded(query).utf8)
        guard !wanted.isEmpty else { return Array(starts.indices.dropLast()) }
        var found: [Int] = []
        text.withUnsafeBytes { bytes in
            guard let base = bytes.baseAddress else { return }
            var from = 0
            var item = 0
            while from < bytes.count, let hit = memmem(base + from, bytes.count - from, wanted, wanted.count) {
                let place = UnsafeRawPointer(hit) - base
                while starts[item + 1] <= place { item += 1 }
                found.append(item)
                from = starts[item + 1]
            }
        }
        return found
    }

    private static func folded(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }
}

public extension DiskBankLibrary {
    /// What the shown result depends on: a new value means searching again.
    struct SearchRequest: Sendable, Equatable {
        let query: String
        let settings: TreeSettings
        let list: Int

        public var isEmpty: Bool { query.isEmpty }
    }

    func searchRequest(_ query: String) -> SearchRequest {
        SearchRequest(query: query.trimmingCharacters(in: .whitespaces), settings: treeSettings, list: listRevision)
    }

    /// Searches off the main thread and puts the result in `found`. A request that a newer one replaced
    /// (the task was cancelled) leaves it alone.
    func search(_ request: SearchRequest) async {
        guard !request.isEmpty else {
            show([], of: request)
            return
        }
        // The next letter usually comes sooner than this.
        try? await Task.sleep(for: .milliseconds(60))
        guard !Task.isCancelled else { return }
        let (items, known) = (items, searchIndex)
        let (index, result) = await Task.detached(priority: .userInitiated) {
            let index = known ?? DiskBankSearchIndex(items)
            return (index, Self.matches(items, index, request))
        }.value
        if listRevision == request.list { searchIndex = index }
        guard !Task.isCancelled else { return }
        show(result, of: request)
    }

    /// The same at once, for callers that wait for the answer.
    func items(matching query: String) -> [DiskBankItem] {
        let index = searchIndex ?? DiskBankSearchIndex(items)
        searchIndex = index
        return Self.matches(items, index, searchRequest(query))
    }

    private nonisolated static func matches(_ items: [DiskBankItem], _ index: DiskBankSearchIndex,
                                            _ request: SearchRequest) -> [DiskBankItem]
    {
        arranged(index.positions(of: request.query).map { items[$0] }.filter(request.settings.passes),
                 by: request.settings.sortOrder, reversed: request.settings.sortReversed)
    }
}
