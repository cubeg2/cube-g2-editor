// MutatorAxisTests.swift
// „Amount axis" w panelu Mutation settings: fader po zamrożonej drodze Mother → cel,
// New target, Latch, Store, cel z kratki i wysyłka paczkami.

import G2Core
@testable import G2EditorCore
import MutatorCore
import XCTest

@MainActor
final class MutatorAxisTests: XCTestCase {
    private func fixture(_ name: String = "test_3osc") throws -> G2Patch {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("Fixtures").appendingPathComponent("\(name).pch2")
        return try XCTUnwrap(PatchParser.parse(data: Data(contentsOf: url)).first)
    }

    private func state(target: G2MutationAxis.Target = .random) throws -> PatchState {
        let state = PatchState()
        state.slots = try [fixture()]
        state.mutatorLocks = G2MutatorLocks(enabled: 0xFF)
        state.mutatorPanel = G2MutatorPanelSettings(onlyAudible: false, poolSize: 0, axisTarget: target)
        return state
    }

    private func buffer(of state: PatchState) -> G2Individual {
        G2Mutator.individual(from: state.patch, variation: G2Patch.mutatorVariation, genome: state.mutatorGenome)
    }

    /// Kontrakt §8: t = 0 daje bit w bit Mother — także z anchorami, które by coś poprawiły.
    func testZeroIsMotherBitForBit() throws {
        let patch = try fixture("test_all_modules_1")
        let genome = G2MutatorGenome(patch: patch)
        var mother = G2Mutator.individual(from: patch, variation: 0, genome: genome)
        let key = try XCTUnwrap(genome.genes.first(where: \.isMutable)).key
        mother[key] = 40.37
        var rng = SplitMix64(seed: 5)
        let target = G2Mutator.randomize(base: mother, genome: genome, locks: G2MutatorLocks(enabled: 0xFF),
                                         using: &rng)[0]
        let axis = G2MutationAxis(origin: mother, target: target, kind: .random)
        let anchoring = G2MutatorAnchoring(patch: patch, genome: genome,
                                           anchors: G2MutatorAnchors(rootPitch: 0, loudness: 0.1, tempoGrid: true))
        XCTAssertEqual(axis.point(at: 0, genome: genome, anchoring: anchoring), mother)

        let off = G2MutatorAnchoring(patch: patch, genome: genome, anchors: .off)
        XCTAssertEqual(axis.point(at: 1, genome: genome, anchoring: off).values, target.values)
        let half = axis.point(at: 0.5, genome: genome, anchoring: off)
        for gene in genome.genes {
            guard let a = mother[gene.key], let b = target[gene.key] else { continue }
            XCTAssertEqual(try XCTUnwrap(half[gene.key]), (a + b) / 2, accuracy: 1e-9)
        }
    }

    /// „Smooth" z panelu działa na osi fadera: z obiema grupami zapalonymi żaden
    /// przycisk ani selektor nie odjeżdża od Mother, a gałki jadą normalnie. Zmiana
    /// ustawienia unieważnia oś — inaczej fader jechałby dalej po starym celu.
    func testSmoothPanelSettingHoldsButtonsOnTheFaderAxis() throws {
        let state = try state()
        state.mutatorPanel.smoothAxis = .all
        state.mutatorAxisSetAmount(1)
        state.mutatorAxisEndGesture()

        let genome = state.mutatorGenome
        let mother = try XCTUnwrap(state.mutatorParents[G2Mutator.motherIndex])
        let sound = buffer(of: state)
        var moved = 0
        for gene in genome.genes {
            guard let before = mother[gene.key], let after = sound[gene.key] else { continue }
            if gene.discreteStates != nil {
                XCTAssertEqual(after, before.rounded(), "\(gene.key) miał zostać jak w Mother")
            } else if after != before.rounded() {
                moved += 1
            }
        }
        XCTAssertGreaterThan(moved, 0, "gałki miały jechać")

        let smoothAxis = try XCTUnwrap(state.mutatorAxis)
        state.mutatorPanel.smoothAxis = []
        state.mutatorAxisSetAmount(1)
        state.mutatorAxisEndGesture()
        XCTAssertNotEqual(state.mutatorAxis?.target, smoothAxis.target,
                          "zmiana ustawienia Smooth musi policzyć oś od nowa")
    }

