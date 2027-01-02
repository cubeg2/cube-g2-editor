// CableReroutingTests.swift
// Whatever is taken out of a chain of cables, every other input keeps the output it had.

@testable import G2Core
@testable import G2EditorCore
import XCTest

@MainActor
final class CableReroutingTests: XCTestCase {
    private func output(_ module: Int) -> G2Connector { G2Connector(moduleID: module, index: 1, isOutput: true) }
    private func input(_ module: Int) -> G2Connector { G2Connector(moduleID: module, index: 0, isOutput: false) }
    private func cable(_ from: G2Connector, _ to: G2Connector) -> G2Cable {
        G2Cable(from: from, to: to, color: .red, area: .voice)
    }

    /// The output that feeds an input.
    private func source(of input: G2Connector, in patch: G2Patch) -> G2Connector? {
        let links = CableLinks(patch.voiceCables)
        return links.firstCable(at: input).flatMap {
            links.chain(containing: $0).first(where: \.sourceIsOutput)?.sourceConnector
        }
    }

    /// Output 1 feeds 2, and a cable was pulled from 2 to 3: it is stored from 3 to 2.
    func testDisconnectKeepsTheInputOfACablePulledFromAFedInput() {
        var patch = G2Patch()
        patch.voiceCables = [cable(output(1), input(2)), cable(input(3), input(2))]
        patch.disconnectCable(patch.voiceCables[0], in: .voice)
        XCTAssertNil(source(of: input(2), in: patch))
        XCTAssertEqual(source(of: input(3), in: patch), output(1))
    }

    /// The input-to-input cable drawn first, the output plugged in last.
    func testDeletingAModuleInTheMiddleOfAChainKeepsTheSignalBehindIt() {
        let state = PatchState()
        state.startEmpty()
        for row in 0 ..< 3 { state.addModule(typeID: 7, area: .voice, column: 0, row: row * 6) }
        let ids = state.patch.voiceModules.map(\.id)
        state.addCable(cable(input(ids[1]), input(ids[2])))
        state.addCable(cable(output(ids[0]), input(ids[1])))
        state.undoManager.removeAllActions()
        state.undoManager.beginUndoGrouping()
        state.deleteModule(moduleID: ids[1], area: .voice)
        state.undoManager.endUndoGrouping()
        XCTAssertEqual(source(of: input(ids[2]), in: state.patch), output(ids[0]))
        state.undoManager.undo()
        XCTAssertEqual(state.patch.voiceCables.count, 2)
    }

    /// Random chains, drawn in any order and direction the editor allows.
    func testEveryOtherInputKeepsItsOutput() {
        var random = SystemRandomNumberGenerator()
        for round in 0 ..< 3000 {
            var patch = G2Patch()
            let count = 6
            for _ in 0 ..< 9 {
                let from = Int.random(in: 1 ... count, using: &random), to = Int.random(in: 1 ... count, using: &random)
                let new = cable(Bool.random(using: &random) ? output(from) : input(from), input(to))
                guard new.sourceConnector != new.destinationConnector,
                      !patch.voiceCables.contains(where: { $0.connectsSameAs(new) }),
                      !patch.cableWouldJoinTwoOutputs(new, in: .voice) else { continue }
                patch.add(cable: new)
            }
            guard let cut = patch.voiceCables.randomElement(using: &random) else { continue }
            let before = (1 ... count).map { source(of: input($0), in: patch) }

            var modules = patch
            let gone = Set([Int.random(in: 1 ... count, using: &random), Int.random(in: 1 ... count, using: &random)])
            modules.disconnectCables(of: gone, scope: .all, in: .voice)
            for module in 1 ... count {
                let expected = gone.contains(module) ? nil : before[module - 1].flatMap { gone.contains($0.moduleID) ? nil : $0 }
                XCTAssertEqual(source(of: input(module), in: modules), expected, "round \(round) \(patch.voiceCables)")
            }

            var one = patch
            one.disconnectCable(cut, in: .voice)
            let lost = (1 ... count).filter { source(of: input($0), in: one) != before[$0 - 1] }
            XCTAssertLessThanOrEqual(lost.count, 1, "round \(round) \(patch.voiceCables) cut \(cut)")
            XCTAssertTrue(one.chainsWithSeveralOutputs(in: .voice).isEmpty)
        }
    }
}
