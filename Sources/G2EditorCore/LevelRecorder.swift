// LevelRecorder.swift
// Keeps the level history of all four slots while a G2 is connected, whether the Levels window
// is open or not: opened after a clip, it can still show who clipped → [[Docs/ui/levels]].

import Foundation
import G2Core
import Observation

@MainActor
@Observable
public final class LevelRecorder {
    /// Paused = the strips and levels stand still, nothing is recorded.
    public private(set) var isPaused = false
    /// Goes up with Clear, so a window that is not ticking draws the empty strips too.
    public private(set) var clears = 0

    /// Not observed: it changes with every report of the G2. The window reads it on its own clock.
    @ObservationIgnored private var histories = [G2LevelHistory](repeating: G2LevelHistory(),
                                                                 count: G2UsbProtocol.maxSlots)
    /// Seconds that only go forward; a changed clock of the Mac must not move the strips.
    @ObservationIgnored private let now: () -> Double

    public init(now: @escaping () -> Double = { ProcessInfo.processInfo.systemUptime }) {
        self.now = now
    }

    public func setPaused(_ paused: Bool) {
        guard paused != isPaused else { return }
        isPaused = paused
        guard !paused else { return }
        for slot in histories.indices {
            histories[slot].skip(to: now())
        }
    }

    public func clear(slot: Int) {
        guard histories.indices.contains(slot) else { return }
        histories[slot].clear()
        clears += 1
    }

    /// The history of a slot, brought up to this moment.
    public func rows(slot: Int, patch: G2Patch) -> [G2LevelHistory.Row] {
        guard histories.indices.contains(slot) else { return [] }
        if !isPaused { histories[slot].advance(to: now(), variation: patch.activeVariation) }
        return histories[slot].rows(for: patch)
    }

    func record(_ readings: [G2MeterReading], slot: Int, patch: G2Patch, signature: Int) {
        guard !isPaused, histories.indices.contains(slot) else { return }
        histories[slot].record(readings, patch: patch, signature: signature, at: now())
    }

    func silence() {
        for slot in histories.indices {
            histories[slot].silence()
        }
    }
}
