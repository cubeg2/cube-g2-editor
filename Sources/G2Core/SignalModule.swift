// SignalModule.swift
// Zachowanie modułu w animacji sygnału: czy sam coś wysyła, które wejście przechodzi na
// które wyjście i co mówi o tym jego dioda. Bez tego Mux świeciłby wszystkimi wyjściami naraz.
//
// Numery typów i kolejność gniazd: `ModuleDatabase`. Położenia przełączników sprawdzone
// w emulatorze 2026-12-30 (Sw1-2 ma wyjścia zapisane od końca: Out2, Out1).

import Foundation

public extension ModuleDef {
    /// Po wyłączeniu przyciskiem Power przepuszcza dźwięk bez zmian, zamiast milknąć. Sprawdzone
    /// w emulatorze 2026-12-30 na wszystkich filtrach, efektach, delayach i kształtowaniu fali,
    /// które mają ten przycisk; oscylatory milkną.
    var passesSoundWhenOff: Bool {
        paramNames.contains("Active") && (["Filter", "Delay", "FX", "Shaper"].contains(page) || shortName == "NoiseGate")
    }

    /// Wejścia dźwięku, a nie modulacji: In, InL, InR, In1…
    var soundInputs: Set<Int> {
        Set(inputs.indices.filter { inputs[$0].name.hasPrefix("In") })
    }
}

struct SignalModule {
    /// Jak dioda modułu ma się do sygnału.
    enum Light {
        /// Bez diody albo dioda o czym innym (miernik kompresora).
        case none
        /// Pokazuje, którędy sygnał idzie: Mux, ValSw, WindSw.
        case route
        /// Mignięcie = moduł coś wysłał: LFO, obwiednie, logika, sekwencery.
        case emits
    }

    let module: G2Module
    let page: String
    private let definition: ModuleDef?
    private let inputs: [String]
    private let outputs: [String]
    private let isFed: (Int) -> Bool

    init(_ module: G2Module, isFed: @escaping (Int) -> Bool) {
        let definition = ModuleDatabase.module(id: module.typeID)
        self.module = module
        self.definition = definition
        page = definition?.page ?? ""
        inputs = definition?.inputs.map(\.name) ?? []
        outputs = definition?.outputs.map(\.name) ?? []
        self.isFed = isFed
    }

    private var type: Int {
        module.typeID
    }

    private var allOutputs: Set<Int> {
        Set(outputs.indices)
    }

    private func input(_ name: String) -> Int? {
        inputs.firstIndex(of: name)
    }

    private func value(_ parameter: String) -> Int? {
        guard let index = definition?.paramNames.firstIndex(of: parameter),
              module.parameters.indices.contains(index) else { return nil }
        return module.parameters[index]
    }

    /// Wyłączony przyciskiem Power.
    var isOff: Bool {
        value("Active") == 0
    }

    /// Wejścia wyłączonych kanałów miksera. Chain przechodzi zawsze.
    private var mutedInputs: Set<Int> {
        guard page == "Mixer" else { return [] }
        return Set(inputs.indices.filter { index in
            inputs[index].hasPrefix("In") && value("On" + inputs[index].filter(\.isNumber)) == 0
        })
    }

    // MARK: - Kto zaczyna

    /// Wejście, które wyzwala moduł: obwiednię, perkusję, sekwencer, losowanie z zegarem.
    private var trigger: Int? {
        switch page {
        case "Env", "Osc", "Rnd": input("Gate") ?? input("Trig") ?? input("Clk")
        case "Seq": input("Clk") ?? input("Ctrl")
        default: nil
        }
    }

    /// Strony, na których moduł bez kabla na wejściu milczy.
    private static let processorPages: Set<String> = ["Filter", "Delay", "FX", "Mixer", "Level", "Shaper", "Switch"]
    /// Rozdzielacz głosów DX: leży wśród oscylatorów, ale sam nie gra.
    private static let dxRouter = 165

    /// Wysyła sygnał sam z siebie.
    var isGenerator: Bool {
        if inputs.isEmpty { return true }
        if let trigger { return !isFed(trigger) && inputs[trigger] != "Clk" && page != "Seq" }
        if ["Osc", "LFO", "Rnd"].contains(page), type != Self.dxRouter { return true }
        return !Self.processorPages.contains(page) && !inputs.indices.contains(where: isFed)
    }

