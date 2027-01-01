// CanvasTheme.swift
// Kolory kanwy w wybranym wyglądzie (Settings ▸ Display): Old School, Classic, Total Dark, Dark Color.
//
// Old School to kolory pierwszego edytora G2 (`OldSchoolPalette`); rysunek jak w Classic.
// Classic bierze wszystko z `UIColor` i musi zostać taki co do piksela
// (`--check-modules`). Ciemne wyglądy liczą się z kompletu `CanvasColors`, który można
// zmienić w ustawieniach. Kable, gniazda, mierniki i morfy są wszędzie te same — ich
// kolor niesie informację.
//
// Kanwa dostaje wygląd jako parametr (`PatchCanvasView.theme`), nie przez zmienną
// globalną: tylko wtedy wchodzi do porównania widoków i do `ModuleRasterKey`.

import AppKit
import G2Core
import G2EditorCore
import SwiftUI

struct CanvasTheme: Sendable {
    /// Wszystko, z czego motyw powstał: dwa motywy o tej samej tożsamości rysują tak samo.
    struct Identity: Hashable {
        let look: CanvasLook
        /// Gniazda kabli; w Classic zawsze wypełnione.
        var sockets = SocketLook.filled
        /// Własne kolory; Classic ich nie ma.
        var colors: CanvasColors?
    }

    let identity: Identity
    /// Kolory zabarwione już kolorem modułu (`tinted`).
    private(set) var isTinted = false

    /// Kanwa i moduł
    var canvasBackground = UIColor.canvasBackground
    /// Przerywana ramka zaznaczenia; na jasnej kanwie musi być ciemna.
    var selectionFrame = Color.white
    /// Osobne tło obszaru FX; `nil` = takie samo jak VA.
    var fxBackground: Color?
    /// Tło modułu; w Dark Color z domieszką koloru modułu (`tinted`). Zawsze kryje —
    /// gałki i przyciski zasłaniają nim linie, które przechodzą pod nimi.
    var modulePanel = UIColor.modulePanelGray
    /// To samo tło bez podkładu, rysowane z kryciem `panelOpacity`.
    var panelFill = UIColor.modulePanelGray
    /// Krycie tła modułu; to, co prześwituje, to kanwa albo spektrogram.
    var panelOpacity = 1.0
    var moduleName = Color.black
    var textLabel = UIColor.textLabel
    var knobOuter = UIColor.knobOuter
    /// Strzałki przy wejściach wyzwalających.
    var triggerArrow = Color.black
    var listMarker = Color.black.opacity(0.7)
    var knobTick = Color.black.opacity(0.65)
    var headerHighlight = Color.white.opacity(0.35)
    var borderHighlight = Color.white.opacity(0.55)
    var borderShadow = Color.black.opacity(0.35)

    /// Przyciski
    var buttonActive = UIColor.buttonActive
    /// Przycisk, który przełącza wartości (Poly, 0dB); `nil` = jak włączony.
    var selectorFace: Color?
    var buttonInactive = UIColor.buttonInactive
    var buttonNeutral = UIColor.buttonNeutral
    var buttonPressed = UIColor.buttonPressed
    var buttonText = Color.white
    var toggleOn = UIColor.toggleOn
    var toggleOff = UIColor.toggleOff
    var knobResetOn = UIColor.powerButtonOn
    var knobResetOff = UIColor.knobResetOff
    var powerButtonOn = UIColor.powerButtonOn
    var powerButtonOff = UIColor.powerButtonOff
    var powerIconOn = UIColor.powerIconOn
    var powerIconOff = UIColor.powerIconOff

