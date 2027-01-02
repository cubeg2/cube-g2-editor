// EditorOptions.swift
// Ustawienia z okna „Setup ▸ Options" (instrukcja Clavii, str. 125):
// wygląd kabli i sposób, w jaki mysz kręci gałkami.
//
// Trzymane w `UserDefaults` (`@AppStorage` po stronie widoków) — dotyczą programu,
// nie patcha, więc nie mają czego szukać w `PatchState`.

import Foundation

/// „Cable style — choose between Straight 3D, Curved 3D, Straight Thin and Curved Thin."
public enum CableStyle: String, CaseIterable, Sendable {
    case curved3D
    case straight3D
    case curvedThin
    case straightThin

    public static let storageKey = "g2_cable_style"

    public var title: String {
        switch self {
        case .curved3D: "Curved 3D"
        case .straight3D: "Straight 3D"
        case .curvedThin: "Curved Thin"
        case .straightThin: "Straight Thin"
        }
    }

    /// Czy kabel zwisa łukiem, czy biegnie prosto.
    public var isCurved: Bool {
        self == .curved3D || self == .curvedThin
    }

    /// Styl „3D" to gruby kabel z cieniem pod spodem; „Thin" — sama cienka linia.
    public var hasShadow: Bool {
        self == .curved3D || self == .straight3D
    }
}

/// Nasycenie i przezroczystość kabli (Settings ▸ Display; nasze, nie Clavii). Kable są albo
/// w pełni widoczne, albo przezroczyste; przełącza je ⌘-klik w przycisk Hide na górnym pasku.
public struct CableTone: Hashable, Sendable {
    public static let saturationKey = "g2_cable_saturation"
    public static let opacityKey = "g2_cable_opacity"
    public static let transparentKey = "g2_cables_transparent"
    public static let widthKey = "g2_cable_width"

    /// Procenty. 100 = pełne kolory, 0 = szare; działa w obu trybach.
    public static let saturationRange = 0 ... 100
    /// Domyślne wartości ustawień (tu i w `SignalAnimationStyle`) dobrał Kuba na swoich patchach.
    public static let defaultSaturation = 65
    /// Krycie w trybie przezroczystym; zera nie ma, bo od znikania jest Hide.
    public static let opacityRange = 5 ... 100
    public static let defaultOpacity = 52
    /// Grubość w procentach zwykłej; działa na kable 3D i cienkie.
    public static let widthRange = 50 ... 200
    public static let defaultWidth = 100

    /// 0…1
    public let saturation: Double
    /// 0…1; w trybie pełnym zawsze 1.
    public let opacity: Double
    /// 0,5…2 zwykłej grubości.
    public let width: Double

    /// Bez argumentów: kable w pełnych kolorach, jak rysuje je Clavia — nie ustawienia domyślne.
    public init(saturation: Int = 100, opacity: Int = defaultOpacity, transparent: Bool = false,
                width: Int = defaultWidth)
    {
        func share(_ percent: Int, _ range: ClosedRange<Int>) -> Double {
            Double(min(range.upperBound, max(range.lowerBound, percent))) / 100
        }
        self.saturation = share(saturation, Self.saturationRange)
        self.opacity = transparent ? share(opacity, Self.opacityRange) : 1
        self.width = share(width, Self.widthRange)
    }
}

/// Animacja sygnału na kanwie (Settings ▸ Display; nasze, nie Clavii).
public struct SignalAnimationStyle: Hashable, Sendable {
    public static let strengthKey = "g2_signal_strength"
    public static let rateKey = "g2_signal_rate"
    public static let flashKey = "g2_signal_flash"

    /// Procenty. Poniżej 100 impulsy bledną, powyżej świecą szerzej.
    public static let strengthRange = 10 ... 200
    public static let defaultStrength = 58
    /// Fale w dziesiątych częściach na sekundę. Moduły z diodą idą w tempie z Norda.
    public static let rateRange = 1 ... 40
    public static let defaultRate = 34
    /// Procenty: jak daleko rozchodzi się błysk gniazda; 0 = bez błysku.
    public static let flashRange = 0 ... 200
    public static let defaultFlash = 30

    /// 0,1…2
    public let strength: Double
    /// Fale na sekundę.
    public let rate: Double
    /// 0…2
    public let flash: Double

