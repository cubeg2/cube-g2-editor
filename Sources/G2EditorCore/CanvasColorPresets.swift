// CanvasColorPresets.swift
// Gotowe komplety kolorów ciemnych wyglądów i komplety zapisane przez użytkownika
// (Settings ▸ Display ▸ Preset). Komplet pasuje do obu wyglądów.

import Foundation

public struct CanvasColorPreset: Identifiable, Hashable, Sendable {
    public let name: String
    public let colors: CanvasColors
    /// Preset „całego wyglądu": gniazda, kable i reszta. `nil` = same kolory.
    public let settings: CanvasLookSettings?

    public var id: String {
        name
    }

    public init(name: String, colors: CanvasColors, settings: CanvasLookSettings? = nil) {
        self.name = name
        self.colors = colors
        self.settings = settings
    }

    /// Czy na ekranie jest dokładnie ten preset. Same kolory pasują przy dowolnych kablach i gniazdach.
    public func matches(_ colors: CanvasColors, _ settings: CanvasLookSettings) -> Bool {
        self.colors == colors && (self.settings == nil || self.settings == settings)
    }

    /// Kolory programu, a za nimi nasze komplety.
    public static func readyMade(for look: CanvasLook) -> [CanvasColorPreset] {
        [CanvasColorPreset(name: "Original", colors: .standard(for: look))] + palettes
    }

    private static let palettes = [
        make("Amber", [0x0E0B08, 0x231D17, 0xE0CDB0, 0xC7B497, 0x8F7D64],
             buttons: [0xFF9A2E, 0xFFC27A, 0xFF9A2E], fill: 30, screens: [0xFFB13B, 0xFFB13B, 0xFFC14D, 0xF2C14E]),
        make("Ice", [0x0A0E12, 0x1B242B, 0xD6E6EE, 0xA9BFCB, 0x6F8794],
             buttons: [0x5FD4F0, 0xA8E9F8, 0x5FD4F0], fill: 28, screens: [0xB8F3FF, 0x5FE0FF, 0x8CF0FF, 0x5FE0C8]),
        make("Violet", [0x0D0A12, 0x211C2B, 0xDCD0EC, 0xB5A9C9, 0x7E7296],
             buttons: [0xA678FF, 0xCDB3FF, 0xA678FF], fill: 32, screens: [0xFF8AD8, 0xFF6CC8, 0xFF8AD8, 0xC58BFF]),
        make("Red Night", [0x0D0808, 0x221717, 0xE6CBC8, 0xC2A5A1, 0x8A6A66],
             buttons: [0xFF5A4F, 0xFF9C94, 0xFF5A4F], fill: 28, screens: [0xFF6B5E, 0xFF5A4F, 0xFF7A6E, 0xFF8A5C]),
        make("Forest", [0x090D0A, 0x1A231D, 0xCFE0D2, 0xA5BBA9, 0x6C8572],
             buttons: [0x56C98A, 0x9BE5BC, 0x56C98A], fill: 28, screens: [0xC6F25A, 0xA8E04A, 0xC6F25A, 0x7EDB7A]),
        make("Dark Forest", [0x050906, 0x0F1B13, 0xB9D1BC, 0x90AB95, 0x5C7866],
             buttons: [0x2F9E5B, 0x7FD3A0, 0x3DB36C], fill: 30, screens: [0xF0C24B, 0x6FCF6A, 0xF0C24B, 0x5FBF6A]),
        make("Moss", [0x0C0D07, 0x23261A, 0xDDE0C4, 0xB6BA98, 0x7F8463],
             buttons: [0xA9B84A, 0xD3DD8C, 0xA9B84A], fill: 28, screens: [0xD9E86A, 0xB8CC4E, 0xD9E86A, 0x9CCB5A]),
        make("Mint", [0x08100F, 0x182826, 0xD3EFE9, 0xA5C8C0, 0x6B9189],
             buttons: [0x4FE0B8, 0xA4F2DC, 0x4FE0B8], fill: 26, screens: [0x9DFFE0, 0x4FE0B8, 0x9DFFE0, 0x7CE8A0]),
        make("Terminal", [0x030603, 0x0C140D, 0xA6E6AE, 0x7DBB86, 0x4C7A54],
             buttons: [0x2FCF55, 0x8CF0A2, 0x2FCF55], fill: 24, screens: [0x5CFF7E, 0x5CFF7E, 0x8CFFA4, 0x3FDC62]),
        make("Autumn", [0x0F0906, 0x261912, 0xEAD2BC, 0xC9AB92, 0x92755E],
             buttons: [0xE0702E, 0xF5AD80, 0xE0702E], fill: 32, screens: [0xF2A93B, 0xE8623A, 0xF2C14E, 0xB8B84A]),
        make("Coffee", [0x0F0C0A, 0x2A221D, 0xE8DACB, 0xC4B3A1, 0x8D7C6C],
             buttons: [0xC89A6B, 0xE6C7A3, 0xC89A6B], fill: 30, screens: [0xF0D9A8, 0xD9A765, 0xF0D9A8, 0xC7B36A]),
        make("Gold", [0x0A0906, 0x1C1912, 0xEADFBF, 0xC4B78F, 0x8C8060],
             buttons: [0xD8B13F, 0xF0D98F, 0xD8B13F], fill: 28, screens: [0xFFE08A, 0xE8C04A, 0xFFE08A, 0xD0C060]),
        make("Copper", [0x0B0F0F, 0x1D2626, 0xE0DCD4, 0xB5B8B2, 0x7C8885],
             buttons: [0xD9825B, 0xF0B89C, 0xD9825B], fill: 32, screens: [0x5FD0B5, 0x5FD0B5, 0xF0A070, 0x5FD0B5]),
        make("Sunset", [0x0F0812, 0x281A2C, 0xF0D4DC, 0xCBA9BC, 0x957488],
             buttons: [0xFF7A59, 0xFFB49E, 0xFF7A59], fill: 30, screens: [0xFFC04D, 0xFF5E8A, 0xFFC04D, 0xFF9A5C]),
        make("Rose", [0x100A0C, 0x2A1D22, 0xF2D9DF, 0xCFAFB8, 0x987882],
             buttons: [0xF08CA6, 0xF8C2D0, 0xF08CA6], fill: 30, screens: [0xFFC2D1, 0xFF8FB0, 0xFFC2D1, 0xE8A0C8]),
        make("Synthwave", [0x0A0618, 0x1C1436, 0xDCD2FF, 0xADA0DC, 0x7568A8],
             buttons: [0xFF3FA4, 0xFF9AD0, 0xFF3FA4], fill: 32, screens: [0x35F0FF, 0x35F0FF, 0xFF6AD5, 0x8A7BFF]),
        make("Midnight", [0x04060C, 0x0E1424, 0xC3CEE8, 0x93A1C4, 0x5E6D96],
             buttons: [0x5B7CFF, 0xA9BBFF, 0x5B7CFF], fill: 32, screens: [0x8FB0FF, 0x5B7CFF, 0xB9CCFF, 0x6FD0E8]),
        make("Deep Sea", [0x070B14, 0x14203A, 0xD0DCF2, 0xA2B3D4, 0x64789F],
             buttons: [0x3FB8C9, 0x8FE0EA, 0x3FB8C9], fill: 30, screens: [0xFFC857, 0x3FE0C5, 0xFFC857, 0x3FE0C5]),
        make("Slate", [0x22262C, 0x363C45, 0xE8EDF4, 0xC5CDD8, 0x929DAC],
             buttons: [0x6FA8FF, 0xB5D2FF, 0x6FA8FF], fill: 35, screens: [0x5CF08A, 0x5CF08A, 0x5CF08A, 0x7EE08A]),
        make("Mono", [0x0C0C0C, 0x1F1F1F, 0xD9D9D9, 0xB0B0B0, 0x7A7A7A],
             buttons: [0xC8C8C8, 0xE6E6E6, 0xC8C8C8], fill: 22, screens: [0xF2F2F2, 0xE0E0E0, 0xFFFFFF, 0xD0D0D0],
             socketColor: 60),
    ]

