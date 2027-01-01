// G2CableChains.swift
// Łańcuchy kabli — to, czego potrzebuje menu pod prawym przyciskiem nad kablem:
// „Disconnect", „Break", „Color", „Delete" i „Delete Unused Cables"
// (instrukcja Clavii, „Cable popup", str. 70–71).
//
// Reguły łączenia z instrukcji (str. 83–84):
// • wyjście można wpiąć w wiele wejść (rozgałęzienie),
// • wejścia można łączyć szeregowo między sobą, ale sygnał popłynie dopiero,
//   gdy łańcuch dostanie gdzieś wyjście,
// • dwóch wyjść nie łączy się nigdy.
//
// Stąd jedna zasada, na której stoi cały ten plik: **łańcuch rozchodzi się przez
// WEJŚCIA, nie przez wyjścia**. Dzięki temu dwa kable z tego samego wyjścia do
// dwóch różnych wejść to dwa osobne łańcuchy (instrukcja: rozgałęzienie kasuje się
// od źródła, nie od gałęzi), a szereg wejście→wejście→wejście jest jednym.

import Foundation

/// Jeden koniec kabla: gniazdo modułu.
public struct G2Connector: Hashable, Sendable {
    public var moduleID: Int
    public var index: Int
    public var isOutput: Bool

    public init(moduleID: Int, index: Int, isOutput: Bool) {
        self.moduleID = moduleID
        self.index = index
        self.isOutput = isOutput
    }
}

/// Które kable zaznaczonych modułów zdejmuje „Disconnect Cables ▸".
public enum CableDisconnectScope: CaseIterable, Sendable {
    /// Wszystkie, także te do reszty patcha.
    case all
    /// Tylko między zaznaczonymi modułami.
    case insideSelection
    /// Tylko łączące zaznaczenie z resztą patcha — grupa zostaje okablowana w środku.
    case toRestOfPatch

    public var title: String {
        switch self {
        case .all: "All"
        case .insideSelection: "Inside Selection"
        case .toRestOfPatch: "To Rest of Patch"
        }
    }

    public func includes(_ cable: G2Cable, modules: Set<Int>) -> Bool {
        let from = modules.contains(cable.fromModule)
        let to = modules.contains(cable.toModule)
        switch self {
        case .all: return from || to
        case .insideSelection: return from && to
        case .toRestOfPatch: return from != to
        }
    }
}

public extension G2Cable {
    /// Koniec źródłowy — wyjście albo (przy kablu wejście→wejście) wejście.
    var sourceConnector: G2Connector {
        G2Connector(moduleID: fromModule, index: fromConnector, isOutput: sourceIsOutput)
    }

    /// Koniec docelowy — zawsze wejście.
    var destinationConnector: G2Connector {
        G2Connector(moduleID: toModule, index: toConnector, isOutput: false)
    }

    /// Czy to ten sam kabel (bez porównywania koloru — ten wolno zmienić).
    func connectsSameAs(_ other: G2Cable) -> Bool {
        fromModule == other.fromModule && fromConnector == other.fromConnector
            && toModule == other.toModule && toConnector == other.toConnector
    }
}

/// The cables of one area with the inputs they touch, sorted out once. Following a chain by searching all the
/// cables again for every input cost seconds on a patch with 160 cables (guru_seq, 2026-12-31).
struct CableLinks {
    let cables: [G2Cable]
    /// Input → the cables with an end there, in patch order.
    private let touching: [G2Connector: [Int]]

    init(_ cables: [G2Cable]) {
        self.cables = cables
        var touching: [G2Connector: [Int]] = [:]
        for (index, cable) in cables.enumerated() {
            touching[cable.destinationConnector, default: []].append(index)
            if !cable.sourceIsOutput, cable.sourceConnector != cable.destinationConnector {
                touching[cable.sourceConnector, default: []].append(index)
            }
        }
        self.touching = touching
    }

    /// The first cable of the patch that joins the same two sockets.
    func index(of cable: G2Cable) -> Int? {
        touching[cable.destinationConnector]?.first { cables[$0].connectsSameAs(cable) }
    }

