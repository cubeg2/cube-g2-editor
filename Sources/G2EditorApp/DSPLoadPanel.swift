// DSPLoadPanel.swift
// Zawartość zakładki „DSP Load" — ile mocy i pamięci zjada patch w tym slocie.
//
// Oryginalny edytor Clavii mówi, ile zostało, DOPIERO po dodaniu modułu. Pierwszy krok
// do odwrócenia tej kolejności to w ogóle pokazać stan bieżący; liczby biorą się
// z komunikatu `0x72`, który Nord nadaje sam po każdej zmianie struktury
// (patrz `G2PatchLoad`).
//
// Bez podłączonego Norda ten sam odczyt liczy `G2PatchLoad.estimate` ze zmierzonej tabeli
// kosztów modułów. Pierwszeństwo ma zawsze urządzenie: ono podaje stan faktyczny. Slot bez
// raportu (Nord odłączony, raport jeszcze nie doszedł, slot nie gra — #167) dostaje
// dopisek „estimated” w nagłówku; wspólny napis na dole kłamał, gdy sloty się różniły.

import G2Core
import G2EditorCore
import SwiftUI

struct DSPLoadPanel: RestingPatchView {
    let device: DeviceConnection
    let state: PatchState

    /// Wysokość całej treści — górna granica okna (uwaga użytkownika 2026-10-30: po
    /// rozciągnięciu pod paskami slotu D zostawał pusty pas większy niż cała treść).
    @State private var contentHeight: CGFloat = 0
    /// Czy sekcja szczegółów slotów jest rozwinięta.
    @State private var showsSlots = true

    var content: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VoiceAllocationSection(device: device, state: state)
                Button { showsSlots.toggle() } label: {
                    HStack(spacing: 4) {
                        Text("Slot Details")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Image(systemName: showsSlots ? "chevron.up" : "chevron.down")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if showsSlots {
                    ForEach(slots, id: \.self) { slot in
                        slotSection(slot)
                    }
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(GeometryReader { geometry in
                Color.clear.preference(key: ContentHeightKey.self, value: geometry.size.height)
            })
        }
        .onPreferenceChange(ContentHeightKey.self) { contentHeight = $0 }
        .background(WindowMaxHeight(height: contentHeight))
    }

    /// Wszystkie cztery sloty, bo limit DSP dzielą między siebie.
    private var slots: [Int] {
        Array(0 ..< state.slotCount)
    }

    private func slotSection(_ slot: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(slotLabel(slot))
                    .font(.system(size: 11, weight: .semibold))
                if slot == device.activeSlot {
                    Text("active")
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                }
                if let note = estimateNote(slot) {
                    Text(note)
                        .font(.system(size: 9))
                        .foregroundStyle(.tertiary)
                }
            }
            areaRows(slot: slot, area: .voice, title: "Voice")
            areaRows(slot: slot, area: .fx, title: "FX")
        }
    }

    private func slotLabel(_ slot: Int) -> String {
        "Slot \(["A", "B", "C", "D"][slot])"
    }

    /// Odczyt ze sprzętu, a gdy go nie ma — policzony z patcha.
    private func load(slot: Int, area: PatchArea) -> G2PatchLoad? {
        if let reported = device.patchLoad(slot: slot, area: area) { return reported }
        guard slot < state.slotCount else { return nil }
        let patch = state.patch(inSlot: slot)
        return .estimate(area: area, modules: patch.modules(in: area), cables: patch.cables(in: area))
    }

    /// Dopisek dla slotu, którego liczby pochodzą z tabeli kosztów, a nie z Norda. Slot, który
    /// nie gra, Nord przelicza dopiero po włączeniu — do tego czasu szacunek mówi, ile zajmie.
    private func estimateNote(_ slot: Int) -> String? {
        let reported = [PatchArea.voice, .fx].allSatisfy { device.patchLoad(slot: slot, area: $0) != nil }
        guard !reported else { return nil }
        let playing = device.devicePerformance.map { $0.slots.indices.contains(slot) ? $0.slots[slot].enabled : true }
            ?? true
        return device.status == .connected && !playing ? "estimated — not playing" : "estimated"
    }

    @ViewBuilder
    private func areaRows(slot: Int, area: PatchArea, title: String) -> some View {
        if let load = load(slot: slot, area: area) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 10)).foregroundStyle(.secondary)
                bar(label: "Cycles", percent: load.cyclesPercent)
                bar(label: "Memory", percent: load.memoryPercent)
                // Sam procent nie mówi, o co patch się rozbije. Przy pustym obszarze
                // wszystkie siedem zasobów jest na zerze i „wąskie gardło" nic nie znaczy.
                if load.memoryPercent > 0 {
                    bottleneck(load.criticalResource)
                }
            }
            .padding(.leading, 4)
        } else {
            HStack {
                Text(title).font(.system(size: 10)).foregroundStyle(.secondary)
                Text("—").font(.system(size: 10)).foregroundStyle(.tertiary)
            }
            .padding(.leading, 4)
        }
    }

    /// Który z siedmiu zasobów jest najbliżej limitu, i o ile dokładnie chodzi.
    /// Wcięcie równa się z paskami wyżej: 46 pt etykiety + 6 pt odstępu.
    private func bottleneck(_ critical: DSPCriticalResource) -> some View {
        Text("\(critical.resource.label) \(critical.used)/\(critical.limit)")
            .font(.system(size: 9, design: .monospaced))
            .foregroundStyle(.tertiary)
            .padding(.leading, 52)
    }

    private func bar(label: String, percent: Double) -> some View {
        let clamped = min(max(percent, 0), 100)
        return HStack(spacing: 6) {
            Text(label)
                .font(.system(size: 10, design: .monospaced))
                .frame(width: 46, alignment: .leading)
                .foregroundStyle(.secondary)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(Color.primary.opacity(0.10))
                    RoundedRectangle(cornerRadius: 2)
                        .fill(color(for: percent))
                        .frame(width: geo.size.width * clamped / 100)
                }
            }
            .frame(height: 8)
            // Pasek musi się obciąć na krawędzi, ale LICZBA nie: raport `0x72` mówi, ile
            // patch ŻĄDA, i potrafi przekroczyć limit (zmierzone 2026-09-08 — sześć delayów
            // dało 110,8% Qmem, dziesięć 184,6%). Obcinanie liczby zamieniało „jesteś dwa
            // razy ponad budżet" w spokojne „100%".
            Text(String(format: "%3.0f%%", max(percent, 0)))
                .font(.system(size: 10, design: .monospaced))
                .frame(width: 34, alignment: .trailing)
        }
    }

    /// Progi są w `DSPLoadLevel` — wspólne z odczytem w belce górnej.
    private func color(for percent: Double) -> Color {
        switch DSPLoadLevel(percent: percent) {
        case .critical: Color(red: 0.95, green: 0.1, blue: 0.1)
        case .warning: Color(red: 0.95, green: 0.6, blue: 0.0)
        case .safe: Color(red: 0.0, green: 0.75, blue: 0.3)
        }
    }
}

