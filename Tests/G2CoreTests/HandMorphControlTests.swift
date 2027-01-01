// HandMorphControlTests.swift
// Hand Control: the hand in front of the camera turns morph knobs → [[Docs/ui/hand-control]].

import G2Core
@testable import G2EditorCore
import XCTest

@MainActor
final class HandMorphControlTests: XCTestCase {
    private nonisolated static let frame = 1.0 / 30

    /// Plays pictures into the control and keeps the knobs the way the editor would.
    private struct Player {
        var control = HandMorphControl()
        var time = 0.0
        var dials: [HandMorphControl.Axis: Int] = [.vertical: 40]
        var ended: [[HandMorphControl.Axis: Int]] = []
        var changes = 0

        mutating func show(_ reading: HandReading?) {
            let step = control.update(reading, at: time, dials: dials)
            dials.merge(step.dials) { $1 }
            changes += step.dials.count
            if let from = step.endedFrom { ended.append(from) }
            time += HandMorphControlTests.frame
        }

        mutating func hold(x: Double = 0.5, y: Double, open: Bool = true, seconds: Double) {
            for _ in 0 ..< Int((seconds / HandMorphControlTests.frame).rounded()) {
                show(HandReading(x: x, y: y, openness: open ? 2 : 1))
            }
        }

        mutating func move(y from: Double, to: Double, seconds: Double) {
            let count = Int((seconds / HandMorphControlTests.frame).rounded())
            for index in 1 ... count {
                show(HandReading(x: 0.5, y: from + (to - from) * Double(index) / Double(count), openness: 2))
            }
        }

        mutating func away(seconds: Double) {
            for _ in 0 ..< Int((seconds / HandMorphControlTests.frame).rounded()) { show(nil) }
        }
    }

    /// The knob value for a height in the picture.
    private func value(at y: Double, coverage: Double = 1) -> Double {
        let field = HandMorphControl.field(.vertical, coverage: coverage)
        return min(1, max(0, (y - field.lowerBound) / (field.upperBound - field.lowerBound))) * 127
    }

    func testTheWholePictureIsTheWholeRange() throws {
        for (axis, other) in [(HandMorphControl.Axis.vertical, HandMorphControl.Axis.horizontal),
                              (.horizontal, .vertical)]
        {
            var player = Player()
            player.dials = [axis: 40]
            func hold(_ place: Double) {
                player.hold(x: axis == .horizontal ? place : 0.5, y: axis == .vertical ? place : 0.5, seconds: 1.5)
            }
            hold(0.05)
            XCTAssertEqual(player.dials[axis], 0)
            hold(0.95)
            XCTAssertEqual(player.dials[axis], 127)
            let field = HandMorphControl.field(axis, coverage: 1)
            hold((field.lowerBound + field.upperBound) / 2)
            XCTAssertEqual(try Double(XCTUnwrap(player.dials[axis])), 63.5, accuracy: 1.5)
            XCTAssertNil(player.dials[other])
        }
    }

    func testASmallerRangeNeedsASmallerMovement() throws {
        let whole = HandMorphControl.field(.vertical, coverage: 1)
        let small = HandMorphControl.field(.vertical, coverage: 0.5)
        XCTAssertEqual(small.upperBound - small.lowerBound, (whole.upperBound - whole.lowerBound) / 2, accuracy: 0.001)
        var player = Player()
        player.control.coverage = 0.5
        player.hold(y: small.upperBound, seconds: 1.5)
        XCTAssertEqual(try XCTUnwrap(player.dials[.vertical]), 127, accuracy: 1)
    }

    func testAHandThatComesInTakesTheKnobWithoutAJump() throws {
        var player = Player()
        var last = 40
        var largest = 0
        for _ in 0 ..< 45 {
            player.show(HandReading(x: 0.5, y: 0.9, openness: 2))
            largest = try max(largest, abs(XCTUnwrap(player.dials[.vertical]) - last))
            last = try XCTUnwrap(player.dials[.vertical])
        }
        XCTAssertEqual(last, 127)
        XCTAssertLessThanOrEqual(largest, 12, "glides over about ten pictures")
        XCTAssertEqual(player.control.status, .moving)
    }

