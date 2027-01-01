// LevelHistoryTests.swift
// What the Levels window remembers: the last 30 seconds, clips, peaks per variation, order.

@testable import G2Core
@testable import G2EditorCore
import XCTest

final class LevelHistoryTests: XCTestCase {
    private typealias History = G2LevelHistory
    private let mixer = CanvasModule(area: .voice, moduleID: 1)
    private let output = CanvasModule(area: .voice, moduleID: 2)
    private let effectOutput = CanvasModule(area: .fx, moduleID: 1)

    /// Mix4-1B and 2-Out in Voice, 2-Out in FX, and an oscillator that has no meter.
    private func makePatch(name: String = "One") -> G2Patch {
        var patch = G2Patch()
        patch.name = name
        patch.voiceModules = [G2Module(id: 1, typeID: 19, area: .voice), G2Module(id: 2, typeID: 4, area: .voice),
                              G2Module(id: 3, typeID: 7, area: .voice)]
        patch.fxModules = [G2Module(id: 1, typeID: 4, area: .fx)]
        patch.voiceModules[0].label = "MixL"
        return patch
    }

    private func record(_ history: inout History, _ patch: G2Patch, _ module: CanvasModule,
                        _ values: [Int], at time: Double)
    {
        history.record([G2MeterReading(area: module.area, moduleID: module.moduleID, values: values)],
                       patch: patch, signature: G2VisualLayout.signature(of: patch), at: time)
    }

    private func row(_ history: History, _ patch: G2Patch, _ module: CanvasModule) throws -> History.Row {
        try XCTUnwrap(history.rows(for: patch).first { $0.id == module })
    }

    func testEveryModuleWithAMeterHasARow() {
        let rows = History().rows(for: makePatch())
        XCTAssertEqual(rows.map(\.id), [mixer, output, effectOutput])
        XCTAssertEqual(rows.map(\.name), ["MixL", "2-Out", "2-Out"])
        XCTAssertEqual(rows.map(\.levels), [[0], [0, 0], [0, 0]])
        XCTAssertTrue(rows.allSatisfy { $0.isReported && $0.peak == 0 && $0.clips == 0 })
    }

    func testLevelStandsUntilTheNextReportAndLeavesAfterHalfAMinute() throws {
        var history = History()
        let patch = makePatch()
        record(&history, patch, output, [5, 9], at: 100)
        history.advance(to: 101.1, variation: 0)
        XCTAssertEqual(try row(history, patch, output).history.suffix(4), [0, 9, 9, 9])
        XCTAssertEqual(try row(history, patch, output).levels, [5, 9])

        record(&history, patch, output, [0, 0], at: 101.2)
        XCTAssertEqual(try row(history, patch, output).peak, 9)
        history.advance(to: 101.2 + 31, variation: 0)
        XCTAssertEqual(try row(history, patch, output).peak, 0)
    }

    func testClipsAreCountedWhenTheyBegin() throws {
        var history = History()
        let patch = makePatch()
        // 0x40 is the clip flag; the level under it may be low.
        for (index, value) in [3, 0x45, 0x45, 4, 13, 2].enumerated() {
            record(&history, patch, mixer, [value], at: Double(index) * 0.05)
        }
        XCTAssertEqual(try row(history, patch, mixer).clips, 2)
        XCTAssertEqual(try row(history, patch, mixer).peak, 13)
    }

    /// The mark stays lit for a second, so a longer one stands for more than one overload.
    func testALongClipCountsOnceASecond() throws {
        var history = History()
        let patch = makePatch()
        record(&history, patch, mixer, [15], at: 0)
        for time in stride(from: 0.1, through: 3.45, by: 0.1) {
            history.advance(to: time, variation: 0)
        }
        XCTAssertEqual(try row(history, patch, mixer).clips, 4)
        history.advance(to: 60, variation: 0)
        XCTAssertEqual(try row(history, patch, mixer).clips, 30)
    }

    func testPeaksBelongToTheVariationThatPlays() throws {
        var history = History()
        var patch = makePatch()
        record(&history, patch, mixer, [6], at: 0)
        record(&history, patch, mixer, [7], at: 1)
        patch.setActiveVariation(3)
        record(&history, patch, mixer, [14], at: 1.05)
        XCTAssertEqual(try row(history, patch, mixer).variationPeaks, [7, 0, 0, 0, 0, 0, 0, 0],
                       "right after the change the meters still show the old sound")
        record(&history, patch, mixer, [3], at: 1.2)
        record(&history, patch, mixer, [4], at: 2)
        XCTAssertEqual(try row(history, patch, mixer).variationPeaks, [7, 0, 0, 4, 0, 0, 0, 0])
        patch.setActiveVariation(8)
        record(&history, patch, mixer, [9], at: 3)
        record(&history, patch, mixer, [9], at: 4)
        XCTAssertEqual(try row(history, patch, mixer).variationPeaks, [7, 0, 0, 4, 0, 0, 0, 0])
    }