    /// Fader nie losuje: ten sam procent = ten sam dźwięk, powrót na 0 % = Mother.
    func testFaderSlidesOnFrozenTarget() throws {
        let state = try state()
        state.mutatorAxisSetAmount(0.6)
        state.mutatorAxisEndGesture()
        let axis = try XCTUnwrap(state.mutatorAxis)
        let atSixty = buffer(of: state)
        XCTAssertNotEqual(atSixty.values, axis.origin.values, "fader nic nie zmienił")

        state.mutatorAxisSetAmount(0.2)
        state.mutatorAxisEndGesture()
        state.mutatorAxisSetAmount(0.6)
        state.mutatorAxisEndGesture()
        XCTAssertEqual(state.mutatorAxis, axis, "ruch fadera wylosował nowy cel")
        XCTAssertEqual(buffer(of: state).values, atSixty.values)

        state.mutatorAxisSetAmount(0)
        state.mutatorAxisEndGesture()
        let mother = try XCTUnwrap(state.mutatorParents[G2Mutator.motherIndex])
        XCTAssertEqual(mother, axis.origin)
        XCTAssertEqual(buffer(of: state).values, mother.values.mapValues { $0.rounded() })
    }

    func testNewTargetKeepsAmount() throws {
        let state = try state(target: .mutate)
        state.mutatorSettings.setProbability(1)
        state.mutatorAxisSetAmount(0.5)
        state.mutatorAxisEndGesture()
        let first = try XCTUnwrap(state.mutatorAxis)
        XCTAssertEqual(first.kind, .mutate)
        state.mutatorAxisNewTarget()
        XCTAssertEqual(state.mutatorAxisAmount, 0.5)
        XCTAssertNotEqual(state.mutatorAxis?.target, first.target)
        XCTAssertEqual(state.mutatorAxis?.origin, first.origin)
    }

    func testLatchAndStore() throws {
        let state = try state()
        state.mutatorAxisSetAmount(0.3)
        state.mutatorAxisEndGesture()
        let axis = try XCTUnwrap(state.mutatorAxis)
        let point = axis.point(at: 0.3, genome: state.mutatorGenome, anchoring: state.mutatorAnchoring())

        state.mutatorAxisStore()
        XCTAssertEqual(state.mutatorStorage[0], point)

        state.mutatorAxisLatch()
        XCTAssertEqual(state.mutatorParents[G2Mutator.motherIndex], point)
        XCTAssertEqual(state.mutatorAxisAmount, 0)
        XCTAssertEqual(state.mutatorAxis?.target, axis.target, "Latch zostawia cel")
        XCTAssertEqual(state.mutatorAxis?.origin, point)

        state.mutatorAxisLatch()
        XCTAssertEqual(state.mutatorParents[G2Mutator.motherIndex], point, "na 0 % Latch nic nie robi")
    }

    func testFocusTargetIsTheClickedSound() throws {
        let state = try state(target: .focus)
        XCTAssertFalse(state.mutatorAxisHasTarget)
        state.mutatorAxisSetAmount(0.5)
        state.mutatorAxisEndGesture()
        XCTAssertNil(state.mutatorAxis, "bez kratki nie ma dokąd jechać")

        state.mutatorMutate()
        state.mutatorSetFocus(.child(2))
        XCTAssertTrue(state.mutatorAxisHasTarget)
        state.mutatorAxisSetAmount(1)
        state.mutatorAxisEndGesture()
        XCTAssertEqual(state.mutatorAxis?.target, state.mutatorParents[2])
        XCTAssertEqual(state.mutatorFocus, .child(2), "fader nie zabiera focusu")
    }

