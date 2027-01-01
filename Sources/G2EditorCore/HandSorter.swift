// HandSorter.swift
// Hand Control with two hands: which knob belongs to which hand, and which hand in the picture is
// the right one. The camera gives the hands in any order → [[Docs/ui/hand-control]].

import Foundation
import G2Core

public enum Hand: String, CaseIterable, Sendable {
    case right
    case left

    public var other: Hand {
        self == .right ? .left : .right
    }
}

/// One gesture of one hand: what a morph can follow. In the second set the same gesture turns
/// another morph while the other hand holds thumb and middle finger together.
public struct HandKnob: Hashable, Sendable {
    public let hand: Hand
    public let axis: HandMorphControl.Axis
    public let isSecond: Bool

    public init(_ hand: Hand, _ axis: HandMorphControl.Axis, isSecond: Bool = false) {
        self.hand = hand
        self.axis = axis
        self.isSecond = isSecond
    }

    public static let all = [false, true].flatMap { isSecond in
        Hand.allCases.flatMap { hand in
            HandMorphControl.Axis.allCases.map { HandKnob(hand, $0, isSecond: isSecond) }
        }
    }

    var key: String {
        "\(hand.rawValue).\(axis.rawValue)" + (isSecond ? ".second" : "")
    }

    init?(key: String) {
        guard let knob = HandKnob.all.first(where: { $0.key == key }) else { return nil }
        self = knob
    }
}

/// The morph (0…7) of each gesture in use and its two ends, kept in the settings as
/// "right.vertical=0;left.tilt=3:100-20;left.touch=second".
public struct HandMorphs: Equatable, RawRepresentable, Sendable {
    public private(set) var morphs: [HandKnob: Int] = [:]
    /// Only the ranges other than 0…127.
    private var ranges: [HandKnob: HandRange] = [:]
    /// The hand whose touch of thumb and middle finger gives the other hand its second set.
    /// Without it there is no second set.
    public var switching: Hand? {
        didSet {
            guard switching != oldValue else { return }
            for knob in morphs.keys where knob.isSecond && knob.hand != switching?.other { self[knob] = nil }
            if let switching { self[HandKnob(switching, .touch)] = nil }
        }
    }

    public init(_ morphs: [HandKnob: Int] = [HandKnob(.right, .vertical): 0]) {
        for knob in HandKnob.all { self[knob] = morphs[knob] }
    }

    public init?(rawValue: String) {
        for entry in rawValue.split(separator: ";") {
            let sides = entry.split(separator: "=").map(String.init)
            guard sides.count == 2, let knob = HandKnob(key: sides[0]) else { continue }
            if knob.axis == .touch, sides[1] == "second" {
                switching = knob.hand
                continue
            }
            let values = sides[1].split(whereSeparator: { $0 == ":" || $0 == "-" }).map { Int($0) }
            guard let morph = values.first ?? nil, (0 ..< G2Morph.count).contains(morph) else { continue }
            self[knob] = morph
            if values.count == 3, let from = values[1], let to = values[2] {
                setRange(HandRange(from: from, to: to), of: knob)
            }
        }
    }

    public var rawValue: String {
        // First of all: the second set needs it.
        let first = switching.map { [HandKnob($0, .touch).key + "=second"] } ?? []
        return (first + HandKnob.all.compactMap { knob in
            morphs[knob].map { morph in
                knob.key + "=\(morph)" + (ranges[knob].map { ":\($0.from)-\($0.to)" } ?? "")
            }
        }).joined(separator: ";")
    }

    /// One morph follows one gesture: giving it to another takes it from the first.
    public subscript(knob: HandKnob) -> Int? {
        get { morphs[knob] }
        set {
            if newValue != nil, knob.axis == .touch, switching == knob.hand { switching = nil }
            if let newValue { morphs = morphs.filter { $0.key == knob || $0.value != newValue } }
            morphs[knob] = newValue
            ranges = ranges.filter { morphs[$0.key] != nil }
        }
    }

    public func range(of knob: HandKnob) -> HandRange {
        ranges[knob] ?? HandRange()
    }

    public mutating func setRange(_ range: HandRange, of knob: HandKnob) {
        guard morphs[knob] != nil else { return }
        ranges[knob] = range == HandRange() ? nil : range
    }

    /// The hands the camera has to look for.
    public var hands: Set<Hand> {
        if switching != nil || morphs.keys.contains(where: { $0.axis == .apart }) { return Set(Hand.allCases) }
        return Set(morphs.keys.map(\.hand))
    }
}

/// Tells the two hands apart. A hand keeps its name while it moves, also when the hands cross;
/// when one comes in, the one further to the right is the right hand.
public struct HandSorter {
    /// A hand does not get further than this from one picture to the next.
    static let reach = 0.3
    /// Two hands nearer than this are one hand found twice.
    static let same = 0.06

    private var last: [Hand: (x: Double, y: Double, time: Double)] = [:]

    public init() {}

    /// Places of the hands in `seen`. With one hand in use it is any hand the camera sees.
    public mutating func sort(_ seen: [HandReading], inUse: Set<Hand>, at time: Double) -> [Hand: Int] {
        last = last.filter { inUse.contains($0.key) && time - $0.value.time < HandMorphControl.goneAfter }
        var free: [Int] = []
        for index in seen.indices where free.allSatisfy({ Self.distance(seen[$0], seen[index]) > Self.same }) {
            free.append(index)
        }
        var sorted: [Hand: Int] = [:]
        let pairs = last.flatMap { hand, was in
            free.map { (hand: hand, index: $0, way: hypot(seen[$0].x - was.x, seen[$0].y - was.y)) }
        }
        for pair in pairs.sorted(by: { $0.way < $1.way }) where pair.way < Self.reach {
            guard sorted[pair.hand] == nil, free.contains(pair.index) else { continue }
            sorted[pair.hand] = pair.index
            free.removeAll { $0 == pair.index }
        }
        if inUse.count == 1, let hand = inUse.first, sorted.isEmpty {
            sorted[hand] = free.first
        } else if inUse.count == 2, !free.isEmpty {
            let all = (Array(sorted.values) + free).sorted { seen[$0].x < seen[$1].x }
            if all.count > 1 {
                sorted = [.left: all[0], .right: all[all.count - 1]]
            } else if let only = all.first {
                sorted = [seen[only].x < 0.5 ? .left : .right: only]
            }
        }
        for (hand, index) in sorted { last[hand] = (seen[index].x, seen[index].y, time) }
        return sorted
    }

    public mutating func reset() {
        last = [:]
    }

    private static func distance(_ one: HandReading, _ other: HandReading) -> Double {
        hypot(one.x - other.x, one.y - other.y)
    }
}
