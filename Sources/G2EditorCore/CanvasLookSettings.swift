// CanvasLookSettings.swift
// To, co oprócz kolorów składa się na wygląd patcha (Settings ▸ Display) — w presetach
// „całego wyglądu". Ustawień okna i animacji sygnału tu nie ma: nie należą do patcha.

import Foundation

public struct CanvasLookSettings: Hashable, Sendable {
    public var look: CanvasLook
    public var sockets: SocketLook
    public var morphRange: KnobMorphRange
    public var glow: Double
    public var screens3D: Bool
    public var cableStyle: CableStyle
    public var cableSaturation: Int
    public var cableOpacity: Int
    public var cableWidth: Int
    public var cablesTransparent: Bool

    public init(look: CanvasLook, sockets: SocketLook = .filled, morphRange: KnobMorphRange = .full, glow: Double = 0,
                screens3D: Bool = true, cableStyle: CableStyle = .curved3D,
                cableSaturation: Int = CableTone.defaultSaturation, cableOpacity: Int = CableTone.defaultOpacity,
                cableWidth: Int = CableTone.defaultWidth, cablesTransparent: Bool = false)
    {
        self.look = look
        self.sockets = sockets
        self.morphRange = morphRange
        self.glow = glow
        self.screens3D = screens3D
        self.cableStyle = cableStyle
        self.cableSaturation = cableSaturation
        self.cableOpacity = cableOpacity
        self.cableWidth = cableWidth
        self.cablesTransparent = cablesTransparent
    }

    // MARK: - Zapis

    /// Nazwy trafiają do zapisu — nie zmieniać.
    private enum Key: String {
        case look, sockets, morphRange, glow, screens3D
        case cableStyle, cableSaturation, cableOpacity, cableWidth, cablesTransparent
    }

    /// `nil`, gdy tekst nie mówi, który to ciemny wygląd. Reszta braków = wartości domyślne.
    public init?(text: String) {
        guard let entries = try? JSONDecoder().decode([String: String].self, from: Data(text.utf8)),
              let look = entries[Key.look.rawValue].flatMap(CanvasLook.init), !look.isLight else { return nil }
        self.init(look: look)
        func value(_ key: Key) -> String? {
            entries[key.rawValue]
        }
        func percent(_ key: Key, _ range: ClosedRange<Int>) -> Int? {
            value(key).flatMap { Int($0) }.map { min(range.upperBound, max(range.lowerBound, $0)) }
        }
        sockets = value(.sockets).flatMap(SocketLook.init) ?? sockets
        morphRange = value(.morphRange).flatMap(KnobMorphRange.init) ?? morphRange
        glow = value(.glow).flatMap { Double($0) }
            .map { min(GlowAmount.range.upperBound, max(GlowAmount.range.lowerBound, $0)) } ?? glow
        screens3D = value(.screens3D).flatMap { Bool($0) } ?? screens3D
        cableStyle = value(.cableStyle).flatMap(CableStyle.init) ?? cableStyle
        cableSaturation = percent(.cableSaturation, CableTone.saturationRange) ?? cableSaturation
        cableOpacity = percent(.cableOpacity, CableTone.opacityRange) ?? cableOpacity
        cableWidth = percent(.cableWidth, CableTone.widthRange) ?? cableWidth
        cablesTransparent = value(.cablesTransparent).flatMap { Bool($0) } ?? cablesTransparent
    }

    public var text: String {
        let entries: [Key: String] = [
            .look: look.rawValue, .sockets: sockets.rawValue, .morphRange: morphRange.rawValue,
            .glow: String(glow), .screens3D: String(screens3D), .cableStyle: cableStyle.rawValue,
            .cableSaturation: String(cableSaturation), .cableOpacity: String(cableOpacity),
            .cableWidth: String(cableWidth), .cablesTransparent: String(cablesTransparent),
        ]
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let named = Dictionary(uniqueKeysWithValues: entries.map { ($0.key.rawValue, $0.value) })
        return (try? encoder.encode(named)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }
}
