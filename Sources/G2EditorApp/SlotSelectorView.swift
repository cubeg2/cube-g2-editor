// SlotSelectorView.swift
// Przyciski slotów A–D w pasku narzędzi. Trzy stany i trzy sposoby klikania — dokładnie
// tak, jak opisuje instrukcja oryginału (str. 59, „SLOT BUTTONS") i jak rysuje je Clavia
// (Slot Button (Draw) + TB Window (Setup)) → [[Docs/usb/slots]]:
//
//   • GRA (slot active)      — „If several Slots are active, this is indicated by the
//                              blue Slot buttons" → niebieskie tło
//   • KLAWIATURA (keyboard)  — „All slot buttons that have a red line on top of them
//                              will follow the keyboard" → czerwona kreska NAD przyciskiem
//   • NUTY Z DAW (nasze)     — zielona kreska nad czerwoną, gdy wtyczka DAW gra ten slot
//   • POZIOM (nasze)         — pasek POD przyciskiem: wyjście slotu (`SlotLevelBar`)
//   • EDYTOWANY (focus)      — „The focused Slot has a white frame around it" → biała ramka
//                              (biała w ciemnym trybie systemu; na jasnej belce narzędzi
//                              biel znika, więc tam ta sama rola przypada czerni)
//
// Klikanie (instrukcja, ten sam akapit):
//   • zwykłe        — daj slotowi focus do edycji; milczący slot — wg Setup ▸ Options
//                     (domyślnie dołącza do grających, oryginał gra nim samym)
//   • SHIFT+klik    — włącz/wyłącz slot (kilka slotów naraz = gra multitimbralnie)
//   • CTRL+klik     — przypisz/odbierz klawiaturę (czerwona kreska)
// Upuszczony patch (lista Patches albo Finder) wchodzi do tego slotu → `SlotPatchDrop`.

import AppKit
import G2Core
import G2EditorCore
import SwiftUI

struct SlotSelectorView: View {
    @Bindable var state: PatchState
    let device: DeviceConnection
    /// Które litery pokazać. `nil` = wszystkie sloty dokumentu (jeden pas u góry);
    /// rząd w układzie czterech pasów i okno slotu pokazują tylko własną literę.
    var shown: [Int]?
    @Environment(\.colorScheme) private var colorScheme
    /// The button a dragged patch hovers over.
    @State private var dropTarget: Int?

    private let labels = ["A", "B", "C", "D"]

    var body: some View {
        HStack(spacing: 4) {
            // `slotCount`, nie `slots`: selektor nie może budzić się od ruchu gałki.
            ForEach(shown ?? Array(0 ..< state.slotCount), id: \.self) { index in
                if index < state.slotCount {
                    slotButton(index)
                }
            }
        }
    }

    private func slotButton(_ index: Int) -> some View {
        let focused = state.selectedSlot == index
        let playing = isPlaying(index)
        let keyboard = keyboardEnabled(index)
        let dawNotes = device.dawNoteSlots.indices.contains(index) && device.dawNoteSlots[index]
        return Button {
            let modifiers = NSEvent.modifierFlags
            if modifiers.contains(.shift) {
                Task { await device.togglePlayingSlot(index) }
            } else if modifiers.contains(.control) {
                Task { await device.toggleKeyboardSlot(index) }
            } else {
                state.focusSlot(index)
            }
        } label: {
            Text(labels[index])
                .font(.system(size: TopBarMetrics.labelSize,
                              weight: focused ? .bold : .medium))
                .frame(width: TopBarMetrics.slotButtonWidth,
                       height: TopBarMetrics.slotButtonHeight)
                .background(
                    RoundedRectangle(cornerRadius: TopBarMetrics.cornerRadius)
                        // Grający slot świeci na zielono jak „On" przy Vol (`TopBarButton`
                        // z `tint: .green`) — prośba użytkownika 2026-10-12.
                        .fill(playing ? Color.green.opacity(0.18) : Color.primary.opacity(0.06))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: TopBarMetrics.cornerRadius)
                        .stroke(dropTarget == index ? Color.accentColor
                            : focused ? focusFrameColor
                            : (playing ? Color.green : Color.primary.opacity(0.25)),
                            lineWidth: dropTarget == index ? 2.5 : focused ? 1.5 : 1)
                )
                // Kreski wiszą NAD przyciskiem jako nakładka i nie biorą miejsca w układzie:
                // gdy stały w jednym stosie z przyciskiem, środek stosu wypadał na osi pasa,
                // a sam przycisk siedział ~5 pt niżej niż On/Off i Voices (2026-09-27).
                .overlay(alignment: .top) {
                    VStack(spacing: 2) {
                        // Zielona kreska nad czerwoną — nuty z wtyczki DAW właśnie grają ten slot.
                        // Tylko te: nut z klawiatury Norda edytor nie widzi.
                        Capsule()
                            .fill(dawNotes ? Color.green : Color.clear)
                            .frame(width: TopBarMetrics.slotButtonWidth,
                                   height: TopBarMetrics.slotKeyboardBarHeight)
                        // Czerwona kreska NAD przyciskiem — u Clavii dioda klawiatury.
                        // Szerokość bierze z przycisku pod nią: kreska ma go przykrywać co do
                        // punktu, inaczej wygląda jak przypadkowy znaczek obok litery.
                        Capsule()
                            .fill(keyboard ? Color.red : Color.clear)
                            .frame(width: TopBarMetrics.slotButtonWidth,
                                   height: TopBarMetrics.slotKeyboardBarHeight)
                    }
                    .alignmentGuide(.top) { $0[.bottom] + 2 }
                }
                // Under the button, likewise taking no room in the row.
                .overlay(alignment: .bottom) {
                    SlotLevelBar(device: device, slot: index, playing: playing)
                        .alignmentGuide(.bottom) { $0[.top] - 2 }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(playing ? Color.green : Color.secondary)
        .help(helpText(index, focused: focused, playing: playing, keyboard: keyboard))
        .onDrop(of: SlotPatchDrop.types, isTargeted: targeting(index)) {
            SlotPatchDrop.accept($0, slot: index, state: state, device: device)
        }
    }

    private func targeting(_ index: Int) -> Binding<Bool> {
        Binding(
            get: { dropTarget == index },
            set: { inside in
                if inside { dropTarget = index } else if dropTarget == index { dropTarget = nil }
            }
        )
    }

    /// Ramka slotu edytowanego. Instrukcja oryginału mówi „white frame", bo panel Clavii
    /// jest zawsze ciemny — u nas belka narzędzi idzie za trybem systemu i na jasnej białą
    /// ramkę widać tyle co nic.
    private var focusFrameColor: Color {
        colorScheme == .dark ? .white : .black
    }

    /// Czy slot brzmi. Podłączony Nord jest źródłem prawdy (nagłówek performance'u);
    /// bez niego zostaje to, co powiedział plik `.prf2`, a przy zwykłym patchu — slot oglądany.
    private func isPlaying(_ index: Int) -> Bool {
        if device.playingSlots.indices.contains(index) {
            return device.playingSlots[index]
        }
        if state.hasPerformanceSettings, state.performance.slots.indices.contains(index) {
            return state.performance.slots[index].enabled
        }
        return index == state.selectedSlot
    }

    private func keyboardEnabled(_ index: Int) -> Bool {
        if device.keyboardSlots.indices.contains(index) {
            return device.keyboardSlots[index]
        }
        return state.hasPerformanceSettings
            && state.performance.slots.indices.contains(index)
            && state.performance.slots[index].keyboard
    }

    private func helpText(_ index: Int, focused: Bool, playing: Bool, keyboard: Bool) -> String {
        var parts = ["Slot \(labels[index])"]
        parts.append(playing ? "playing" : "silent")
        if focused { parts.append("editing") }
        if keyboard { parts.append("keyboard") }
        parts.append("green line: notes from a DAW plugin")
        return helpTip(parts.joined(separator: " · "),
                       "Shift-click: play or mute the slot",
                       "Control-click: keyboard on or off",
                       "Drop a patch from the Patches panel or Finder: load it into this slot")
    }
}

/// Perf before the slots A–D: lit while the G2 is in Performance mode, where the four slots
/// are one performance. Blue like Voice / FX — green means "plays" on the slots next to it.
struct PerformanceModeBarButton: View {
    let state: PatchState
    let device: DeviceConnection

