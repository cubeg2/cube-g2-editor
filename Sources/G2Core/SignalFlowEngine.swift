// SignalFlowEngine.swift
// Co w danej chwili biegnie kablami w animacji sygnału. Generatory wysyłają falę co
// `1 / rate` sekundy; fala przechodzi moduł po module i kończy się tam, gdzie patch jej nie
// przepuszcza. Moduły z diodą wysyłają impuls, gdy Nord zapali ich diodę, więc LFO,
// sekwencer albo obwiednia idą w swoim prawdziwym tempie. Moduł zegara diody nie ma, więc
// przy podłączonym Nordzie jego kable mrugają raz na ćwierćnutę według tempa.

import Foundation

/// Diody jednego obszaru patcha, tak jak nadaje je Nord.
public struct SignalLights: Equatable, Sendable {
    /// Świecące diody modułu (`CodeRef`); pusty zbiór = wszystkie zgaszone. Modułu bez danych nie ma.
    public var lit: [Int: Set<Int>]

    public init(lit: [Int: Set<Int>] = [:]) {
        self.lit = lit
    }

    /// Odczyty z `DeviceConnection`, przycięte do jednego obszaru.
    public init(leds: [G2LedReading], groups: [G2LedGroupReading], area: PatchArea, modules: [G2Module]) {
        lit = [:]
        for led in leds where led.area == area {
            lit[led.moduleID, default: []].formUnion(led.isLit ? [led.codeRef] : [])
        }
        let types = Dictionary(modules.map { ($0.id, $0.typeID) }) { first, _ in first }
        for group in groups where group.area == area {
            guard let type = types[group.moduleID] else { continue }
            let codeRefs = G2VisualStream.groupLeds(typeID: type).map(\.codeRef)
            // Stojący zegar zapala całą grupę (0xFFF): to nie jest żadna pozycja.
            lit[group.moduleID] = group.value == 0xFFF
                ? [] : Set(G2VisualStream.litCodeRefs(groupValue: group.value, codeRefs: codeRefs))
        }
    }
}

/// Master Clock podłączonego Norda.
public struct SignalClock: Equatable, Sendable {
    public var bpm: Int
    public var isRunning: Bool

    public init(bpm: Int, isRunning: Bool) {
        self.bpm = bpm
        self.isRunning = isRunning
    }
}

public struct SignalFlowEngine {
    public struct Pulse: Equatable, Sendable {
        public let hop: SignalFlow.Hop
        public let start: Double
    }

    public struct Flash: Equatable, Sendable {
        public let output: G2Connector
        public let start: Double
    }

    private struct Wave {
        /// Numer fali: Mux i liczniki bez danych z Norda idą po nim po kolei.
        let turn: Int
        /// Moduł, którego dioda albo zegar zaczął falę, i jego wyjścia; `nil` = fala od generatorów.
        let origin: (module: Int, outputs: Set<Int>)?
        var step: Int
        var time: Double
        var reached: [Int: Set<Int>] = [:]
        /// W fali zegara: co ile ćwierćnut przychodzi takt do modułu. ClkDiv mnoży to przez swój dzielnik.
        var spacing: [Int: Double] = [:]
    }

    public private(set) var pulses: [Pulse] = []
    public private(set) var flashes: [Flash] = []

    private var flow = SignalFlow(modules: [], cables: [])
    private var modules: [Int: SignalModule] = [:]
    private var clocks: [(id: Int, module: SignalModule)] = []
    private var byStart: [Int: [Int]] = [:]
    private var shape: [Int] = []
    private var cables: [G2Cable] = []
    private var latest: [G2Module] = []

    private var waves: [Wave] = []
    private var turn = 0
    private var nextWave: Double?
    private var lastTime: Double?
    private var lights: SignalLights?
    /// Chodzące moduły zegara: numer następnej ćwierćnuty i jej czas.
    private var beats: [Int: (beat: Int, time: Double)] = [:]
    /// Moduły, których dioda świeci według ostatniego odczytu.
    private var litModules: [Int] = []
    private var lastLit: [Int: Double] = [:]
    private var lastSent: [Int: Double] = [:]

    /// Szybciej dioda i tak nie miga widocznie, a impulsy zlałyby się w ciągłą kreskę.
    private static let shortestGap = 0.1
    /// Dioda obwiedni gaśnie z puszczeniem klawisza, a dźwięk jeszcze wybrzmiewa.
    private static let releaseTail = 1.0
    static let mostPulses = 320
    /// Krótsza przerwa w rysowaniu to zacięcie, dłuższa — schowane okno: fal nie nadrabiamy.
    private static let longestPause = 1.0