private struct ContentHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

/// Okno panelu nie urośnie ponad treść (ani szerzej niż `maxPanelWidth`), a gdy treść się skurczy (zniknie dopisek pamięci),
/// okno skraca się za nią; lewy górny róg stoi. Samo `contentMaxSize` nie wystarcza:
/// hosting SwiftUI nadpisuje je przy każdym układzie, a zielony przycisk rozciągał okno
/// na cały ekran — dlatego granicę pilnujemy też po każdej zmianie rozmiaru okna.
/// Tylko pływające okno panelu — w szufladzie głównego okna nic nie ruszamy.
private struct WindowMaxHeight: NSViewRepresentable {
    let height: CGFloat

    final class Coordinator {
        var limit: CGFloat = 0
        weak var window: NSWindow?
        var observer: NSObjectProtocol?

        deinit {
            if let observer { NotificationCenter.default.removeObserver(observer) }
        }

        func attach(to window: NSWindow) {
            guard self.window !== window else { return }
            if let observer { NotificationCenter.default.removeObserver(observer) }
            self.window = window
            observer = NotificationCenter.default.addObserver(
                forName: NSWindow.didResizeNotification, object: window, queue: .main
            ) { [weak self] _ in self?.clamp() }
        }

        func clamp() {
            guard limit > 0, let window else { return }
            let target = max(limit, window.contentMinSize.height)
            // Szerokość: tyle co najszerszy panel — zielony przycisk rozciągał okno na
            // całą szerokość ekranu (uwaga użytkownika 2026-10-30).
            let widest = PanelController.maxPanelWidth
            window.contentMaxSize = NSSize(width: widest, height: target)
            let content = window.contentRect(forFrameRect: window.frame)
            // Rozszerzamy też w górę gdy treść urośnie (np. przycisk „Slot Details").
            guard abs(content.height - target) > 0.5 || content.width > widest + 0.5 else { return }
            let animate = abs(content.height - target) > 40
            var frame = window.frameRect(forContentRect: NSRect(
                origin: content.origin,
                size: NSSize(width: min(content.width, widest), height: target)
            ))
            frame.origin.y = window.frame.maxY - frame.height
            window.setFrame(frame, display: true, animate: animate)
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context _: Context) -> NSView {
        NSView()
    }

    func updateNSView(_ view: NSView, context: Context) {
        let coordinator = context.coordinator
        coordinator.limit = height
        DispatchQueue.main.async {
            guard let window = view.window as? NSPanel else { return }
            coordinator.attach(to: window)
            coordinator.clamp()
        }
    }
}