    public init(strength: Int = defaultStrength, rate: Int = defaultRate, flash: Int = defaultFlash) {
        func clamp(_ value: Int, _ range: ClosedRange<Int>) -> Double {
            Double(min(range.upperBound, max(range.lowerBound, value)))
        }
        self.strength = clamp(strength, Self.strengthRange) / 100
        self.rate = clamp(rate, Self.rateRange) / 10
        self.flash = clamp(flash, Self.flashRange) / 100
    }
}

/// Wygląd tarczy gałek (nasze, nie Clavii): jasne z blikiem — domyślne — ciemne
/// jak we wtyczce DAW albo „Future": czarny pierścień z zielonym paskiem wartości,
/// jasna tarcza z płaskim środkiem i czarny wskaźnik (od 2026-09-27).
public enum KnobStyle: String, CaseIterable, Sendable {
    case light
    case dark
    case future

    public static let storageKey = "g2_knob_style"

    public var title: String {
        switch self {
        case .light: "Light"
        case .dark: "Dark"
        case .future: "Future"
        }
    }

    /// Zapisany wybór — dla widoków, które nie dostają go z góry (podglądy modułów).
    public static var stored: KnobStyle {
        UserDefaults.standard.string(forKey: storageKey).flatMap(KnobStyle.init) ?? .light
    }
}

/// Pasek wartości w gałce Future: ciągła linia albo zakres podzielony na 16/32 odcinki
/// z przerwami — zapala się każdy odcinek, w który sięga wartość (od 2026-09-27).
public enum KnobRangeSegments: Int, CaseIterable, Sendable {
    case line = 0
    case sixteen = 16
    case thirtyTwo = 32

    public static let storageKey = "g2_knob_range_segments"

    public var title: String {
        switch self {
        case .line: "Line"
        case .sixteen: "16 segments"
        case .thirtyTwo: "32 segments"
        }
    }

    public static var stored: KnobRangeSegments {
        KnobRangeSegments(rawValue: UserDefaults.standard.integer(forKey: storageKey)) ?? .line
    }
}

/// Kolor paska wartości w gałce Future: zieleń ekranów albo czerwień (pierwsza wersja).
public enum KnobRangeColor: String, CaseIterable, Sendable {
    case green
    case red

    public static let storageKey = "g2_knob_range_color"

    public var title: String {
        switch self {
        case .green: "Green"
        case .red: "Red"
        }
    }

    public static var stored: KnobRangeColor {
        UserDefaults.standard.string(forKey: storageKey).flatMap(KnobRangeColor.init) ?? .green
    }
}

/// Kolor wskaźnika gałki Light: biały (domyślny) albo czarny jak w Future (od 2026-09-27).
public enum KnobPointerColor: String, CaseIterable, Sendable {
    case white
    case black

    public static let storageKey = "g2_knob_pointer_color"

    public var title: String {
        switch self {
        case .white: "White"
        case .black: "Black"
        }
    }

    public static var stored: KnobPointerColor {
        UserDefaults.standard.string(forKey: storageKey).flatMap(KnobPointerColor.init) ?? .white
    }
}

/// Jak wycinek zakresu morfu leży na gałce z wewnętrznym okręgiem (Light, Future) — nasze,
/// od 2026-09-27 na prośbę użytkownika: pełny wycinek zakrywał wewnętrzny okrąg.
/// W Dark tarcza nie ma okręgu, więc tam wycinek zostaje pełny.
public enum KnobMorphRange: String, CaseIterable, Sendable {
    /// Jednolity wycinek na całą tarczę (jak dotąd).
    case full
    /// Wycinek z cieniowaniem tarczy: gradient na obwodzie, płaski ciemniejszy środek.
    case shaded
    /// Tylko pierścień wokół środka — wewnętrzny okrąg zostaje odsłonięty.
    case ring

    public static let storageKey = "g2_knob_morph_range"

    public var title: String {
        switch self {
        case .full: "Full"
        case .shaded: "Shaded"
        case .ring: "Ring"
        }
    }

    public static var stored: KnobMorphRange {
        UserDefaults.standard.string(forKey: storageKey).flatMap(KnobMorphRange.init) ?? .full
    }
}

/// Siła blasku świecących elementów (nasze, od 2026-09-27): pasek wartości gałki Future
/// i zapalone diody. 0 = bez blasku, 1 = najmocniejszy (wychodzi poza czarny pierścień
/// gałki, jaśniejszy środek paska). Suwak w Setup ▸ Options.
public enum GlowAmount {
    public static let storageKey = "g2_glow_amount"
    public static let range: ClosedRange<Double> = 0 ... 1

