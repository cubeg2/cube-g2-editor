// G2LevelHistory.swift
// What the Levels window remembers about the meters of one slot: the last half minute of every
// module that has a meter, how often it clipped, and the highest level each variation reached.
// Times are seconds of a clock that never goes back (system uptime). No drawing here.

import Foundation

public struct G2LevelHistory: Sendable {
    /// One bar of the history strip.
    public static let bucketSeconds = 0.5
    public static let bucketCount = 60
    public static let maxLevel = 15
    /// Yellow and red start where they do on the meters of the canvas.
    public static let loudLevel = 8
    public static let clipLevel = 12
    public static let variationCount = 8
    /// After a variation change the meters still show the old sound for a moment.
    static let variationSettleSeconds = 0.3
    /// The G2 keeps the marks "high" and "clip" of a meter lit for one second (measured on the
    /// virtual G2, 2026-12-24), so a mark that lasts longer was set again.
    static let markSeconds = 1.0

    /// One module with meters.
    public struct Row: Equatable, Identifiable, Sendable {
        public let id: CanvasModule
        public let typeID: Int
        public let name: String
        public let typeName: String
        /// Level now, one per channel, 0…`maxLevel`.
        public let levels: [Int]
        /// Highest level of every half second, the oldest first.
        public let history: [Int]
        /// Highest level in `history`.
        public let peak: Int
        /// Overloads in `history`, at least: several within a second light the mark once.
        public let clips: Int
        /// Highest level each variation reached; 0 = nothing heard yet.
        public let variationPeaks: [Int]
        /// The G2 describes only the first meters and lights of a slot; the rest stays silent.
        public let isReported: Bool
    }

    private struct Track {
        let typeID: Int
        var levels: [Int] = []
        var history = [Int](repeating: 0, count: bucketCount)
        var clips = [Int](repeating: 0, count: bucketCount)
        /// The highest channel without the marks, which may still be those of a moment ago.
        var plainLevel = 0
        /// When the overload that goes on was last counted; `nil` = no overload now.
        var clipCounted: Double?
        var variationPeaks = [Int](repeating: 0, count: variationCount)

        var level: Int {
            levels.max() ?? 0
        }

        mutating func countClip(in bucket: Int, at now: Double) {
            guard level >= clipLevel else { return clipCounted = nil }
            if let clipCounted, now - clipCounted < markSeconds { return }
            clipCounted = now
            clips[bucket] += 1
        }
    }

    private var tracks: [CanvasModule: Track] = [:]
    private var types: [CanvasModule: Int] = [:]
    private var patchName: String?
    private var signature: Int?
    private var variation: Int?
    private var variationSince = 0.0
    /// When the newest bucket began; `nil` = nothing recorded yet.
    private var bucketStart: Double?

    public init() {}

    // MARK: - Recording

    /// One report of the G2. `signature` is `G2VisualLayout.signature` of the patch, which the
    /// caller has at hand; the list of modules is gone through only when it changes.
    public mutating func record(_ readings: [G2MeterReading], patch: G2Patch, signature: Int, at now: Double) {
        adopt(patch, signature: signature)
        advance(to: now, variation: patch.activeVariation)
        for reading in readings {
            let id = CanvasModule(area: reading.area, moduleID: reading.moduleID)
            guard let typeID = types[id] else { continue }
            var track = tracks[id] ?? Track(typeID: typeID)
            track.plainLevel = reading.values.map { $0 & 0x0F }.max() ?? 0
            track.levels = reading.values.map { G2VisualStream.segmentLevel(forValue: $0, segments: Self.maxLevel) }
            let last = Self.bucketCount - 1
            track.history[last] = max(track.history[last], track.level)
            track.countClip(in: last, at: now)
            tracks[id] = track
        }
        notePeaks(at: now)
    }

    /// Moves the strips on. The G2 reports only changes, so until the next report a level stands.
    public mutating func advance(to now: Double, variation: Int) {
        if variation != self.variation {
            self.variation = variation
            variationSince = now
        }
        guard let start = bucketStart else {
            bucketStart = now
            return
        }
        let passed = Int((now - start) / Self.bucketSeconds)
        guard passed > 0 else { return }
        let newest = start + Double(passed) * Self.bucketSeconds
        bucketStart = newest
        let added = min(passed, Self.bucketCount)
        for id in tracks.keys {
            guard var track = tracks[id] else { continue }
            track.history = track.history.dropFirst(added) + [Int](repeating: track.level, count: added)
            track.clips = track.clips.dropFirst(added) + [Int](repeating: 0, count: added)
            for age in (0 ..< added).reversed() {
                track.countClip(in: Self.bucketCount - 1 - age, at: newest - Double(age) * Self.bucketSeconds)
            }
            tracks[id] = track
        }
        notePeaks(at: now)
    }