    /// Rusza w kroku 0. Obwiednia otwierana klawiszem czeka na dźwięk, który przez nią idzie.
    var startsAtOnce: Bool {
        isGenerator && page != "Env"
    }

    // MARK: - Zegar

    /// ClkGen: bez diody, ale jego tempo znamy.
    var isClock: Bool {
        type == ClockGenSettings.typeID
    }

    /// Tempo modułu zegara; `nil` = stoi. Internal chodzi zawsze, Master idzie za Run w belce.
    func tempo(master: SignalClock) -> Int? {
        guard !isOff else { return nil }
        if module.parameters.indices.contains(ClockGenSettings.source), module.parameters[ClockGenSettings.source] == 0 {
            return ClockGenSettings.bpm(forRate: module.parameters[ClockGenSettings.rate])
        }
        return master.isRunning ? master.bpm : nil
    }

    var clockOutputs: Set<Int> {
        isClock ? allOutputs : []
    }

    /// Co ile ćwierćnut wyjście zegara wysyła takt; `nil` = to nie takt (Clk Active) albo nie zegar.
    func clockSpacing(output: Int) -> Double? {
        guard isClock, outputs.indices.contains(output) else { return nil }
        return switch outputs[output] {
        case "1/96": 1.0 / 24
        case "1/16": 1.0 / 4
        case "Sync": pow(2, Double(min(5, value("BeatSync") ?? 0)))
        default: nil
        }
    }

    /// Dzielnik ClkDiv, 1…128.
    var divider: Int? {
        type == 69 ? (value("Divider") ?? 0) + 1 : nil
    }

    // MARK: - Przełączniki

    private enum Path {
        case input(Int)
        case output(Int)
        case closed
    }

    /// Którędy przełącznik przepuszcza sygnał; `nil` = to nie przełącznik.
    /// `lit` to dioda albo numer świecącej diody, `turn` zastępuje ją, gdy Nord nie nadaje:
    /// każda fala idzie wtedy następnym wyjściem Muksa.
    private func path(lit: Int?, turn: Int) -> Path? {
        let position = module.parameters.first ?? 0
        /// Przełącznik z wejściem Ctrl: dioda, a bez niej co druga fala.
        func isOn(control: Int) -> Bool {
            if let lit { return lit > 0 }
            return isFed(control) ? turn % 2 == 1 : position == 0
        }
        func channel(control: Int) -> Int {
            lit ?? (isFed(control) ? turn % 8 : 0)
        }
        switch type {
        case 36, 76: return position == 0 ? .closed : .output(0) // SwOnOffM, SwOnOffT
        case 78, 88: return .output(position) // Sw1-8, Sw1-4
        case 90, 186: return .output(1 - min(1, position)) // Sw1-2, Sw1-2M
        case 15, 79, 100, 187: return .input(position) // Sw8-1, Sw4-1, Sw2-1, Sw2-1M
        case 21: return .output(channel(control: 1)) // Mux1-8
        case 60, 124: return .input(channel(control: 8)) // Mux8-1X, Mux8-1
        case 17: return .output(isOn(control: 1) ? 0 : 1) // ValSw1-2: OutOn, OutOff
        case 105: return .input(isOn(control: 2) ? 1 : 0) // ValSw2-1: In1, In2 (On)
        case 85: return lit == 0 ? .closed : .output(0) // WindSw
        default: return nil
        }
    }

    /// Wyjścia przełącznika, które niosą jego położenie, a nie sygnał z wejścia.
    private var positionOutput: Int? {
        page == "Switch" ? outputs.firstIndex { $0 == "Ctrl" || $0 == "Control" } : nil
    }

    // MARK: - Co wysyła w fali

