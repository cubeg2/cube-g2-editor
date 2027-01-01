import G2Core
import XCTest

final class ParkedResultsTests: XCTestCase {
    func testAResultIsTakenOnceAndOnlyIfItMatches() {
        var parked = ParkedResults<Int, String>(perID: 4, byteLimit: 100)
        parked.add("slot A", id: 1, bytes: 10)
        parked.add("slot B", id: 1, bytes: 10)
        XCTAssertNil(parked.take(id: 1) { $0 == "slot C" })
        XCTAssertNil(parked.take(id: 2) { $0 == "slot A" })
        XCTAssertEqual(parked.take(id: 1) { $0 == "slot A" }, "slot A")
        XCTAssertNil(parked.take(id: 1) { $0 == "slot A" })
        XCTAssertEqual(parked.bytes, 10)
        XCTAssertEqual(parked.take(id: 1) { _ in true }, "slot B")
        XCTAssertEqual(parked.bytes, 0)
    }

    func testOneIDKeepsOnlyItsNewestResults() {
        var parked = ParkedResults<Int, Int>(perID: 4, byteLimit: 1000)
        for value in 0 ..< 50 { parked.add(value, id: 1, bytes: 1) }
        XCTAssertEqual(parked.count, 4)
        XCTAssertNil(parked.take(id: 1) { $0 == 45 })
        XCTAssertNotNil(parked.take(id: 1) { $0 == 46 })
    }

    func testTheOldestLeaveWhenThereIsTooMuch() {
        var parked = ParkedResults<Int, Int>(perID: 4, byteLimit: 64)
        for id in 1 ... 20 { parked.add(id, id: id, bytes: 4) }
        XCTAssertEqual(parked.bytes, 64)
        XCTAssertNil(parked.take(id: 4) { _ in true })
        XCTAssertNotNil(parked.take(id: 5) { _ in true })
        XCTAssertNotNil(parked.take(id: 20) { _ in true })
    }
}
