import G2Core
import XCTest

/// Tekst wartości parametru — ten sam, który pokazuje moduł na kanwie.
final class G2ParameterTextTests: XCTestCase {
    private func module(_ typeID: Int) -> G2Module {
        var module = G2Module(id: 1, typeID: typeID, area: .voice)
        module.parameters = ModuleDefaultsDatabase.defaults(forTypeID: typeID)
        return module
    }

    func testNamePrefersPanelLabelAndFallsBackToCodeName() {
        XCTAssertEqual(G2ParameterText.name(moduleTypeID: 4, paramIndex: 0), "Dest") // 2-Out
        XCTAssertEqual(G2ParameterText.name(moduleTypeID: 9999, paramIndex: 2), "Param 2")
    }

    func testOscillatorFrequencyReadsLikeTheModuleDisplay() {
        let osc = module(7) // OscB, FreqCoarse=64 w trybie Semi → E4 / 0 półtonów
        let text = G2ParameterText.value(paramIndex: 0, value: 64, module: osc)
        XCTAssertFalse(text.isEmpty)
        XCTAssertNotEqual(text, "64", "częstotliwość ma funkcję tekstu, nie gołą liczbę")
    }

    func testEnvelopeTimeHasUnits() {
        let env = module(20) // EnvADSR
        let attack = G2ParameterText.value(paramIndex: 1, value: 64, module: env)
        XCTAssertTrue(attack.hasSuffix("m") || attack.hasSuffix("s"), attack) // „0.5m" jak na wyświetlaczu modułu
    }

    func testActiveButtonHasTwoStates() throws {
        let options = try XCTUnwrap(G2ParameterText.buttonOptions(moduleTypeID: 92, paramIndex: 5)) // FltClassic.Active
        XCTAssertEqual(options.count, 2)
        XCTAssertEqual([options.text(for: 0), options.text(for: 1)], ["Off", "On"])
    }

    func testKnobParameterIsNotAButton() {
        XCTAssertNil(G2ParameterText.buttonOptions(moduleTypeID: 92, paramIndex: 0)) // FltClassic.Freq
    }

    /// Pionowe ButtonRadio: BVerhue pisze napisy od góry, a wartość liczy od dołu
    /// (kanwa zaznacza `count-1-wartość`). g2ools `params.py`: LpBpHpBr i LpBpHp — 0 = LP.
    func testVerticalRadioButtonsCountFromTheBottom() throws {
        let fltNord = try XCTUnwrap(ModuleDatabase.module(shortName: "FltNord"))
        let filterType = try XCTUnwrap(fltNord.paramNames.firstIndex(of: "FilterType"))
        let nord = try XCTUnwrap(G2ParameterText.buttonOptions(moduleTypeID: fltNord.id, paramIndex: filterType))
        XCTAssertEqual((0 ..< 4).map(nord.text(for:)), ["LP", "BP", "HP", "BR"])

        let drum = try XCTUnwrap(ModuleDatabase.module(shortName: "DrumSynth"))
        let noiseMode = try XCTUnwrap(drum.paramNames.firstIndex(of: "NoiseFltMode"))
        let drumOptions = try XCTUnwrap(G2ParameterText.buttonOptions(moduleTypeID: drum.id, paramIndex: noiseMode))
        XCTAssertEqual((0 ..< 3).map(drumOptions.text(for:)), ["LP", "BP", "HP"])
    }

    /// Panel ma cztery napisy (0/+6/+12/+18 dB), a wyjście zna dwa stany. Napisy spoza
    /// zakresu trafiały do list wyboru i do plików (Loquelic Seq Keys, 2026-12-30).
    func testOutputPadOffersOnlyTheTwoRealStates() throws {
        for typeID in [3, 4] {
            let options = try XCTUnwrap(G2ParameterText.buttonOptions(moduleTypeID: typeID, paramIndex: 2))
            XCTAssertEqual(options.count, 2)
            XCTAssertEqual(options.labels, ["0dB", "+6dB"])
            XCTAssertEqual(options.text(for: 3), "+6dB") // tak gra wartość 3 z pliku
        }
    }

    /// Reguła ogólna: przycisk nie proponuje więcej stanów, niż ma parametr (LfoA, LfoC… bez „Clk").
    func testButtonsNeverOfferMoreStatesThanTheParameterHas() {
        for definition in ModuleDatabase.all {
            for index in definition.paramNames.indices {
                guard let options = G2ParameterText.buttonOptions(moduleTypeID: definition.id, paramIndex: index),
                      let range = ParameterRangeDatabase.range(moduleTypeID: definition.id, codeRef: index)
                else { continue }
                XCTAssertLessThanOrEqual(options.count, range.upperBound + 1,
                                         "\(definition.shortName).\(definition.paramNames[index])")
            }
        }
    }
}