    /// Wyjścia, którymi moduł odpowiada na sygnał z wejść `reached`.
    /// `isOpen`: dioda obwiedni albo bramki szumów świeci; bez danych z Norda zawsze otwarta.
    func outputs(reached: Set<Int>, inGlobalWave: Bool, lit: Int?, isOpen: Bool, isDriven: Bool, turn: Int) -> Set<Int> {
        let reached = reached.subtracting(mutedInputs)
        if isOff {
            guard let definition, definition.passesSoundWhenOff else { return [] }
            let sound = reached.intersection(definition.soundInputs)
            if sound.isEmpty || page == "Level" { return sound } // NoiseGate: samo Out, bez Env
            return definition.soundInputs.count > 1 ? sound : allOutputs // Reverb: lewy i prawy osobno
        }
        if let path = path(lit: lit, turn: turn) {
            var sent: Set<Int> = []
            switch path {
            case let .output(index) where reached.contains(0): sent = [index]
            case let .input(index) where reached.contains(index): sent = [0]
            default: break
            }
            if inGlobalWave, let positionOutput { sent.insert(positionOutput) }
            if type == 85, lit != 0, reached.contains(1) { sent.insert(1) } // WindSw: Gate
            return sent
        }
        let starts = inGlobalWave && isGenerator
        switch type {
        case 53: return reached.contains(1) ? allOutputs : [] // S&H: próbka na każdy impuls Ctrl
        case 139: return reached.contains(0) ? allOutputs : [] // T&H
        case 189: // NoiseGate: Out, Env
            guard reached.contains(0), isOpen else { return [] }
            return isDriven ? [0] : allOutputs
        default: break
        }
        if page == "Env" {
            var sent: Set<Int> = []
            if !isDriven, starts || trigger.map(reached.contains) == true { sent = allOutputs.subtracting(audioOutput) }
            if isOpen, let sound = input("In"), reached.contains(sound) { sent.formUnion(audioOutput) }
            return sent
        }
        if isDriven { return [] }
        if starts { return allOutputs }
        if let trigger { return reached.contains(trigger) ? pulsed(turn: turn) : [] }
        if [69, 86, 91, 130].contains(type) { // ClkDiv i liczniki: samo Rst niczego nie wysyła
            return reached.contains(0) ? pulsed(turn: turn) : []
        }
        if ["Osc", "LFO", "Rnd"].contains(page), type != Self.dxRouter { return [] }
        return reached.isEmpty ? [] : allOutputs
    }

    /// „Out” obwiedni: dźwięk z wejścia In, w odróżnieniu od samej krzywej (Env).
    private var audioOutput: Set<Int> {
        Set(outputs.firstIndex(of: "Out").map { [$0] } ?? [])
    }

    /// Liczniki bez danych z Norda: każda fala to jeden takt.
    private func pulsed(turn: Int) -> Set<Int> {
        switch type {
        case 86: [turn % 8]
        case 130: Set([(turn + 1).trailingZeroBitCount].filter { $0 < 8 })
        case 91: [turn % 2]
        default: allOutputs
        }
    }

    // MARK: - Diody

    var light: Light {
        switch type {
        case 21, 60, 124, 17, 105, 85: .route
        case 150: .none
        default: .emits
        }
    }

    /// Wyjścia, którymi moduł wysłał coś, gdy jego diody zmieniły się z `old` na `new`.
    func outputs(litFrom old: Set<Int>, to new: Set<Int>) -> Set<Int> {
        guard !isOff, light == .emits else { return [] }
        let fresh = new.subtracting(old)
        switch type {
        case 5, 64, 86, 91, 130, 131: // dioda przy każdym wyjściu
            return fresh.intersection(allOutputs)
        case 189: return fresh.isEmpty ? [] : [1] // NoiseGate: Env
        default: break
        }
        if page == "Seq" { return fresh.first.map { sequencerOutputs(step: $0, before: old.first) } ?? [] }
        guard !fresh.isEmpty else { return [] }
        guard page == "Env", input("In").map(isFed) != true else { return allOutputs }
        return allOutputs.subtracting(audioOutput)
    }

    /// Krok sekwencera: wartość zawsze, wyzwalacz tylko z zaznaczonego kroku, a Link,
    /// gdy sekwencja zaczyna się od nowa.
    private func sequencerOutputs(step: Int, before: Int?) -> Set<Int> {
        guard (0 ..< 16).contains(step) else { return [] }
        func isMarked(_ row: Int) -> Bool {
            value("Seq\(row)Step\(step + 1)") != 0
        }
        var sent: Set<Int> = []
        for (index, name) in outputs.enumerated() {
            let goes = switch name {
            case "Link": before.map { step < $0 } ?? false
            case "Trig1": isMarked(1)
            case "Trig", "Trig2": isMarked(2)
            default: true
            }
            if goes { sent.insert(index) }
        }
        return sent
    }
}
