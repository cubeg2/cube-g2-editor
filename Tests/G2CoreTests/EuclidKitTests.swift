// EuclidKitTests.swift — the kits for a group of sequencers.

@testable import G2Core
import XCTest

final class EuclidKitTests: XCTestCase {
    private func hitSteps(_ pattern: [Bool]) -> [Int] {
        pattern.enumerated().filter(\.element).map(\.offset)
    }

    // MARK: Kits

    func testEveryKitPartFitsOneModule() {
        XCTAssertGreaterThanOrEqual(EuclidKit.all.count, 6)
        XCTAssertEqual(Set(EuclidKit.all.map(\.name)).count, EuclidKit.all.count)
        for kit in EuclidKit.all {
            XCTAssertGreaterThanOrEqual(kit.parts.count, 3, kit.name)
            for part in kit.parts {
                XCTAssertTrue((1 ... SequencerLayout.steps).contains(part.steps), "\(kit.name) \(part.role)")
                XCTAssertTrue((1 ... part.steps).contains(part.hits), "\(kit.name) \(part.role)")
                let pattern = part.pattern()
                XCTAssertEqual(pattern.count, part.steps)
                XCTAssertEqual(pattern.filter { $0 }.count, part.hits, "\(kit.name) \(part.role)")
                XCTAssertTrue((1 ... 16).allSatisfy { part.pattern(steps: $0).contains(true) }, "\(kit.name) \(part.role)")
            }
        }
    }

    func testHouseKitPlaysKickClapAndOffbeatHat() throws {
        let house = try XCTUnwrap(EuclidKit.all.first { $0.name == "House" })
        XCTAssertEqual(hitSteps(house.parts[0].pattern()), [0, 4, 8, 12])
        XCTAssertEqual(hitSteps(house.parts[1].pattern()), [4, 12])
        XCTAssertEqual(hitSteps(house.parts[2].pattern()), [2, 6, 10, 14])
        XCTAssertEqual(house.summary, "1 kick · 2 clap · 3 offbeat hat · 4 shaker")
    }

    func testKitsDifferAndEachIsInOneSubmenu() {
        XCTAssertEqual(EuclidKit.Group.allCases.flatMap(\.kits).map(\.name), EuclidKit.all.map(\.name))
        XCTAssertEqual(Set(EuclidKit.all.map { $0.parts.map { $0.pattern() } }).count, EuclidKit.all.count)
    }

    func testStepsThatAreNotSpreadEvenly() {
        let kick = EuclidKit.Part("kick", at: [0, 10])
        XCTAssertEqual(hitSteps(kick.pattern()), [0, 10])
        XCTAssertEqual(hitSteps(kick.pattern(steps: 8)), [0])
        XCTAssertEqual(hitSteps(EuclidKit.Part("bell", at: [0, 7], 12).pattern(steps: 16)), [0, 7, 12], "it starts again after its own steps")
    }

    func testAPartAdaptsToTheRowItIsWrittenTo() {
        let clap = EuclidKit.Part("clap", 2, rotation: 4)
        XCTAssertEqual(clap.pattern(steps: 8).count, 8)
        XCTAssertEqual(hitSteps(clap.pattern(steps: 8)), [0, 4]) // E(2,8) rotated 4 wraps inside 8 steps
        // More hits than steps are cut to the length; the steps are kept between 1 and 16.
        let busy = EuclidKit.Part("hat", 11)
        XCTAssertEqual(busy.pattern(steps: 5).filter { $0 }.count, 5)
        XCTAssertEqual(busy.pattern(steps: 99).count, SequencerLayout.steps)
        XCTAssertEqual(busy.pattern(steps: 0).count, 1)
    }

    func testPolymeterKitRepeatsAfterTheLeastCommonMultiple() throws {
        let kit = try XCTUnwrap(EuclidKit.all.first { $0.name == "Polymeter 5 · 7 · 9 · 11" })
        XCTAssertEqual(kit.parts.map(\.steps), [5, 7, 9, 11])
        func lcm(_ a: Int, _ b: Int) -> Int {
            var (x, y) = (a, b)
            while y != 0 { (x, y) = (y, x % y) }
            return a / x * b
        }
        XCTAssertEqual(kit.parts.map(\.steps).reduce(1, lcm), 3465)
    }
}