    func testAFistHoldsTheValueUntilTheHandOpensAgain() throws {
        var player = Player()
        player.hold(y: 0.6, seconds: 1)
        let held = try XCTUnwrap(player.dials[.vertical])
        XCTAssertEqual(Double(held), value(at: 0.6), accuracy: 1.5)
        player.hold(y: 0.6, open: false, seconds: 0.3)
        XCTAssertEqual(player.control.status, .holding)
        player.hold(y: 0.2, open: false, seconds: 1)
        XCTAssertEqual(player.dials[.vertical], held)
        player.hold(y: 0.3, seconds: 1)
        XCTAssertEqual(try Double(XCTUnwrap(player.dials[.vertical])), value(at: 0.3), accuracy: 1.5)
    }

    /// Kuba's hand on 2027-01-01: the value fell 61, 60, 58, 50, 38, 19 while the fist closed,
    /// because closing the fingers pulls the palm down.
    func testClosingTheHandDoesNotPullTheKnobAlong() throws {
        for closingPictures in [3, 6, 9, 15] {
            for hidden in [false, true] {
                var player = Player()
                player.hold(y: 0.5, seconds: 1)
                let open = try XCTUnwrap(player.dials[.vertical])
                var least = open
                for index in 1 ... closingPictures {
                    let share = Double(index) / Double(closingPictures)
                    // Fingertips often vanish behind the closing hand.
                    let openness = hidden && share > 0.4 ? nil : 2 - share
                    player.show(HandReading(x: 0.5, y: 0.5 - 0.2 * share, openness: openness))
                    least = try min(least, XCTUnwrap(player.dials[.vertical]))
                }
                player.hold(y: 0.3, open: false, seconds: 1)
                XCTAssertEqual(player.control.status, .holding)
                XCTAssertEqual(try XCTUnwrap(player.dials[.vertical]), open, accuracy: 2,
                               "\(closingPictures) pictures, hidden \(hidden)")
                XCTAssertGreaterThan(least, open - 15, "it waits early, not only at the fist")
            }
        }
    }

    func testAHalfClosedHandThatStaysIsAFist() throws {
        var player = Player()
        player.hold(y: 0.5, seconds: 1)
        let open = player.dials[.vertical]
        for _ in 0 ..< 15 { player.show(HandReading(x: 0.5, y: 0.4, openness: 1.4)) }
        XCTAssertEqual(player.control.status, .holding)
        XCTAssertEqual(try XCTUnwrap(player.dials[.vertical]), try XCTUnwrap(open), accuracy: 1)
    }

    /// A hand turned a little looks less open. It goes on after a moment.
    func testALooserOpenHandKeepsTurning() throws {
        var player = Player()
        player.hold(y: 0.3, seconds: 1)
        for _ in 0 ..< 45 { player.show(HandReading(x: 0.5, y: 0.6, openness: 1.6)) }
        XCTAssertEqual(player.control.status, .moving)
        XCTAssertEqual(try Double(XCTUnwrap(player.dials[.vertical])), value(at: 0.6), accuracy: 2)
    }

    /// In a quick move the fingertips blur for a picture or two.
    func testAPictureWithoutFingertipsDoesNotSlowAQuickHand() throws {
        var player = Player()
        player.hold(y: 0.3, seconds: 1)
        for index in 1 ... 12 {
            player.show(HandReading(x: 0.5, y: 0.3 + 0.03 * Double(index), openness: index % 4 == 0 ? nil : 2))
        }
        player.hold(y: 0.66, seconds: 0.1)
        XCTAssertEqual(try Double(XCTUnwrap(player.dials[.vertical])), value(at: 0.66), accuracy: 6)
    }

