@testable import G2Core
@testable import G2EditorCore
import XCTest

/// Animacja sygnału na kanwie (⌘-klik w Shake Cables): kolejność, przełączniki i diody.
final class SignalFlowTests: XCTestCase {
    private let osc = 7, filter = 51, envelope = 20, lfo = 26

    private func module(_ id: Int, _ type: Int, _ parameters: [Int]? = nil) -> G2Module {
        var module = G2Module(id: id, typeID: type, area: .voice)
        module.parameters = parameters ?? ModuleDefaultsDatabase.defaults(forTypeID: type)
        return module
    }

    private func modules(_ types: Int...) -> [G2Module] {
        types.enumerated().map { module($0.offset + 1, $0.element) }
    }

    private func cable(_ from: Int, _ to: Int, output: Int = 0, input: Int = 0, fromInput: Bool = false) -> G2Cable {
        G2Cable(fromModule: from, fromConnector: output, toModule: to, toConnector: input,
                color: .red, area: .voice, sourceIsOutput: !fromInput)
    }

    /// Kabel → krok, w którym nim biegnie.
    private func steps(_ flow: SignalFlow) -> [Int: Int] {
        var steps: [Int: Int] = [:]
        for (output, hops) in flow.hops {
            for hop in hops { steps[hop.cable] = (flow.starts[output.moduleID] ?? 0) + hop.distance }
        }
        return steps
    }

    /// Kable, którymi coś pobiegło w `waves` pierwszych falach (jedna na 10 s).
    private func cablesUsed(_ modules: [G2Module], _ cables: [G2Cable], waves: Int = 1,
                            lights: SignalLights? = nil) -> Set<Int>
    {
        var engine = SignalFlowEngine()
        engine.update(modules: modules, cables: cables)
        var used: Set<Int> = []
        for tick in 0 ..< waves * 100 - 1 {
            engine.advance(to: Double(tick) / 10, rate: 0.1, lights: lights)
            used.formUnion(engine.pulses.map(\.hop.cable))
        }
        return used
    }

    // MARK: - Kolejność

    /// Filtr czeka na sygnał, który idzie najdłużej: LFO → obwiednia → filtr.
    func testModuleWaitsForTheLongestWay() {
        let flow = SignalFlow(modules: modules(osc, filter, envelope, lfo, filter),
                              cables: [cable(1, 2), cable(4, 3, input: 1), cable(3, 2, input: 1), cable(2, 5)])
        XCTAssertEqual(steps(flow), [0: 0, 1: 0, 2: 1, 3: 2])
        XCTAssertEqual(flow.steps, 3)
    }

    /// Oscylator gra sam, nawet gdy coś go moduluje.
    func testGeneratorStartsAtOnce() {
        let flow = SignalFlow(modules: modules(lfo, osc, filter), cables: [cable(1, 2), cable(2, 3)])
        XCTAssertEqual(steps(flow), [0: 0, 1: 0])
    }

    func testFeedbackDoesNotHang() {
        let modules = modules(filter, filter, osc)
        let cables = [cable(3, 1), cable(1, 2), cable(2, 1, input: 1)]
        XCTAssertEqual(steps(SignalFlow(modules: modules, cables: cables))[0], 0)
        XCTAssertEqual(cablesUsed(modules, cables), [0, 1, 2])
    }

    /// Szereg wejść: sygnał idzie od wyjścia, choćby drugi kabel był zapisany odwrotnie.
    func testInputChainRunsAwayFromTheOutput() {
        let flow = SignalFlow(modules: modules(osc, filter, filter),
                              cables: [cable(1, 2), cable(3, 2, fromInput: true)])
        let hops = flow.hops[G2Connector(moduleID: 1, index: 0, isOutput: true)]
        XCTAssertEqual(hops?.map(\.isReversed), [false, true])
        XCTAssertEqual(steps(flow), [0: 0, 1: 1])
    }

    func testCablesWithoutAnOutputCarryNothing() {
        let flow = SignalFlow(modules: modules(filter, filter), cables: [cable(1, 2, fromInput: true)])
        XCTAssertTrue(flow.hops.isEmpty)
        XCTAssertEqual(flow.steps, 0)
        XCTAssertEqual(SignalFlow(modules: [], cables: []).steps, 0)
    }

    // MARK: - Co przepuszczają moduły

    func testSilentModulesSendNothing() {
        // Filtr bez kabla na wejściu i wyłączony oscylator.
        XCTAssertEqual(cablesUsed(modules(filter, filter), [cable(1, 2)]), [])
        var off = module(1, osc)
        off.parameters[9] = 0
        XCTAssertEqual(cablesUsed([off, module(2, filter)], [cable(1, 2)]), [])
    }