    /// The first cable of the patch with an end in this input.
    func firstCable(at input: G2Connector) -> G2Cable? {
        touching[input]?.first.map { cables[$0] }
    }

    /// See `G2Patch.cableChain(containing:in:)`; `cable` does not have to be in the patch yet.
    func chain(containing cable: G2Cable) -> [G2Cable] {
        var chain = [cable]
        var inChain: Set<Int> = []
        if let index = index(of: cable) { inChain.insert(index) }

        // Gniazda wejściowe, przez które łańcuch może się jeszcze rozrosnąć.
        var frontier = [cable.sourceConnector, cable.destinationConnector].filter { !$0.isOutput }
        var visited = Set(frontier)
        while let input = frontier.popLast() {
            for index in touching[input] ?? [] where inChain.insert(index).inserted {
                let next = cables[index]
                chain.append(next)
                for end in [next.sourceConnector, next.destinationConnector]
                    where !end.isOutput && visited.insert(end).inserted
                {
                    frontier.append(end)
                }
            }
        }
        return chain
    }
}

public extension G2Patch {
    // MARK: - Łańcuch

    /// Kable jednego łańcucha szeregowego, do którego należy `cable`.
    ///
    /// Rozrost idzie wyłącznie przez gniazda **wejściowe**: wyjście jest ścianą,
    /// więc równoległe gałęzie z tego samego wyjścia zostają osobno.
    func cableChain(containing cable: G2Cable, in area: PatchArea) -> [G2Cable] {
        CableLinks(cables(in: area)).chain(containing: cable)
    }

    /// The cables a module gets its signals through, all the way back to the outputs they come
    /// from, and the modules of those outputs. An input fed by another input is followed on;
    /// branches of such a series that lead elsewhere are left out.
    func cablesFeeding(moduleID: Int, in area: PatchArea) -> (cables: [G2Cable], sources: Set<Int>) {
        var links: [G2Connector: [(cable: G2Cable, other: G2Connector)]] = [:]
        for cable in cables(in: area) {
            let (source, destination) = (cable.sourceConnector, cable.destinationConnector)
            links[destination, default: []].append((cable, source))
            if !source.isOutput { links[source, default: []].append((cable, destination)) }
        }
        var found: [G2Cable] = []
        var sources: Set<Int> = []
        for start in links.keys where start.moduleID == moduleID && !start.isOutput {
            // The way back to `start`, for every input reached so far.
            var cameBy: [G2Connector: (cable: G2Cable, from: G2Connector)] = [:]
            var visited: Set<G2Connector> = [start]
            var frontier = [start]
            while let input = frontier.popLast() {
                for (cable, other) in links[input] ?? [] where visited.insert(other).inserted {
                    cameBy[other] = (cable, input)
                    guard other.isOutput else {
                        frontier.append(other)
                        continue
                    }
                    sources.insert(other.moduleID)
                    var connector = other
                    while let step = cameBy[connector] {
                        if !found.contains(where: { $0.connectsSameAs(step.cable) }) { found.append(step.cable) }
                        connector = step.from
                    }
                }
            }
        }
        return (found, sources.subtracting([moduleID]))
    }

    // MARK: - Jedno wyjście na wejście

    /// Czy wpięcie `cable` dałoby wejściu (albo łańcuchowi wejść, w który wpada)
    /// drugie wyjście. Instrukcja: „An input can be connected to only one output
    /// and optionally share that output with other inputs." Oryginalny edytor
    /// takiego kabla nie wepnie, więc nasz też nie (#142).
    /// `cable` nie musi jeszcze być w patchu: łańcuch rośnie od niego.
    func cableWouldJoinTwoOutputs(_ cable: G2Cable, in area: PatchArea) -> Bool {
        Self.distinctOutputs(of: cableChain(containing: cable, in: area)) > 1
    }

