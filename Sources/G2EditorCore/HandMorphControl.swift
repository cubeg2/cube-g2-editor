// HandMorphControl.swift
// Hand Control: turns one hand seen by the camera into moves of morph knobs. No camera and
// no views here, so every rule can be tested → [[Docs/ui/hand-control]].
//
// The picture is the range of the knobs: the hand at the bottom or left gives 0, at the top or
// right 127, or the ends chosen for the gesture. Pinch, tilt, distance, two hands apart and the
// touch of thumb and middle finger are gestures of their own. A hand that comes in or opens
// somewhere else does not make the knob jump: the knob glides to it. A closed fist lets go of the
// knobs, which keep the values from before the fingers began to close.

import Foundation

/// One look at the hand, measured from the joints that hand tracking found.
public struct HandReading: Equatable, Sendable {
    /// Middle of the palm in the picture, 0…1: to the right as the player sees it, and up.
    public var x: Double
    public var y: Double
    /// Distance of the fingertips from the wrist in palm lengths: about 2 for an open hand, about
    /// 1 for a fist, at any distance from the camera. `nil` when the fingertips are not visible.
    public var openness: Double?
    /// Gap between the tips of thumb and index finger in palm lengths: about 0 when they touch.
    public var pinch: Double?
    /// Degrees the hand leans from upright, to the right as the player sees it.
    public var tilt: Double?
    /// Length of the palm in heights of the picture: larger = nearer to the camera.
    public var size: Double?
    /// Gap between the tips of thumb and middle finger in palm lengths.
    public var touch: Double?
    /// Like `openness`, of ring and little finger only: they stay out while the middle one touches.
    public var outer: Double?
    /// Way to the other hand in widths of the picture; `nil` without an open one.
    public var apart: Double?

    public init(x: Double, y: Double, openness: Double?, pinch: Double? = nil, tilt: Double? = nil,
                size: Double? = nil, touch: Double? = nil, outer: Double? = nil, apart: Double? = nil)
    {
        self.x = x
        self.y = y
        self.openness = openness
        self.pinch = pinch
        self.tilt = tilt
        self.size = size
        self.touch = touch
        self.outer = outer
        self.apart = apart
    }

    /// Joints in the coordinates of the camera picture: 0…1, origin at the bottom left. `aspect`
    /// is width / height. The camera faces the player, so left and right are swapped here.
    /// The index finger does not count for `openness`, so a pinch is not taken for a closing hand.
    /// `outerTips` are the ring and the little finger.
    public init?(wrist: CGPoint, knuckles: [CGPoint], outerTips: [CGPoint], thumb: CGPoint? = nil,
                 index: CGPoint? = nil, middle: CGPoint? = nil, aspect: Double)
    {
        guard !knuckles.isEmpty else { return nil }
        func distance(_ point: CGPoint) -> Double {
            hypot((point.x - wrist.x) * aspect, point.y - wrist.y)
        }
        func mean(_ values: [Double]) -> Double {
            values.reduce(0, +) / Double(values.count)
        }
        let palm = mean(knuckles.map(distance))
        guard palm > 0.01 else { return nil }
        let joints = knuckles + [wrist]
        x = 1 - mean(joints.map { Double($0.x) })
        y = mean(joints.map { Double($0.y) })
        let fingertips = outerTips + [middle].compactMap(\.self)
        openness = fingertips.count < 2 ? nil : mean(fingertips.map(distance)) / palm
        outer = outerTips.isEmpty ? nil : mean(outerTips.map(distance)) / palm
        func gap(_ one: CGPoint?, _ other: CGPoint?) -> Double? {
            guard let one, let other else { return nil }
            return hypot((one.x - other.x) * aspect, one.y - other.y) / palm
        }
        pinch = gap(thumb, index)
        touch = gap(thumb, middle)
        let across = mean(knuckles.map { Double($0.x - wrist.x) }) * aspect
        let up = mean(knuckles.map { Double($0.y - wrist.y) })
        tilt = atan2(-across, up) * 180 / .pi
        size = palm
    }
}

/// The 1€ filter (Casiez, Roussel, Vogel, CHI 2012): strong smoothing while the hand rests,
/// almost none while it moves fast.
struct OneEuroFilter {
    /// Smoothing at rest, in Hz: lower is calmer.
    var minCutoff = 1.0
    /// How fast the smoothing gives way to speed: higher follows a quick hand more closely.
    var beta = 6.0
    private static let speedCutoff = 1.0

    private var last: (value: Double, speed: Double, time: Double)?

