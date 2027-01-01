// SignalFlow.swift
// Którędy sygnał przechodzi kablami patcha i w jakiej kolejności — dla animacji na kanwie
// (⌘-klik w Shake Cables). To sam układ połączeń; co w danej chwili płynie, liczy
// `SignalFlowEngine`, a co przepuszcza który moduł, wie `SignalModule`.

import Foundation

public struct SignalFlow: Equatable, Sendable {
    /// Przejście sygnału jednym kablem, od wyjścia, z którego pochodzi.
    public struct Hop: Equatable, Sendable {
        /// Pozycja kabla na liście, z której powstał `SignalFlow`.
        public let cable: Int
        /// Ile kabli szeregu sygnał przeszedł wcześniej; 0 = prosto z wyjścia.
        public let distance: Int
        /// Sygnał biegnie od końca docelowego do źródłowego. Zdarza się w szeregu wejść,
        /// gdzie kabel łączy dwa wejścia i zapisany kierunek nic nie znaczy.
        public let isReversed: Bool
        /// Gniazdo, do którego dochodzi.
        public let end: G2Connector
    }

    /// Kable każdego wyjścia razem z szeregiem wejść. Kabli bez wyjścia tu nie ma: nic nie niosą.
    public let hops: [G2Connector: [Hop]]
    /// Wejścia, do których dochodzi jakieś wyjście.
    public let fedInputs: Set<G2Connector>
    /// Krok, w którym rusza moduł: 0 = generator, dalej najdłuższa droga od niego.
    public let starts: [Int: Int]
    /// Ile kroków trwa cała droga; 0 = żaden kabel nie niesie sygnału.
    public let steps: Int

    public init(modules: [G2Module], cables: [G2Cable]) {
        var touching: [G2Connector: [Int]] = [:]
        for (index, cable) in cables.enumerated() {
            touching[cable.sourceConnector, default: []].append(index)
            touching[cable.destinationConnector, default: []].append(index)
        }

        // Od każdego wyjścia wszerz przez wejścia wpięte szeregowo.
        var hops: [G2Connector: [Hop]] = [:]
        var fed: Set<G2Connector> = []
        var used: Set<Int> = []
        for output in cables.map(\.sourceConnector) where output.isOutput && hops[output] == nil {
            var reached: Set<G2Connector> = [output]
            var front = [output]
            var distance = 0
            var found: [Hop] = []
            while !front.isEmpty {
                var next: [G2Connector] = []
                for socket in front {
                    for index in touching[socket] ?? [] where used.insert(index).inserted {
                        let isReversed = cables[index].sourceConnector != socket
                        let end = isReversed ? cables[index].sourceConnector : cables[index].destinationConnector
                        found.append(Hop(cable: index, distance: distance, isReversed: isReversed, end: end))
                        // Drugie wyjście w szeregu to błąd patcha: sygnał do niego nie wchodzi.
                        guard !end.isOutput, reached.insert(end).inserted else { continue }
                        fed.insert(end)
                        next.append(end)
                    }
                }
                front = next
                distance += 1
            }
            hops[output] = found
        }

        let generators = Set(modules.filter { module in
            SignalModule(module, isFed: { fed.contains(G2Connector(moduleID: module.id, index: $0, isOutput: false)) })
                .startsAtOnce
        }.map(\.id))

        // Moduł rusza, gdy dotarł do niego ostatni sygnał, czyli po najdłuższej drodze.
        // Kabel, który zamyka pętlę (sprzężenie zwrotne), się nie liczy: przejście w głąb od
        // generatorów pomija go, a odwrócona kolejność powrotów ustawia źródła przed odbiorcami.
        var targets: [Int: [(module: Int, steps: Int)]] = [:]
        for (output, hops) in hops {
            for hop in hops where !hop.end.isOutput && !generators.contains(hop.end.moduleID) {
                targets[output.moduleID, default: []].append((hop.end.moduleID, hop.distance + 1))
            }
        }
        var order: [Int] = []
        var entered: Set<Int> = []
        var open: Set<Int> = []
        var links: [Int: [(module: Int, steps: Int)]] = [:]
        func visit(_ module: Int) {
            guard entered.insert(module).inserted else { return }
            open.insert(module)
            // Stała kolejność: ta sama pętla zawsze rozcina się w tym samym miejscu.
            for target in (targets[module] ?? []).sorted(by: { ($0.module, $0.steps) < ($1.module, $1.steps) })
                where !open.contains(target.module)
            {
                links[module, default: []].append(target)
                visit(target.module)
            }
            open.remove(module)
            order.append(module)
        }
        let fedModules = Set(fed.map(\.moduleID))
        for module in modules where generators.contains(module.id) { visit(module.id) }
        for module in modules where !fedModules.contains(module.id) { visit(module.id) }
        for module in modules { visit(module.id) }

        var starts = Dictionary(modules.map { ($0.id, 0) }) { first, _ in first }
        for module in order.reversed() {
            for link in links[module] ?? [] {
                starts[link.module] = max(starts[link.module] ?? 0, (starts[module] ?? 0) + link.steps)
            }
        }

        self.hops = hops
        fedInputs = fed
        self.starts = starts
        steps = hops.map { output, hops in
            (starts[output.moduleID] ?? 0) + (hops.map(\.distance).max() ?? 0) + 1
        }.max() ?? 0
    }
}