    public static var stored: Double {
        min(range.upperBound, max(range.lowerBound, UserDefaults.standard.double(forKey: storageKey)))
    }
}

/// Komplet ustawień wyglądu gałek — jedna wartość do porównań kanwy i kluczy podglądów.
public struct KnobLook: Hashable, Sendable {
    public var style: KnobStyle
    public var rangeSegments: KnobRangeSegments
    public var rangeColor: KnobRangeColor
    /// Blask paska (`GlowAmount`, 0…1).
    public var glow: Double
    /// Kolor wskaźnika — tylko styl Light.
    public var pointerColor: KnobPointerColor
    /// Wycinek zakresu morfu — Light i Future (Dark zawsze pełny).
    public var morphRange: KnobMorphRange

    public init(style: KnobStyle, rangeSegments: KnobRangeSegments = .line,
                rangeColor: KnobRangeColor = .green, glow: Double = 0,
                pointerColor: KnobPointerColor = .white, morphRange: KnobMorphRange = .full)
    {
        self.style = style
        self.rangeSegments = rangeSegments
        self.rangeColor = rangeColor
        self.glow = glow
        self.pointerColor = pointerColor
        self.morphRange = morphRange
    }

    /// Zapisany wybór — dla widoków, które nie dostają go z góry (podglądy modułów).
    public static var stored: KnobLook {
        KnobLook(style: .stored, rangeSegments: .stored, rangeColor: .stored, glow: GlowAmount.stored,
                 pointerColor: .stored, morphRange: .stored)
    }

    /// Wskaźnik czarny: zawsze w Future, w Light na życzenie.
    public var blackPointer: Bool {
        style == .future || (style == .light && pointerColor == .black)
    }

    /// Tekst do klucza pamięci podręcznej podglądów.
    public var cacheTag: String {
        "\(style.rawValue)-\(rangeSegments.rawValue)-\(rangeColor.rawValue)-glow\(Int((glow * 100).rounded()))"
            + "-\(pointerColor.rawValue)-\(morphRange.rawValue)"
    }
}

/// Wygląd kanwy i biblioteki modułów (Settings ▸ Display; nasze, nie Clavii). Kolory
/// trzyma `CanvasTheme` w aplikacji.
public enum CanvasLook: String, CaseIterable, Sendable {
    /// Jasne panele w kolorach pierwszego edytora G2 (Kuba 2026-12-31).
    case oldSchool
    /// Jasne panele, jak dotąd.
    case classic
    /// Ciemne panele bez koloru modułu.
    case totalDark
    /// Ciemne panele lekko zabarwione kolorem modułu, z zakładką pod nazwą.
    case darkColor

    public static let storageKey = "g2_canvas_look"

    public var title: String {
        switch self {
        case .oldSchool: "Old School"
        case .classic: "Classic"
        case .totalDark: "Total Dark"
        case .darkColor: "Dark Color"
        }
    }

    /// Jedno zdanie pod obrazkiem w Settings ▸ Display.
    public var summary: String {
        switch self {
        case .oldSchool: "The colors of the first G2 editor."
        case .classic: "Light panels in the module's own color."
        case .totalDark: "Dark panels, all alike. Module colors do not show."
        case .darkColor: "Dark panels with a hint of the module's color."
        }
    }

    /// Jasne panele w kolorze modułu; ciemne wyglądy mają panel motywu i własne kolory.
    public var isLight: Bool {
        self == .oldSchool || self == .classic
    }

    /// Zapisany wybór — dla widoków, które nie dostają go z góry (podglądy modułów).
    public static var stored: CanvasLook {
        UserDefaults.standard.string(forKey: storageKey).flatMap(CanvasLook.init) ?? .classic
    }
}

/// Gniazda kabli w ciemnych wyglądach. Classic ma zawsze wypełnione.
public enum SocketLook: String, CaseIterable, Sendable {
    /// Wypełnione kolorem, z czarnym otworkiem.
    case filled
    /// Cienki obrys i kropka w kolorze gniazda.
    case outline

    public static let storageKey = "g2_canvas_sockets"

    public var title: String {
        switch self {
        case .filled: "Filled"
        case .outline: "Outline"
        }
    }

    public static var stored: SocketLook {
        UserDefaults.standard.string(forKey: storageKey).flatMap(SocketLook.init) ?? .filled
    }
}

