import G2Core
import XCTest

/// Wpisanie wartości z klawiatury — najbliższa pozycja gałki wg tekstu z kanwy.
final class G2ValueEntryTests: XCTestCase {
    private func module(_ typeID: Int) -> G2Module {
        var module = G2Module(id: 1, typeID: typeID, area: .voice)
        module.parameters = ModuleDefaultsDatabase.defaults(forTypeID: typeID)
        return module
    }

    private func entry(_ input: String, typeID: Int, param: Int, current: Int = 64) -> Int? {
        let module = module(typeID)
        return G2ValueEntry.value(for: input, current: current, in: 0 ... 127) {
            G2ParameterText.value(paramIndex: param, value: $0, module: module)
        }
    }

    private func text(_ value: Int?, typeID: Int, param: Int) -> String? {
        value.map { G2ParameterText.value(paramIndex: param, value: $0, module: module(typeID)) }
    }

    func testSecondsAndMillisecondsMeetOnTheSameScale() {
        // EnvADSR Attack: wyświetlacz pisze „947m" i „1.85s"
        let half = entry("0.5 s", typeID: 20, param: 1)
        XCTAssertEqual(half, entry("500ms", typeID: 20, param: 1))
        XCTAssertEqual(text(entry("1.85s", typeID: 20, param: 1), typeID: 20, param: 1), "1.85s")
    }

    func testKilohertzAsKOrKHz() {
        // FltClassic Freq
        let value = entry("880Hz", typeID: 92, param: 0)
        XCTAssertEqual(text(value, typeID: 92, param: 0), "880Hz")
        XCTAssertEqual(entry("2.49k", typeID: 92, param: 0), entry("2.49 kHz", typeID: 92, param: 0))
    }

    func testBareNumberUsesTheUnitShownNow() {
        // Gałka stoi na „523Hz" (63) — „880" to herce; na „1.48kHz" (81) — „2.49" to kiloherce.
        XCTAssertEqual(text(entry("880", typeID: 92, param: 0, current: 63), typeID: 92, param: 0), "880Hz")
        XCTAssertEqual(text(entry("2.49", typeID: 92, param: 0, current: 81), typeID: 92, param: 0), "2.49kHz")
    }

    func testLfoRateKeepsSecondsAndHertzApart() {
        // LfoB (24) Rate: wolny koniec w sekundach okresu, szybki w hercach
        let value = entry("1Hz", typeID: 24, param: 0)
        XCTAssertTrue(text(value, typeID: 24, param: 0)?.hasSuffix("Hz") == true)
    }

    func testRawPositionInParentheses() {
        XCTAssertEqual(entry("(70)", typeID: 92, param: 0), 70)
        XCTAssertNil(entry("(200)", typeID: 92, param: 0))
    }

    func testExactLabelWinsOverNumbers() {
        // OscB Coarse: „-64  +0" — porównanie bez spacji
        XCTAssertEqual(entry("-55 +0", typeID: 7, param: 0), 9)
    }

    func testNonsenseGivesNil() {
        XCTAssertNil(entry("abc", typeID: 92, param: 0))
        XCTAssertNil(entry("5 BPM", typeID: 92, param: 0))
    }

    /// SeqVal w Uni pokazuje połówki samą kropką — wpisane „16.5” ma trafić w „16.”, nie w „16”.
    func testHalfStepsOfSeqValCanBeTyped() {
        func value(_ typed: String) -> Int? {
            G2ValueEntry.value(for: typed, current: 0, in: 0 ... 127) { g2SeqValText($0, bipolar: false) }
        }
        XCTAssertEqual(value("16"), 32)
        XCTAssertEqual(value("16."), 33)
        XCTAssertEqual(value("16.5"), 33)
        XCTAssertEqual(value("64"), 127)
    }