    public init() {}

    /// Kroki idą w tempie próbki wybranej 2026-12-30; w długich patchach szybciej.
    public var stride: Double {
        min(0.93, 7 / Double(max(1, flow.steps)))
    }

    /// Ile impuls biegnie jednym kablem.
    public var travel: Double {
        stride * 0.8
    }

    public var isEmpty: Bool {
        flow.steps == 0
    }

    // MARK: - Patch

    /// Zmiana gałki zostawia impulsy w spokoju, zmiana modułów albo kabli zaczyna od nowa.
    public mutating func update(modules list: [G2Module], cables: [G2Cable]) {
        // Wołane co klatkę z tą samą listą, a porównanie tej samej tablicy nic nie kosztuje.
        guard list != latest || cables != self.cables else { return }
        let shape = list.flatMap { [$0.id, $0.typeID] }
        if shape != self.shape || cables != self.cables {
            let old = self
            self = SignalFlowEngine()
            turn = old.turn
            lights = old.lights
            self.shape = shape
            self.cables = cables
            flow = SignalFlow(modules: list, cables: cables)
            byStart = Dictionary(grouping: list.map(\.id)) { [flow] in flow.starts[$0] ?? 0 }
        }
        latest = list
        let fed = flow.fedInputs
        modules = Dictionary(list.map { module in
            (module.id, SignalModule(module) {
                fed.contains(G2Connector(moduleID: module.id, index: $0, isOutput: false))
            })
        }) { first, _ in first }
        clocks = modules.filter(\.value.isClock).sorted { $0.key < $1.key }.map { ($0.key, $0.value) }
    }

    // MARK: - Czas

    /// `rate` = fale na sekundę; `lights` = `nil`, gdy Nord niczego nie nadaje;
    /// `clock` = `nil` bez Norda, wtedy zegary idą razem z generatorami.
    public mutating func advance(to now: Double, rate: Double, lights new: SignalLights?, clock: SignalClock? = nil) {
        if let lastTime, now < lastTime || now - lastTime > Self.longestPause {
            pulses = []
            flashes = []
            waves = []
            nextWave = now
            for id in beats.keys { beats[id]?.time = now }
        }
        lastTime = now
        readLights(new, now: now)
        runClocks(clock, now: now)

        let period = 1 / max(0.01, rate)
        // Suwak przesunięty w stronę szybciej ma działać od razu, nie po starej przerwie.
        var next = min(nextWave ?? now, now + period)
        while next <= now {
            waves.append(Wave(turn: turn, origin: nil, step: 0, time: next))
            turn += 1
            next += period
        }
        nextWave = next

        var running = waves
        for index in running.indices { run(&running[index], until: now, isClocked: clock != nil) }
        let (steps, lifetime) = (flow.steps, travel * 1.25 + 0.6)
        waves = running.filter { $0.step < steps }
        pulses.removeAll { now - $0.start > lifetime }
        flashes.removeAll { now - $0.start > 1 }
    }

    private mutating func run(_ wave: inout Wave, until now: Double, isClocked: Bool) {
        while wave.step < flow.steps, wave.time <= now {
            for id in byStart[wave.step] ?? [] {
                guard let module = modules[id] else { continue }
                if let origin = wave.origin, wave.reached[id] == nil, origin.module != id { continue }
                if isClocked, module.isClock, wave.origin?.module != id { continue }
                var outputs = module.outputs(reached: wave.reached[id] ?? [], inGlobalWave: wave.origin == nil,
                                             lit: route(module), isOpen: isOpen(id, now: wave.time),
                                             isDriven: isDriven(module), turn: wave.turn)
                if let origin = wave.origin, origin.module == id { outputs = origin.outputs }
                if let divider = module.divider, let spacing = wave.spacing[id] {
                    wave.spacing[id] = spacing * Double(divider)
                    if !Self.isDue(every: spacing * Double(divider), beat: wave.turn) { outputs = [] }
                }
                for output in outputs.sorted() { send(module: id, output: output, wave: &wave) }
            }
            wave.step += 1
            wave.time += stride
        }
    }

