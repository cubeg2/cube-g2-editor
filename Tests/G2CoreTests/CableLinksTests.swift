// CableLinksTests.swift
// `CableLinks` follows a chain through a table of inputs. It must return the same cables in the same order as
// searching all the cables again for every input, which is what the editor did until 2026-12-31.

@testable import G2Core
import XCTest

final class CableLinksTests: XCTestCase {
    /// The old way, word for word.
    private func searchedChain(containing cable: G2Cable, in all: [G2Cable]) -> [G2Cable] {
        var chain: [G2Cable] = [cable]
        var inChain: Set<Int> = []
        if let index = all.firstIndex(where: { $0.connectsSameAs(cable) }) { inChain.insert(index) }
        var frontier: [G2Connector] = [cable.sourceConnector, cable.destinationConnector].filter { !$0.isOutput }
        var visited = Set(frontier)
        while let connector = frontier.popLast() {
            for (index, candidate) in all.enumerated() where !inChain.contains(index) {
                let ends = [candidate.sourceConnector, candidate.destinationConnector]
                guard ends.contains(connector) else { continue }
                inChain.insert(index)
                chain.append(candidate)
                for end in ends where !end.isOutput && visited.insert(end).inserted { frontier.append(end) }
            }
        }
        return chain
    }

    func testSameChainsAsSearchingAllCables() {
        var random = SplitMix(state: 20_261_231)
        for _ in 0 ..< 300 {
            let modules = Int.random(in: 1 ... 8, using: &random)
            func cable() -> G2Cable {
                G2Cable(fromModule: .random(in: 0 ..< modules, using: &random),
                        fromConnector: .random(in: 0 ..< 3, using: &random),
                        toModule: .random(in: 0 ..< modules, using: &random),
                        toConnector: .random(in: 0 ..< 3, using: &random),
                        color: .random(in: 0 ..< 2, using: &random) == 0 ? .red : .blue,
                        area: .voice, sourceIsOutput: .random(in: 0 ..< 3, using: &random) == 0)
            }
            let cables = (0 ..< Int.random(in: 0 ... 30, using: &random)).map { _ in cable() }
            let links = CableLinks(cables)
            // Cables of the patch, and one that is not in it yet.
            for cable in cables + [cable()] {
                XCTAssertEqual(links.chain(containing: cable), searchedChain(containing: cable, in: cables))
                XCTAssertEqual(links.index(of: cable), cables.firstIndex { $0.connectsSameAs(cable) })
                let input = cable.destinationConnector
                XCTAssertEqual(links.firstCable(at: input),
                               cables.first { $0.destinationConnector == input || $0.sourceConnector == input })
            }
        }
    }

    private struct SplitMix: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }
}
