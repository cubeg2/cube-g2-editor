// CanvasColorCards.swift
// Settings ▸ Display w ciemnych wyglądach: własne kolory (`CanvasColors`), presety,
// kopiowanie i wklejanie kolorów. Zmiany widać od razu na kanwie i w bibliotece.

import AppKit
import G2Core
import G2EditorCore
import SwiftUI

/// Karty Modules i Controls z przyciskami pod spodem. Widok dotyczy jednego wyglądu:
/// przy zmianie `look` powstaje na nowo (`id`), a stary zapisuje, co miał zaczęte.
struct CanvasColorCards: View {
    let look: CanvasLook
    let width: CGFloat

    @AppStorage(CanvasColors.storageKey(for: .totalDark)) private var totalDark = ""
    @AppStorage(CanvasColors.storageKey(for: .darkColor)) private var darkColor = ""

    /// Kolory w trakcie zmiany. Zapis — i z nim cały patch — dopiero, gdy suwak na chwilę
    /// stanie: duża kanwa nie nadążałaby za myszą.
    @State private var edited: CanvasColors?
    /// Co się stało po Copy albo Paste; po chwili znika.
    @State private var note: String?
    @State private var asksReset = false

    private var colors: CanvasColors {
        edited ?? CanvasColors(text: look == .darkColor ? darkColor : totalDark, for: look)
    }

    private var standard: CanvasColors {
        .standard(for: look)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: cardSpacing) {
            Grid(horizontalSpacing: cardSpacing, verticalSpacing: 0) {
                GridRow {
                    modulesCard
                    controlsCard
                }
            }
            buttons
        }
        .task(id: edited) {
            guard edited != nil else { return }
            try? await Task.sleep(for: .milliseconds(200))
            if !Task.isCancelled { commit() }
        }
        .onDisappear {
            commit()
            ColorPanel.shared.close()
        }
    }

    // MARK: Karty

    private var modulesCard: some View {
        SettingsCard(title: "Modules", width: width) {
            rows(CanvasColorItem.modules.filter { $0 != .selection })
            Divider()
            if look == .darkColor {
                HStack(spacing: 8) {
                    Text("Module color")
                    Slider(value: Binding(get: { Double(colors.moduleColor) },
                                          set: { value in change { $0.moduleColor = Int(value.rounded()) } }),
                           in: 0 ... 100)
                        .controlSize(.small)
                        .onSliderDoubleClick { change { $0.moduleColor = standard.moduleColor } }
                    percent(colors.moduleColor)
                }
                .frame(height: Self.rowHeight)
                .help("How much of its own color a module shows, from a hint to strong.")
            }
            HStack(spacing: 8) {
                Text("Socket color")
                Slider(value: Binding(get: { Double(colors.socketColor) },
                                      set: { value in change { $0.socketColor = Int(value.rounded()) } }),
                       in: 0 ... 100)
                    .controlSize(.small)
                    .onSliderDoubleClick { change { $0.socketColor = standard.socketColor } }
                percent(colors.socketColor)
            }
            .frame(height: Self.rowHeight)
            .help("How vivid the sockets are, outlined or filled. Lower: grayer.")
        }
    }

    private var controlsCard: some View {
        SettingsCard(title: "Controls", width: width) {
            rows(CanvasColorItem.controls)
            Divider()
            rows(CanvasColorItem.greens)
        }
    }

    private var buttons: some View {
        HStack(spacing: 8) {
            ColorPresetsMenu(look: look, colors: colors) { preset in change { $0 = preset } }
            Text(note ?? "Double-click a slider: its default. Meter and morph colors stay.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
            clipboardButtons
        }
        .frame(height: 26)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        // Niebieska ramka, żeby pasek nie ginął pod kartami (życzenie Kuby 2026-12-31).
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.accentColor, lineWidth: 1.5))
    }

    private var clipboardButtons: some View {
        HStack(spacing: 6) {
            TopBarButton(content: .text("Reset"), isOn: false,
                         isEnabled: colors != .standard(for: look)) { asksReset = true }
                .confirmationDialog("Reset the colors of \(look.title)?", isPresented: $asksReset) {
                    Button("Reset Colors", role: .destructive) { change { $0 = .standard(for: look) } }
                } message: {
                    Text("All colors you changed in this look go back to the original ones.")
                }
            TopBarButton(content: .text("Copy"), isOn: false) {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(colors.fullText, forType: .string)
                note = "Copied. Paste them in the other look, or send them to a friend."
            }
            TopBarButton(content: .text("Paste"), isOn: false) {
                let text = NSPasteboard.general.string(forType: .string) ?? ""
                if let pasted = CanvasColors.pasted(text, for: look) {
                    change { $0 = pasted }
                } else {
                    note = "There are no colors on the clipboard."
                }
            }
        }
    }

    // MARK: Wiersze

    private static let rowHeight: CGFloat = 20

    private func rows(_ items: [CanvasColorItem]) -> some View {
        Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 2) {
            ForEach(items, id: \.self) { item in
                GridRow {
                    swatch(item)
                    Text(item.title).fixedSize()
                    // Kanwa nie ma krycia, więc w jej wierszu mieści się druga próbka bez suwaka.
                    if item == .canvas {
                        HStack(spacing: 8) {
                            swatch(.selection)
                            Text(CanvasColorItem.selection.title).fixedSize()
                        }
                        .help(CanvasColorItem.selection.help)
                        .gridCellColumns(2)
                    }
                    if item.hasOpacity {
                        Slider(value: Binding(get: { Double(colors[item].opacity) },
                                              set: { value in change { $0[item].opacity = Int(value.rounded()) } }),
                               in: 0 ... 100)
                            .controlSize(.small)
                            .onSliderDoubleClick { change { $0[item].opacity = standard[item].opacity } }
                        percent(colors[item].opacity)
                    }
                }
                .frame(height: Self.rowHeight)
                .help(item.help)
            }
        }
    }

    private func swatch(_ item: CanvasColorItem) -> some View {
        ColorSwatch(name: item.title, color: colors[item].solid) { color in
            change { $0[item].setColor(color) }
        }
    }

    private func percent(_ value: Int) -> some View {
        SettingReadout(text: "\(value) %")
    }

    // MARK: Zmiana i zapis

    private func change(_ edit: (inout CanvasColors) -> Void) {
        var new = colors
        edit(&new)
        note = nil
        edited = new
    }

    private func commit() {
        guard let edited else { return }
        let text = edited.changes(for: look)
        let library = CanvasTheme.stored.previewTag
        switch look {
        case .oldSchool, .classic: break
        case .totalDark: totalDark = text
        case .darkColor: darkColor = text
        }
        self.edited = nil
        // Sam suwak „Module color” biblioteki nie zmienia, więc niech nie mruga.
        if CanvasTheme.stored.previewTag != library { ModulePreviewCache.shared.redrawWhenSettled() }
    }
}