    /// Time that passed while the window was paused leaves no gap in the strips.
    public mutating func skip(to now: Double) {
        if bucketStart != nil { bucketStart = now }
    }

    /// No G2 any more: the levels fall, what was remembered stays.
    public mutating func silence() {
        for id in tracks.keys {
            tracks[id]?.levels = []
            tracks[id]?.plainLevel = 0
        }
    }

    public mutating func clear() {
        tracks = [:]
        bucketStart = nil
    }

    private mutating func notePeaks(at now: Double) {
        guard let variation, (0 ..< Self.variationCount).contains(variation) else { return }
        let playing = now - variationSince
        guard playing >= Self.variationSettleSeconds else { return }
        let marksAreOld = playing < Self.variationSettleSeconds + Self.markSeconds
        for (id, track) in tracks {
            let level = marksAreOld ? track.plainLevel : track.level
            if level > track.variationPeaks[variation] { tracks[id]?.variationPeaks[variation] = level }
        }
    }

    /// Another patch in the slot starts from nothing. An edited one keeps the modules it still has.
    private mutating func adopt(_ patch: G2Patch, signature: Int) {
        if patch.name != patchName {
            patchName = patch.name
            clear()
        }
        guard signature != self.signature else { return }
        self.signature = signature
        types = [:]
        for module in patch.voiceModules + patch.fxModules {
            types[CanvasModule(area: module.area, moduleID: module.id)] = module.typeID
        }
        tracks = tracks.filter { types[$0.key] == $0.value.typeID }
    }

    // MARK: - Showing

    /// Every module of the patch that has a meter, Voice first, recorded or not.
    public func rows(for patch: G2Patch) -> [Row] {
        let layout = G2VisualLayout(patch: patch)
        let modules = Dictionary((patch.voiceModules + patch.fxModules)
            .map { (CanvasModule(area: $0.area, moduleID: $0.id), $0) }, uniquingKeysWith: { first, _ in first })
        return layout.meters.compactMap { meter in
            let id = CanvasModule(area: meter.area, moduleID: meter.moduleID)
            guard let module = modules[id] else { return nil }
            // A patch opened a moment ago may still wait for its first report.
            let known = patch.name == patchName ? tracks[id] : nil
            let track = known.flatMap { $0.typeID == module.typeID ? $0 : nil } ?? Track(typeID: module.typeID)
            let typeName = ModuleDatabase.module(id: module.typeID)?.shortName ?? ""
            return Row(id: id, typeID: module.typeID,
                       name: module.label.isEmpty ? typeName : module.label, typeName: typeName,
                       levels: (0 ..< meter.count).map { track.levels.indices.contains($0) ? track.levels[$0] : 0 },
                       history: track.history, peak: track.history.max() ?? 0, clips: track.clips.reduce(0, +),
                       variationPeaks: track.variationPeaks,
                       isReported: meter.firstEntry + meter.count <= G2VisualStream.entriesPerMessage)
        }
    }

    /// The worst first; modules that are equally bad keep the order of the patch.
    public static func worstFirst(_ rows: [Row], byVariations: Bool) -> [CanvasModule] {
        func badness(_ row: Row) -> (Int, Int) {
            guard byVariations else { return (row.clips, row.peak) }
            return (row.variationPeaks.filter { $0 >= clipLevel }.count, row.variationPeaks.max() ?? 0)
        }
        return rows.enumerated().sorted {
            let (first, second) = (badness($0.element), badness($1.element))
            return first == second ? $0.offset < $1.offset : first > second
        }.map(\.element.id)
    }
}

/// One module on the canvas: numbers repeat between Voice and FX, so the area belongs to it.
public struct CanvasModule: Hashable, Sendable {
    public let area: PatchArea
    public let moduleID: Int

    public init(area: PatchArea, moduleID: Int) {
        self.area = area
        self.moduleID = moduleID
    }
}