    // Ekrany i światełka
    var lcdBackground = UIColor.lcdBackground
    var graphBackground = UIColor.lcdBackground
    var lcdText = UIColor.lcdText
    var lcdTextDim = UIColor.lcdTextDim
    var screenBorder = UIColor.screenBorder
    var graphLine = UIColor.graphLine
    var graphBorder = UIColor.graphBorder
    /// Pełne wypełnienie pod krzywą filtra i obwiedni; `nil` = przezroczysta zieleń linii.
    var filterFill: Color?
    var envelopeFill: Color?
    /// Krzywa nad wypełnieniem filtra; `nil` = `graphLine`.
    var filterLine: Color?
    /// Nachylenie wypisane na ekranie filtra; `nil` = `lcdText`.
    var filterText: Color?
    var seqNoteWhiteKey = UIColor.seqNoteWhiteKey
    var seqNoteBlackKey = UIColor.seqNoteBlackKey
    var seqNoteKeyLine = UIColor.seqNoteKeyLine
    var seqNoteFrame = UIColor.seqNoteFrame
    var keyboardWhite = Color(white: 0.94)
    var magnifier = Color(white: 0.15)
    var compressorSegmentOff = UIColor.compressorSegmentOff
    var ledGreenOff = UIColor.ledGreenOff
    var ledGreenOn = UIColor.ledGreenOn
    var ledSequencer = UIColor.ledSequencer
    var ledSequencerOn = UIColor.ledSequencerOn

    /// Rysunek z samych ramek (przyciski jak w górnym pasku, gałki z obrysu).
    /// `nil` = Classic: pełne przyciski i tarcze gałek ze stylu z Settings ▸ Display.
    var outline: Outline?

    struct Outline: Sendable {
        var button: Color
        var knob: Color
        var power: Color
        var line: Color
        var dimText: Color
    }

    func background(_ area: PatchArea) -> Color {
        area == .fx ? fxBackground ?? canvasBackground : canvasBackground
    }

    /// Napis na nieaktywnym przycisku. W Classic odcienie szarości różnią się o włos
    /// między rodzajami przycisków, więc podaje je miejsce wywołania.
    func dimText(_ classic: Color) -> Color {
        outline?.dimText ?? classic
    }

    var look: CanvasLook {
        identity.look
    }

    var sockets: SocketLook {
        identity.sockets
    }

    /// Kolor gniazda po suwaku „Socket color”; w Classic bez zmian.
    func socket(_ color: Color) -> Color {
        color.saturated(Double(identity.colors?.socketColor ?? 100) / 100)
    }

    static let classic = CanvasTheme(identity: Identity(look: .classic))

    static func theme(_ look: CanvasLook, sockets: SocketLook, colors: CanvasColors) -> CanvasTheme {
        switch look {
        case .oldSchool: oldSchool
        case .classic: classic
        case .totalDark, .darkColor: dark(Identity(look: look, sockets: sockets, colors: colors), colors)
        }
    }

    /// Czy dwa motywy rysują moduły tak samo (kolor modułu porównuje kanwa).
    func looksLike(_ other: CanvasTheme) -> Bool {
        identity == other.identity
    }

    /// Folder z podglądami biblioteki na dysku. Bez własnych kolorów w nazwie, żeby każda
    /// próba nie zostawiała po sobie kompletu obrazków; te rozróżnia `previewTag`.
    var cacheTag: String {
        look.rawValue + (sockets == .outline ? "-outline" : "")
    }

    /// Wszystko, od czego zależy podgląd w bibliotece. Moduły nie mają tam swojego
    /// koloru ani zaznaczenia, więc „Module color” i „Selection” niczego w nich nie zmieniają.
    var previewTag: String {
        var colors = identity.colors
        colors?.moduleColor = 0
        colors?[.selection] = CanvasColors.standard(for: look)[.selection]
        return cacheTag + (colors?.changes(for: look).filter { !$0.isWhitespace } ?? "")
    }

    /// Zapisany wybór — dla widoków, które nie dostają go z góry (podglądy modułów).
    static var stored: CanvasTheme {
        let look = CanvasLook.stored
        let text = UserDefaults.standard.string(forKey: CanvasColors.storageKey(for: look)) ?? ""
        return theme(look, sockets: .stored, colors: CanvasColors(text: text, for: look))
    }
}

/// Zapisany wygląd jako właściwość widoku: `@StoredCanvasTheme private var theme`.
/// Widok odświeża się po każdej zmianie w Settings ▸ Display.
@propertyWrapper
struct StoredCanvasTheme: DynamicProperty {
    @AppStorage(CanvasLook.storageKey) private var look = CanvasLook.classic
    @AppStorage(SocketLook.storageKey) private var sockets = SocketLook.filled
    @AppStorage(CanvasColors.storageKey(for: .totalDark)) private var totalDark = ""
    @AppStorage(CanvasColors.storageKey(for: .darkColor)) private var darkColor = ""

