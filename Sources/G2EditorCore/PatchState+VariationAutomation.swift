// PatchState+VariationAutomation.swift
// Fader wariacji z DAW-a (życzenie Kuby 2026-12-31): linia automatyki prowadzi ten sam fader,
// co suwak pod przyciskami wariacji — przez wszystkie wariacje albo między dwiema wybranymi.
//
// Różnice wobec suwaka pod myszą:
// - para (From, To) i tryb są wartościami automatyki, a nie zaznaczeniem Shift-klikiem, więc
//   projekt DAW-a brzmi tak samo niezależnie od tego, co jest zaznaczone w edytorze;
// - przełączniki i fale trzyma zawsze NIŻSZY przystanek, a wyższy bierze je dopiero, gdy linia do
//   niego dojdzie. Mysz pamięta, skąd przyjechała; tu ten sam punkt linii musi brzmieć tak samo,
//   także po przewinięciu utworu;
// - parametr, którego przejście nie zmienia (ta sama wartość na obu końcach), zostaje przy tym,
//   co ustawiła ręka albo inna linia automatyki;
// - bez undo i bez „Save changes?”, jak cała automatyka (`automate`).

import Foundation
import G2Core

/// Ustawienia przejścia jednego slotu — cztery parametry automatyki wtyczki.
public struct VariationFade: Equatable {
    /// `true` = między `from` i `to`, `false` = przez wszystkie wariacje (przystanki suwaka).
    public var pair = false
    /// Wariacje 0–7.
    public var from = 0
    public var to = 1
    /// Położenie 0…1 na całej drodze.
    public var amount = 0.0

    public init(pair: Bool = false, from: Int = 0, to: Int = 1, amount: Double = 0) {
        self.pair = pair
        self.from = from
        self.to = to
        self.amount = amount
    }
}

public extension PatchState {
    /// Po takiej przerwie w ruchu linii przejście się kończy: na przystanku gra zwykła wariacja,
    /// pomiędzy — bufor, który Nord dostaje jeszcze raz w całości (jak po puszczeniu myszy).
    internal static let fadeSettleInterval: Duration = .milliseconds(300)
    /// Tyle błędu wnosi przeliczanie wartości w DAW-ie (0…1 i z powrotem) — bliżej = przystanek.
    internal static let fadeStopTolerance = 0.002

    func variationFade(slot: Int) -> VariationFade {
        variationFades[slot] ?? VariationFade()
    }

    /// Czy przejście właśnie trwa (mysz trzyma suwak albo linia DAW-a się rusza).
    func isVariationFading(slot: Int) -> Bool {
        fadingSlots.contains(slot)
    }

    /// Czy grająca wariacja przyszła z przejścia, a nie z przycisku.
    func variationComesFromFade(slot: Int) -> Bool {
        guard slots.indices.contains(slot), let played = fadePlayed[slot],
              played == slots[slot].activeVariation else { return false }
        return played != G2Patch.mutatorVariation || variationFaders[slot] != nil
    }

    /// Ustawienia z projektu DAW-a (po zajęciu slotu): zapamiętane, bez grania.
    func restoreVariationFade(_ fade: VariationFade, slot: Int) {
        guard slots.indices.contains(slot), variationFades[slot] != fade else { return }
        variationFades[slot] = fade
    }

    /// Jedna wartość automatyki. Ruch położenia (`moved`) zawsze gra; zmiana trybu albo pary gra
    /// tylko wtedy, gdy slot i tak gra przejście — inaczej samo ustawienie przełączałoby brzmienie.
    func automateVariationFade(slot: Int, moved: Bool, _ change: (inout VariationFade) -> Void) {
        guard slots.indices.contains(slot) else { return }
        let before = variationFade(slot: slot)
        var fade = before
        change(&fade)
        if fade != before { variationFades[slot] = fade }
        let playing = variationComesFromFade(slot: slot)
        // Rękę na suwaku słychać przed linią DAW-a.
        guard faderGestureSlot != slot, playing ? fade != before : moved else { return }
        playVariationFade(slot: slot)
    }

