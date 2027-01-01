// MotionLoop.swift
// Hand Control: the recorded move of the morph knobs, played round and round. It records the
// knobs, not the hand, so a knob turned by mouse is recorded too → [[Docs/ui/hand-control]].

import Foundation

public struct MotionLoop {
    public enum Mode: Sendable {
        case idle
        case recording
        case playing
    }

    /// How long one round takes. A recorded loop is stretched to it, so a move made freely can
    /// be put in time afterwards.
    public enum Length: Int, CaseIterable, Sendable {
        /// As long as it was recorded.
        case free = 0
        case oneBar = 1
        case twoBars = 2
        case fourBars = 4

        /// Bars of four beats; nil for a free length.
        public func seconds(bpm: Int) -> Double? {
            self == .free ? nil : Double(rawValue) * 240 / Double(max(1, bpm))
        }
    }

    struct Sample: Equatable {
        let time: Double
        let dials: [HandKnob: Int]
    }

    /// Recording ends by itself after this many seconds.
    static let longest = 120.0
    /// Two clicks in a row are no recording.
    static let shortest = 0.2

    public private(set) var mode = Mode.idle
    /// Place in the round, 0…1.
    public private(set) var position = 0.0
    /// The loop that plays, and how long it was when recorded.
    private(set) var samples: [Sample] = []
    private(set) var recorded = 0.0
    /// The recording under way. The old loop stays until this one is finished.
    private var take: [Sample] = []
    private var takeStart = 0.0
    private var lastTime = 0.0

    public init() {}

    public var isEmpty: Bool {
        samples.isEmpty
    }

    /// Seconds of the recording under way.
    public var elapsed: Double {
        mode == .recording ? max(0, lastTime - takeStart) : 0
    }

    public func seconds(length: Length, bpm: Int) -> Double {
        length.seconds(bpm: bpm) ?? recorded
    }

    public mutating func record(at time: Double) {
        mode = .recording
        take = []
        takeStart = time
        lastTime = time
        position = 0
    }

    /// Ends the recording and plays it from the start.
    public mutating func finishRecording(at time: Double) {
        guard mode == .recording else { return }
        finishRecording(at: time, lasting: time - takeStart)
    }

    private mutating func finishRecording(at time: Double, lasting seconds: Double) {
        if seconds >= Self.shortest, !take.isEmpty {
            samples = take
            recorded = seconds
            play(at: time)
        } else {
            stop()
        }
        take = []
    }

    public mutating func play(at time: Double) {
        guard !samples.isEmpty else { return stop() }
        mode = .playing
        position = 0
        lastTime = time
    }

    public mutating func stop() {
        mode = .idle
        position = 0
        take = []
    }

    public mutating func clear() {
        stop()
        samples = []
        recorded = 0
    }

    /// Called many times a second. Takes the knobs while recording; gives the knobs while playing.
    public mutating func tick(at time: Double, dials: [HandKnob: Int], length: Length, bpm: Int) -> [HandKnob: Int] {
        let step = max(0, time - lastTime)
        lastTime = time
        switch mode {
        case .idle:
            return [:]
        case .recording:
            let target = length.seconds(bpm: bpm) ?? Self.longest
            let elapsed = time - takeStart
            if elapsed < target {
                take.append(Sample(time: elapsed, dials: dials))
                return [:]
            }
            // The round began when the bar was full, not at this look.
            finishRecording(at: time, lasting: target)
            position = min(1, (elapsed - target) / target).truncatingRemainder(dividingBy: 1)
        case .playing:
            position = (position + step / seconds(length: length, bpm: bpm)).truncatingRemainder(dividingBy: 1)
        }
        return mode == .playing ? self.dials(at: position) : [:]
    }

    func dials(at position: Double) -> [HandKnob: Int] {
        let time = position * recorded
        var low = 0
        var high = samples.count
        while low < high {
            let middle = (low + high) / 2
            if samples[middle].time <= time { low = middle + 1 } else { high = middle }
        }
        return samples.isEmpty ? [:] : samples[max(0, low - 1)].dials
    }

    /// The move of one knob for the drawing: x 0…1 of the round (or of `span` seconds while
    /// recording), y 0…1 of the knob. Nothing for a knob that was not recorded.
    public func curve(_ knob: HandKnob, span: Double) -> [CGPoint] {
        let source = mode == .recording ? take : samples
        let whole = mode == .recording ? span : recorded
        guard whole > 0 else { return [] }
        // More points than the window is wide would only cost time.
        let every = max(1, source.count / 400)
        return stride(from: 0, to: source.count, by: every).compactMap { index in
            source[index].dials[knob].map {
                CGPoint(x: min(1, source[index].time / whole), y: Double($0) / 127)
            }
        }
    }
}
