// CanvasColors.swift
// Własne kolory ciemnych wyglądów kanwy (Settings ▸ Display; nasze, nie Clavii).
//
// Każdy ciemny wygląd ma swój komplet. Zapisujemy tylko to, co użytkownik zmienił, więc
// nietknięte kolory idą za programem, a „Reset” to po prostu pusty zapis. Classic nie ma
// kompletu: musi zostać taki co do piksela (`--check-modules`).

import Foundation

/// Kolor i krycie jednego rodzaju elementów. Zapis: `#408FFF` albo `#408FFF 30%`.
public struct CanvasPaint: Hashable, Sendable {
    public var red: UInt8
    public var green: UInt8
    public var blue: UInt8
    /// Procenty, 0–100.
    public var opacity: Int

    public init(red: UInt8, green: UInt8, blue: UInt8, opacity: Int = 100) {
        self.red = red
        self.green = green
        self.blue = blue
        self.opacity = min(100, max(0, opacity))
    }

    public init?(_ text: String) {
        let parts = text.split(separator: " ")
        guard let first = parts.first, first.count == 7, first.hasPrefix("#"), parts.count <= 2,
              let rgb = UInt32(first.dropFirst(), radix: 16) else { return nil }
        var opacity = 100
        if parts.count == 2 {
            guard parts[1].hasSuffix("%"), let percent = Int(parts[1].dropLast()) else { return nil }
            opacity = percent
        }
        self.init(red: UInt8(rgb >> 16 & 0xFF), green: UInt8(rgb >> 8 & 0xFF), blue: UInt8(rgb & 0xFF),
                  opacity: opacity)
    }

    public var text: String {
        String(format: "#%02X%02X%02X", red, green, blue) + (opacity == 100 ? "" : " \(opacity)%")
    }
}

/// Co można pokolorować. Kable, gniazda, mierniki i morfy są poza listą, bo ich kolor
/// niesie informację. Nazwy przypadków trafiają do zapisu i do schowka — nie zmieniać.
public enum CanvasColorItem: String, CaseIterable, Sendable {
    case canvas
    case panels
    case names
    case labels
    case lines
    case selection
    case buttons
    case buttonText
    case knobs
    case values
    case curves
    case lights
    case power

    public static let modules: [CanvasColorItem] = [.canvas, .panels, .names, .labels, .lines, .selection]
    public static let controls: [CanvasColorItem] = [.buttons, .buttonText, .knobs]
    public static let greens: [CanvasColorItem] = [.values, .curves, .lights, .power]

    public var title: String {
        switch self {
        case .canvas: "Canvas"
        case .panels: "Panels"
        case .names: "Module names"
        case .labels: "Labels"
        case .lines: "Lines"
        case .selection: "Selection"
        case .buttons: "Buttons"
        case .buttonText: "Button text"
        case .knobs: "Knobs"
        case .values: "Values"
        case .curves: "Curves"
        case .lights: "Lights"
        case .power: "On switches"
        }
    }

    public var help: String {
        switch self {
        case .canvas: "The background behind the modules."
        case .panels: "Modules without a color of their own. Lower opacity lets the canvas show through all modules."
        case .names: "The name in the top left corner of a module."
        case .labels: "Small texts next to knobs, buttons and sockets."
        case .lines: "Signal lines and arrows printed on the panel, and knob ticks."
        case .selection: "The dashed frame around selected modules."
        case .buttons: "Button frames. The slider sets how strongly a pressed button is filled."
        case .buttonText: "Texts and symbols on the buttons."
        case .knobs: "Knob rings and pointers."
        case .values: "Numbers on the small screens."
        case .curves: "Graphs, and the note grid of the sequencers."
        case .lights: "The LEDs on the modules."
        case .power: "The On/Off switches, the center triangles over the knobs and the other green switches."
        }
    }

    /// Tło kanwy nie ma pod sobą niczego, co mogłoby prześwitywać, a zaznaczenie ma być widać zawsze.
    public var hasOpacity: Bool {
        self != .canvas && self != .selection
    }
}

/// Komplet kolorów jednego ciemnego wyglądu.
public struct CanvasColors: Hashable, Sendable {
    private var paints: [CanvasColorItem: CanvasPaint]
    /// Ile koloru modułu ma cały jego panel: 0 = przygaszony, 100 = najmocniejszy.
    /// Tylko Dark Color.
    public var moduleColor = 0 {
        didSet { moduleColor = min(100, max(0, moduleColor)) }
    }

    /// Nasycenie gniazd: 100 = pełny kolor, 0 = szare. Sam odcień zostaje, bo mówi, jaki to sygnał.
    public var socketColor = 100 {
        didSet { socketColor = min(100, max(0, socketColor)) }
    }

