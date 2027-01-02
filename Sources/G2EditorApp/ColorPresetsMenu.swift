// ColorPresetsMenu.swift
// Settings ▸ Display ▸ Preset: gotowe komplety kolorów, komplety użytkownika i Save — same
// kolory albo cały wygląd (także gniazda, kable i Glow).
// Nazwa na przycisku wynika z samych kolorów, więc po każdej zmianie pokazuje „Custom”.

import AppKit
import G2EditorCore
import SwiftUI

struct ColorPresetsMenu: View {
    let look: CanvasLook
    let colors: CanvasColors
    let apply: (CanvasColors) -> Void

    @StoredLookSettings private var settings: CanvasLookSettings

    @AppStorage(CanvasColorPresetLibrary.storageKey) private var stored = ""
    /// Kolory, które preset zastąpił, a nikt ich nie zapisał: w menu da się do nich wrócić.
    @AppStorage("g2_canvas_colors_unsaved") private var unsaved = ""
    /// Reszta wyglądu do tamtych kolorów; pusto, gdy zastąpiły je same kolory.
    @AppStorage("g2_canvas_look_unsaved") private var unsavedSettings = ""
    /// Kolory drugiego ciemnego wyglądu, jeśli preset zastąpił właśnie je.
    @AppStorage("g2_canvas_colors_unsaved_other") private var unsavedOther = ""
    @State private var isSaving = false
    @State private var name = ""

    private var library: CanvasColorPresetLibrary {
        CanvasColorPresetLibrary(text: stored)
    }

