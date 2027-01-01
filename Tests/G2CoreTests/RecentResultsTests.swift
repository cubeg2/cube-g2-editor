@testable import G2Core
import XCTest

final class RecentResultsTests: XCTestCase {
    func testASameInputIsCalculatedOnce() {
        let recent = RecentResults<[Int], Int>(capacity: 2)
        var calculated: [[Int]] = []
        func sum(_ input: [Int]) -> Int {
            recent.result(for: input) {
                calculated.append(input)
                return input.reduce(0, +)
            }
        }
        XCTAssertEqual([sum([1, 2]), sum([1, 2]), sum([3]), sum([1, 2])], [3, 3, 3, 3])
        XCTAssertEqual(calculated, [[1, 2], [3]])
        XCTAssertEqual(sum([4]), 4)
        XCTAssertEqual(sum([1, 2]), 3)
        XCTAssertEqual(calculated, [[1, 2], [3], [4], [1, 2]], "the oldest one leaves")
    }
}