    /// Łańcuchy, w które wpięte są co najmniej dwa różne wyjścia. Plik z zewnątrz
    /// może taki mieć — `PatchValidator` go wskazuje, nic nie kasujemy.
    func chainsWithSeveralOutputs(in area: PatchArea) -> [[G2Cable]] {
        let links = CableLinks(cables(in: area))
        var found: [[G2Cable]] = []
        var handled = Set<Int>()

        for (index, cable) in links.cables.enumerated() where !handled.contains(index) {
            let chain = links.chain(containing: cable)
            handled.formUnion(chain.compactMap(links.index))
            if Self.distinctOutputs(of: chain) > 1 { found.append(chain) }
        }
        return found
    }

    /// Jedno wyjście wolno rozgałęzić, więc liczą się różne wyjścia, nie kable.
    private static func distinctOutputs(of chain: [G2Cable]) -> Int {
        Set(chain.filter(\.sourceIsOutput).map(\.sourceConnector)).count
    }

    // MARK: - Disconnect / Break / Delete

    /// „Disconnect" — wyjmuje z łańcucha gniazdo docelowe tego kabla i **zszywa
    /// łańcuch z powrotem**: to, co szło dalej z tego gniazda, dostaje sygnał
    /// prosto ze źródła usuniętego kabla. Instrukcja: „Deletes the connection.
    /// Any remaining cable chains will be rerouted."
    ///
    /// `keepOnward` — przepięcie, którego nie robić: kabel dalej w szereg zostaje
    /// wtedy, jak był. Korzysta z tego `disconnectCables(of:scope:in:)`, żeby nie
    /// przepinać kabla w miejsce, z którego i tak zaraz by go zdjęło.
    mutating func disconnectCable(_ cable: G2Cable, in area: PatchArea,
                                  keepOnward: (G2Cable) -> Bool = { _ in false })
    {
        let dropped = cable.destinationConnector
        let source = cable.sourceConnector
        remove(cable: cable)

        // Kable, które wychodziły z odpiętego gniazda dalej w szereg — przepinamy je
        // na źródło. Kabel wejście→wejście w drugą stronę (X → dropped) zostawiamy:
        // to on karmił gniazdo, które właśnie odpięliśmy.
        let rest = cables(in: area).filter { $0.sourceConnector == dropped }
        for onward in rest {
            var rerouted = onward
            rerouted.fromModule = source.moduleID
            rerouted.fromConnector = source.index
            rerouted.sourceIsOutput = source.isOutput
            if keepOnward(rerouted) { continue }
            remove(cable: onward)
            // Bez duplikatów — źródło mogło już karmić ten sam cel.
            if !cables(in: area).contains(where: { $0.connectsSameAs(rerouted) }) {
                add(cable: rerouted)
            }
        }
    }

    /// „Break" — usuwa sam kabel i nic nie zszywa. Reszta łańcucha zostaje wpięta,
    /// ale bez sygnału; takie kable rysujemy na biało (instrukcja, str. 70).
    mutating func breakCable(_ cable: G2Cable) {
        remove(cable: cable)
    }

    /// „Delete" — cały łańcuch szeregowy, którego częścią jest ten kabel.
    mutating func deleteCableChain(containing cable: G2Cable, in area: PatchArea) {
        for member in cableChain(containing: cable, in: area) {
            remove(cable: member)
        }
    }

    // MARK: - Hurtem: kable grupy modułów, cały patch

    /// Kable zaznaczonych modułów, które zdjęłoby „Disconnect Cables ▸".
    func cables(of moduleIDs: Set<Int>, scope: CableDisconnectScope,
                in area: PatchArea) -> [G2Cable]
    {
        cables(in: area).filter { scope.includes($0, modules: moduleIDs) }
    }

    /// „Disconnect Cables ▸" z menu modułu — kabel po kablu jak „Disconnect", więc
    /// łańcuch przechodzący przez grupę zszywa się ze źródłem. Kabel nie jest
    /// przepinany tam, gdzie znów pasowałby do zakresu: przy „To Rest of Patch"
    /// zostają dzięki temu kable wewnątrz grupy, a nie wędrują na zewnątrz.
    mutating func disconnectCables(of moduleIDs: Set<Int>, scope: CableDisconnectScope,
                                   in area: PatchArea)
    {
        let matches = { (cable: G2Cable) in scope.includes(cable, modules: moduleIDs) }
        // Każdy krok zmniejsza liczbę kabli o co najmniej jeden, więc pętla się kończy.
        while let cable = cables(in: area).first(where: matches) {
            disconnectCable(cable, in: area, keepOnward: matches)
        }
        recolorUnusedChains(in: area)
    }

