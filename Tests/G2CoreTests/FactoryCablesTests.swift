// FactoryCablesTests.swift
// The patches the G2 was sold with, as the original editor saved them: our rules for cables must agree with them.

@testable import G2Core
import XCTest

/// The files are in the private reference repository; without it the test is skipped.
final class FactoryCablesTests: XCTestCase {
    private func factoryPatches() throws -> [(name: String, patch: G2Patch)] {
        let folder = NSHomeDirectory()
            + "/Developer/G2-reference/Ptches pch2 i prf2/nordmodulareditor.com/patches/G2 Factory presets"
        let files = (FileManager.default.enumerator(atPath: folder)?.allObjects as? [String] ?? [])
            .filter { $0.hasSuffix(".pch2") || $0.hasSuffix(".prf2") }
        try XCTSkipIf(files.isEmpty, "No reference patches")
        return files.sorted().flatMap { file in
            ((try? PatchParser.parse(url: URL(fileURLWithPath: folder + "/" + file))) ?? []).map { (file, $0) }
        }
    }

    /// 22 388 cables in 485 patches. 4 % of the chains have a color chosen by hand, so that is not compared.
    func testChainsFollowOurRules() throws {
        for (name, patch) in try factoryPatches() {
            for area in PatchArea.allCases {
                XCTAssertTrue(patch.chainsWithSeveralOutputs(in: area).isEmpty, name)
                XCTAssertTrue(patch.unusedCables(in: area).allSatisfy { $0.color == .white }, name)
                let links = CableLinks(patch.cables(in: area))
                for cable in links.cables {
                    XCTAssertEqual(Set(links.chain(containing: cable).map(\.color)).count, 1, name)
                }
            }
        }
    }

    /// Which modules run at audio rate: 15 931 of 15 932 as in the files. The one that differs, a switch in
    /// ClaviNeck, gets no audio at all.
    func testAudioRateIsAsInTheFiles() throws {
        var different: [String] = []
        for (name, patch) in try factoryPatches() {
            var ours = patch
            ours.recomputeUprates()
            for area in PatchArea.allCases {
                for (file, our) in zip(patch.modules(in: area), ours.modules(in: area)) where file.uprate != our.uprate {
                    different.append("\(name) \(file.label)")
                }
            }
        }
        XCTAssertEqual(different.count, 1, "\(different)")
    }
}