    func testEachGestureTurnsItsOwnKnobAllAtOnce() {
        var player = Player()
        player.dials = [.vertical: 40, .horizontal: 40, .pinch: 40, .tilt: 40, .distance: 40]
        func look(pinch: Double?, tilt: Double, size: Double) {
            for _ in 0 ..< 45 {
                player.show(HandReading(x: 0.5, y: 0.48, openness: 2, pinch: pinch, tilt: tilt, size: size))
            }
        }
        look(pinch: 0.05, tilt: -50, size: 0.1)
        XCTAssertEqual([player.dials[.pinch], player.dials[.tilt], player.dials[.distance]], [0, 0, 0])
        look(pinch: 1.3, tilt: 50, size: 0.5)
        XCTAssertEqual([player.dials[.pinch], player.dials[.tilt], player.dials[.distance]], [127, 127, 127])
        XCTAssertEqual(player.dials[.vertical].map { abs($0 - 63) <= 1 }, true, "the others do not touch it")
        look(pinch: nil, tilt: 0, size: 0.5)
        XCTAssertEqual(player.dials[.pinch], 127, "a thumb out of sight leaves the knob alone")
        XCTAssertEqual(player.dials[.tilt].map { abs($0 - 63) <= 1 }, true)
    }

    func testTheEndsOfAGestureCanBeMovedAndReversed() {
        var player = Player()
        player.control.ranges = [.vertical: HandRange(from: 100, to: 20)]
        player.hold(y: 0.1, seconds: 1)
        XCTAssertEqual(player.dials[.vertical], 100)
        player.hold(y: 0.95, seconds: 1)
        XCTAssertEqual(player.dials[.vertical].map { abs($0 - 20) <= 1 }, true)
        player.hold(y: 0.48, seconds: 1)
        XCTAssertEqual(player.dials[.vertical].map { abs($0 - 60) <= 1 }, true)
    }

    private func touch(_ gap: Double, outer: Double = 1.9, pinch: Double? = 0.8, y: Double = 0.48) -> HandReading {
        // The middle finger bends to the thumb, the outer two stay out.
        HandReading(x: 0.5, y: y, openness: gap < 0.4 ? 1.5 : 2, pinch: pinch, touch: gap, outer: outer)
    }

    func testEachTouchOfThumbAndMiddleFingerSwitchesOnce() throws {
        var player = Player()
        player.dials = [.vertical: 40, .touch: 0]
        func show(_ reading: HandReading, pictures: Int) {
            for _ in 0 ..< pictures { player.show(reading) }
        }
        show(touch(0.9), pictures: 30)
        XCTAssertEqual(player.dials[.touch], 0)
        show(touch(0.1), pictures: 30)
        XCTAssertEqual(player.dials[.touch], 127)
        XCTAssertTrue(player.control.isTouching)
        XCTAssertEqual(player.control.status, .moving, "a touch is not a fist")
        show(touch(0.35), pictures: 10)
        XCTAssertTrue(player.control.isTouching, "fingers that tremble do not switch again")
        show(touch(0.9), pictures: 10)
        XCTAssertEqual(player.dials[.touch], 127, "it stays when the fingers part")
        show(touch(0.1), pictures: 10)
        XCTAssertEqual(player.dials[.touch], 0)
        XCTAssertEqual(try Double(XCTUnwrap(player.dials[.vertical])), value(at: 0.48), accuracy: 1)
    }

    func testAFistAPinchAndOneWrongPictureAreNoTouch() {
        var player = Player()
        player.dials = [.touch: 0]
        for _ in 0 ..< 20 { player.show(touch(0.9)) }
        for _ in 0 ..< 20 { player.show(touch(0.1, pinch: 0.1)) }
        for _ in 0 ..< 20 { player.show(touch(0.9)) }
        for _ in 0 ..< 2 { player.show(touch(0.1)) }
        for _ in 0 ..< 20 { player.show(touch(0.9)) }
        for _ in 0 ..< 20 { player.show(HandReading(x: 0.5, y: 0.5, openness: 1, pinch: 0.5, touch: 0.1, outer: 1)) }
        XCTAssertEqual(player.dials[.touch], 0)
        XCTAssertFalse(player.control.isTouching)
    }

    func testAKnobWhoseGestureComesBackGlidesToTheHand() throws {
        var player = Player()
        player.dials = [.apart: 40]
        func show(_ apart: Double?, pictures: Int) {
            for _ in 0 ..< pictures { player.show(HandReading(x: 0.5, y: 0.5, openness: 2, apart: apart)) }
        }
        show(0.1, pictures: 30)
        XCTAssertEqual(player.dials[.apart], 0)
        show(nil, pictures: 30)
        XCTAssertEqual(player.dials[.apart], 0)
        show(0.8, pictures: 2)
        XCTAssertLessThan(try XCTUnwrap(player.dials[.apart]), 40, "no jump")
        show(0.8, pictures: 30)
        XCTAssertEqual(player.dials[.apart], 127)
    }