    /// Pod faderem każdy krok idzie **jednym zrzutem bufora**, tak samo jak klik
    /// w kratkę — od kroku 1.5 nie ma już drogi „parametr po parametrze" ani paczkowej
    /// (→ [[Docs/usb/mutator-dump]]).
    func testFaderSendsOneDumpPerStep() throws {
        let state = try state()
        state.mutatorMutate()
        var single = 0
        var batches = 0
        var dumps: [Int] = []
        state.onLiveParameterChange = { _, _, _, _, _, _ in single += 1 }
        state.onLiveParameterBatch = { _, _, _ in batches += 1 }
        state.onMutatorAudition = { _, _, variation in dumps.append(variation) }
        state.mutatorAxisSetAmount(1)
        state.mutatorAxisEndGesture()
        XCTAssertEqual(single, 0)
        XCTAssertEqual(batches, 0)
        XCTAssertEqual(dumps, [G2Patch.mutatorVariation])
    }

    // MARK: „Save Sound Here” i to, co słychać (2026-12-31)

    private func slide(_ state: PatchState, to amount: Double) {
        state.mutatorAxisSetAmount(amount)
        state.mutatorAxisEndGesture()
    }

    private func rounded(_ sound: G2Individual?) -> [G2Individual.Key: Double]? {
        sound?.values.mapValues { $0.rounded() }
    }

    private func bred() throws -> PatchState {
        let state = try state(target: .focus)
        state.mutatorSettings.setProbability(1)
        state.mutatorMutate()
        state.mutatorSetFocus(.child(1))
        return state
    }

    /// Zapis do zapalonej kratki: po wycieczce na inną wraca zmienione brzmienie, nie pierwotne.
    func testStoreHereKeepsTheFaderSoundInTheLitBox() throws {
        let state = try bred()
        let original = state.mutatorParents[1]
        slide(state, to: 0.5)
        let heard = buffer(of: state).values
        XCTAssertNotEqual(rounded(original), heard)

        state.mutatorStoreHeardSound(in: .child(1))
        XCTAssertEqual(rounded(state.mutatorParents[1]), heard)
        XCTAssertFalse(state.mutatorAmountPlaying, "gra już kratka")
        XCTAssertEqual(state.mutatorAxisShownAmount, 1)

        state.mutatorSetFocus(.child(3))
        state.mutatorSetFocus(.child(1))
        XCTAssertEqual(buffer(of: state).values, heard)
    }

    /// Zapis gdzie indziej: cel i fader zostają, zapalona kratka bez zmian.
    func testStoreHereInAnotherBoxLeavesTheFaderPlaying() throws {
        let state = try bred()
        let original = state.mutatorParents[1]
        slide(state, to: 0.5)
        let heard = buffer(of: state).values

        state.mutatorStoreHeardSound(in: G2MutatorBox(.storage, 13))
        state.mutatorStoreHeardSound(in: G2MutatorBox(.variations, 6))
        XCTAssertEqual(rounded(state.mutatorStorage[13]), heard)
        XCTAssertEqual(rounded(state.mutatorIndividual(at: G2MutatorBox(.variations, 6))), heard)
        XCTAssertEqual(state.mutatorParents[1], original)
        XCTAssertTrue(state.mutatorAmountPlaying)
        XCTAssertEqual(state.mutatorAxisShownAmount, 0.5)

        state.mutatorStoreHeardSound(in: .mother)
        XCTAssertEqual(rounded(state.mutatorParents[G2Mutator.motherIndex]), heard, "do Mother = Latch")
        XCTAssertEqual(state.mutatorAxisAmount, 0)
    }

    // MARK: The drawing under the fader and „Next” (2026-12-31)

    /// The lit box follows the fader without changing; a click brings its own sound back.
    func testLitBoxDrawsTheFaderSoundUntilItIsClicked() throws {
        let state = try bred()
        let original = try XCTUnwrap(state.mutatorParents[1])
        XCTAssertFalse(state.mutatorDrawsAmount(.child(1)))
        XCTAssertNil(state.mutatorAmountSound)

        slide(state, to: 0.3)
        let low = state.mutatorSoundingIndividual(at: .child(1))
        slide(state, to: 0.6)
        let high = state.mutatorSoundingIndividual(at: .child(1))
        XCTAssertNotEqual(low, high)
        XCTAssertEqual(rounded(high), buffer(of: state).values)
        XCTAssertEqual(state.mutatorAmountSound, high)
        XCTAssertTrue(state.mutatorDrawsAmount(.child(1)))
        XCTAssertFalse(state.mutatorDrawsAmount(.child(2)))
        XCTAssertEqual(state.mutatorParents[1], original, "nothing is saved")

        state.mutatorSetFocus(.child(1))
        XCTAssertFalse(state.mutatorDrawsAmount(.child(1)))
        XCTAssertEqual(state.mutatorSoundingIndividual(at: .child(1)), original)
    }