/// Cieniowanie paneli modułów (nasze, nie Clavii): przyciski wypukłe, ekrany wgłębione.
/// Domyślnie włączone; wyłącznik w menu View.
public enum PanelShading {
    public static let storageKey = "g2_panel_shading"

    /// Zapisany wybór — dla widoków, które nie dostają go z góry (podglądy modułów).
    public static var stored: Bool {
        UserDefaults.standard.object(forKey: storageKey) as? Bool ?? true
    }
}

/// Co wisi pod kursorem, gdy moduł z biblioteki jedzie nad kanwą (nasze, nie Clavii):
/// obrazek modułu — domyślnie — albo ciemne pole z samą nazwą.
public enum DragGhostStyle: String, CaseIterable, Sendable {
    case picture
    case darkBox

    public static let storageKey = "g2_drag_ghost_style"

    public var title: String {
        switch self {
        case .picture: "Picture"
        case .darkBox: "Dark box"
        }
    }
}

/// Krycie i przyciemnienie przeciąganego modułu (`DragGhostStyle.picture`) — dwa
/// suwaki w Settings ▸ Display; ramka → `CanvasFrame.dragged`. Zakresy kończą się tam, gdzie moduł przestaje być czytelny.
public enum DragGhostLook {
    public static let opacityKey = "g2_drag_ghost_opacity"
    public static let opacityRange: ClosedRange<Double> = 0.2 ... 1
    public static let defaultOpacity = 1.0

    public static let darkenKey = "g2_drag_ghost_darken"
    public static let darkenRange: ClosedRange<Double> = 0 ... 0.7
    public static let defaultDarken = 0.0
}

/// A frame on the canvas with its own color, width, dashes and pulse (Settings ▸ Display ▸ Frames;
/// ours, not Clavia's). Widths are canvas points, so the frames grow with the zoom; only the dragged
/// module keeps screen points.
public enum CanvasFrame: String, CaseIterable, Sendable {
    /// The module clicked last.
    case clicked
    /// Modules selected together.
    case selected
    /// The knob being turned, with the mouse or on the G2.
    case knob
    /// The module dragged from the library.
    case dragged

    public var title: String {
        switch self {
        case .clicked: "Clicked"
        case .selected: "Selected"
        case .knob: "Knob"
        case .dragged: "Dragged"
        }
    }

    /// The dragged module keeps the keys it had before the other frames got settings.
    public var colorKey: String {
        self == .dragged ? "g2_drag_ghost_frame_color" : "g2_frame_\(rawValue)_color"
    }

    public var widthKey: String {
        self == .dragged ? "g2_drag_ghost_frame_width" : "g2_frame_\(rawValue)_width"
    }

    public var dashedKey: String { "g2_frame_\(rawValue)_dashed" }
    public var pulsesKey: String { "g2_frame_\(rawValue)_pulses" }

    /// `nil`: the color comes from the look of the canvas.
    public var defaultColor: CanvasPaint? {
        switch self {
        case .clicked: CanvasPaint(red: 0xFF, green: 0xFF, blue: 0xFF)
        case .selected: nil
        case .knob: CanvasPaint(red: 0xFF, green: 0x8C, blue: 0x00)
        case .dragged: CanvasPaint(red: 0xED, green: 0x21, blue: 0x1C)
        }
    }

    public var defaultWidth: Double {
        switch self {
        case .clicked: 1.5
        case .selected: 0.8
        case .knob, .dragged: 2
        }
    }

    public var isDashedByDefault: Bool { self == .selected }
    public var pulsesByDefault: Bool { self == .clicked }

    /// 0 = no frame. Selected modules and the turned knob must stay visible.
    public var widthRange: ClosedRange<Double> {
        switch self {
        case .clicked, .dragged: 0 ... 4
        case .selected: 0.4 ... 3
        case .knob: 0.5 ... 4
        }
    }

    public var widthStep: Double { self == .selected ? 0.2 : 0.5 }

    /// The stored color, or the default when nothing readable is stored.
    public func color(stored text: String) -> CanvasPaint? {
        switch text {
        // Until 2027-01-02 the dragged module had three named colors.
        case "white": CanvasPaint(red: 0xFF, green: 0xFF, blue: 0xFF)
        case "black": CanvasPaint(red: 0, green: 0, blue: 0)
        default: CanvasPaint(text) ?? defaultColor
        }
    }

    /// Dashes grow with the width, so that a thick frame does not turn into dots.
    public static func dash(width: Double) -> [Double] {
        [max(3, 2.5 * width), max(2, 2 * width)]
    }
}