    func testAFistInDaylightBetweenTheLimitsKeepsItsState() {
        var player = Player()
        player.hold(y: 0.4, seconds: 0.3)
        player.show(HandReading(x: 0.5, y: 0.4, openness: 1.4))
        XCTAssertEqual(player.control.status, .moving)
        player.show(HandReading(x: 0.5, y: 0.4, openness: 1.1))
        player.show(HandReading(x: 0.5, y: 0.4, openness: 1.4))
        XCTAssertEqual(player.control.status, .holding)
        player.show(HandReading(x: 0.5, y: 0.4, openness: nil))
        XCTAssertEqual(player.control.status, .holding)
    }

    func testAHandLostForAMomentKeepsTheKnob() throws {
        var player = Player()
        player.hold(y: 0.4, seconds: 1)
        let value = player.dials[.vertical]
        player.away(seconds: 0.4)
        XCTAssertEqual(player.dials[.vertical], value)
        player.hold(y: 0.4, seconds: 0.5)
        XCTAssertEqual(try XCTUnwrap(player.dials[.vertical]), try XCTUnwrap(value), accuracy: 1)
        XCTAssertTrue(player.ended.isEmpty)
    }

    func testWhenTheHandIsGoneTheValueStaysAndTheMoveEndsOnce() throws {
        var player = Player()
        player.hold(y: 0.4, seconds: 0.3)
        player.move(y: 0.4, to: 0.6, seconds: 0.5)
        player.hold(y: 0.6, seconds: 0.5)
        let value = try XCTUnwrap(player.dials[.vertical])
        player.away(seconds: 3)
        XCTAssertEqual(player.dials[.vertical], value)
        XCTAssertEqual(player.ended, [[.vertical: 40]])
        XCTAssertEqual(player.control.status, .noHand)
    }

    func testReturnBringsTheKnobBackSmoothly() {
        var player = Player()
        player.control.returnsWhenGone = true
        player.hold(y: 0.4, seconds: 0.3)
        player.move(y: 0.4, to: 0.6, seconds: 0.5)
        player.hold(y: 0.6, seconds: 0.5)
        let before = player.changes
        player.away(seconds: 2)
        XCTAssertEqual(player.dials[.vertical], 40)
        XCTAssertGreaterThan(player.changes - before, 3)
        XCTAssertEqual(player.ended, [[.vertical: 40]])
    }

    func testAKnobTurnedByMouseGlidesBackToTheHand() throws {
        var player = Player()
        player.hold(y: 0.4, seconds: 1)
        player.dials[.vertical] = 120
        player.show(HandReading(x: 0.5, y: 0.4, openness: 2))
        XCTAssertGreaterThan(try XCTUnwrap(player.dials[.vertical]), 100)
        player.hold(y: 0.4, seconds: 1)
        XCTAssertEqual(try Double(XCTUnwrap(player.dials[.vertical])), value(at: 0.4), accuracy: 1.5)
    }

    func testTheTwoDirectionsMoveTheirOwnKnobs() throws {
        var player = Player()
        player.dials = [.vertical: 40, .horizontal: 40]
        player.hold(x: 0.2, y: 0.5, seconds: 1)
        let height = try XCTUnwrap(player.dials[.vertical])
        let side = try XCTUnwrap(player.dials[.horizontal])
        player.hold(x: 0.8, y: 0.5, seconds: 1)
        XCTAssertEqual(player.dials[.vertical], height)
        XCTAssertGreaterThan(try XCTUnwrap(player.dials[.horizontal]), side + 80)
    }

    /// A resting hand is never still for the camera. The knob may creep by one, not flutter.
    func testATremblingHandDoesNotFlutterTheKnob() {
        var seed: UInt64 = 1
        for hand in 0 ..< 200 {
            var player = Player()
            player.hold(y: 0.5, seconds: 1)
            player.changes = 0
            for _ in 0 ..< 300 {
                seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                let noise = (Double(seed >> 40) / Double(1 << 24) - 0.5) * 0.006
                player.show(HandReading(x: 0.5, y: 0.5 + noise, openness: 2))
            }
            XCTAssertLessThanOrEqual(player.changes, 2, "hand \(hand), ten seconds")
        }
    }

