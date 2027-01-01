// PatchState+RestingReaders.swift
// Windows that show much of the patch at once — the Sequence Editor, the Mutator, DSP Load — wait until a turning knob
// rests. Before, each value of any knob rebuilt all of them: 18 redraws a second instead of 60 with 16 sequencers
// (measured 2026-12-31). → [[Docs/ui/canvas-performance]]

import Foundation
import G2Core

public extension PatchState {
    /// What is read from `slots` inside this wakes its view with `restRevision`.
    static func readingAtRest<Result>(_ read: () -> Result) -> Result {
        let before = isReadingAtRest
        isReadingAtRest = true
        defer { isReadingAtRest = before }
        return read()
    }

    /// A knob turned on the canvas, a parameter page or the G2. The steps of a sequencer are no such knob: the
    /// Sequence Editor shows them at once.
    func turningKnob<Result>(of moduleIDs: Set<Int>, slot: Int, area: PatchArea, _ change: () -> Result) -> Result {
        let modules = slots.indices.contains(slot) ? slots[slot].modules(in: area) : []
        let isSequencer = modules.contains { moduleIDs.contains($0.id) && SequencerLayout.isSequencer(typeID: $0.typeID) }
        return turningKnob(!isSequencer, change)
    }

    /// A knob outside the modules: a morph, the volume and the other patch settings, the Patch Adjuster.
    func turningKnob<Result>(_ change: () -> Result) -> Result {
        turningKnob(true, change)
    }

    private func turningKnob<Result>(_ isTurning: Bool, _ change: () -> Result) -> Result {
        let before = isKnobTurning
        isKnobTurning = isTurning
        defer { isKnobTurning = before }
        return change()
    }
}

extension PatchState {
    static let knobRestTime = Duration.milliseconds(150)

    func slotsChangedForRestingReaders() {
        guard isKnobTurning else {
            restRevision &+= 1
            return
        }
        let isWaiting = knobRest != nil
        knobRest = .now + Self.knobRestTime
        guard !isWaiting else { return }
        Task { @MainActor [weak self] in
            while let rest = self?.knobRest, rest > .now {
                try? await Task.sleep(until: rest)
            }
            self?.knobRest = nil
            self?.restRevision &+= 1
        }
    }
}