    /// Dźwięk dogania linię co `faderSendInterval`; zmiany z jednej paczki (tryb, para, położenie)
    /// liczą się razem, więc nowa para nie odzywa się na chwilę w starym położeniu.
    internal func playVariationFade(slot: Int) {
        if !fadingSlots.contains(slot) { fadingSlots.insert(slot) }
        guard !fadeFlushes.contains(slot) else { return }
        fadeFlushes.insert(slot)
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: Self.faderSendInterval)
            self?.flushVariationFade(slot: slot)
        }
    }

    // MARK: - Wnętrze

    private func flushVariationFade(slot: Int) {
        fadeFlushes.remove(slot)
        guard slots.indices.contains(slot), faderGestureSlot != slot else { return }
        let fade = variationFade(slot: slot)
        let stops = fade.pair ? [fade.from, fade.to] : header(slot: slot).faderStops
        // Jedno brzmienie na całej drodze — nie ma czego mieszać.
        guard stops.count > 1, Set(stops).count > 1 else {
            finishFade(slot: slot, at: stops.first ?? 0)
            return
        }
        var position = min(1, max(0, fade.amount)) * Double(stops.count - 1)
        if abs(position - position.rounded()) < Self.fadeStopTolerance { position = position.rounded() }
        let lower = Int(position.rounded(.down))
        let previous = activeVariationFader(slot: slot)
        variationFaders[slot] = VariationFaderState(
            stops: stops, position: position, comparing: fade.pair,
            heading: previous.map { position == $0.position ? $0.heading : position > $0.position ? 1 : -1 } ?? 1,
            switchStop: lower, showsChanges: previous?.showsChanges ?? false
        )
        let genome = mutatorGenome(slot: slot)
        let sound = G2VariationFade.sound(at: position, stops: stops, switchStop: lower,
                                          patch: slots[slot], genome: genome)
        var played = sound
        if previous != nil, let last = fadeSounds[slot] {
            let current = G2Mutator.individual(from: slots[slot], variation: G2Patch.mutatorVariation, genome: genome)
            for (key, value) in sound.values where last[key] == value {
                played[key] = current[key]
            }
        }
        fadeSounds[slot] = sound
        automate(slot: slot) { playFaderSound(played, slot: slot) }
        fadePlayed[slot] = G2Patch.mutatorVariation
        scheduleFadeEnd(slot: slot)
    }

    private func scheduleFadeEnd(slot: Int) {
        fadeEnds[slot]?.cancel()
        fadeEnds[slot] = Task { @MainActor [weak self] in
            try? await Task.sleep(for: Self.fadeSettleInterval)
            guard !Task.isCancelled else { return }
            self?.endVariationFade(slot: slot)
        }
    }

    private func endVariationFade(slot: Int) {
        guard slots.indices.contains(slot), faderGestureSlot != slot, !fadeFlushes.contains(slot) else { return }
        guard let fader = activeVariationFader(slot: slot) else {
            finishFading(slot: slot)
            return
        }
        let buffer = G2Patch.mutatorVariation
        if fader.position == fader.position.rounded(), fader.stops.indices.contains(Int(fader.position)) {
            let stop = fader.stops[Int(fader.position)]
            let genome = mutatorGenome(slot: slot)
            let heard = G2Mutator.individual(from: slots[slot], variation: buffer, genome: genome)
            // Ktoś ruszył w drodze inną gałką — zwykła wariacja cofnęłaby ten ruch.
            if heard.values == G2Mutator.individual(from: slots[slot], variation: stop, genome: genome).values {
                finishFade(slot: slot, at: stop)
                return
            }
        }
        onMutatorAudition?(slot, slots[slot], buffer)
        finishFading(slot: slot)
    }

    /// Przejście stoi na przystanku: gra jego zwykła wariacja.
    private func finishFade(slot: Int, at stop: Int) {
        automate(slot: slot) { selectVariation(stop, slot: slot) }
        fadePlayed[slot] = stop
        finishFading(slot: slot)
    }

    private func finishFading(slot: Int) {
        fadeSounds[slot] = nil
        if fadingSlots.contains(slot) { fadingSlots.remove(slot) }
    }
}