    /// The filter may not add much to the 70–90 ms of the camera itself.
    func testTheFilterFollowsAQuickHandClosely() {
        var filter = OneEuroFilter()
        var behind = 0.0
        for index in 0 ..< 30 {
            let time = Double(index) * Self.frame
            behind = time - filter.filter(time, at: time) // one height of the picture a second
        }
        XCTAssertLessThan(behind, 0.035)
    }

    // MARK: - The hand in the picture

    func testAnOpenHandAndAFistReadTheSameAtAnyDistance() throws {
        func hand(size: Double, fingers: Double) throws -> HandReading {
            let wrist = CGPoint(x: 0.25, y: 0.2)
            let knuckles = [-0.3, -0.1, 0.1, 0.3].map { CGPoint(x: 0.25 + $0 * size, y: 0.2 + size) }
            let tips = [-0.4, -0.1, 0.1, 0.4].map { CGPoint(x: 0.25 + $0 * size, y: 0.2 + size * fingers) }
            return try XCTUnwrap(HandReading(wrist: wrist, knuckles: knuckles, outerTips: tips, aspect: 4.0 / 3))
        }
        for size in [0.1, 0.4] {
            XCTAssertGreaterThan(try XCTUnwrap(hand(size: size, fingers: 1.9).openness), HandMorphControl.openAbove)
            XCTAssertLessThan(try XCTUnwrap(hand(size: size, fingers: 0.8).openness), HandMorphControl.fistBelow)
        }
        // On the left of the camera picture is on the right for the player.
        XCTAssertEqual(try hand(size: 0.2, fingers: 2).x, 0.75, accuracy: 0.001)
    }

    func testPinchAndTiltAreReadFromTheJoints() throws {
        func hand(thumb: CGPoint, lean: Double) throws -> HandReading {
            // Lean to the right of the player = to the left of the camera picture.
            let knuckles = [-0.03, -0.01, 0.01, 0.03].map { CGPoint(x: 0.5 + $0 - lean, y: 0.5) }
            return try XCTUnwrap(HandReading(wrist: CGPoint(x: 0.5, y: 0.3), knuckles: knuckles, outerTips: [],
                                             thumb: thumb, index: CGPoint(x: 0.5, y: 0.6), aspect: 1))
        }
        let touching = try hand(thumb: CGPoint(x: 0.5, y: 0.6), lean: 0)
        XCTAssertEqual(try XCTUnwrap(touching.pinch), 0, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(touching.tilt), 0, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(touching.size), 0.2, accuracy: 0.01)
        XCTAssertNil(touching.openness)
        let wide = try hand(thumb: CGPoint(x: 0.7, y: 0.6), lean: 0.2)
        XCTAssertGreaterThan(try XCTUnwrap(wide.pinch), 0.6)
        XCTAssertEqual(try XCTUnwrap(wide.tilt), 45, accuracy: 0.5)
    }

    // MARK: - Two hands

    private func palm(_ x: Double, _ y: Double = 0.5) -> HandReading {
        HandReading(x: x, y: y, openness: 2)
    }

    func testWithOneHandInUseAnyHandPlays() {
        var sorter = HandSorter()
        XCTAssertEqual(sorter.sort([palm(0.2)], inUse: [.right], at: 0), [.right: 0])
        XCTAssertEqual(sorter.sort([palm(0.8), palm(0.22)], inUse: [.right], at: 0.03), [.right: 1], "it stays")
        XCTAssertEqual(sorter.sort([], inUse: [.right], at: 0.06), [:])
    }

    func testTwoHandsKeepTheirNamesWhenTheyCross() {
        var sorter = HandSorter()
        XCTAssertEqual(sorter.sort([palm(0.7), palm(0.3)], inUse: [.left, .right], at: 0), [.right: 0, .left: 1])
        for step in 1 ... 20 {
            let way = Double(step) * 0.02
            let hands = [palm(0.3 + way, 0.3), palm(0.7 - way, 0.7)]
            XCTAssertEqual(sorter.sort(hands, inUse: [.left, .right], at: Double(step) * 0.033), [.left: 0, .right: 1])
        }
    }