    var wrappedValue: CanvasTheme {
        .theme(look, sockets: sockets,
               colors: CanvasColors(text: look == .darkColor ? darkColor : totalDark, for: look))
    }
}

/// Zapisany wygląd kabli jako właściwość widoku, jak `StoredCanvasTheme`.
@propertyWrapper
struct StoredCableTone: DynamicProperty {
    @AppStorage(CableTone.saturationKey) private var saturation = CableTone.defaultSaturation
    @AppStorage(CableTone.opacityKey) private var opacity = CableTone.defaultOpacity
    @AppStorage(CableTone.transparentKey) private var transparent = false
    @AppStorage(CableTone.widthKey) private var width = CableTone.defaultWidth

    var wrappedValue: CableTone {
        CableTone(saturation: saturation, opacity: opacity, transparent: transparent, width: width)
    }
}

/// Zapisane ustawienia wyglądu poza kolorami, do odczytu i zapisu naraz — dla presetów całego wyglądu.
@propertyWrapper
struct StoredLookSettings: DynamicProperty {
    @AppStorage(CanvasLook.storageKey) private var look = CanvasLook.classic
    @AppStorage(SocketLook.storageKey) private var sockets = SocketLook.filled
    @AppStorage(KnobMorphRange.storageKey) private var morphRange = KnobMorphRange.full
    @AppStorage(GlowAmount.storageKey) private var glow = 0.0
    @AppStorage(PanelShading.storageKey) private var screens3D = true
    @AppStorage(CableStyle.storageKey) private var cableStyle = CableStyle.curved3D
    @AppStorage(CableTone.saturationKey) private var saturation = CableTone.defaultSaturation
    @AppStorage(CableTone.opacityKey) private var opacity = CableTone.defaultOpacity
    @AppStorage(CableTone.widthKey) private var width = CableTone.defaultWidth
    @AppStorage(CableTone.transparentKey) private var transparent = false

    var wrappedValue: CanvasLookSettings {
        get {
            CanvasLookSettings(look: look, sockets: sockets, morphRange: morphRange, glow: glow, screens3D: screens3D,
                               cableStyle: cableStyle, cableSaturation: saturation, cableOpacity: opacity,
                               cableWidth: width, cablesTransparent: transparent)
        }
        nonmutating set {
            sockets = newValue.sockets
            morphRange = newValue.morphRange
            glow = newValue.glow
            screens3D = newValue.screens3D
            cableStyle = newValue.cableStyle
            saturation = newValue.cableSaturation
            opacity = newValue.cableOpacity
            width = newValue.cableWidth
            transparent = newValue.cablesTransparent
            look = newValue.look
        }
    }
}

// MARK: - Old School

/// Kolory pierwszego edytora G2: nazwane stałe z jego kodu (`kGraphBackColor`, `kTextViewBackColor`…),
/// a przyciski, gałki i kanwa ze zrzutów w instrukcji (na Macu włączony przycisk był ostrzejszy, 00FFDE).
private enum OldSchoolPalette {
    static let canvas = rgb(0x9D9CAA)
    static let canvasFX = rgb(0xCFCECC)
    static let screen = rgb(0x646464)
    static let graph = rgb(0x008080)
    static let graphLine = rgb(0x00FF00)
    static let envelopeFill = rgb(0x00A4A4)
    static let filterFill = rgb(0x00FF80)
    static let filterText = rgb(0xFFFF00)
    static let buttonOn = rgb(0x6FFFDE)
    static let buttonOff = rgb(0xCACACA)
    static let buttonPlain = rgb(0xE6E6E6)
    static let lightOff = rgb(0x006000)