    func testNumbersPastTheScaleAreRefused() {
        func value(_ typed: String) -> Int? {
            G2ValueEntry.value(for: typed, current: 0, in: 0 ... 99) { String($0) }
        }
        XCTAssertEqual(value("99"), 99)
        XCTAssertEqual(value("99.4"), 99)
        XCTAssertEqual(value("100"), 99)
        XCTAssertNil(value("101"))
        XCTAssertNil(value("99999"))
        XCTAssertNil(value("-5"))
        XCTAssertNil(entry("900 kHz", typeID: 92, param: 0))
        XCTAssertNil(entry("500 s", typeID: 20, param: 1))
    }

    func testCommaReadsLikeADot() {
        XCTAssertEqual(entry("0,5 s", typeID: 20, param: 1), entry("0.5 s", typeID: 20, param: 1))
        XCTAssertNotNil(entry("0,5 s", typeID: 20, param: 1))
    }

    func testTextAroundTheNumberIsRefused() {
        for typed in ["abc880", "1.2.3", "--5", "880 5", "12abc"] {
            XCTAssertNil(entry(typed, typeID: 92, param: 0), typed)
        }
        // OscB Coarse shows two numbers, so one may follow the other.
        XCTAssertEqual(entry("-55 +3", typeID: 7, param: 0), 9)
    }

    func testFieldTakesOnlyWhatTheKnobShows() {
        func cleaned(_ typed: String, typeID: Int, param: Int) -> String {
            let module = module(typeID)
            return G2ValueEntry.filter(in: 0 ... 127) {
                G2ParameterText.value(paramIndex: param, value: $0, module: module)
            }.cleaned(typed)
        }
        // FltClassic Freq is in hertz, EnvADSR Attack in seconds.
        XCTAssertEqual(cleaned("2.49 kHz", typeID: 92, param: 0), "2.49 kHz")
        XCTAssertEqual(cleaned("a8b8c0", typeID: 92, param: 0), "880")
        XCTAssertEqual(cleaned("0,5 s", typeID: 20, param: 1), "0,5 s")
        XCTAssertEqual(cleaned("500kg", typeID: 20, param: 1), "500")
        let plain = G2ValueEntry.filter(in: 0 ... 127) { String($0) }
        XCTAssertEqual(plain.cleaned("-6x4.5ok"), "-64.5")
        XCTAssertEqual(plain.cleaned("9999999"), "99999")
        XCTAssertEqual(plain.cleaned("(127)"), "(127)")
    }

    /// Whatever is typed, a knob gets a position it really has, or nothing; and it can always be given the texts it shows.
    func testNoTextTakesAKnobOutOfItsRange() {
        let refused = ["9999999", "-9999999", "(9999999)", "(-5)", String(repeating: "9", count: 400), "9999999Hz", "9999999s",
                       "", "-", ".", "()", "abc", "żółć", "🙂", "nan", "inf", "1e99", "abc12", "1.2.3", "--5"]
        var knobs = 0
        for typeID in 0 ... 255 {
            guard let ui = ModuleUIDatabase.shared.uiDef(forID: typeID) else { continue }
            let module = module(typeID)
            for knob in ui.knobs where module.parameters.indices.contains(knob.codeRef) {
                knobs += 1
                let index = knob.codeRef
                let range = ParameterRangeDatabase.range(moduleTypeID: typeID, codeRef: index) ?? 0 ... 127
                let texts = range.map { G2ParameterText.value(paramIndex: index, value: $0, module: module) }
                func entered(_ text: String) -> Int? {
                    G2ValueEntry.value(for: text, current: module.parameters[index], in: range) { texts[$0 - range.lowerBound] }
                }
                for text in refused { XCTAssertNil(entered(text), "\(typeID):\(index) \(text)") }
                let filter = G2ValueEntry.filter(in: range) { texts[$0 - range.lowerBound] }
                for text in Set(texts) {
                    XCTAssertEqual(filter.cleaned(text), text, "\(typeID):\(index)")
                    XCTAssertEqual(entered(text), range.lowerBound + texts.firstIndex(of: text)!, "\(typeID):\(index) \(text)")
                }
            }
        }
        XCTAssertGreaterThan(knobs, 400)
    }
}
