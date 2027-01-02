// CanvasFrameTests.swift

@testable import G2EditorCore
import XCTest

final class CanvasFrameTests: XCTestCase {
    func testEveryFrameKeepsItsSettingsApart() {
        let keys = CanvasFrame.allCases.flatMap { [$0.colorKey, $0.widthKey, $0.dashedKey, $0.pulsesKey] }
        XCTAssertEqual(Set(keys).count, keys.count)
    }

    /// The color of the dragged module chosen in version 1.0 stays after the update.
    func testNamedColorsFromVersion1AreStillRead() {
        XCTAssertEqual(CanvasFrame.dragged.color(stored: "white")?.text, "#FFFFFF")
        XCTAssertEqual(CanvasFrame.dragged.color(stored: "black")?.text, "#000000")
        XCTAssertEqual(CanvasFrame.dragged.color(stored: "red"), CanvasFrame.dragged.defaultColor)
    }

    func testStoredColorWinsOverTheDefault() {
        XCTAssertEqual(CanvasFrame.knob.color(stored: "#1280FF")?.text, "#1280FF")
        XCTAssertEqual(CanvasFrame.knob.color(stored: ""), CanvasFrame.knob.defaultColor)
        XCTAssertNil(CanvasFrame.selected.color(stored: ""), "the look gives the color")
    }

    func testDefaultWidthsAreWithinReachOfTheirSliders() {
        for frame in CanvasFrame.allCases {
            XCTAssertTrue(frame.widthRange.contains(frame.defaultWidth), frame.title)
        }
    }

    func testDashesGrowWithTheWidth() {
        XCTAssertEqual(CanvasFrame.dash(width: 0.8), [3, 2])
        XCTAssertEqual(CanvasFrame.dash(width: 4), [10, 8])
    }
}