    /// Mother moves with the fader too, but stays the start of the way until „Save”.
    func testLitMotherDrawsTheFaderSoundAndStoreMovesTheStart() throws {
        let state = try state()
        state.mutatorMutate()
        state.mutatorSetFocus(.mother)
        let mother = state.mutatorParents[G2Mutator.motherIndex]
        slide(state, to: 0.5)
        XCTAssertTrue(state.mutatorDrawsAmount(.mother))
        let heard = state.mutatorSoundingIndividual(at: .mother)
        XCTAssertEqual(heard, state.mutatorAmountSound)
        XCTAssertNotEqual(heard, mother)
        XCTAssertEqual(state.mutatorParents[G2Mutator.motherIndex], mother)
        slide(state, to: 0)
        XCTAssertFalse(state.mutatorDrawsAmount(.mother), "0 % is Mother herself")

        slide(state, to: 0.5)
        state.mutatorStoreInPlace()
        XCTAssertEqual(state.mutatorParents[G2Mutator.motherIndex], heard)
        XCTAssertFalse(state.mutatorDrawsAmount(.mother))
        XCTAssertEqual(state.mutatorAxisShownAmount, 0)
    }

    /// A variation moves on the screen and in the audition buffer; the patch gets it with „Save”.
    func testLitVariationDrawsTheFaderSoundUntilStore() throws {
        let state = try state()
        let box = G2MutatorBox(.variations, 2)
        state.mutatorSetFocus(box)
        let before = state.mutatorIndividual(at: box)
        slide(state, to: 0.5)
        XCTAssertTrue(state.mutatorDrawsAmount(box))
        XCTAssertTrue(state.mutatorLit(box))
        XCTAssertEqual(state.mutatorSoundingIndividual(at: box), state.mutatorAmountSound)
        XCTAssertEqual(state.mutatorIndividual(at: box), before)

        while state.undoManager.groupingLevel > 0 { state.undoManager.endUndoGrouping() }
        state.undoManager.groupsByEvent = false
        state.undoManager.beginUndoGrouping()
        state.mutatorStoreInPlace()
        state.undoManager.endUndoGrouping()
        XCTAssertEqual(state.mutatorIndividual(at: box)?.values, buffer(of: state).values)
        XCTAssertFalse(state.mutatorDrawsAmount(box))
        XCTAssertFalse(state.mutatorCanStoreInPlace, "already saved")
        XCTAssertEqual(state.mutatorAxisShownAmount, 0.5, "the fader stays")

        state.undoManager.undo()
        XCTAssertEqual(state.mutatorIndividual(at: box), before)
        XCTAssertTrue(state.mutatorDrawsAmount(box))
    }

    /// „Save temporary”: the lit variation keeps its sound, on the screen and in the device.
    func testStoreTemporaryLeavesTheLitVariationAlone() throws {
        let state = try state()
        let box = G2MutatorBox(.variations, 2)
        state.mutatorSetFocus(box)
        let before = state.mutatorIndividual(at: box)
        slide(state, to: 0.5)
        let heard = state.mutatorAmountSound
        var sent: [Int] = []
        state.onVariationDump = { _, _, variations in sent += variations }
        state.mutatorAxisStore()
        XCTAssertEqual(state.mutatorStorage[0], heard)
        XCTAssertEqual(state.mutatorIndividual(at: box), before)
        XCTAssertFalse(sent.contains(2))
        XCTAssertTrue(state.mutatorDrawsAmount(box), "still not saved in the variation")
        XCTAssertEqual(state.mutatorAxisShownAmount, 0.5)
    }

    /// In a window just opened nothing was clicked: the playing variation is the box that moves.
    func testFirstMoveUsesThePlayingVariation() throws {
        let state = try state()
        XCTAssertNil(state.mutatorFocus)
        slide(state, to: 0.5)
        XCTAssertEqual(state.mutatorFocus, G2MutatorBox(.variations, 0))
        XCTAssertTrue(state.mutatorDrawsAmount(G2MutatorBox(.variations, 0)))
    }

