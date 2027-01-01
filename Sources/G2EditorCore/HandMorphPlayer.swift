// HandMorphPlayer.swift
// Hand Control: carries one or two hands (`HandMorphControl`) and the recorded loop (`MotionLoop`)
// to the morph knobs of the slot with focus, and keeps the undo steps. An open hand takes its
// knobs from the loop; a fist or no hand gives them back → [[Docs/ui/hand-control]].

import Foundation
import G2Core
import Observation

@MainActor
@Observable
public final class HandMorphPlayer {
    public struct Settings: Equatable {
        public var morphs: HandMorphs
        /// How much of the picture is the whole range of a knob.
        public var coverage: Double
        public var returnsWhenGone: Bool
        public var length: MotionLoop.Length
        public var bpm: Int

        public init(morphs: HandMorphs = HandMorphs(), coverage: Double = 1, returnsWhenGone: Bool = false,
                    length: MotionLoop.Length = .free, bpm: Int = 120)
        {
            self.morphs = morphs
            self.coverage = coverage
            self.returnsWhenGone = returnsWhenGone
            self.length = length
            self.bpm = bpm
        }
    }

    public private(set) var statuses: [Hand: HandMorphControl.Status] = [:]
    /// The hand that turns its second set now.
    public private(set) var onSecondSet: Hand?
    /// Places of the hands in the pictures given to `show`.
    public private(set) var places: [Hand: Int] = [:]
    public private(set) var loopMode = MotionLoop.Mode.idle
    public private(set) var hasLoop = false
    /// Changes with every look at the loop; only the drawing may read it.
    public private(set) var progress = 0.0
    @ObservationIgnored public private(set) var loop = MotionLoop()

    @ObservationIgnored private var state: PatchState?
    @ObservationIgnored private var settings = Settings()
    /// The two sets of a hand are two moves, each with its own undo step.
    @ObservationIgnored private var controls: [KnobSet: HandMorphControl] = [:]
    @ObservationIgnored private var sorter = HandSorter()
    /// Where the present move goes; an undo step has to land in the same place.
    @ObservationIgnored private var place: Place?
    /// The knobs from before the loop was recorded or played: one undo step for all of it.
    @ObservationIgnored private var beforeLoop: [HandKnob: Int]?

    private struct KnobSet: Hashable {
        let hand: Hand
        let isSecond: Bool
    }

    private struct Place: Equatable {
        let state: PatchState
        let slot: Int
        let variation: Int
        let morphs: [HandKnob: Int]

        static func == (one: Place, other: Place) -> Bool {
            one.state === other.state && one.slot == other.slot && one.variation == other.variation
                && one.morphs == other.morphs
        }

        @MainActor var dials: [HandKnob: Int] {
            let header = state.header(slot: slot)
            return morphs.mapValues { header.morphDials[$0] }
        }

        @MainActor func write(_ values: [HandKnob: Int]) {
            for (knob, value) in values {
                if let morph = morphs[knob] { state.playMorphDial(morph, value: value, slot: slot) }
            }
        }

        @MainActor func registerUndo(_ from: [HandKnob: Int]) {
            for (knob, old) in from {
                if let morph = morphs[knob] {
                    state.registerMorphMove(morph, from: old, slot: slot, variation: variation)
                }
            }
        }
    }

    public init() {}

    /// Other knobs under the hand (another slot, variation or morph) end the move and the loop.
    public func use(_ settings: Settings, state: PatchState) {
        self.settings = settings
        self.state = state
        _ = present()
    }

    private func present() -> Place? {
        guard let state else { return nil }
        let slot = state.selectedSlot
        let now = Place(state: state, slot: slot, variation: state.header(slot: slot).activeVariation,
                        morphs: settings.morphs.morphs)
        if place != now {
            finish()
            place = now
        }
        return now
    }

    public func status(_ hand: Hand) -> HandMorphControl.Status {
        statuses[hand] ?? .noHand
    }

    // MARK: - The hands

    /// All hands of one picture, in any order.
    public func show(_ seen: [HandReading], at time: Double) {
        guard let place = present() else { return }
        let hands = settings.morphs.hands
        let found = sorter.sort(seen, inUse: hands, at: time)
        let dials = place.dials
        let second = secondSetHand
        for hand in hands {
            for isSecond in settings.morphs.switching == hand.other ? [false, true] : [false] {
                let set = KnobSet(hand: hand, isSecond: isSecond)
                var control = controls[set] ?? HandMorphControl()
                defer { controls[set] = control }
                if found[hand] != nil, isSecond != (second == hand) {
                    control.hold(at: time)
                    continue
                }
                control.coverage = settings.coverage
                control.returnsWhenGone = settings.returnsWhenGone && beforeLoop == nil
                let part = Self.part(of: set, in: dials)
                control.ranges = part.reduce(into: [:]) { ranges, dial in
                    ranges[dial.key] = settings.morphs.range(of: HandKnob(hand, dial.key, isSecond: isSecond))
                }
                let step = control.update(reading(of: hand, in: seen, found), at: time, dials: part)
                place.write(Self.knobs(of: set, step.dials))
                if let from = step.endedFrom, beforeLoop == nil { place.registerUndo(Self.knobs(of: set, from)) }
            }
        }
        if places != found { places = found }
        publishStatuses()
    }