    var body: some View {
        let on = device.status == .connected && device.performanceMode == true
        TopBarButton(content: .text("Perf"), isOn: on,
                     isEnabled: PerformanceModeSwitch.isAvailable(on: device))
        {
            PerformanceModeSwitch.set(!on, state: state, device: device)
        }
        .help(helpText(on: on))
    }

    private func helpText(on: Bool) -> String {
        guard device.status == .connected else { return "Performance mode — connect a G2 to switch it" }
        return (on ? "Performance mode is on: the four slots are saved and loaded together."
            : "Patch mode: every slot holds its own patch.")
            + " Click to switch the G2 to \(on ? "Patch" : "Performance") mode."
            + " It keeps a separate set of four slots for each mode."
    }
}

/// Performance mode from the top bar and from the menu.
@MainActor
enum PerformanceModeSwitch {
    static func isAvailable(on device: DeviceConnection) -> Bool {
        device.status == .connected && device.acceptsPatchChange
    }

    /// The other mode has four other patches, so unsaved work is asked about first.
    static func set(_ performance: Bool, state: PatchState, device: DeviceConnection) {
        guard isAvailable(on: device), device.performanceMode != performance,
              UnsavedChangesGuard.shared.confirmDiscard(in: state) else { return }
        Task { await device.setPerformanceMode(performance) }
    }
}

/// The level a slot sends out, under its button — which slots actually sound, not only
/// which are switched on. A view of its own and the only reader of `slotLevels`: a level
/// change redraws these small bars, nothing else of the top bar.
private struct SlotLevelBar: View {
    let device: DeviceConnection
    let slot: Int
    let playing: Bool

    var body: some View {
        let connected = device.status == .connected
        let level = connected && playing && device.slotLevels.indices.contains(slot)
            ? device.slotLevels[slot] : 0
        Canvas { context, size in
            // Without a G2 there is nothing to measure: no empty frames in the bar.
            guard connected else { return }
            let radius = TopBarMetrics.slotLevelBarCornerRadius
            context.fill(Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: radius),
                         with: .color(MiniVUGeometry.frameColor))
            let inner = CGRect(origin: .zero, size: size).insetBy(dx: 0.5, dy: 0.5)
            // The end segments follow the rounded corners of the frame.
            context.clip(to: Path(roundedRect: inner, cornerRadius: radius - 0.5))
            let count = G2VisualStream.meterSegments
            let gap: CGFloat = 0.5
            let width = (inner.width - CGFloat(count - 1) * gap) / CGFloat(count)
            for segment in 0 ..< count {
                let x = inner.minX + CGFloat(segment) * (width + gap)
                context.fill(Path(CGRect(x: x, y: inner.minY, width: width, height: inner.height)),
                             with: .color(MiniVUGeometry.color(segment: segment, lit: segment < level)))
            }
        }
        .frame(width: TopBarMetrics.slotButtonWidth, height: TopBarMetrics.slotLevelBarHeight)
        .help("Output level of slot \(["A", "B", "C", "D"][slot % 4])")
        .allowsHitTesting(false)
    }
}
