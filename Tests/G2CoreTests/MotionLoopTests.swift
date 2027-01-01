// MotionLoopTests.swift
// Hand Control: the recorded move of the morph knobs, and who holds the knobs while it plays
// → [[Docs/ui/hand-control]].

import G2Core
@testable import G2EditorCore
import XCTest

@MainActor
final class MotionLoopTests: XCTestCase {
    private let step = 1.0 / 60

    /// Records a ramp 0…100 over `seconds`.
    private func ramp(_ seconds: Double, length: MotionLoop.Length = .free, bpm: Int = 120) -> (MotionLoop, Double) {
        var loop = MotionLoop()
        var time = 10.0
        loop.record(at: time)
        while time < 10 + seconds - step / 2 {
            _ = loop.tick(at: time, dials: [.vertical: Int((time - 10) / seconds * 100)], length: length, bpm: bpm)
            time += step
        }
        return (loop, time)
    }

    func testTheLoopPlaysWhatWasRecordedRoundAndRound() throws {
        var (loop, time) = ramp(2)
        loop.finishRecording(at: time)
        XCTAssertEqual(loop.mode, .playing)
        for round in 0 ..< 3 {
            for place in [0.25, 0.75] {
                var copy = loop
                let dials = copy.tick(at: time + (Double(round) + place) * 2, dials: [:], length: .free, bpm: 120)
                XCTAssertEqual(try Double(XCTUnwrap(dials[.vertical])), place * 100, accuracy: 2)
            }
        }
    }

    func testTheLoopKeepsTimeOverManyRounds() {
        var (loop, start) = ramp(2)
        loop.finishRecording(at: start)
        let begin = start
        // An uneven clock, as when the computer is busy.
        for index in 1 ... 6000 {
            start = begin + Double(index) * step + (index % 7 == 0 ? 0.009 : 0)
            _ = loop.tick(at: start, dials: [:], length: .oneBar, bpm: 120)
        }
        let rounds = (start - begin) / 2
        XCTAssertEqual(loop.position, rounds.truncatingRemainder(dividingBy: 1), accuracy: 0.001)
    }

    func testARecordingInBarsEndsByItselfAndGoesOnPlaying() {
        // Two bars at 120 = four seconds.
        var (loop, time) = ramp(4, length: .twoBars)
        XCTAssertEqual(loop.mode, .recording)
        _ = loop.tick(at: time + 0.1, dials: [.vertical: 100], length: .twoBars, bpm: 120)
        XCTAssertEqual(loop.mode, .playing)
        XCTAssertEqual(loop.recorded, 4)
        XCTAssertEqual(loop.position, 0.1 / 4, accuracy: 0.001)
        time += 0.1
        _ = loop.tick(at: time + 1, dials: [:], length: .twoBars, bpm: 60)
        XCTAssertEqual(loop.position, 0.1 / 4 + 1.0 / 8, accuracy: 0.001, "half the tempo, half the speed")
    }

    func testAFreeMoveCanBePutInTimeAfterwards() {
        var (loop, time) = ramp(3)
        loop.finishRecording(at: time)
        XCTAssertEqual(loop.seconds(length: .free, bpm: 120), 3, accuracy: 0.02)
        XCTAssertEqual(loop.seconds(length: .oneBar, bpm: 120), 2)
        let dials = loop.tick(at: time + 1, dials: [:], length: .oneBar, bpm: 120)
        XCTAssertEqual(try Double(XCTUnwrap(dials[.vertical])), 50, accuracy: 2)
    }

    func testTwoClicksInARowKeepTheOldLoop() {
        var (loop, time) = ramp(1)
        loop.finishRecording(at: time)
        loop.record(at: time + 1)
        _ = loop.tick(at: time + 1.05, dials: [.vertical: 5], length: .free, bpm: 120)
        loop.finishRecording(at: time + 1.1)
        XCTAssertEqual(loop.mode, .idle)
        XCTAssertEqual(loop.recorded, 1, accuracy: 0.02)
        loop.clear()
        loop.play(at: time + 2)
        XCTAssertEqual(loop.mode, .idle, "nothing to play")
    }