    var body: some View {
        let ready = CanvasColorPreset.readyMade(for: look)
        let mine = library.presets
        // Preset całego wyglądu mówi więcej niż same kolory, więc ma pierwszeństwo do nazwy.
        let named = (mine + ready).filter { $0.matches(colors, settings) }
        let current = named.first { $0.settings != nil } ?? named.first
        let looks = mine.filter { $0.settings != nil }
        HStack(spacing: 6) {
            Text("Preset")
            TopBarButton(content: .icon("chevron.left"), repeats: true) { step(-1, in: ready + mine, from: current) }
                .help("Previous preset")
            Menu(current?.name ?? "Custom") {
                ForEach(ready) { item($0, current: current) }
                Section("My colors") {
                    ForEach(mine.filter { $0.settings == nil }) { item($0, current: current) }
                }
                if !looks.isEmpty {
                    Section("My whole looks") {
                        ForEach(looks) { item($0, current: current) }
                    }
                }
                if let last = unsavedPreset, !last.matches(colors, settings),
                   last.settings.map({ !isSaved(last.colors, $0) }) ?? !isNamed(last.colors)
                {
                    Divider()
                    Button(last.name) { choose(last, from: current) }
                }
                if !mine.isEmpty {
                    Divider()
                    Menu("Delete") {
                        ForEach(mine) { preset in
                            Button(preset.name) { change { $0.delete(preset.name) } }
                        }
                    }
                }
            }
            .menuStyle(.button)
            .controlSize(.small)
            .frame(width: 130)
            .help("Ready-made colors, your own ones and your whole looks. Colors fit both dark looks.")
            TopBarButton(content: .icon("chevron.right"), repeats: true) { step(1, in: ready + mine, from: current) }
                .help("Next preset")
            TopBarButton(content: .text("Save…")) {
                name = current.flatMap { mine.contains($0) ? $0.name : nil } ?? ""
                isSaving = true
            }
            .help("Save the colors, or the whole look with sockets, cables and glow")
        }
        .fixedSize()
        .alert("Save a preset", isPresented: $isSaving) {
            TextField("Name", text: $name)
            Button("Save Colors") { change { $0.save(colors, as: name) } }
                .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            Button("Save Whole Look") { change { $0.save(colors, settings, as: name) } }
                .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The whole look also keeps the sockets, morph range, glow, 3D screens and cables. "
                + "The same name replaces the old preset.")
        }
    }

    private func item(_ preset: CanvasColorPreset, current: CanvasColorPreset?) -> some View {
        Toggle(isOn: Binding(get: { preset == current }, set: { _ in choose(preset, from: current) })) {
            Label { Text(preset.name) } icon: { Image(nsImage: Self.swatch(preset.colors)) }
        }
    }

    private func step(_ delta: Int, in presets: [CanvasColorPreset], from current: CanvasColorPreset?) {
        let index = current.flatMap { presets.firstIndex(of: $0) }.map { ($0 + delta + presets.count) % presets.count }
        choose(presets[index ?? (delta > 0 ? 0 : presets.count - 1)], from: current)
    }

    private static let backToLook = "Back to Unsaved Look"

    private static func storedColors(for look: CanvasLook) -> CanvasColors {
        CanvasColors(text: UserDefaults.standard.string(forKey: CanvasColors.storageKey(for: look)) ?? "", for: look)
    }

    private static func store(_ colors: CanvasColors, for look: CanvasLook) {
        UserDefaults.standard.set(colors.changes(for: look), forKey: CanvasColors.storageKey(for: look))
    }

    /// Cały ten wygląd jest już w presetach.
    private func isSaved(_ colors: CanvasColors, _ settings: CanvasLookSettings) -> Bool {
        library.presets.contains { $0.colors == colors && $0.settings == settings }
    }

    /// Te kolory da się wybrać z menu, więc nie zginą.
    private func isNamed(_ colors: CanvasColors) -> Bool {
        (library.presets + CanvasColorPreset.readyMade(for: .totalDark) + CanvasColorPreset.readyMade(for: .darkColor))
            .contains { $0.colors == colors }
    }

    /// To, co ostatnio zastąpił preset, a nikt tego nie zapisał.
    private var unsavedPreset: CanvasColorPreset? {
        let settings = CanvasLookSettings(text: unsavedSettings)
        return CanvasColors.pasted(unsaved, for: settings?.look ?? look).map {
            CanvasColorPreset(name: settings == nil ? "Back to Unsaved Colors" : Self.backToLook, colors: $0, settings: settings)
        }
    }

    private func choose(_ preset: CanvasColorPreset, from current: CanvasColorPreset?) {
        guard let new = preset.settings else {
            if current == nil {
                unsaved = colors.fullText
                unsavedSettings = ""
            }
            apply(preset.colors)
            return
        }
        // Preset może przełączyć drugi ciemny wygląd i zastąpić jego własne kolory: pamiętamy oba komplety.
        let otherLook = new.look == look ? nil : new.look
        let other = otherLook.map(Self.storedColors)
        let back = preset.name == Self.backToLook ? CanvasColors.pasted(unsavedOther, for: look) : nil
        if !isSaved(colors, settings) {
            unsaved = colors.fullText
            unsavedSettings = settings.text
            unsavedOther = other?.fullText ?? ""
        } else if let other, !isNamed(other), other != CanvasColors.pasted(unsaved, for: new.look) {
            var old = settings
            old.look = new.look
            unsaved = other.fullText
            unsavedSettings = old.text
            unsavedOther = ""
        }
        if let otherLook {
            Self.store(preset.colors, for: otherLook)
            if let back { Self.store(back, for: look) }
        } else {
            apply(preset.colors)
        }
        settings = new
        ModulePreviewCache.shared.redrawWhenSettled()
    }

    private func change(_ edit: (inout CanvasColorPresetLibrary) -> Void) {
        var library = library
        edit(&library)
        stored = library.text
    }

    /// Cztery najważniejsze kolory kompletu obok siebie; system sam w menu próbek nie ma.
    private static func swatch(_ colors: CanvasColors) -> NSImage {
        let paints = [colors[.panels], colors[.names], colors[.knobs], colors[.values]]
        let size = NSSize(width: 44, height: 14)
        let image = NSImage(size: size, flipped: false) { rect in
            NSBezierPath(roundedRect: rect, xRadius: 3, yRadius: 3).addClip()
            let width = rect.width / CGFloat(paints.count)
            for (index, paint) in paints.enumerated() {
                NSColor(paint.solid).setFill()
                NSRect(x: CGFloat(index) * width, y: 0, width: width, height: rect.height).fill()
            }
            return true
        }
        image.isTemplate = false
        return image
    }
}