    /// Emulator 2026-12-30: wyłączony filtr przepuszcza dźwięk bez zmian, a jego modulacja nic nie robi.
    func testSwitchedOffFilterPassesTheSoundOnly() throws {
        var off = module(2, filter)
        try off.parameters[XCTUnwrap(ModuleDatabase.module(id: filter)?.paramNames.firstIndex(of: "Active"))] = 0
        let modules = [module(1, osc), off, module(3, filter)]
        XCTAssertEqual(cablesUsed(modules, [cable(1, 2, input: 0), cable(2, 3)]), [0, 1])
        XCTAssertEqual(cablesUsed(modules, [cable(1, 2, input: 1), cable(2, 3)]), [0])
    }

    /// Wyłączony kanał miksera niczego nie przepuszcza, Chain zawsze.
    func testMutedMixerChannelIsClosed() {
        // Mix2-1A: Lev1, On1, Lev2, On2, ExpLin; wejścia In1, In2, Chain.
        let modules = [module(1, osc), module(2, 194, [100, 0, 100, 1, 0]), module(3, filter)]
        XCTAssertEqual(cablesUsed(modules, [cable(1, 2, input: 0), cable(2, 3)]), [0])
        XCTAssertEqual(cablesUsed(modules, [cable(1, 2, input: 1), cable(2, 3)]), [0, 1])
        XCTAssertEqual(cablesUsed(modules, [cable(1, 2, input: 2), cable(2, 3)]), [0, 1])
    }

    /// Mux1-8 bez Norda: jedno wyjście na falę, co fala następne.
    func testMultiplexerSendsToOneOutputAtATime() {
        let modules = [module(1, osc), module(2, 21), module(3, lfo)] + (4 ... 11).map { module($0, filter) }
        let outputs = (0 ..< 8).map { cable(2, 4 + $0, output: $0) }
        let cables = [cable(1, 2), cable(3, 2, input: 1)] + outputs
        XCTAssertEqual(cablesUsed(modules, cables), [0, 1, 2])
        XCTAssertEqual(cablesUsed(modules, cables, waves: 2), [0, 1, 2, 3])
        // Dioda z Norda wskazuje czwarte wyjście.
        XCTAssertEqual(cablesUsed(modules, cables, waves: 2, lights: SignalLights(lit: [2: [3]])), [0, 1, 5])
        // Bez kabla w Ctrl zostaje pierwsze.
        XCTAssertEqual(cablesUsed(modules, [cable(1, 2)] + outputs, waves: 3), [0, 1])
    }

    func testMultiplexerPassesOnlyTheLitInput() {
        let modules = [module(1, osc), module(2, osc), module(3, 124), module(4, filter)]
        let cables = [cable(1, 3, input: 0), cable(2, 3, input: 5), cable(3, 4)]
        XCTAssertEqual(cablesUsed(Array(modules.dropFirst()), Array(cables.dropFirst()), lights: SignalLights(lit: [3: [0]])), [0])
        XCTAssertEqual(cablesUsed(modules, cables, lights: SignalLights(lit: [3: [5]])), [0, 1, 2])
    }

    /// Położenia sprawdzone w emulatorze 2026-12-30.
    func testSwitchesFollowTheirButtons() {
        func used(_ type: Int, _ position: Int, _ cables: [G2Cable]) -> Set<Int> {
            cablesUsed([module(1, osc), module(2, type, [position]), module(3, filter), module(4, filter)], cables)
        }
        let outputs = [cable(1, 2), cable(2, 3, output: 0), cable(2, 4, output: 1)]
        // Sw1-2 ma wyjścia w kolejności Out2, Out1; Sw1-4 po kolei.
        XCTAssertEqual(used(90, 0, outputs), [0, 2])
        XCTAssertEqual(used(90, 1, outputs), [0, 1])
        XCTAssertEqual(used(88, 0, outputs), [0, 1])
        XCTAssertEqual(used(88, 1, outputs), [0, 2])
        // SwOnOffT: drugie wyjście to Ctrl, które niesie położenie.
        XCTAssertEqual(used(76, 0, outputs), [0, 2])
        XCTAssertEqual(used(76, 1, outputs), [0, 1, 2])
        // Sw2-1: oscylator w pierwszym wejściu.
        XCTAssertEqual(used(100, 0, [cable(1, 2), cable(2, 3)]), [0, 1])
        XCTAssertEqual(used(100, 1, [cable(1, 2), cable(2, 3)]), [0])
        // ValSw2-1 bez Ctrl: próg 0 już osiągnięty, więc gra drugie wejście.
        XCTAssertEqual(used(105, 0, [cable(1, 2), cable(2, 3)]), [0])
        XCTAssertEqual(used(105, 20, [cable(1, 2), cable(2, 3)]), [0, 1])
    }