    func testAForgottenRecordingEnds() {
        let (loop, time) = ramp(1)
        var forgotten = loop
        _ = forgotten.tick(at: time + MotionLoop.longest, dials: [:], length: .free, bpm: 120)
        XCTAssertEqual(forgotten.mode, .playing)
        XCTAssertEqual(forgotten.recorded, MotionLoop.longest)
    }

    // MARK: - In the patch

    private var state: PatchState!
    private var player: HandMorphPlayer!
    private var time = 100.0

    private func start(_ settings: HandMorphPlayer.Settings = .init()) {
        state = PatchState()
        state.undoManager.groupsByEvent = false
        state.slots = [G2Patch(), G2Patch()]
        state.slots[0].setMorphDial(0, in: 0, value: 30)
        player = HandMorphPlayer()
        player.use(settings, state: state)
    }

    private var dial: Int { state.slots[0].morphDial(0, in: 0) }

    private func undoable(_ body: () -> Void) {
        state.undoManager.beginUndoGrouping()
        body()
        state.undoManager.endUndoGrouping()
    }

    /// The knob goes 30 → 90 in one second, turned by mouse, and the loop plays.
    private func recordMove() {
        player.record(at: time)
        for index in 0 ..< 60 {
            state.playMorphDial(0, value: 30 + index, slot: 0)
            player.tick(at: time)
            time += step
        }
        player.finishRecording(at: time)
    }

    func testTheLoopTurnsTheKnobAndIsOneUndoStep() {
        start()
        recordMove()
        XCTAssertEqual(player.loopMode, .playing)
        time += 0.5
        player.tick(at: time)
        XCTAssertEqual(Double(dial), 60, accuracy: 2)
        XCTAssertFalse(state.undoManager.canUndo)
        undoable { player.stopLoop() }
        XCTAssertEqual(Double(dial), 60, accuracy: 2, "stop leaves the knob where it is")
        state.undoManager.undo()
        XCTAssertEqual(dial, 30)
        XCTAssertFalse(state.undoManager.canUndo)
        XCTAssertTrue(player.hasLoop)
    }

    func testAnOpenHandTakesTheKnobAndAFistGivesItBack() {
        start(.init(returnsWhenGone: true))
        recordMove()
        func look(_ openness: Double?, seconds: Double) {
            for _ in 0 ..< Int(seconds * 60) {
                player.show(openness.map { [HandReading(x: 0.5, y: 0.5, openness: $0)] } ?? [], at: time)
                player.tick(at: time)
                time += step
            }
        }
        look(2, seconds: 0.7)
        let taken = dial
        XCTAssertEqual(Double(taken), 68, accuracy: 3, "where the hand is")
        look(2, seconds: 0.7)
        XCTAssertEqual(dial, taken, "a hand that stands still holds the knob")
        look(1, seconds: 0.35)
        XCTAssertNotEqual(dial, taken, "the loop has it again")
        look(2, seconds: 0.2)
        look(nil, seconds: 1.3)
        XCTAssertEqual(player.status(.right), .noHand)
        XCTAssertEqual(player.loopMode, .playing)
        XCTAssertFalse(state.undoManager.canUndo, "the hand is part of the loop's own step")
        undoable { player.stopLoop() }
        state.undoManager.undo()
        XCTAssertEqual(dial, 30)
    }

    func testAnotherSlotStopsTheLoopAndUndoesInTheRightPlace() {
        start()
        recordMove()
        time += 0.5
        player.tick(at: time)
        state.selectedSlot = 1
        undoable { player.tick(at: time + step) }
        XCTAssertEqual(player.loopMode, .idle)
        XCTAssertEqual(state.slots[1].morphDial(0, in: 0), G2Patch().morphDial(0, in: 0))
        state.undoManager.undo()
        XCTAssertEqual(dial, 30)
    }

    func testTheLoopTurnsOnlyTheKnobsItHas() {
        start()
        recordMove()
        undoable { player.stopLoop() }
        player.use(.init(morphs: HandMorphs([.horizontal: 3])), state: state)
        let before = state.slots[0]
        player.play(at: time)
        player.tick(at: time + 0.5)
        XCTAssertEqual(state.slots[0].morphDial(3, in: 0), before.morphDial(3, in: 0))
        player.use(.init(morphs: HandMorphs([:])), state: state)
        player.record(at: time)
        XCTAssertEqual(player.loopMode, .idle)
    }