    /// The clip mark of the variation before is still lit when the next one plays.
    func testAnOldMarkDoesNotReachTheNextVariation() throws {
        var history = History()
        var patch = makePatch()
        for time in [0.0, 0.5, 1.5] {
            record(&history, patch, mixer, [0x49], at: time)
        }
        patch.setActiveVariation(1)
        record(&history, patch, mixer, [0x45], at: 1.6)
        record(&history, patch, mixer, [0x45], at: 2.2)
        record(&history, patch, mixer, [5], at: 2.5)
        record(&history, patch, mixer, [6], at: 4)
        XCTAssertEqual(try row(history, patch, mixer).variationPeaks.prefix(2), [12, 6])
        record(&history, patch, mixer, [0x46], at: 5)
        XCTAssertEqual(try row(history, patch, mixer).variationPeaks.prefix(2), [12, 12])
    }

    func testAnotherPatchStartsEmptyAndAnEditedOneKeepsItsModules() throws {
        var history = History()
        var patch = makePatch()
        record(&history, patch, mixer, [6], at: 0)
        record(&history, patch, output, [7, 7], at: 0)
        patch.voiceModules[0] = G2Module(id: 1, typeID: 40, area: .voice)
        record(&history, patch, effectOutput, [1, 1], at: 0.1)
        XCTAssertEqual(try row(history, patch, mixer).peak, 0, "Mix8-1B took the place of Mix4-1B")
        XCTAssertEqual(try row(history, patch, output).peak, 7)

        let other = makePatch(name: "Two")
        XCTAssertEqual(try row(history, other, output).peak, 0)
        record(&history, other, mixer, [2], at: 0.2)
        XCTAssertEqual(try row(history, other, output).peak, 0)
    }

    func testModulesPastTheReportAreMarked() {
        var patch = G2Patch()
        patch.voiceModules = (1 ... 11).map { G2Module(id: $0, typeID: 3, area: .voice) }
        XCTAssertEqual(History().rows(for: patch).map(\.isReported), [Bool](repeating: true, count: 10) + [false])
    }

    func testWorstFirst() {
        var history = History()
        var patch = makePatch()
        record(&history, patch, mixer, [9], at: 0)
        record(&history, patch, effectOutput, [15, 3], at: 0)
        XCTAssertEqual(History.worstFirst(history.rows(for: patch), byVariations: false),
                       [effectOutput, mixer, output])
        record(&history, patch, output, [10, 10], at: 1)
        patch.setActiveVariation(1)
        history.advance(to: 1.1, variation: 1)
        XCTAssertEqual(History.worstFirst(history.rows(for: patch), byVariations: true),
                       [effectOutput, output, mixer])
    }

    @MainActor
    func testPauseLeavesNoGapAndClearEmpties() {
        var time = 0.0
        let recorder = LevelRecorder(now: { time })
        let patch = makePatch()
        let signature = G2VisualLayout.signature(of: patch)
        func send(_ value: Int) {
            recorder.record([G2MeterReading(area: .voice, moduleID: 1, values: [value])],
                            slot: 2, patch: patch, signature: signature)
        }
        send(6)
        recorder.setPaused(true)
        time = 20
        send(15)
        XCTAssertEqual(recorder.rows(slot: 2, patch: patch)[0].peak, 6)
        recorder.setPaused(false)
        time = 20.6
        XCTAssertEqual(recorder.rows(slot: 2, patch: patch)[0].history.suffix(3), [0, 6, 6])
        XCTAssertEqual(recorder.rows(slot: 0, patch: patch)[0].peak, 0)
        recorder.clear(slot: 2)
        XCTAssertEqual(recorder.rows(slot: 2, patch: patch)[0].peak, 0)
    }

    // MARK: - Cables that feed a module

    func testCablesFeedingFollowInputsBackToTheOutput() {
        var patch = makePatch()
        func cable(_ from: (Int, Int), _ to: (Int, Int), output: Bool = true) -> G2Cable {
            G2Cable(fromModule: from.0, fromConnector: from.1, toModule: to.0, toConnector: to.1,
                    color: .red, area: .voice, sourceIsOutput: output)
        }
        let direct = cable((3, 0), (1, 0))
        let series = cable((1, 0), (2, 0), output: false)
        let branch = cable((2, 0), (5, 0), output: false)
        let onward = cable((1, 0), (2, 1))
        patch.voiceCables = [direct, series, branch, onward]

        let toOutput = patch.cablesFeeding(moduleID: 2, in: .voice)
        for cable in [direct, series, onward] {
            XCTAssertTrue(toOutput.cables.contains { $0.connectsSameAs(cable) })
        }
        XCTAssertEqual(toOutput.cables.count, 3)
        XCTAssertEqual(toOutput.sources, [1, 3])

        let toMixer = patch.cablesFeeding(moduleID: 1, in: .voice)
        XCTAssertEqual(toMixer.cables.count, 1)
        XCTAssertEqual(toMixer.sources, [3])
        XCTAssertTrue(patch.cablesFeeding(moduleID: 3, in: .voice).cables.isEmpty)
    }
}