    /// „Save” writes to the box that moves and the fader goes on along the same way.
    func testStoreInPlaceKeepsTheWayWithARolledTarget() throws {
        let state = try state()
        state.mutatorMutate()
        state.mutatorSetFocus(.child(3))
        slide(state, to: 0.4)
        let axis = state.mutatorAxis
        let heard = state.mutatorAmountSound
        state.mutatorStoreInPlace()
        XCTAssertEqual(state.mutatorParents[3], heard)
        XCTAssertTrue(state.mutatorStorage.allSatisfy { $0 == nil })
        XCTAssertEqual(state.mutatorAxisShownAmount, 0.4)
        XCTAssertFalse(state.mutatorDrawsAmount(.child(3)))

        slide(state, to: 0.8)
        XCTAssertEqual(state.mutatorAxis, axis)
        XCTAssertTrue(state.mutatorDrawsAmount(.child(3)))
    }

    /// A knob turned under the fader counts also when a variation is lit.
    func testKnobUnderTheFaderCountsWithAVariationLit() throws {
        let state = try state()
        state.mutatorSetFocus(G2MutatorBox(.variations, 2))
        slide(state, to: 0.5)
        let gene = try XCTUnwrap(state.mutatorGenome.genes.first { $0.area == .voice && $0.maxValue == 127 })
        let value = buffer(of: state)[gene.key] == 11 ? 12 : 11
        state.applyDeviceParameter(slot: 0, area: .voice, moduleID: gene.moduleID,
                                   paramIndex: gene.paramIndex, value: value,
                                   variation: G2Patch.mutatorVariation)
        XCTAssertEqual(state.mutatorAmountSound?[gene.key], Double(value))
    }

    /// The mouse takes from the lit box what it draws, and the box itself stays.
    func testDraggingTheLitBoxTakesTheFaderSound() throws {
        let state = try bred()
        let stored = G2MutatorBox(.storage, 4)
        state.mutatorDrag(from: .child(1), to: stored)
        state.mutatorSetFocus(stored)
        let original = state.mutatorStorage[4]
        slide(state, to: 0.5)
        let heard = state.mutatorAmountSound

        state.mutatorDrag(from: stored, to: G2MutatorBox(.storage, 9))
        XCTAssertEqual(state.mutatorStorage[9], heard)
        XCTAssertEqual(state.mutatorStorage[4], original, "a copy, not a move")
        state.mutatorStore(stored)
        XCTAssertEqual(state.mutatorStorage[0], heard)
        state.mutatorCopyToParent(stored, mother: false)
        XCTAssertEqual(state.mutatorParents[G2Mutator.fatherIndex], heard)
    }

    private func children(of state: PatchState) -> [G2Individual?] {
        Array(state.mutatorParents.prefix(G2Mutator.childCount))
    }

    /// Every „Next Gen” starts from the last sound: Mother moves on, six new children, no copy stored.
    func testNextGenerationMakesMotherAndSixChildren() throws {
        let state = try state()
        XCTAssertFalse(state.mutatorCanGoNext, "nothing plays yet")
        slide(state, to: 0.5)
        let first = try XCTUnwrap(state.mutatorAmountSound)
        let firstTarget = state.mutatorAxis?.target

        state.mutatorNextGeneration()
        XCTAssertEqual(state.mutatorParents[G2Mutator.motherIndex], first)
        XCTAssertEqual(children(of: state).compactMap(\.self).count, G2Mutator.childCount)
        XCTAssertFalse(children(of: state).contains(first), "the children are mutated")
        XCTAssertTrue(state.mutatorStorage.allSatisfy { $0 == nil }, "nothing goes to Temporary Storage")
        XCTAssertEqual(state.mutatorHighlight, .mother)
        XCTAssertEqual(state.mutatorAxisShownAmount, 0)
        XCTAssertEqual(buffer(of: state).values, rounded(first), "the sound does not jump")
        XCTAssertFalse(state.mutatorCanGoNext, "at 0 % there is nothing new")

        let firstChildren = children(of: state)
        slide(state, to: 0.5)
        XCTAssertEqual(state.mutatorAxis?.origin, first)
        XCTAssertNotEqual(state.mutatorAxis?.target, firstTarget)
        let second = try XCTUnwrap(state.mutatorAmountSound)
        state.mutatorNextGeneration()
        XCTAssertNotEqual(second, first)
        XCTAssertEqual(state.mutatorParents[G2Mutator.motherIndex], second)
        XCTAssertNotEqual(children(of: state), firstChildren)
    }