    /// The loop keeps turning the knob of one hand while the other hand plays.
    func testEachHandTakesOnlyItsOwnKnobs() {
        start(.init(morphs: HandMorphs([.vertical: 0, HandKnob(.left, .vertical): 1])))
        recordMove()
        let left = HandReading(x: 0.2, y: 0.7, openness: 2)
        var loopValues: Set<Int> = []
        for _ in 0 ..< 60 {
            player.show([left], at: time)
            player.tick(at: time)
            loopValues.insert(dial)
            time += step
        }
        XCTAssertEqual(player.status(.left), .moving)
        XCTAssertEqual(player.status(.right), .noHand)
        XCTAssertGreaterThan(loopValues.count, 20, "the loop turns the knob of the right hand")
        XCTAssertEqual(Double(state.slots[0].morphDial(1, in: 0)), 110, accuracy: 3, "the left hand has its own")
    }

    func testTwoHandsTurnTheirKnobsAtOnceAndEachMoveIsItsOwnUndoStep() {
        start(.init(morphs: HandMorphs([.vertical: 0, .horizontal: 2, HandKnob(.left, .tilt): 1])))
        let before = (0 ..< 3).map { state.slots[0].morphDial($0, in: 0) }
        func look(_ hands: [HandReading], seconds: Double) {
            undoable {
                for _ in 0 ..< Int(seconds * 60) {
                    player.show(hands, at: time)
                    time += step
                }
            }
        }
        let right = HandReading(x: 0.7, y: 0.78, openness: 2)
        let left = HandReading(x: 0.3, y: 0.5, openness: 2, tilt: 35)
        look([right, left], seconds: 1)
        XCTAssertEqual(dial, 127)
        XCTAssertEqual(state.slots[0].morphDial(1, in: 0), 127)
        XCTAssertEqual(Double(state.slots[0].morphDial(2, in: 0)), 97, accuracy: 2)
        look([right], seconds: 1)
        state.undoManager.undo()
        XCTAssertEqual(state.slots[0].morphDial(1, in: 0), before[1])
        XCTAssertEqual(dial, 127, "the right hand still holds its knobs")
    }

    func testTheTouchOfOneHandGivesTheOtherItsSecondSet() {
        var morphs = HandMorphs([.vertical: 0])
        morphs.switching = .left
        morphs[HandKnob(.right, .vertical, isSecond: true)] = 1
        morphs[HandKnob(.right, .apart)] = 2
        start(.init(morphs: morphs))
        func look(y: Double, touch: Double, leftOpen: Bool = true) {
            for _ in 0 ..< 60 {
                player.show([HandReading(x: 0.9, y: y, openness: 2),
                             HandReading(x: 0.1, y: 0.5, openness: leftOpen ? 2 : 1, pinch: 0.8, touch: touch,
                                         outer: leftOpen ? 1.9 : 1)], at: time)
                time += step
            }
        }
        func morph(_ index: Int) -> Int { state.slots[0].morphDial(index, in: 0) }
        undoable { look(y: 0.9, touch: 0.9) }
        let untouched = morph(1)
        XCTAssertEqual(dial, 127)
        XCTAssertEqual(morph(2), 127, "hands wide apart")
        XCTAssertNil(player.onSecondSet)
        undoable {
            look(y: 0.9, touch: 0.1)
            look(y: 0.1, touch: 0.1)
        }
        XCTAssertEqual(player.onSecondSet, .right)
        XCTAssertEqual(dial, 127, "the first set waits")
        XCTAssertEqual(morph(1), 0)
        undoable { look(y: 0.1, touch: 0.9) }
        XCTAssertEqual(dial, 0, "back on the first set")
        XCTAssertEqual(morph(1), 0)
        undoable { player.finish() }
        state.undoManager.undo()
        XCTAssertEqual(morph(1), untouched)
    }
}

/// Short names for the knobs of the right hand.
extension HandKnob {
    static let vertical = HandKnob(.right, .vertical)
    static let horizontal = HandKnob(.right, .horizontal)
}