    /// Zaznaczone kable (⇧-klik) skasowane klawiszem Delete — każdy jak „Disconnect".
    /// Najpierw kable najdalej w szeregu: gdyby odpiąć najpierw początek, kabel dalej
    /// zostałby przepięty na źródło, przestał pasować do zaznaczenia i przeżył.
    mutating func disconnectCables(_ selected: [G2Cable], in area: PatchArea) {
        let isSelected = { (cable: G2Cable) in selected.contains { $0.connectsSameAs(cable) } }
        while true {
            let left = cables(in: area).filter(isSelected)
            let last = left.first { candidate in
                !left.contains { $0.sourceConnector == candidate.destinationConnector }
            }
            guard let cable = last ?? left.first else { break }
            disconnectCable(cable, in: area)
        }
        recolorUnusedChains(in: area)
    }

    /// „Disconnect All Cables" z menu tła — oba obszary, Voice i FX.
    mutating func disconnectAllCables() {
        voiceCables.removeAll()
        fxCables.removeAll()
    }

    // MARK: - Kolor

    /// Kolor jednego łańcucha. Instrukcja: „Cables in a serial cable chain will
    /// always have the same color", więc kolor zmienia się dla całego łańcucha naraz.
    mutating func setCableColor(_ color: CableColor, forChainContaining cable: G2Cable,
                                in area: PatchArea)
    {
        let chain = cableChain(containing: cable, in: area)
        for member in chain {
            if area == .voice {
                if let i = voiceCables.firstIndex(where: { $0.connectsSameAs(member) }) {
                    voiceCables[i].color = color
                }
            } else {
                if let i = fxCables.firstIndex(where: { $0.connectsSameAs(member) }) {
                    fxCables[i].color = color
                }
            }
        }
    }

    // MARK: - Kable bez sygnału

    /// Kable, przez które nic nie płynie: łańcuchy wejście→wejście, do których
    /// nigdzie nie dochodzi wyjście. Instrukcja rysuje je na biało i kasuje
    /// poleceniem „Delete Unused Cables".
    func unusedCables(in area: PatchArea) -> [G2Cable] {
        let links = CableLinks(cables(in: area))
        var unused: [G2Cable] = []
        var handled = Set<Int>()

        for (index, cable) in links.cables.enumerated() where !handled.contains(index) {
            let chain = links.chain(containing: cable)
            handled.formUnion(chain.compactMap(links.index))
            let hasOutput = chain.contains { $0.sourceIsOutput }
            if !hasOutput { unused.append(contentsOf: chain) }
        }
        return unused
    }

    /// Czy przez ten kabel w ogóle płynie sygnał — rendering rysuje „martwe" na biało.
    func isCableUnused(_ cable: G2Cable, in area: PatchArea) -> Bool {
        !cableChain(containing: cable, in: area).contains { $0.sourceIsOutput }
    }

    /// Bieli łańcuchy, które właśnie straciły źródło. Instrukcja: „Any non-functional
    /// input-to-input connections are indicated by white cable color."
    mutating func recolorUnusedChains(in area: PatchArea) {
        for cable in unusedCables(in: area) where cable.color != .white {
            if area == .voice {
                if let i = voiceCables.firstIndex(where: { $0.connectsSameAs(cable) }) {
                    voiceCables[i].color = .white
                }
            } else {
                if let i = fxCables.firstIndex(where: { $0.connectsSameAs(cable) }) {
                    fxCables[i].color = .white
                }
            }
        }
    }

    /// Czy okablowanie różni się od innego patcha — po tym poznajemy, czy operacja
    /// na kablach w ogóle coś zmieniła i czy jest co wpisywać na stos undo.
    func cablesDiffer(from other: G2Patch) -> Bool {
        voiceCables != other.voiceCables || fxCables != other.fxCables
    }
}