    func testASecondHandPutsBothInOrder() {
        var sorter = HandSorter()
        XCTAssertEqual(sorter.sort([palm(0.4)], inUse: [.left, .right], at: 0), [.left: 0])
        XCTAssertEqual(sorter.sort([palm(0.4), palm(0.1)], inUse: [.left, .right], at: 0.03), [.right: 0, .left: 1])
        XCTAssertEqual(sorter.sort([palm(0.4), palm(0.41)], inUse: [.left, .right], at: 0.06), [.right: 0],
                       "one hand found twice")
    }

    func testTheMorphsOfTheGesturesSurviveTheSettings() {
        var morphs = HandMorphs([.vertical: 0, HandKnob(.left, .pinch): 3, HandKnob(.left, .tilt): 7])
        XCTAssertEqual(HandMorphs(rawValue: morphs.rawValue), morphs)
        XCTAssertEqual(morphs.hands, [.left, .right])
        morphs[.horizontal] = 3
        XCTAssertNil(morphs[HandKnob(.left, .pinch)], "one morph follows one gesture")
        morphs[.horizontal] = nil
        XCTAssertEqual(morphs.morphs.count, 2)
        XCTAssertEqual(HandMorphs(rawValue: ""), HandMorphs([:]))
        XCTAssertEqual(HandMorphs(rawValue: "right.vertical=9;nose.tilt=1;left.tilt=2"), HandMorphs([HandKnob(.left, .tilt): 2]))
    }

    func testRangesAndTheSecondSetSurviveTheSettings() {
        let second = HandKnob(.right, .vertical, isSecond: true)
        var morphs = HandMorphs([.vertical: 0, HandKnob(.left, .touch): 5])
        morphs.setRange(HandRange(from: 100, to: 20), of: .vertical)
        morphs.switching = .left
        XCTAssertNil(morphs[HandKnob(.left, .touch)], "the touch now gives the second set")
        morphs[second] = 4
        XCTAssertEqual(HandMorphs(rawValue: morphs.rawValue), morphs)
        XCTAssertEqual(HandMorphs(rawValue: morphs.rawValue)?.range(of: .vertical), HandRange(from: 100, to: 20))
        XCTAssertEqual(HandMorphs([second: 1]).hands, [.right])
        XCTAssertEqual(morphs.hands, [.left, .right], "the other hand has to be seen too")
        morphs[HandKnob(.left, .touch)] = 5
        XCTAssertNil(morphs.switching)
        XCTAssertNil(morphs[second], "no second set without the touch")
        XCTAssertEqual(HandMorphs([HandKnob(.right, .apart): 1]).hands, [.left, .right])
    }

    // MARK: - The knob in the patch

    private func makeState() -> PatchState {
        let state = PatchState()
        state.undoManager.groupsByEvent = false
        state.slots = [G2Patch()]
        return state
    }

    func testTheWholeMoveOfTheHandIsOneUndoStep() {
        let state = makeState()
        state.slots[0].setMorphDial(0, in: 0, value: 10)
        var sent: [Int] = []
        state.onPatchSettingChange = { _, module, param, value, variation in
            XCTAssertEqual([module, param, variation], [1, 0, 0])
            sent.append(value)
        }
        for value in [20, 30, 45] { state.playMorphDial(0, value: value, slot: 0) }
        XCTAssertFalse(state.undoManager.canUndo)
        state.undoManager.beginUndoGrouping()
        state.registerMorphMove(0, from: 10, slot: 0, variation: 0)
        state.undoManager.endUndoGrouping()
        XCTAssertEqual(state.slots[0].morphDial(0, in: 0), 45)

        state.undoManager.undo()
        XCTAssertEqual(state.slots[0].morphDial(0, in: 0), 10)
        state.undoManager.redo()
        XCTAssertEqual(state.slots[0].morphDial(0, in: 0), 45)
        XCTAssertEqual(sent, [20, 30, 45, 10, 45])
    }

    func testAMoveThatEndedWhereItBeganLeavesNoUndoStep() {
        let state = makeState()
        state.registerMorphMove(0, from: state.slots[0].morphDial(0, in: 0), slot: 0, variation: 0)
        XCTAssertFalse(state.undoManager.canUndo)
    }
}