/// Jasny albo ciemny wygląd edytora — Settings ▸ Display. `system` idzie za macOS.
public enum AppAppearance: String, CaseIterable, Sendable {
    case system
    case light
    case dark

    public static let storageKey = "g2_app_appearance"

    public var title: String {
        switch self {
        case .system: "System"
        case .light: "Light"
        case .dark: "Dark"
        }
    }
}

/// Tryb Norda po otwarciu pojedynczego patcha (`.pch2`, New Patch) — Setup ▸ Options.
/// Performance (`.prf2`, New Performance) zawsze przełącza Norda w tryb Performance.
public enum PatchOpenMode: String, CaseIterable, Sendable {
    /// Nord przechodzi w tryb Patch, patch idzie do slotu z focusem, B–D zostają (domyślne).
    case switchToPatch
    /// Tryb zostaje, pozostałe sloty grają dalej.
    case keepMode
    /// Jak oryginał (`CreateDownloadPerformanceFromPatch`): tryb Patch, plik do slotu A,
    /// sloty B–D wyczyszczone (decyzja użytkownika 2026-10-15).
    case likeOriginal

    public static let storageKey = "g2_patch_open_mode"

    public var title: String {
        switch self {
        // „slots B–D" sklejone (twarda spacja, łączniki wokół półpauzy) — w wąskiej
        // kolumnie okna Settings samo „D" spadało do nowej linii (2026-10-15).
        case .switchToPatch: "Switch the G2 to Patch mode, keep slots\u{00A0}B\u{2060}–\u{2060}D"
        case .keepMode: "Keep the G2's mode, other slots keep playing"
        case .likeOriginal: "Like the original editor: patch into slot A, clear slots\u{00A0}B\u{2060}–\u{2060}D"
        }
    }

    public static var stored: PatchOpenMode {
        UserDefaults.standard.string(forKey: storageKey).flatMap(PatchOpenMode.init) ?? .switchToPatch
    }

    /// Tryb, w który ma wejść Nord przed wysyłką dokumentu; `nil` = zostaje, jak jest.
    public static func targetMode(performanceDocument: Bool, choice: PatchOpenMode = stored) -> Bool? {
        if performanceDocument { return true }
        return choice == .keepMode ? nil : false
    }

    /// Tryb Norda, gdy przy podłączeniu jedzie do niego patch edytora (Send). Sam patch
    /// (dokument bez ustawień performance'u) idzie za tą samą opcją co otwarcie pliku —
    /// oryginał też przechodzi wtedy w tryb Patch. Dokument z Norda albo złożony z kilku
    /// źródeł nie mówi, w którym trybie ma grać, więc tryb zostaje.
    public static func targetModeAtConnect(performanceFile: Bool, performanceSettings: Bool,
                                           choice: PatchOpenMode = stored) -> Bool?
    {
        if performanceFile { return true }
        if performanceSettings { return nil }
        return targetMode(performanceDocument: false, choice: choice)
    }
}

/// Co zrobić, gdy Nord się podłącza albo włącza, a edytor ma własny patch, którego Nord nie ma
/// (`PatchState.meetDevice`) — Setup ▸ Options. Wirtualny G2 dostaje
/// zawartość edytora zawsze (#121), bo startuje pusty.
public enum ConnectContentMode: String, CaseIterable, Sendable {
    /// Patch z edytora jedzie do Norda — słychać to, co widać (domyślne, decyzja
    /// użytkownika 2026-10-15: bez pytania).
    case sendToDevice
    /// Edytor wczytuje to, co gra Nord; niezapisana praca i tak pyta o zapis.
    case loadFromDevice
    /// Okno z wyborem przy każdym takim podłączeniu.
    case ask

    public static let storageKey = "g2_connect_content_mode"

    public var title: String {
        switch self {
        case .sendToDevice: "Send the editor's patch to the G2"
        case .loadFromDevice: "Load the G2's patch into the editor"
        case .ask: "Ask every time"
        }
    }

    public static var stored: ConnectContentMode {
        UserDefaults.standard.string(forKey: storageKey).flatMap(ConnectContentMode.init) ?? .sendToDevice
    }
}