    mutating func filter(_ value: Double, at time: Double) -> Double {
        guard let last, time > last.time else {
            self.last = self.last ?? (value, 0, time)
            return self.last?.value ?? value
        }
        let step = time - last.time
        func smooth(_ new: Double, _ old: Double, cutoff: Double) -> Double {
            let ratio = 2 * .pi * cutoff * step
            return old + (new - old) * ratio / (ratio + 1)
        }
        let speed = smooth((value - last.value) / step, last.speed, cutoff: Self.speedCutoff)
        let filtered = smooth(value, last.value, cutoff: minCutoff + beta * abs(speed))
        self.last = (filtered, speed, time)
        return filtered
    }
}

/// The knob values at the two ends of a gesture. The first may be the larger one: that turns the
/// knob the other way round.
public struct HandRange: Equatable, Sendable {
    public var from: Int
    public var to: Int

    public init(from: Int = 0, to: Int = 127) {
        self.from = min(127, max(0, from))
        self.to = min(127, max(0, to))
    }

    public var reversed: HandRange {
        HandRange(from: to, to: from)
    }
}

public struct HandMorphControl {
    public enum Axis: String, CaseIterable, Sendable {
        case vertical
        case horizontal
        /// Thumb and index finger: touching = 0, wide apart = 127.
        case pinch
        /// The hand leaning to the left = 0, to the right = 127.
        case tilt
        /// Far from the camera = 0, near = 127.
        case distance
        /// The way between the two hands: close together = 0, wide apart = 127.
        case apart
        /// A switch: each touch of thumb and middle finger goes to the other end.
        case touch
    }

    public enum Status: Sendable {
        case noHand
        /// Open hand: its movement turns the knobs.
        case moving
        /// Fist: the knobs keep their values.
        case holding
    }

    /// What one picture changes.
    public struct Step: Equatable {
        /// New knob values, only where they changed.
        public var dials: [Axis: Int] = [:]
        /// The hand has gone for good: values from before it came, for one undo step.
        public var endedFrom: [Axis: Int]?
    }

    /// How much of the picture is the whole range of a knob: 1 = all of it, less = a smaller
    /// field around the middle, for playing with the elbow at rest.
    public var coverage = 1.0
    /// Gestures without one turn the knob from 0 to 127.
    public var ranges: [Axis: HandRange] = [:]
    /// Once the hand is gone the knobs go back to where they were before it came.
    public var returnsWhenGone = false

    public private(set) var status = Status.noHand
    /// Thumb and middle finger are together now.
    public var isTouching: Bool {
        touch.isOn
    }

    /// Between these two the hand keeps its last state, so it does not flicker.
    static let openAbove = 1.5
    static let fistBelow = 1.25
    /// Tracking loses a hand for a few pictures now and then; only after this long it is gone.
    static let goneAfter = 0.5
    /// A hand that just came or opened is still changing shape, so it does not count yet.
    static let settling = 0.12
    /// Seconds for the whole range on the way back.
    static let returnTime = 0.4
    /// Seconds in which the knob glides to a hand that came in or opened.
    static let glide = 0.3
    /// Fingers this much nearer to the wrist than in the open hand begin to close: the knobs wait.
    static let closingBelow = 0.85
    /// A pinch pulls the other fingers along a little.
    static let closingBelowInPinch = 0.75
    /// Above this the hand is fully open, and its values are the ones a fist goes back to.
    static let fullAbove = 0.93
    /// A hand half closed, or with its fingers out of sight, for this long is a fist.
    static let closingTime = 0.25
    /// Fingers that stopped this long before a fist only changed their pose: the knobs go on.
    static let poseTime = 0.15
    /// How fast the measure of the open hand follows a looser hand, per second.
    static let looser = 0.2
    /// Thumb and middle finger touch below the first gap and part above the second, in palm lengths.
    static let touchBelow = 0.25
    static let partAbove = 0.45
    /// A touch counts after this many pictures in a row: one picture can be wrong.
    static let touchPictures = 3

    /// Where the middle of the palm gives 0 and 127. A little inside the picture: nearer to the
    /// edge the wrist or the fingers are cut off and the hand is lost.
    public static func field(_ axis: Axis, coverage: Double) -> ClosedRange<Double> {
        let whole: ClosedRange<Double>
        switch axis {
        case .vertical: whole = 0.18 ... 0.78
        case .horizontal: whole = 0.12 ... 0.88
        // Already 0…1 of the gesture; its range has nothing to do with the picture.
        case .pinch, .tilt, .distance, .apart, .touch: return 0 ... 1
        }
        let middle = (whole.lowerBound + whole.upperBound) / 2
        let half = (whole.upperBound - whole.lowerBound) / 2 * min(1, max(0.1, coverage))
        return (middle - half) ... (middle + half)
    }