    // MARK: - Diody z Norda

    /// LFO z diodą wysyła impuls, gdy się zapali, a nie razem z falą.
    func testLightSetsTheRhythm() {
        var engine = SignalFlowEngine()
        engine.update(modules: modules(lfo, filter), cables: [cable(1, 2)])
        var starts: Set<Double> = []
        for tick in 0 ..< 40 {
            let isLit = tick % 10 >= 5
            engine.advance(to: Double(tick) / 10, rate: 4, lights: SignalLights(lit: [1: isLit ? [0] : []]))
            starts.formUnion(engine.pulses.map(\.start))
        }
        XCTAssertEqual(starts, [0.5, 1.5, 2.5, 3.5])
    }

    /// Obwiednia przepuszcza dźwięk, dopóki świeci i chwilę po zgaśnięciu.
    func testEnvelopeLetsTheSoundThroughWhileItIsOpen() {
        let modules = modules(osc, envelope, filter)
        let cables = [cable(1, 2, input: 0), cable(2, 3, output: 1)]
        XCTAssertEqual(cablesUsed(modules, cables), [0, 1])
        XCTAssertEqual(cablesUsed(modules, cables, lights: SignalLights(lit: [2: []])), [0])
        XCTAssertEqual(cablesUsed(modules, cables, lights: SignalLights(lit: [2: [0]])), [0, 1])
    }

    /// SeqEvent: wyzwalacz idzie tylko z zaznaczonego kroku, Link na początku sekwencji.
    func testSequencerSendsMarkedStepsOnly() throws {
        var sequencer = module(1, 144)
        sequencer.parameters = Array(repeating: 0, count: sequencer.parameters.count)
        let names = try XCTUnwrap(ModuleDatabase.module(id: 144)).paramNames
        try sequencer.parameters[XCTUnwrap(names.firstIndex(of: "Seq1Step3"))] = 1
        let signal = SignalModule(sequencer) { _ in true }
        XCTAssertEqual(signal.outputs(litFrom: [1], to: [2]), [1])
        XCTAssertEqual(signal.outputs(litFrom: [2], to: [3]), [])
        XCTAssertEqual(signal.outputs(litFrom: [15], to: [0]), [0])
        XCTAssertEqual(signal.outputs(litFrom: [3], to: [16]), [])
    }

    /// Diody modułów Gate i Invert miały w danych ten sam numer: świeciła tylko jedna.
    func testBothLightsOfGateAndInvertAreTheirOwn() {
        for type in [5, 64] {
            let leds = G2VisualStream.singleLeds(typeID: type)
            XCTAssertEqual(leds.map(\.codeRef), [0, 1])
            XCTAssertLessThan(leds[0].xPt, leds[1].xPt)
        }
        let signal = SignalModule(module(1, 64)) { _ in true }
        XCTAssertEqual(signal.outputs(litFrom: [0], to: [0, 1]), [1])
    }

    func testStoppedClockIsNotAPosition() {
        let lights = SignalLights(leds: [], groups: [.init(area: .voice, moduleID: 1, value: 0xFFF),
                                                     .init(area: .voice, moduleID: 2, value: 4),
                                                     .init(area: .fx, moduleID: 3, value: 4)],
                                  area: .voice, modules: modules(21, 21, 21))
        XCTAssertEqual(lights.lit, [1: [], 2: [4]])
    }

    // MARK: - Czas

    func testRateSetsHowOftenWavesStart() {
        func waves(rate: Double) -> Int {
            var engine = SignalFlowEngine()
            engine.update(modules: modules(osc, filter), cables: [cable(1, 2)])
            var starts: Set<Double> = []
            for tick in 0 ... 100 {
                engine.advance(to: Double(tick) / 10, rate: rate, lights: nil)
                starts.formUnion(engine.pulses.map(\.start))
            }
            return starts.count
        }
        XCTAssertEqual(waves(rate: 0.5), 6)
        XCTAssertEqual(waves(rate: 2), 21)
    }

    /// Schowane okno: po powrocie nie nadrabiamy zaległych fal.
    /// Ile razy rozbłysło każde wyjście modułu w ciągu `seconds`.
    private func sends(_ modules: [G2Module], _ cables: [G2Cable], from id: Int, seconds: Int,
                       clock: SignalClock?, rate: Double = 4) -> [Int: Int]
    {
        var engine = SignalFlowEngine()
        engine.update(modules: modules, cables: cables)
        var seen: Set<String> = []
        for tick in 0 ..< seconds * 20 {
            engine.advance(to: Double(tick) / 20, rate: rate, lights: nil, clock: clock)
            for flash in engine.flashes where flash.output.moduleID == id { seen.insert("\(flash.output.index) \(flash.start)") }
        }
        return Dictionary(grouping: seen) { Int($0.prefix(1)) ?? -1 }.mapValues(\.count)
    }