    private mutating func send(module: Int, output: Int, wave: inout Wave) {
        let socket = G2Connector(moduleID: module, index: output, isOutput: true)
        guard let hops = flow.hops[socket] else { return }
        flashes.append(Flash(output: socket, start: wave.time))
        let spacing = wave.spacing[module].map { modules[module]?.clockSpacing(output: output) ?? $0 }
        for hop in hops {
            let end = hop.end
            if !end.isOutput {
                wave.reached[end.moduleID, default: []].insert(end.index)
                // Dzielnik liczy takty tylko z wejścia Clk, nie z Rst.
                if let spacing, modules[end.moduleID]?.divider == nil || end.index == 0 {
                    wave.spacing[end.moduleID] = min(spacing, wave.spacing[end.moduleID] ?? .infinity)
                }
            }
            guard pulses.count < Self.mostPulses else { continue }
            pulses.append(Pulse(hop: hop, start: wave.time + Double(hop.distance) * stride))
        }
    }

    // MARK: - Zegar

    /// Fala z każdego chodzącego modułu zegara raz na ćwierćnutę: takt 1/16 mrugałby 8 razy
    /// na sekundę, a 1/96 zlałby się w kreskę. Tempo jest z Norda, ale samej chwili taktu
    /// Nord nie podaje, więc mruganie może być przesunięte względem tego, co słychać.
    private mutating func runClocks(_ clock: SignalClock?, now: Double) {
        guard let clock else { return beats = [:] }
        for (id, module) in clocks {
            guard let bpm = module.tempo(master: clock), bpm > 0 else {
                beats[id] = nil
                continue
            }
            let length = 60 / Double(bpm)
            var (beat, time) = beats[id] ?? (0, now)
            time = min(time, now + length)
            while time <= now {
                // Clk Active to stan, nie takt: zmienia się tylko przy starcie.
                let outputs = module.clockOutputs.filter { output in
                    module.clockSpacing(output: output).map { Self.isDue(every: $0, beat: beat) } ?? (beat == 0)
                }
                waves.append(Wave(turn: beat, origin: (id, outputs), step: flow.starts[id] ?? 0, time: time,
                                  spacing: [id: 1]))
                beat += 1
                time += length
            }
            beats[id] = (beat, time)
        }
    }

    /// Czy w tej ćwierćnucie wypada takt, który przychodzi co `spacing` ćwierćnut.
    private static func isDue(every spacing: Double, beat: Int) -> Bool {
        let first = (Double(beat) / spacing - 1e-6).rounded(.up) * spacing
        return first < Double(beat + 1) - 1e-6
    }

    // MARK: - Diody

    private mutating func readLights(_ new: SignalLights?, now: Double) {
        defer { lights = new }
        guard let new else { return litModules = [] }
        let isSame = new == lights
        if !isSame { litModules = new.lit.filter { !$0.value.isEmpty }.map(\.key) }
        for id in litModules { lastLit[id] = now }
        if isSame { return }
        // Pierwszy odczyt po przerwie pokazuje stan, a nie to, że coś się właśnie zapaliło.
        guard let old = lights else { return }
        for (id, lit) in new.lit.sorted(by: { $0.key < $1.key }) {
            guard let before = old.lit[id], before != lit, let module = modules[id] else { continue }
            let outputs = module.outputs(litFrom: before, to: lit)
            guard !outputs.isEmpty, now - (lastSent[id] ?? -1) >= Self.shortestGap else { continue }
            lastSent[id] = now
            waves.append(Wave(turn: turn, origin: (id, outputs), step: flow.starts[id] ?? 0, time: now))
        }
    }

    /// Moduł idzie za swoją diodą, a nie za falą.
    private func isDriven(_ module: SignalModule) -> Bool {
        module.light == .emits && lights?.lit[module.module.id] != nil
    }

    /// Pozycja przełącznika z diody; `nil` = Nord jej nie nadaje.
    private func route(_ module: SignalModule) -> Int? {
        guard module.light == .route, let lit = lights?.lit[module.module.id] else { return nil }
        guard G2VisualStream.ledGroupModuleTypes.contains(module.module.typeID) else { return lit.isEmpty ? 0 : 1 }
        return lit.min()
    }

    private func isOpen(_ id: Int, now: Double) -> Bool {
        guard let lit = lights?.lit[id] else { return true }
        return !lit.isEmpty || now - (lastLit[id] ?? -.infinity) < Self.releaseTail
    }
}