    /// The hand whose partner holds thumb and middle finger together.
    private var secondSetHand: Hand? {
        guard let hand = settings.morphs.switching,
              controls[KnobSet(hand: hand, isSecond: false)]?.isTouching == true else { return nil }
        return hand.other
    }

    /// With the way to the other hand, unless that one is a fist.
    private func reading(of hand: Hand, in seen: [HandReading], _ found: [Hand: Int]) -> HandReading? {
        guard var reading = found[hand].map({ seen[$0] }) else { return nil }
        if let other = found[hand.other].map({ seen[$0] }), status(hand.other) == .moving {
            reading.apart = abs(reading.x - other.x)
        }
        return reading
    }

    /// The camera is off: no hand from now on.
    public func releaseHand() {
        var from: [HandKnob: Int] = [:]
        for set in controls.keys {
            if let ended = controls[set]?.finish() { from.merge(Self.knobs(of: set, ended)) { $1 } }
        }
        if beforeLoop == nil { place?.registerUndo(from) }
        sorter.reset()
        if !places.isEmpty { places = [:] }
        publishStatuses()
    }

    private func publishStatuses() {
        let second = secondSetHand
        var now: [Hand: HandMorphControl.Status] = [:]
        for hand in Hand.allCases {
            let status = controls[KnobSet(hand: hand, isSecond: second == hand)]?.status
            if let status, status != .noHand { now[hand] = status }
        }
        if statuses != now { statuses = now }
        if onSecondSet != second { onSecondSet = second }
    }

    private static func part(of set: KnobSet, in dials: [HandKnob: Int]) -> [HandMorphControl.Axis: Int] {
        Dictionary(uniqueKeysWithValues: dials.filter { $0.key.hand == set.hand && $0.key.isSecond == set.isSecond }
            .map { ($0.key.axis, $0.value) })
    }

    private static func knobs(of set: KnobSet, _ values: [HandMorphControl.Axis: Int]) -> [HandKnob: Int] {
        Dictionary(uniqueKeysWithValues: values.map {
            (HandKnob(set.hand, $0.key, isSecond: set.isSecond), $0.value)
        })
    }

    // MARK: - The loop

    public func record(at time: Double) {
        guard let place = present(), !place.morphs.isEmpty else { return }
        stopLoop()
        releaseHand()
        beforeLoop = place.dials
        loop.record(at: time)
        publish()
    }

    public func finishRecording(at time: Double) {
        loop.finishRecording(at: time)
        if loop.mode == .idle { stopLoop() } else { publish() }
    }

    public func play(at time: Double) {
        guard let place = present(), !loop.isEmpty else { return }
        stopLoop()
        releaseHand()
        beforeLoop = place.dials
        loop.play(at: time)
        publish()
    }

    public func stopLoop() {
        loop.stop()
        if let from = beforeLoop {
            place?.registerUndo(from)
            beforeLoop = nil
            // The hand goes on from here with an undo step of its own.
            for set in controls.keys { _ = controls[set]?.finish() }
        }
        publish()
    }

    public func clearLoop() {
        stopLoop()
        loop.clear()
        publish()
    }

    /// Called many times a second while the loop records or plays.
    public func tick(at time: Double) {
        guard loop.mode != .idle, let place = present(), loop.mode != .idle else { return }
        let values = loop.tick(at: time, dials: place.dials, length: settings.length, bpm: settings.bpm)
        place.write(values.filter {
            controls[KnobSet(hand: $0.key.hand, isSecond: $0.key.isSecond)]?.status != .moving
        })
        publish()
    }

    /// Ends everything and leaves the undo steps.
    public func finish() {
        if loop.mode != .idle || beforeLoop != nil { stopLoop() }
        releaseHand()
        place = nil
    }

    private func publish() {
        if loopMode != loop.mode { loopMode = loop.mode }
        if hasLoop == loop.isEmpty { hasLoop = !loop.isEmpty }
        progress = loop.mode == .recording ? loop.elapsed : loop.position
    }
}