    /// The new children give Focus something to go to, and full storage no longer stops the button.
    func testNextGenerationWorksWithFocusAndFullStorage() throws {
        let focus = try bred()
        slide(focus, to: 0.5)
        let heard = try XCTUnwrap(focus.mutatorAmountSound)
        let old = children(of: focus)
        focus.mutatorNextGeneration()
        XCTAssertEqual(focus.mutatorParents[G2Mutator.motherIndex], heard)
        XCTAssertNotEqual(children(of: focus), old)

        let full = try state()
        slide(full, to: 0.5)
        while full.mutatorFreeStorage != nil { full.mutatorAxisStore() }
        XCTAssertTrue(full.mutatorCanGoNext)
    }

    /// A sound that was only repaired breeds as well, also when nothing was Mother before.
    func testNextGenerationFromARepairedSound() throws {
        let state = try state()
        state.mutatorRepairSetAmount(.soften, 1)
        state.mutatorRepairEndGesture()
        let heard = try XCTUnwrap(state.mutatorAmountSound)
        state.mutatorNextGeneration()
        XCTAssertEqual(state.mutatorParents[G2Mutator.motherIndex], heard)
        XCTAssertEqual(children(of: state).compactMap(\.self).count, G2Mutator.childCount)
        XCTAssertEqual(state.mutatorRepairAmount(.soften), 0)
    }

    /// One ⌘Z takes back the whole „Next Gen”: Mother, the children, the way and the fader.
    func testUndoOfNextGenerationBringsBackMotherAndTheFader() throws {
        let state = try state()
        while state.undoManager.groupingLevel > 0 { state.undoManager.endUndoGrouping() }
        state.undoManager.groupsByEvent = false
        func step(_ body: () -> Void) {
            state.undoManager.beginUndoGrouping()
            body()
            state.undoManager.endUndoGrouping()
        }
        step { slide(state, to: 0.5) }
        let mother = state.mutatorParents[G2Mutator.motherIndex]
        let old = children(of: state)
        let axis = state.mutatorAxis
        let heard = state.mutatorAmountSound
        step { state.mutatorNextGeneration() }
        let new = children(of: state)

        state.undoManager.undo()
        XCTAssertEqual(state.mutatorParents[G2Mutator.motherIndex], mother)
        XCTAssertEqual(children(of: state), old)
        XCTAssertEqual(state.mutatorAxis, axis)
        XCTAssertEqual(state.mutatorAxisShownAmount, 0.5)
        XCTAssertEqual(state.mutatorAmountSound, heard)
        state.undoManager.redo()
        XCTAssertEqual(state.mutatorParents[G2Mutator.motherIndex], heard)
        XCTAssertEqual(children(of: state), new)
        XCTAssertEqual(state.mutatorAxisShownAmount, 0)
    }