    /// Where the hand is on this axis, on the scale of `field`; nil when the picture does not tell.
    private static func place(_ axis: Axis, of reading: HandReading) -> Double? {
        func share(_ value: Double?, _ range: ClosedRange<Double>) -> Double? {
            // A little past both ends: the smoothing would otherwise stop just before them.
            value.map { min(1.2, max(-0.2, ($0 - range.lowerBound) / (range.upperBound - range.lowerBound))) }
        }
        switch axis {
        case .vertical: return reading.y
        case .horizontal: return reading.x
        case .pinch: return share(reading.pinch, 0.2 ... 1.1)
        case .tilt: return share(reading.tilt, -35 ... 35)
        // Logarithms: the same step of the arm changes the knob as much far away as near.
        case .distance: return share(reading.size.map { log($0) }, log(0.13) ... log(0.36))
        case .apart: return share(reading.apart, 0.2 ... 0.7)
        case .touch: return nil
        }
    }

    /// Thumb and middle finger.
    private struct Touch {
        private(set) var isOn = false
        private var pictures = 0

        /// Near enough that the middle finger says nothing about a closing hand.
        static func isNear(_ reading: HandReading) -> Bool {
            guard let gap = reading.touch, let outer = reading.outer else { return false }
            return gap <= partAbove && outer >= openAbove
        }

        /// True in the picture in which they meet. In a fist the thumb lies on the middle finger
        /// too, but the outer fingers are closed; in a pinch the index finger is the nearer one.
        mutating func meets(_ reading: HandReading) -> Bool {
            guard let gap = reading.touch, let outer = reading.outer else { return false }
            if isOn {
                isOn = gap <= partAbove && outer > fistBelow
                return false
            }
            let counts = gap < touchBelow && outer >= openAbove && (reading.pinch ?? .infinity) > gap + 0.1
            pictures = counts ? pictures + 1 : 0
            guard pictures >= touchPictures else { return false }
            pictures = 0
            isOn = true
            return true
        }
    }

    /// Fingers on their way to a fist.
    private struct Closing {
        let since: Double
        /// The least openness so far, and when it was reached.
        var least: Double
        var leastAt: Double
    }

    private struct Track {
        var filter = OneEuroFilter()
        /// Since when the hand has the knob, and how far the knob was from the hand then.
        var taken: (time: Double, away: Double)?
        /// The exact value behind the whole number of the knob.
        var level = 0.0
        var dial = 0
        var start = 0

        mutating func letGo() {
            taken = nil
            filter = OneEuroFilter()
        }

        /// The knob moves once the exact value is a whole step away, so a trembling hand does not
        /// throw it back and forth between two neighbours. True when it moved.
        mutating func settleDial() -> Bool {
            let steps = Int(level - Double(dial))
            guard steps != 0 else { return false }
            dial += steps
            return true
        }
    }

    private var tracks: [Axis: Track] = [:]
    private var isOpen = false
    private var openSince: Double?
    /// Openness of this hand when fully open; hands and angles to the camera differ.
    private var fullOpenness = 0.0
    /// Exact knob values of the last picture with the hand fully open.
    private var whenOpen: [Axis: Double] = [:]
    private var closing: Closing?
    private var touch = Touch()
    private var lastSeen: Double?
    private var lastTime: Double?

    public init() {}

    /// One picture. `dials` are the knobs the hand drives now, with their present values: a knob
    /// moved by something else in the meantime glides back to the hand.
    public mutating func update(_ reading: HandReading?, at time: Double, dials: [Axis: Int]) -> Step {
        let elapsed = max(0, time - (lastTime ?? time))
        lastTime = time
        guard let reading else { return handMissing(at: time, elapsed: elapsed, dials: dials) }

        lastSeen = time
        let wasOpen = isOpen
        let touches = touch.meets(reading)
        let isNear = touch.isOn || Touch.isNear(reading)
        let opennessNow = isNear ? reading.outer : reading.openness
        if let openness = opennessNow {
            if openness >= Self.openAbove { isOpen = true }
            if openness <= Self.fistBelow { isOpen = false }
        }
        let waits = isOpen && fingersClose(opennessNow, at: time, elapsed: elapsed, isNew: !wasOpen,
                                           inPinch: dials[.pinch] != nil)
        guard isOpen else {
            status = .holding
            openSince = nil
            closing = nil
            defer { letGo() }
            return wasOpen ? backToOpenHand(dials: dials) : Step()
        }
        status = .moving
        let since = openSince ?? time
        openSince = since
        guard !waits else { return Step() }

        var step = Step()
        for axis in Axis.allCases {
            guard let dial = dials[axis] else {
                tracks[axis] = nil
                continue
            }
            var track = tracks[axis] ?? Track(level: Double(dial), dial: dial, start: dial)
            if track.dial != dial {
                track.level = Double(dial)
                track.dial = dial
                track.taken = nil
            }
            guard time - since >= Self.settling else {
                tracks[axis] = track
                continue
            }
            let range = ranges[axis] ?? HandRange()
            if axis == .touch {
                if touches {
                    track.level = Double(abs(dial - range.to) < abs(dial - range.from) ? range.from : range.to)
                }
                if track.settleDial() { step.dials[axis] = track.dial }
            } else if let place = Self.place(axis, of: reading), !(axis == .pinch && isNear) {
                let position = track.filter.filter(place, at: time)
                let field = Self.field(axis, coverage: coverage)
                let share = (position - field.lowerBound) / (field.upperBound - field.lowerBound)
                let target = Double(range.from) + min(1, max(0, share)) * Double(range.to - range.from)
                let taken = track.taken ?? (time, track.level - target)
                track.taken = taken
                track.level = target + taken.away * max(0, 1 - (time - taken.time) / Self.glide)
                if track.settleDial() { step.dials[axis] = track.dial }
            } else {
                // Out of sight or not meant now: later the knob glides to the hand again.
                track.letGo()
            }
            tracks[axis] = track
        }
        if let openness = opennessNow, openness >= fullOpenness * Self.fullAbove {
            whenOpen = tracks.filter { $0.key != .touch }.mapValues(\.level)
        }
        return step
    }