    private static func rgb(_ hex: UInt32) -> Color {
        Color(red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

extension CanvasTheme {
    static let oldSchool: CanvasTheme = {
        typealias Palette = OldSchoolPalette
        var theme = CanvasTheme(identity: Identity(look: .oldSchool))
        theme.canvasBackground = Palette.canvas
        theme.fxBackground = Palette.canvasFX
        theme.selectionFrame = .black

        theme.lcdBackground = Palette.screen
        theme.lcdText = .white
        theme.lcdTextDim = Color(white: 0.80)
        theme.screenBorder = Color(white: 0.30)
        theme.graphBackground = Palette.graph
        theme.graphLine = Palette.graphLine
        theme.graphBorder = Palette.screen
        theme.filterFill = Palette.filterFill
        theme.envelopeFill = Palette.envelopeFill
        theme.filterLine = .black
        theme.filterText = Palette.filterText
        theme.seqNoteWhiteKey = Palette.envelopeFill
        theme.seqNoteBlackKey = Palette.graph
        theme.seqNoteKeyLine = Color(red: 0, green: 0.38, blue: 0.38)
        theme.seqNoteFrame = Palette.screen

        theme.buttonActive = Palette.buttonOn
        theme.selectorFace = Palette.buttonPlain
        theme.buttonInactive = Palette.buttonOff
        theme.buttonNeutral = Palette.buttonPlain
        theme.buttonPressed = .white
        theme.buttonText = .black
        theme.toggleOn = Palette.buttonOn
        theme.toggleOff = Palette.buttonPlain
        theme.powerButtonOn = Palette.buttonOn
        theme.powerButtonOff = Palette.buttonPlain
        theme.powerIconOn = .black
        theme.powerIconOff = Color(white: 0.35)
        theme.knobResetOn = Palette.graphLine
        theme.knobResetOff = Palette.lightOff
        theme.compressorSegmentOff = Palette.lightOff
        theme.ledGreenOff = Palette.lightOff
        theme.ledGreenOn = Palette.graphLine
        theme.ledSequencer = Palette.lightOff
        theme.ledSequencerOn = Palette.graphLine
        return theme
    }()
}

// MARK: - Ciemne wyglądy

extension CanvasPaint {
    /// Sam kolor, bez krycia.
    var solid: Color {
        shade(1)
    }

    var color: Color {
        solid.opacity(Double(opacity) / 100)
    }

    /// Ciemniejszy odcień, uniesiony o `base` — tła i ramki ekranów.
    func shade(_ factor: Double, plus base: Double = 0) -> Color {
        func scale(_ component: UInt8) -> Double {
            Double(component) / 255 * factor + base
        }
        return Color(red: scale(red), green: scale(green), blue: scale(blue))
    }

    /// Ten kolor z domieszką innego; `amount` 1 = sam `other`.
    func mixed(_ other: Color, _ amount: Double) -> CanvasPaint {
        guard let rgb = NSColor(other).usingColorSpace(.sRGB) else { return self }
        func mix(_ component: UInt8, _ added: CGFloat) -> UInt8 {
            UInt8(min(255, max(0, (Double(component) * (1 - amount) + Double(added) * 255 * amount).rounded())))
        }
        return CanvasPaint(red: mix(red, rgb.redComponent), green: mix(green, rgb.greenComponent),
                           blue: mix(blue, rgb.blueComponent), opacity: opacity)
    }
}

extension CanvasTheme {
    /// Wygląd zaakceptowany 2026-12-30 na makietach: szare nazwy i etykiety, niebieskie
    /// gałki i przyciski; nieaktywny przycisk ma tę samą ramkę, tylko bez wypełnienia.
    private static func dark(_ identity: Identity, _ colors: CanvasColors) -> CanvasTheme {
        let line = colors[.lines].color
        let buttonText = colors[.buttonText].color
        let button = colors[.buttons]
        let power = colors[.power]
        let values = colors[.values]
        let curves = colors[.curves]
        let lights = colors[.lights]
        let powerFill = power.color.opacity(0.28)

        var theme = CanvasTheme(identity: identity)
        theme.outline = Outline(button: button.solid, knob: colors[.knobs].color, power: power.color, line: line,
                                dimText: buttonText.opacity(0.62))
        theme.canvasBackground = colors[.canvas].solid
        theme.setPanel(colors[.panels], over: colors[.canvas])
        theme.selectionFrame = colors[.selection].solid
        theme.moduleName = colors[.names].color
        theme.textLabel = colors[.labels].color
        theme.knobOuter = line
        theme.triggerArrow = line
        theme.listMarker = colors[.labels].color
        theme.knobTick = line
        theme.headerHighlight = .white.opacity(0.10)
        theme.borderHighlight = .white.opacity(0.20)
        theme.borderShadow = .white.opacity(0.10)

        theme.buttonActive = button.color
        theme.buttonInactive = .clear
        theme.buttonNeutral = .clear
        theme.buttonPressed = button.solid.opacity(min(1, Double(button.opacity) / 100 + 0.25))
        theme.buttonText = buttonText
        theme.toggleOn = powerFill
        theme.toggleOff = .clear
        theme.knobResetOn = powerFill
        theme.knobResetOff = .clear
        theme.powerButtonOn = powerFill
        theme.powerButtonOff = .clear
        theme.powerIconOn = power.color

        // Tła i ramki ekranów to ciemne odcienie koloru tego, co na nich świeci.
        theme.lcdBackground = values.shade(0.12, plus: 0.03)
        theme.lcdText = values.color
        theme.lcdTextDim = values.shade(0.72).opacity(Double(values.opacity) / 100)
        theme.screenBorder = values.shade(0.32, plus: 0.05)
        theme.graphBackground = curves.shade(0.12, plus: 0.03)
        theme.graphLine = curves.color
        theme.graphBorder = curves.shade(0.32, plus: 0.05)
        theme.seqNoteWhiteKey = curves.shade(0.30)
        theme.seqNoteBlackKey = curves.shade(0.08)
        theme.seqNoteKeyLine = curves.shade(0.58)
        theme.seqNoteFrame = curves.shade(0.24)
        theme.keyboardWhite = Color(red: 0.52, green: 0.56, blue: 0.62)
        theme.magnifier = buttonText
        theme.compressorSegmentOff = lights.shade(0.40)
        theme.ledGreenOff = lights.shade(0.38)
        theme.ledGreenOn = lights.color
        theme.ledSequencer = theme.ledGreenOff
        theme.ledSequencerOn = lights.color
        return theme
    }

    private mutating func setPanel(_ panel: CanvasPaint, over canvas: CanvasPaint) {
        panelOpacity = Double(panel.opacity) / 100
        panelFill = panel.solid
        modulePanel = canvas.mixed(panel.solid, panelOpacity).solid
    }

    /// Dark Color: cały panel modułu z nadanym kolorem dostaje jego domieszkę — od lekkiej
    /// po tyle, ile do 2026-12-30 miała zakładka pod nazwą (suwak „Module color”).
    /// Bez koloru — jak `self`.
    func tinted(moduleColor index: UInt8) -> CanvasTheme {
        guard look == .darkColor, index != 0, let colors = identity.colors else { return self }
        var theme = self
        theme.isTinted = true
        let share = Double(colors.moduleColor) / 100
        let amount = Self.weakestTint + share * (Self.strongestTint - Self.weakestTint)
        theme.setPanel(colors[.panels].mixed(ModuleColorPalette.color(index), amount), over: colors[.canvas])
        return theme
    }

    private static let weakestTint = 0.13
    private static let strongestTint = 0.48

    /// Kolor domieszany do panelu modułu — paski i tła grup w bibliotece.
    func mixed(_ color: Color, _ amount: Double) -> Color {
        identity.colors.map { $0[.panels].mixed(color, amount).solid } ?? color
    }

    /// Tło biblioteki modułów: w pół drogi między kanwą a modułem.
    var libraryBackground: CanvasPaint? {
        identity.colors.map { $0[.canvas].mixed($0[.panels].solid, 0.5) }
    }

    /// Kolor strony modułu (ikona w rogu): ciemne odcienie Clavii (np. Mixer, LFO)
    /// ginęły na ciemnym panelu, więc rozjaśniamy je do czytelnej jasności.
    func pageIcon(_ color: Color) -> Color {
        guard outline != nil, let rgb = NSColor(color).usingColorSpace(.sRGB) else { return color }
        let luminance = 0.30 * rgb.redComponent + 0.59 * rgb.greenComponent + 0.11 * rgb.blueComponent
        let lift = max(0, min(0.45, 0.62 - luminance))
        func raise(_ component: CGFloat) -> Double {
            Double(component + (1 - component) * lift)
        }
        return Color(red: raise(rgb.redComponent), green: raise(rgb.greenComponent),
                     blue: raise(rgb.blueComponent))
    }
}

// MARK: - Nazwa modułu

enum ModuleNameLabel {
    /// Najdłuższa nazwa w całości; dłuższa kolidowałaby z elementami panelu.
    static let maxCharacters = 8

    static func displayName(_ name: String) -> String {
        name.count > maxCharacters ? String(name.prefix(maxCharacters)) + ".." : name
    }
}
