// SequenceLaneSelectionTests.swift — which rows of the All view the tools work on.

@testable import G2Core
import XCTest

final class SequenceLaneSelectionTests: XCTestCase {
    private let order = [10, 20, 30, 40]

    private func clicked(_ ids: [(id: Int, adding: Bool)], from start: SequenceLaneSelection<Int> = .init(active: 10)) -> SequenceLaneSelection<Int> {
        var selection = start
        for click in ids {
            selection.click(click.id, adding: click.adding, order: order)
        }
        return selection
    }

    func testAClickChoosesOneRow() {
        let selection = clicked([(20, true), (30, true), (40, false)])
        XCTAssertEqual(selection.active, 40)
        XCTAssertEqual(selection.selected, [40])
        XCTAssertEqual(clicked([(40, false)], from: selection), selection, "the same click again changes nothing")
    }

    func testAClickOnOneOfSeveralLeavesOnlyThatOne() {
        XCTAssertEqual(clicked([(20, true), (30, true), (30, false)]).selected, [30])
    }

    func testAddingKeepsTheActiveRow() {
        let selection = clicked([(20, false), (40, true), (10, true)])
        XCTAssertEqual(selection.active, 20)
        XCTAssertEqual(selection.selected, [10, 20, 40])
        XCTAssertEqual(clicked([(40, true)], from: selection).selected, [10, 20])
    }

    func testTakingOutTheActiveRowMakesAnotherOneActive() {
        let selection = clicked([(20, false), (40, true), (30, true), (20, true)])
        XCTAssertEqual(selection.active, 30)
        XCTAssertEqual(selection.selected, [30, 40])
    }

    func testTheLastRowStays() {
        XCTAssertEqual(clicked([(10, true)]).selected, [10])
    }

    /// A sequencer chosen in the list on the left: the rows ticked before do not count any more.
    func testRowsTickedBesideAnotherActiveOneDoNotCount() {
        XCTAssertEqual(SequenceLaneSelection(active: 30, selected: [10, 20]).selected, [30])
    }
}