    /// Closing the fingers also pulls the palm down, so the knobs wait as soon as it begins. True
    /// while they wait; `isOpen` goes off when the hand stays half closed.
    private mutating func fingersClose(_ openness: Double?, at time: Double, elapsed: Double, isNew: Bool,
                                       inPinch: Bool) -> Bool
    {
        if isNew {
            fullOpenness = 0
            whenOpen = [:]
            closing = nil
        }
        if let openness {
            fullOpenness = max(openness, fullOpenness - Self.looser * elapsed)
            if openness >= fullOpenness * (inPinch ? Self.closingBelowInPinch : Self.closingBelow) {
                endWaiting(at: time)
                return false
            }
        }
        var now = closing ?? Closing(since: time, least: .infinity, leastAt: time)
        if let openness, openness < now.least - 0.03 {
            now.least = openness
            now.leastAt = time
        }
        closing = now
        if let openness, openness >= Self.openAbove {
            guard time - now.leastAt >= Self.poseTime else { return true }
            fullOpenness = openness
            endWaiting(at: time)
            return false
        }
        if time - now.since >= Self.closingTime { isOpen = false }
        return true
    }

    /// After a longer wait the knobs glide to the hand, like to a hand that just opened.
    private mutating func endWaiting(at time: Double) {
        if let closing, time - closing.since >= Self.poseTime { letGo() }
        closing = nil
    }

    /// A fist leaves the knobs where the open hand had them.
    private mutating func backToOpenHand(dials: [Axis: Int]) -> Step {
        var step = Step()
        for (axis, level) in whenOpen {
            // Turned by something else in the meantime: that value stays.
            guard var track = tracks[axis], dials[axis] == track.dial else { continue }
            track.level = level
            if track.settleDial() { step.dials[axis] = track.dial }
            tracks[axis] = track
        }
        whenOpen = [:]
        return step
    }

    /// The hand is there but turns other knobs now: these keep their values.
    public mutating func hold(at time: Double) {
        lastTime = time
        lastSeen = time
        status = .holding
        isOpen = false
        openSince = nil
        closing = nil
        whenOpen = [:]
        touch = Touch()
        letGo()
    }

    /// Ends the move at once: camera off, another slot or variation. Returns the values from
    /// before the hand came.
    public mutating func finish() -> [Axis: Int]? {
        defer {
            tracks = [:]
            status = .noHand
            isOpen = false
            openSince = nil
            lastSeen = nil
            closing = nil
            whenOpen = [:]
            touch = Touch()
        }
        return tracks.isEmpty ? nil : tracks.mapValues(\.start)
    }

    private mutating func letGo() {
        for axis in tracks.keys { tracks[axis]?.letGo() }
    }

    private mutating func handMissing(at time: Double, elapsed: Double, dials: [Axis: Int]) -> Step {
        letGo()
        openSince = nil
        closing = nil
        guard let lastSeen, time - lastSeen >= Self.goneAfter else { return Step() }
        status = .noHand
        isOpen = false
        var step = Step()
        if returnsWhenGone {
            for (axis, var track) in tracks {
                // Turned by something else on the way: that value stays.
                guard dials[axis] == track.dial else {
                    tracks[axis] = nil
                    continue
                }
                let target = Double(track.start)
                let most = elapsed / Self.returnTime * 127
                let left = target - track.level
                track.level = abs(left) <= most ? target : track.level + (left < 0 ? -most : most)
                if track.settleDial() { step.dials[axis] = track.dial }
                tracks[axis] = track
            }
            guard tracks.values.allSatisfy({ $0.dial == $0.start }) else { return step }
        }
        step.endedFrom = finish()
        return step
    }
}