    public subscript(item: CanvasColorItem) -> CanvasPaint {
        // Komplet zawsze powstaje z `standard`, które ma wszystkie pozycje.
        get { paints[item] ?? CanvasPaint(red: 0, green: 0, blue: 0) }
        set { paints[item] = newValue }
    }

    /// Kolory z makiet zaakceptowanych 2026-12-30.
    public static func standard(for look: CanvasLook) -> CanvasColors {
        let blue = CanvasPaint(red: 0x40, green: 0x8F, blue: 0xFF)
        let green = CanvasPaint(red: 0x1A, green: 0xF2, blue: 0x59)
        var colors = CanvasColors(paints: [
            .canvas: CanvasPaint(red: 0x0B, green: 0x0D, blue: 0x0F),
            .panels: CanvasPaint(red: 0x1E, green: 0x20, blue: 0x24),
            .names: CanvasPaint(red: 0x99, green: 0xA1, blue: 0xB0),
            .labels: CanvasPaint(red: 0xB3, green: 0xBA, blue: 0xC7),
            .lines: CanvasPaint(red: 0x80, green: 0x8A, blue: 0x99),
            .selection: CanvasPaint(red: 0xFF, green: 0xFF, blue: 0xFF),
            .buttons: blue,
            .buttonText: CanvasPaint(red: 0x73, green: 0xB3, blue: 0xFF),
            .knobs: blue,
            .values: green,
            .curves: green,
            .lights: green,
            .power: CanvasPaint(red: 0x5C, green: 0xDB, blue: 0x61),
        ])
        colors[.buttons].opacity = 30
        // Na zabarwionym panelu szara nazwa ginęła.
        if look == .darkColor { colors[.names] = CanvasPaint(red: 0xCC, green: 0xD1, blue: 0xDB) }
        return colors
    }

    // MARK: - Zapis

    /// Klucz zapisu danego wyglądu; Classic własnych kolorów nie ma.
    public static func storageKey(for look: CanvasLook) -> String {
        "g2_canvas_colors_\(look.rawValue)"
    }

    private static let moduleColorKey = "moduleColor"
    private static let socketColorKey = "socketColor"

    /// Pusty albo nieczytelny tekst = kolory programu; nieznane pozycje i wartości pomijamy.
    public init(text: String, for look: CanvasLook) {
        self = .standard(for: look)
        for (key, value) in Self.entries(text) ?? [:] {
            if let item = CanvasColorItem(rawValue: key), let paint = CanvasPaint(value) {
                self[item] = paint
            } else if key == Self.moduleColorKey, let percent = Int(value) {
                moduleColor = min(100, max(0, percent))
            } else if key == Self.socketColorKey, let percent = Int(value) {
                socketColor = min(100, max(0, percent))
            }
        }
    }

    private init(paints: [CanvasColorItem: CanvasPaint]) {
        self.paints = paints
    }

    /// Tylko to, co różni się od kolorów programu; pusty tekst = nic nie zmieniono.
    public func changes(for look: CanvasLook) -> String {
        let standard = Self.standard(for: look)
        var entries: [String: String] = [:]
        for item in CanvasColorItem.allCases where self[item] != standard[item] {
            entries[item.rawValue] = self[item].text
        }
        if moduleColor != standard.moduleColor { entries[Self.moduleColorKey] = String(moduleColor) }
        if socketColor != standard.socketColor { entries[Self.socketColorKey] = String(socketColor) }
        return entries.isEmpty ? "" : Self.text(entries)
    }

    /// Cały komplet — do schowka, żeby wygląd dało się komuś wysłać.
    public var fullText: String {
        var entries = Dictionary(uniqueKeysWithValues: CanvasColorItem.allCases.map { ($0.rawValue, self[$0].text) })
        entries[Self.moduleColorKey] = String(moduleColor)
        entries[Self.socketColorKey] = String(socketColor)
        return Self.text(entries)
    }

    /// Kolory ze schowka; `nil`, gdy nie ma w nim żadnego naszego.
    public static func pasted(_ text: String, for look: CanvasLook) -> CanvasColors? {
        guard let entries = entries(text), entries.contains(where: { key, value in
            CanvasColorItem(rawValue: key) != nil && CanvasPaint(value) != nil
        }) else { return nil }
        return CanvasColors(text: text, for: look)
    }

    private static func entries(_ text: String) -> [String: String]? {
        guard !text.isEmpty else { return nil }
        return try? JSONDecoder().decode([String: String].self, from: Data(text.utf8))
    }

    private static func text(_ entries: [String: String]) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        return (try? encoder.encode(entries)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }
}