    /// Kable zegara idą raz na ćwierćnutę w tempie z Norda, Sync co tyle ćwierćnut, ile ustawiono,
    /// a Clk Active tylko przy starcie. Suwak Rate niczego tu nie zmienia.
    func testClockCablesFollowTheTempo() {
        let clock = module(1, 68, [64, 1, 1, 2, 0]) // Master, Sync co 4
        let modules = [clock, module(2, 69, [3]), module(3, 69, [39]), module(4, filter), module(5, filter)]
        let cables = [cable(1, 2, output: 1), cable(1, 3, output: 1), cable(1, 4, output: 2),
                      cable(1, 5, output: 3), cable(1, 4, output: 0), cable(2, 4), cable(3, 5)]
        let master = SignalClock(bpm: 120, isRunning: true)
        XCTAssertEqual(sends(modules, cables, from: 1, seconds: 10, clock: master), [0: 20, 1: 20, 2: 1, 3: 5])
        XCTAssertEqual(sends(modules, cables, from: 1, seconds: 10, clock: master, rate: 0.1), [0: 20, 1: 20, 2: 1, 3: 5])
        // 4 szesnastki = każda ćwierćnuta, 40 szesnastek = co dziesiąta. Impuls biegnie do dzielnika
        // 0,93 s, więc z 18 ćwierćnut ostatnia dochodzi już po pomiarze.
        XCTAssertEqual(sends(modules, cables, from: 2, seconds: 9, clock: master)[0], 17)
        XCTAssertEqual(sends(modules, cables, from: 3, seconds: 9, clock: master)[0], 2)
        XCTAssertEqual(sends(modules, cables, from: 1, seconds: 10, clock: SignalClock(bpm: 60, isRunning: true))[1], 10)
    }

    func testStoppedOrOwnClock() {
        let cables = [cable(1, 2, output: 1)]
        let stopped = SignalClock(bpm: 120, isRunning: false)
        XCTAssertEqual(sends([module(1, 68, [64, 1, 1, 2, 0]), module(2, filter)], cables, from: 1, seconds: 5, clock: stopped), [:])
        // Internal, 120 BPM: gra mimo zatrzymanego Master Clock; wyłączony milczy.
        XCTAssertEqual(sends([module(1, 68, [64, 1, 0, 2, 0]), module(2, filter)], cables, from: 1, seconds: 5, clock: stopped), [1: 10])
        XCTAssertEqual(sends([module(1, 68, [64, 0, 0, 2, 0]), module(2, filter)], cables, from: 1, seconds: 5, clock: stopped), [:])
        // Bez Norda zegar idzie za suwakiem Rate.
        XCTAssertEqual(sends([module(1, 68, [64, 1, 1, 2, 0]), module(2, filter)], cables, from: 1, seconds: 5, clock: nil, rate: 1), [1: 5])
    }

    func testLongPauseDoesNotFloodTheCanvas() {
        var engine = SignalFlowEngine()
        engine.update(modules: modules(osc, filter), cables: [cable(1, 2)])
        engine.advance(to: 0, rate: 4, lights: nil)
        engine.advance(to: 600, rate: 4, lights: nil)
        XCTAssertEqual(engine.pulses.map(\.start), [600])
    }

    /// Kręcenie gałką nie zrywa animacji, przepięcie kabla zaczyna ją od nowa.
    func testTurningAKnobKeepsThePulses() {
        var engine = SignalFlowEngine()
        var modules = modules(osc, filter)
        engine.update(modules: modules, cables: [cable(1, 2)])
        engine.advance(to: 0, rate: 1, lights: nil)
        modules[0].parameters[0] = 10
        engine.update(modules: modules, cables: [cable(1, 2)])
        XCTAssertEqual(engine.pulses.count, 1)
        engine.update(modules: modules, cables: [cable(1, 2, input: 1)])
        XCTAssertTrue(engine.pulses.isEmpty)
    }

    @MainActor func testStartingTheAnimationShowsHiddenCables() {
        let view = CanvasViewState()
        view.hideAllCables()
        view.toggleSignalFlow()
        XCTAssertNotNil(view.signalFlowStart)
        XCTAssertFalse(view.allCablesHidden)
        view.toggleSignalFlow()
        XCTAssertNil(view.signalFlowStart)
    }

    func testStyleStaysInRange() {
        let standard = SignalAnimationStyle()
        XCTAssertEqual([standard.strength, standard.rate, standard.flash], [0.58, 3.4, 0.3])
        let wild = SignalAnimationStyle(strength: 0, rate: 900, flash: -5)
        XCTAssertEqual([wild.strength, wild.rate, wild.flash], [0.1, 4, 0])
    }
}