/// Co robi zwykłe kliknięcie w slot, który MILCZY (nasze ustawienie, nie Clavii) — Setup ▸ Options.
/// Slot, który już gra, zawsze dostaje tylko focus.
public enum SilentSlotClick: String, CaseIterable, Sendable {
    /// Dokłada slot do grających i daje mu klawiaturę — dotychczasowe grają dalej (domyślne).
    case addToPlaying
    /// Sama biała ramka: slot jest edytowany, ale dalej milczy.
    case focusOnly
    /// Jak oryginał: kliknięty slot staje się jedynym grającym.
    case playAlone

    public static let storageKey = "g2_silent_slot_click"

    public var title: String {
        switch self {
        case .addToPlaying: "Add it to the playing slots"
        case .focusOnly: "Edit it, keep it silent"
        case .playAlone: "Play it alone (original editor)"
        }
    }

    public static var stored: SilentSlotClick {
        UserDefaults.standard.string(forKey: storageKey).flatMap(SilentSlotClick.init) ?? .addToPlaying
    }

    /// Nowe sloty grające i klawiatura po kliknięciu milczącego `slot`; `nil` = bez zmian.
    /// Klawiatura zostaje tylko przy grających, a gdy nikt jej nie ma — dostaje ją pierwszy
    /// grający (tak pilnuje tego oryginał).
    public func selection(clicking slot: Int, playing: [Bool], keyboard: [Bool],
                          slotCount: Int) -> (enabled: [Bool], keyboard: [Bool])?
    {
        let enabled: [Bool]
        switch self {
        case .focusOnly:
            return nil
        case .playAlone:
            enabled = (0 ..< slotCount).map { $0 == slot }
        case .addToPlaying:
            enabled = (0 ..< slotCount).map { $0 == slot || (playing.indices.contains($0) && playing[$0]) }
        }
        var keys = (0 ..< slotCount).map { enabled[$0] && keyboard.indices.contains($0) && keyboard[$0] }
        if self == .addToPlaying { keys[slot] = true }
        if !keys.contains(true), let first = enabled.firstIndex(of: true) { keys[first] = true }
        return (enabled, keys)
    }
}

/// What a patch loaded into a slot does to the keyboard (Setup ▸ Options). The slot itself
/// always starts playing, and a whole performance keeps the slots it was saved with.
public enum LoadedPatchKeyboard: String, CaseIterable, Sendable {
    /// As the original editor: the keyboard stays where it is (default).
    case unchanged
    /// The loaded slot gets the keyboard, the others keep it.
    case add
    /// The loaded slot is the only one with the keyboard.
    case move

    public static let storageKey = "g2_loaded_patch_keyboard"

    public var title: String {
        switch self {
        case .unchanged: "Unchanged"
        case .add: "Add"
        case .move: "Move"
        }
    }

    public static var stored: LoadedPatchKeyboard {
        UserDefaults.standard.string(forKey: storageKey).flatMap(LoadedPatchKeyboard.init) ?? .unchanged
    }
}

/// „Knob control — here you select if you want the knob and slider parameters in the
/// Editor Patch window to respond to Circular, Horizontal or Vertical motions."
public enum KnobControl: String, CaseIterable, Sendable {
    case vertical
    case horizontal
    case circular

    public static let storageKey = "g2_knob_control"

    public var title: String {
        switch self {
        case .vertical: "Vertical"
        case .horizontal: "Horizontal"
        case .circular: "Circular"
        }
    }

    /// Wartość dla trybu „Circular": kąt kursora wokół środka tarczy, licząc jak
    /// wskaźnik gałki — 135° (godzina 7:30) to zero, dalej 270° do maksimum.
    /// Stąd opisany w instrukcji przeskok z maksimum na minimum przy 6 godzinie.
    ///
    /// `nil`, gdy kursor stoi na samym środku (kąt nie jest wtedy określony) albo
    /// w martwym wycinku pod tarczą — poza skalą wartości nie ma.
    public static func circularValue(at point: CGPoint, center: CGPoint,
                                     maxValue: Int) -> Int?
    {
        let dx = point.x - center.x
        let dy = point.y - center.y
        guard (dx * dx + dy * dy).squareRoot() > 0.5 else { return nil }
        // atan2 daje −180°…180° z zerem na godzinie 3; przesuwamy tak, żeby zero
        // wypadło tam, gdzie zaczyna się skala.
        var degrees = atan2(dy, dx) * 180 / .pi - 135
        while degrees < 0 {
            degrees += 360
        }
        guard degrees <= 270 else { return nil }
        return Int((degrees / 270 * CGFloat(maxValue)).rounded())
    }
}