private extension CanvasPaint {
    /// Kolor z próbnika systemu; krycie zostaje, bo ma własny suwak.
    mutating func setColor(_ color: Color) {
        guard let rgb = NSColor(color).usingColorSpace(.sRGB) else { return }
        func byte(_ component: CGFloat) -> UInt8 {
            UInt8((min(1, max(0, component)) * 255).rounded())
        }
        red = byte(rgb.redComponent)
        green = byte(rgb.greenComponent)
        blue = byte(rgb.blueComponent)
    }
}

/// Próbka koloru; klik otwiera systemowy próbnik. Własna, bo `ColorPicker` ma jasną
/// oprawę, która na ciemnej stronie świeciła mocniej niż sam kolor.
private struct ColorSwatch: View {
    let name: String
    let color: Color
    let onChange: (Color) -> Void

    @State private var hovered = false

    var body: some View {
        Button {
            ColorPanel.shared.open(title: name, color: color, onChange: onChange)
        } label: {
            RoundedRectangle(cornerRadius: 4)
                .fill(color)
                .strokeBorder(Color.primary.opacity(hovered ? 0.8 : 0.35), lineWidth: 1)
                .frame(width: 34, height: 18)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .accessibilityLabel("\(name) color")
    }
}

/// Systemowe okno z kolorami, wspólne dla wszystkich próbek.
@MainActor
private final class ColorPanel: NSObject {
    static let shared = ColorPanel()

    private var onChange: ((Color) -> Void)?

    func open(title: String, color: Color, onChange: @escaping (Color) -> Void) {
        let panel = NSColorPanel.shared
        // Najpierw odpięcie: ustawienie koloru też woła akcję, a ta należy do poprzedniej próbki.
        self.onChange = nil
        panel.showsAlpha = false
        panel.isContinuous = true
        panel.title = title
        panel.setTarget(self)
        panel.setAction(#selector(colorChanged))
        panel.color = NSColor(color)
        self.onChange = onChange
        panel.orderFront(nil)
    }

    func close() {
        guard onChange != nil else { return }
        onChange = nil
        NSColorPanel.shared.close()
    }

    @objc private func colorChanged(_ panel: NSColorPanel) {
        onChange?(Color(nsColor: panel.color))
    }
}