    /// ⌘Z po zapisie do zapalonej kratki oddaje jej dźwięk i fader w pół drogi.
    func testUndoOfStoreHereBringsBackTheBoxAndTheFader() throws {
        let state = try bred()
        // Hodowla otworzyła grupę zdarzenia — zamykamy ją, żeby każdy krok miał własne ⌘Z.
        while state.undoManager.groupingLevel > 0 { state.undoManager.endUndoGrouping() }
        state.undoManager.groupsByEvent = false
        let original = state.mutatorParents[1]
        func step(_ body: () -> Void) {
            state.undoManager.beginUndoGrouping()
            body()
            state.undoManager.endUndoGrouping()
        }
        step { slide(state, to: 0.5) }
        let heard = buffer(of: state).values
        step { state.mutatorStoreHeardSound(in: .child(1)) }
        step { state.mutatorSetFocus(.child(3)) }

        state.undoManager.undo()
        XCTAssertEqual(buffer(of: state).values, heard)
        XCTAssertEqual(state.mutatorFocus, .child(1))
        state.undoManager.undo()
        XCTAssertEqual(state.mutatorParents[1], original)
        XCTAssertTrue(state.mutatorAmountPlaying)
        XCTAssertEqual(state.mutatorAxisShownAmount, 0.5)
        state.undoManager.undo()
        XCTAssertFalse(state.mutatorAmountPlaying)
        XCTAssertEqual(state.mutatorAxisShownAmount, 1)
        XCTAssertEqual(buffer(of: state).values, rounded(original))
        state.undoManager.redo()
        XCTAssertEqual(buffer(of: state).values, heard)
        XCTAssertEqual(state.mutatorAxisShownAmount, 0.5)
    }

    /// Po kliknięciu innej kratki „Save” bierze ją, a nie dawny dźwięk spod fadera; „Latch” nic nie robi.
    func testStoreAndLatchTakeWhatIsHeardAfterAnotherBoxIsClicked() throws {
        let state = try bred()
        slide(state, to: 0.5)
        let mother = state.mutatorParents[G2Mutator.motherIndex]
        state.mutatorSetFocus(.child(3))
        XCTAssertEqual(state.mutatorAxisShownAmount, 1, "gra cały cel")

        state.mutatorAxisStore()
        XCTAssertEqual(state.mutatorStorage[0], state.mutatorParents[3])
        state.mutatorAxisLatch()
        XCTAssertEqual(state.mutatorParents[G2Mutator.motherIndex], mother)

        state.mutatorSetFocus(.mother)
        XCTAssertEqual(state.mutatorAxisShownAmount, 0)
        state.mutatorPanel.axisTarget = .random
        state.mutatorSetFocus(.child(3))
        XCTAssertNil(state.mutatorAxisShownAmount, "dziecko nie leży na drodze do wylosowanego celu")
    }

    func testLatchKeepsTheTargetWithSmoothLit() throws {
        let state = try state()
        state.mutatorPanel.smoothAxis = .all
        slide(state, to: 0.4)
        let target = try XCTUnwrap(state.mutatorAxis?.target)
        state.mutatorAxisLatch()
        slide(state, to: 0.4)
        XCTAssertEqual(state.mutatorAxis?.target, target)
    }

    /// Gałka przekręcona pod faderem zmienia to, co słychać, a nie cel; zapis bierze ją ze sobą.
    func testKnobUnderTheFaderBelongsToTheHeardSound() throws {
        let state = try bred()
        slide(state, to: 0.5)
        let original = state.mutatorParents[1]
        let gene = try XCTUnwrap(state.mutatorGenome.genes.first { $0.area == .voice && $0.maxValue == 127 })
        let value = buffer(of: state)[gene.key] == 11 ? 12 : 11
        state.applyDeviceParameter(slot: 0, area: .voice, moduleID: gene.moduleID,
                                   paramIndex: gene.paramIndex, value: value,
                                   variation: G2Patch.mutatorVariation)
        XCTAssertEqual(state.mutatorParents[1], original)
        state.mutatorStoreHeardSound(in: .child(4))
        XCTAssertEqual(state.mutatorParents[4]?[gene.key], Double(value))
    }

    /// Pod faderem gra bufor, więc nie świeci żadna wariacja.
    func testNoVariationIsLitUnderTheFader() throws {
        let state = try state()
        state.mutatorSetFocus(G2MutatorBox(.variations, 2))
        slide(state, to: 0.5)
        XCTAssertTrue(state.isAuditioningMutation)
        XCTAssertNil(state.mutatorHighlight)
    }

    func testPanelControllerRemembersTarget() throws {
        let suite = "MutatorAxisTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let panels = PanelController(defaults: defaults)
        XCTAssertEqual(panels.mutatorPanelSettings.axisTarget, .random)
        panels.mutatorPanelSettings.axisTarget = .focus
        XCTAssertEqual(PanelController(defaults: defaults).mutatorPanelSettings.axisTarget, .focus)
    }
}