    /// Kolejność jak w ustawieniach: `CanvasColorItem.modules`, `.controls`, `.greens`. Zaznaczenie zostaje białe:
    /// inny kolor zmieniłby zapisane już wybory tych palet w „Custom”.
    private static func make(_ name: String, _ modules: [UInt32], buttons: [UInt32], fill: Int,
                             screens: [UInt32], socketColor: Int = 100) -> CanvasColorPreset
    {
        var colors = CanvasColors.standard(for: .darkColor)
        let items = CanvasColorItem.modules.filter { $0 != .selection } + CanvasColorItem.controls + CanvasColorItem.greens
        for (item, rgb) in zip(items, modules + buttons + screens) {
            colors[item] = CanvasPaint(red: UInt8(rgb >> 16 & 0xFF), green: UInt8(rgb >> 8 & 0xFF), blue: UInt8(rgb & 0xFF))
        }
        colors[.buttons].opacity = fill
        colors.socketColor = socketColor
        return CanvasColorPreset(name: name, colors: colors)
    }
}

/// Komplety użytkownika. Zapis: lista JSON pod jednym kluczem ustawień.
public struct CanvasColorPresetLibrary: Equatable, Sendable {
    public static let storageKey = "g2_canvas_color_presets"

    public private(set) var presets: [CanvasColorPreset] = []

    private struct Entry: Codable {
        let name: String
        let colors: String
        /// Brak w zapisach sprzed presetów całego wyglądu.
        var settings: String?
    }

    public init() {}

    /// Nieczytelny zapis = pusta lista; zepsute pozycje pomijamy.
    public init(text: String) {
        let entries = (try? JSONDecoder().decode([Entry].self, from: Data(text.utf8))) ?? []
        presets = entries.compactMap { entry in
            CanvasColors.pasted(entry.colors, for: .darkColor).map {
                CanvasColorPreset(name: entry.name, colors: $0, settings: entry.settings.flatMap(CanvasLookSettings.init(text:)))
            }
        }
    }

    public var text: String {
        let entries = presets.map { Entry(name: $0.name, colors: $0.colors.fullText, settings: $0.settings?.text) }
        return (try? JSONEncoder().encode(entries)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    /// Ta sama nazwa zastępuje poprzedni komplet; pusta nic nie zapisuje.
    public mutating func save(_ colors: CanvasColors, _ settings: CanvasLookSettings? = nil, as name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        let preset = CanvasColorPreset(name: name, colors: colors, settings: settings)
        if let index = presets.firstIndex(where: { $0.name == name }) {
            presets[index] = preset
        } else {
            presets.append(preset)
        }
    }

    public mutating func delete(_ name: String) {
        presets.removeAll { $0.name == name }
    }
}
