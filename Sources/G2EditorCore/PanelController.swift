// PanelController.swift
// Jeden system dla WSZYSTKICH paneli edytora — punkt 0.1 planu udoskonaleń.
//
// Powód, dla którego to jest osobna klasa, a nie `@State` w widoku: każdy kolejny panel
// (biblioteka modułów, przeglądarka patchy, obciążenie DSP, klawiatura…) kusi, żeby
// dorobić mu własny przełącznik i własne miejsce w oknie. Po trzech takich panelach nie
// da się już powiedzieć, który jest otwarty ani czemu dwa zasłaniają się nawzajem.
//
// Panel ma jedno z dwóch miejsc — i to miejsce wynika z tego, DO CZEGO służy:
//
//   • szuflada z lewej (`drawer`) — rzeczy, z których się WYBIERA i przeciąga na patch:
//     biblioteka modułów i przeglądarka patchy. Obie zajmują ten sam pas ekranu, więc
//     wysunięta jest **dokładnie jedna** — kto szuka patcha, nie szuka w tej chwili modułu.
//   • pływające okno (`window`) — rzeczy, których używa się PRZY patchu i które chce się
//     mieć pod ręką w wybranym miejscu ekranu (klawiatura, obciążenie DSP).
//     Okien może być otwartych ile się chce; nie zabierają miejsca canvasowi.
//
// Wariacje panelem NIE są: pasek 1–8 siedzi w górnej belce, tak jak w oryginale
// (`VariationBarView`) — bez niego nie da się odczytać gałek.
//
// Stan (co wysunięte, jakie okna, jaka szerokość) należy do APLIKACJI, nie do patcha —
// nie zapisuje się do `.pch2` ani do żadnego sidecara, tylko do `UserDefaults`.

import CoreGraphics
import Foundation
import G2Core
import Observation

@MainActor
@Observable
public final class PanelController {
    /// Panele edytora. Kolejność `allCases` jest kolejnością skrótów `⌘⌥1`…`⌘⌥9`.
    public enum Panel: String, CaseIterable, Identifiable, Sendable {
        case modules
        case banks
        case dsp
        case keyboard
        case parameterPages
        case mutator
        case parameterOverview
        case patchAdjuster
        case colors
        /// Spektrogram na żywo z emulatora — okno albo tło kanwy. Bez emulatora nie ma
        /// czego pokazać, więc przycisk w belce jest wtedy wyszarzony.
        case spectrogram
        /// Wykres X-Y (goniometr) dźwięku emulatora — lewy kanał w poziomie, prawy w pionie.
        /// Jak spektrogram: bez emulatora przycisk w belce jest wyszarzony.
        case xyPlot
        /// Drzewo ewolucji Mutatora w osobnym oknie — otwierane przyciskiem „Window" w panelu
        /// Mutation settings, nie z belki ani z menu (to okno pomocnicze Mutatora).
        case mutatorTree
        /// Sequence Editor — a second view of the steps of one Seq module. Opened from the
        /// module's context menu or Patch ▸ Sequence Editor; follows the clicked sequencer
        /// unless pinned → [[Docs/roadmap]] "Sequence Editor".
        case sequenceEditor
        /// All parameters that follow the morphs in this variation, with their ranges.
        case morphs
        /// The meters of all modules of a slot: the last half minute, clips, peaks per variation.
        case levels
        /// The hand in front of the camera turns morph knobs → [[Docs/ui/hand-control]].
        case handControl

        /// The window buttons of the top bar, in their order from the left. The user may hide any
        /// of them (`hiddenTopBarButtons`), so every panel here must also stand in a menu.
        public static let topBarButtons: [Panel] = [
            .parameterPages, .parameterOverview, .morphs, .levels, .patchAdjuster, .mutator,
            .dsp, .keyboard, .sequenceEditor, .colors, .spectrogram, .xyPlot, .handControl,
        ]

        /// Szerokość pasa szuflad. **Obie szuflady zajmują ten sam pas ekranu**, więc mają
        /// tę samą szerokość — a bierze się ona z biblioteki modułów z podglądami, bo tam
        /// wynika z rozmiaru samego podglądu modułu i nie da się jej wybrać dowolnie.
        public static let drawerWidth: CGFloat = 292

        public var id: String {
            rawValue
        }

        public var placement: Placement {
            switch self {
            case .modules, .banks: .drawer
            default: .window
            }
        }

        /// Nazwa w dymku i w menu View. **Po angielsku** — to interfejs użytkownika.
        ///
        /// „Patches", nie „Banks": panel pokazuje patche z pamięci Norda i z folderu na
        /// dysku, a użytkownik szuka w nim patcha, nie banku.
        public var title: String {
            switch self {
            case .modules: "Modules"
            case .banks: "Patches"
            case .dsp: "DSP Load"
            case .keyboard: "Virtual Keyboard"
            case .parameterPages: "Parameter Pages"
            case .mutator: "Patch Mutator"
            case .parameterOverview: "Parameter Overview"
            case .patchAdjuster: "Patch Adjuster"
            case .colors: "Colors"
            case .spectrogram: "Spectrum"
            case .xyPlot: "X-Y Plot"
            case .mutatorTree: "Evolution Tree"
            case .sequenceEditor: "Sequence Editor"
            case .morphs: "Morphs"
            case .levels: "Levels"
            case .handControl: "Hand Control"
            }
        }

        /// Symbol SF na przycisku w pasku narzędzi.
        public var symbol: String {
            switch self {
            case .modules: "sidebar.leading"
            case .banks: "square.stack.3d.up.fill"
            case .dsp: "bolt.fill"
            case .keyboard: "pianokeys"
            case .parameterPages: "dial.medium"
            case .mutator: "dice"
            case .parameterOverview: "square.grid.3x3"
            case .patchAdjuster: "slider.horizontal.3"
            // ⚠️ NIE `paintbucket` — tego symbolu NIE MA na macOS 15 (wchodzi dopiero
            // w 26), a `Image(systemName:)` na nieznaną nazwę rysuje NIC, bez słowa
            // ostrzeżenia. Kropla farby jest od macOS 11 i wygląda tak samo na obu
            // Makach → [[Docs/ui/top-bar]].
            case .colors: "drop.fill"
            // `waveform` jest od macOS 11 — sprawdzone na obu Makach. Fala pasma,
            // nie `waveform.path.ecg`: ten siedzi już na „shake cables".
            case .spectrogram: "waveform"
            // Celownik — osie X i Y przez środek, jak na samym wykresie. Od macOS 11.
            case .xyPlot: "scope"
            case .mutatorTree: "arrow.triangle.branch"
            // Vertical sliders, like the step faders — available since macOS 11.
            case .sequenceEditor: "slider.vertical.3"
            // One point leading to several, like a morph to its knobs — since macOS 11.
            case .morphs: "point.3.connected.trianglepath.dotted"
            // Bars of different heights, like the history of a meter — since macOS 11.
            case .levels: "chart.bar.fill"
            // Since macOS 11.
            case .handControl: "hand.raised.fill"
            }
        }

        /// Szerokość, z jaką panel otwiera się po raz pierwszy. Obie szuflady biorą
        /// wspólną `drawerWidth` — biblioteka modułów zwęża się sama, gdy przełączy się
        /// ją w tryb listy.
        var defaultWidth: CGFloat {
            switch self {
            case .modules, .banks: Self.drawerWidth
            case .dsp: 300
            case .keyboard: 740
            case .parameterPages: 530
            case .mutator: 496
            case .parameterOverview: 530
            case .patchAdjuster: 530
            case .colors: 217
            // Spectrum szersze: opcje leżą poziomo i przy 640 mieszczą się w dwóch rzędach.
            case .spectrogram: 640
            case .xyPlot: 300
            case .mutatorTree: 420
            case .sequenceEditor: 1360
            case .morphs: 720
            case .levels: 680
            case .handControl: 340
            }
        }

        /// Czy panel potrzebuje focusu klawiatury. Tylko Patch Mutator — ma własne
        /// skróty (`E`, `U`, `N`, `1`–`8`…). Reszta okien nie przejmuje focusu, dzięki
        /// czemu główne okno zostaje kluczowe i menu (New Patch, Open…) działa dalej.
        public var needsKeyboardFocus: Bool {
            self == .mutator
        }

        /// Panele o **stałym rozmiarze okna**: ich zawartość jest siatką o z góry
        /// znanych wymiarach (kratki mutatora, klawisze), więc zmniejszanie okna
        /// mogłoby ją tylko przyciąć. `nil` = okno zmienia rozmiar swobodnie.
        public var fixedWindowSize: CGSize? {
            switch self {
            case .parameterPages: CGSize(width: 530, height: 144)
            // +17 pt od 2026-11-04: fader wariacji pod kratkami wariacji.
            case .mutator: CGSize(width: 496, height: 509)
            // Belka 22 + klamra 12 + klawisze 64 + odstępy i marginesy → patrz `KeyboardPanel`.
            case .keyboard: CGSize(width: 740, height: 128)
            // +22 pt od 2026-12-01: rząd Auto Assign / Clear Selected — musi się zgadzać
            // z `ParameterOverviewMetrics.contentSize`, inaczej górny rząd chowa się pod paskiem tytułu.
            case .parameterOverview: CGSize(width: 530, height: 787)
            case .patchAdjuster: CGSize(width: 530, height: 84)
            // Siatka 6 × 4 próbek z paskiem pod spodem i marginesem 12 pt dookoła — patrz
            // `ColorsPanel`. Do 2026-09-27 okno było 232 × 190: pusty pas z prawej i u dołu.
            case .colors: CGSize(width: 217, height: 176)
            default: nil
            }
        }

        /// Wysokość okna panelu przy pierwszym otwarciu — dla paneli o stałym
        /// rozmiarze to po prostu ich wysokość.
        public var defaultWindowHeight: CGFloat {
            fixedWindowSize?.height ?? (squareWindowFooter.map { defaultWidth + $0 } ?? (minWindowSize.map { max(420, $0.height) } ?? 420))
        }

        /// Okno z kwadratem na górze, przy każdym powiększeniu — wykres X-Y ma dwie osie tej
        /// samej skali. Wysokość = szerokość + ten stały pas pod kwadratem (mierniki
        /// i opcje); `nil` = okno bez tej reguły. W odróżnieniu od `scalesProportionally`
        /// treść się NIE powiększa jak obrazek, tylko układa na nowo.
        public var squareWindowFooter: CGFloat? {
            guard self == .xyPlot else { return nil }
            return Self.xyPlotFooter(optionsShown: UserDefaults.standard.bool(forKey: Self.xyPlotOptionsKey))
        }

        /// Opcje X-Y (kropki/linie, pauza, Length, Fade, Colors) chowają się pod przyciskiem obok
        /// „Input" (od 2026-09-27; wcześniej zawsze widoczne, pas stały 140 pt).
        public static let xyPlotOptionsKey = "xyPlotOptionsShown"

        /// Pas X-Y: wiersz Input + trzy mierniki (74), z opcjami o 92 wyżej (od 2026-09-28
        /// cztery rzędy — doszedł suwak Colors). Z marginesem 12 u dołu, żeby znacznik
        /// skalowania w rogu nie wchodził na podpisy.
        public static func xyPlotFooter(optionsShown: Bool) -> CGFloat {
            optionsShown ? 166 : 74
        }

        /// Najmniejsze okno, w którym nic się nie przycina; `nil` = ogólne minimum
        /// (`minPanelWidth` × 200). DSP Load: pudełka ośmiu procesorów i tabela głosów z dwiema
        /// kolumnami pastylek — w oknie 200 pt nazwy patchy i przełącznik 4/8 DSP się
        /// ucinały (uwaga użytkownika 2026-10-30). Wysokość mieści całą sekcję Voices.
        public var minWindowSize: CGSize? {
            switch self {
            case .dsp: CGSize(width: 300, height: 330)
            // The Sequence Editor stands in three columns (sequencers, steps, Create); narrower than this the tools
            // over the steps and the chord hints would be cut (measured 2027-01-01: a value sequencer needs 1259).
            case .sequenceEditor: CGSize(width: 1280, height: 700)
            // The rows need this width; the height follows them (`PanelWindows.fitHeight`),
            // this is the lowest: no knob under any morph.
            case .morphs: CGSize(width: 600, height: 100)
            // The height follows the rows (`PanelWindows.fitHeight`); this is one of them.
            case .levels: CGSize(width: 560, height: 91)
            // The height follows the content (`PanelWindows.fitHeight`).
            case .handControl: CGSize(width: 320, height: 200)
            // Header + 3D view (190) + Position group + Motion/Layer row (2 × 24 + gaps) + Row group (bars 132)
            // + hint + margins.
            default: nil
            }
        }

        /// Okno, którego opcje zawijają się do kolejnych rzędów (Spectrum): najwęższa
        /// szerokość, przy której wszystko jeszcze wygląda porządnie. Wysokość nie ma stałego
        /// minimum — im węższe okno, tym więcej rzędów, więc `PanelWindows` dociąga ją do
        /// treści (uwaga użytkownika 2026-09-27: opcje i wykres były przycięte). `nil` = nie.
        public var wrappingMinWidth: CGFloat? {
            self == .spectrogram ? 420 : nil
        }

        /// Panele, które wolno powiększać — ale wyłącznie **proporcjonalnie** i nigdy
        /// poniżej `fixedWindowSize`, bo ich zawartość to siatka o stałych proporcjach.
        /// Klawiatura zostaje sztywna: jej klawisze mają rozmiar prawdziwych klawiszy.
        public var scalesProportionally: Bool {
            switch self {
            case .parameterPages, .mutator, .parameterOverview, .patchAdjuster: true
            default: false
            }
        }
    }

    /// One step sequencer in one slot and area — what the Sequence Editor shows.
    public struct SequenceEditorTarget: Equatable, Hashable, Sendable {
        public let slot: Int
        public let area: PatchArea
        public let moduleID: Int

        public init(slot: Int, area: PatchArea, moduleID: Int) {
            self.slot = slot
            self.area = area
            self.moduleID = moduleID
        }
    }

    /// Gdzie panel się pokazuje.
    public enum Placement: Sendable {
        /// Szuflada przy lewej krawędzi okna — wysunięta jest dokładnie jedna.
        case drawer
        /// Własne pływające okno, także na drugim monitorze.
        case window
    }

    public static let minPanelWidth: CGFloat = 200
    public nonisolated static let maxPanelWidth: CGFloat = 560

    /// Wysunięta szuflada; `nil` = żadna. **Wysunięta jest dokładnie jedna.**
    public private(set) var drawer: Panel? {
        didSet {
            guard drawer != oldValue else { return }
            defaults.set(drawer?.rawValue ?? "", forKey: Self.drawerKey)
        }
    }

    /// Szuflada zapamiętana jako wysunięta, ale jeszcze schowana: biblioteka modułów
    /// czeka przy starcie, aż podglądy będą gotowe, i dopiero wtedy się wysuwa (prośba
    /// użytkownika 2026-10-09). `drawer` i jego zapis zostają nietknięte — zamknięcie
    /// aplikacji w trakcie niczego nie gubi.
    public private(set) var drawerHeld = false

    /// Panele otwarte we własnych oknach. Zapamiętywane między uruchomieniami.
    public private(set) var windows: Set<Panel> = [] {
        didSet {
            guard windows != oldValue else { return }
            defaults.set(windows.map(\.rawValue).sorted(), forKey: Self.windowsKey)
        }
    }

    /// Window buttons the user took off the top bar (right-click on them, or View ▸ Top Bar Buttons).
    /// The hidden ones are saved, not the shown ones: a window added in a later version then
    /// appears in the bar by itself. Hiding a button closes nothing and disables nothing.
    public private(set) var hiddenTopBarButtons: Set<Panel> = [] {
        didSet {
            guard hiddenTopBarButtons != oldValue else { return }
            defaults.set(hiddenTopBarButtons.map(\.rawValue).sorted(), forKey: Self.hiddenButtonsKey)
        }
    }

    /// The buttons to draw, in order; empty when the user hid them all.
    public var visibleTopBarButtons: [Panel] {
        Panel.topBarButtons.filter { !hiddenTopBarButtons.contains($0) }
    }

    public func setTopBarButton(_ panel: Panel, shown: Bool) {
        if shown { hiddenTopBarButtons.remove(panel) } else { hiddenTopBarButtons.insert(panel) }
    }

    public func showAllTopBarButtons() {
        hiddenTopBarButtons = []
    }

    /// Wysunięty panel „Mutation settings" z prawej strony okna Patch Mutator.
    /// Zwinięty = okno dokładnie takie jak Standard. Zapamiętany między uruchomieniami.
    public var mutatorSettingsOpen: Bool {
        didSet {
            guard mutatorSettingsOpen != oldValue else { return }
            defaults.set(mutatorSettingsOpen, forKey: Self.mutatorSettingsKey)
        }
    }

    /// Ustawienia wysuwanego panelu (np. „Only audible"). Zapamiętane między uruchomieniami.
    public var mutatorPanelSettings: G2MutatorPanelSettings {
        didSet {
            guard mutatorPanelSettings != oldValue else { return }
            defaults.set(mutatorPanelSettings.onlyAudible, forKey: Self.onlyAudibleKey)
            defaults.set(mutatorPanelSettings.poolSize, forKey: Self.poolSizeKey)
            defaults.set(mutatorPanelSettings.poolOperations.map(\.rawValue).sorted(), forKey: Self.poolOperationsKey)
            let weights = G2MutatorGroup.allCases.map { ($0.rawValue, mutatorPanelSettings.groupWeights[$0]) }
            defaults.set(Dictionary(uniqueKeysWithValues: weights), forKey: Self.groupWeightsKey)
            let parts = G2MutatorTimbrePart.allCases.map { ($0.rawValue, mutatorPanelSettings.groupWeights[$0]) }
            defaults.set(Dictionary(uniqueKeysWithValues: parts), forKey: Self.timbrePartsKey)
            let anchors = mutatorPanelSettings.anchors
            defaults.set(anchors.knobAssigned, forKey: Self.anchorKnobsKey)
            defaults.set(anchors.rootPitch ?? -1, forKey: Self.anchorPitchKey)
            defaults.set(Self.storedLoudness(anchors.loudness), forKey: Self.anchorLoudnessKey)
            defaults.set(anchors.tempoGrid, forKey: Self.anchorTempoKey)
            defaults.set(anchors.clean, forKey: Self.anchorCleanKey)
            defaults.set(mutatorPanelSettings.axisTarget.rawValue, forKey: Self.axisTargetKey)
            defaults.set(mutatorPanelSettings.familySpacing.rawValue, forKey: Self.familySpacingKey)
            defaults.set(mutatorPanelSettings.smoothAxis.rawValue, forKey: Self.smoothAxisKey)
        }
    }

    /// Ustawienia panelu, które obowiązują teraz — zwinięty panel = Standard.
    public var effectiveMutatorSettings: G2MutatorPanelSettings {
        mutatorPanelSettings.effective(panelOpen: mutatorSettingsOpen)
    }

    /// Szerokość wysuwanego panelu mutatora w układzie bazowym okna (nieco ponad
    /// połowa okna Standard); przy powiększonym oknie skaluje się razem z nim.
    public static let mutatorSettingsWidth: CGFloat = 270

    /// Rozmiar bazowy okna panelu — `fixedWindowSize` poszerzony o wysunięty panel
    /// mutatora. `nil` = okno bez stałego rozmiaru.
    public func baseWindowSize(of panel: Panel) -> CGSize? {
        guard var size = panel.fixedWindowSize else { return nil }
        if panel == .mutator, mutatorSettingsOpen {
            size.width += Self.mutatorSettingsWidth
        }
        return size
    }

    private var widths: [Panel: CGFloat]
    private let defaults: UserDefaults

    private static let drawerKey = "g2_panel_drawer"
    private static let windowsKey = "g2_panel_windows"
    private static let hiddenButtonsKey = "g2_top_bar_hidden_buttons"
    private static let mutatorSettingsKey = "g2_mutator_settings_open"
    private static let onlyAudibleKey = "g2_mutator_only_audible"
    private static let poolSizeKey = "g2_mutator_pool_size"
    private static let poolOperationsKey = "g2_mutator_pool_operations"
    private static let groupWeightsKey = "g2_mutator_group_weights"
    private static let timbrePartsKey = "g2_mutator_timbre_parts"
    private static let anchorCleanKey = "g2_mutator_anchor_clean"
    private static let anchorKnobsKey = "g2_mutator_anchor_knobs"
    private static let anchorPitchKey = "g2_mutator_anchor_pitch"
    private static let anchorLoudnessKey = "g2_mutator_anchor_loudness"
    /// Zapisane 0 znaczy „Off" od pierwszej wersji panelu, więc okno 0 % ma własną liczbę.
    private static func storedLoudness(_ window: Double?) -> Double {
        window.map { $0 == 0 ? -1 : $0 } ?? 0
    }

    private static let anchorTempoKey = "g2_mutator_anchor_tempo"
    private static let axisTargetKey = "g2_mutator_axis_target"
    private static let familySpacingKey = "g2_mutator_family_spacing"
    private static let smoothAxisKey = "g2_mutator_smooth_axis"
    /// Klucz sprzed rozdzielenia paneli na szufladę i okna — czytany raz, przy pierwszym
    /// starcie nowego układu, żeby biblioteka modułów została tam, gdzie ją zostawiono.
    private static let legacySidebarKey = "g2_sidebar_shown"
    private static func widthKey(_ panel: Panel) -> String {
        "g2_panel_width_\(panel.rawValue)"
    }

    private static func storedWeights<Slider: RawRepresentable & Hashable>(
        _ defaults: UserDefaults, _ key: String, _ sliders: [Slider]
    ) -> [Slider: Double] where Slider.RawValue == String {
        let stored = defaults.dictionary(forKey: key) as? [String: Double] ?? [:]
        return Dictionary(uniqueKeysWithValues: sliders.compactMap { slider in
            stored[slider.rawValue].map { (slider, $0) }
        })
    }

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let raw = defaults.string(forKey: Self.drawerKey) {
            let stored = Panel(rawValue: raw)
            drawer = stored?.placement == .drawer ? stored : nil
        } else {
            let sidebarWasShown = (defaults.object(forKey: Self.legacySidebarKey) as? Bool) ?? true
            drawer = sidebarWasShown ? .modules : nil
        }
        windows = Set((defaults.stringArray(forKey: Self.windowsKey) ?? [])
            .compactMap(Panel.init(rawValue:))
            .filter { $0.placement == .window })
        hiddenTopBarButtons = Set((defaults.stringArray(forKey: Self.hiddenButtonsKey) ?? [])
            .compactMap(Panel.init(rawValue:))
            .filter(Panel.topBarButtons.contains))
        mutatorSettingsOpen = defaults.bool(forKey: Self.mutatorSettingsKey)
        let defaultPanel = G2MutatorPanelSettings()
        mutatorPanelSettings = G2MutatorPanelSettings(
            onlyAudible: defaults.object(forKey: Self.onlyAudibleKey) as? Bool ?? defaultPanel.onlyAudible,
            poolSize: (defaults.object(forKey: Self.poolSizeKey) as? Int)
                .flatMap { G2MutatorPanelSettings.poolSizes.contains($0) ? $0 : nil } ?? defaultPanel.poolSize,
            poolOperations: defaults.stringArray(forKey: Self.poolOperationsKey)
                .map { Set($0.compactMap(G2MutatorPanelSettings.PoolOperation.init(rawValue:))) }
                ?? defaultPanel.poolOperations,
            groupWeights: G2MutatorGroupWeights(
                Self.storedWeights(defaults, Self.groupWeightsKey, G2MutatorGroup.allCases),
                parts: Self.storedWeights(defaults, Self.timbrePartsKey, G2MutatorTimbrePart.allCases)
            ),
            anchors: G2MutatorAnchors(
                knobAssigned: defaults.object(forKey: Self.anchorKnobsKey) as? Bool
                    ?? defaultPanel.anchors.knobAssigned,
                rootPitch: (defaults.object(forKey: Self.anchorPitchKey) as? Int)
                    .map { G2MutatorAnchors.pitchWindows.contains($0) ? $0 : nil } ?? defaultPanel.anchors.rootPitch,
                loudness: (defaults.object(forKey: Self.anchorLoudnessKey) as? Double)
                    .map { stored in G2MutatorAnchors.loudnessWindows.first { Self.storedLoudness($0) == stored } }
                    ?? defaultPanel.anchors.loudness,
                tempoGrid: defaults.object(forKey: Self.anchorTempoKey) as? Bool ?? defaultPanel.anchors.tempoGrid,
                clean: defaults.object(forKey: Self.anchorCleanKey) as? Double ?? defaultPanel.anchors.clean
            ),
            axisTarget: defaults.string(forKey: Self.axisTargetKey).flatMap(G2MutationAxis.Target.init(rawValue:))
                ?? defaultPanel.axisTarget,
            familySpacing: defaults.string(forKey: Self.familySpacingKey).flatMap(G2FamilySpacing.init(rawValue:))
                ?? defaultPanel.familySpacing,
            smoothAxis: (defaults.object(forKey: Self.smoothAxisKey) as? Int).map(G2SmoothAxis.init(rawValue:))
                ?? defaultPanel.smoothAxis
        )
        var widths: [Panel: CGFloat] = [:]
        for panel in Panel.allCases {
            let stored = defaults.double(forKey: Self.widthKey(panel))
            widths[panel] = stored > 0 ? CGFloat(stored) : panel.defaultWidth
        }
        self.widths = widths
    }

    // MARK: - Sequence Editor target

    /// The sequencer the Sequence Editor shows. Not saved — after a restart the window
    /// waits for a click on a Seq module.
    public var sequenceTarget: SequenceEditorTarget?
    /// Counts the clicks that chose a sequencer on the canvas: of a chain, the window then shows the part clicked.
    public private(set) var sequenceClicks = 0
    /// Pinned: the window stays on `sequenceTarget` instead of following clicks.
    public var sequencePinned = false
    /// Set by the editor window: select this module on the canvas and show its area. The Sequence
    /// Editor uses it for the jack chips (click Clk → the clock that feeds it is selected).
    @ObservationIgnored public var onSelectModule: ((_ area: PatchArea, _ moduleID: Int) -> Void)?
    /// Opened from the top-bar button: the window starts on its All tab (set by the button, read once).
    public var sequenceOpensOnAll = false

    /// Context menu / Patch menu: show this sequencer and open the window.
    public func showSequenceEditor(_ target: SequenceEditorTarget) {
        sequenceTarget = target
        sequenceClicks += 1
        sequencePinned = false
        sequenceOpensOnAll = false
        windows.insert(.sequenceEditor)
    }

    /// A module was clicked on the canvas — the open, unpinned window follows it.
    public func sequencerClicked(_ target: SequenceEditorTarget) {
        guard windows.contains(.sequenceEditor), !sequencePinned else { return }
        sequenceTarget = target
        sequenceClicks += 1
    }

    // MARK: - Otwieranie i zamykanie

    /// Klik w przycisk paska albo skrót. Szuflada się wysuwa (chowając poprzednią),
    /// okno się otwiera; ten sam ruch drugi raz zamyka.
    public func toggle(_ panel: Panel) {
        switch panel.placement {
        case .drawer:
            // Klik w czekającą szufladę wysuwa ją od razu, zamiast zamykać.
            if drawerHeld {
                drawerHeld = false
                if drawer == panel { return }
            }
            drawer = (drawer == panel) ? nil : panel
        case .window:
            if windows.contains(panel) { windows.remove(panel) } else { windows.insert(panel) }
        }
    }

    /// `Esc` i „zamknij" w nagłówku szuflady. Okien nie dotyczy — te zamyka się
    /// własnym przyciskiem okna.
    public func close() {
        drawerHeld = false
        drawer = nil
    }

    /// Chowa wysuniętą szufladę do `releaseDrawer` — patrz `drawerHeld`.
    public func holdDrawer() {
        drawerHeld = drawer != nil
    }

    public func releaseDrawer() {
        drawerHeld = false
    }

    /// Czy panel jest teraz widoczny — wysunięty jako szuflada albo otwarty w oknie.
    public func isOpen(_ panel: Panel) -> Bool {
        switch panel.placement {
        case .drawer: !drawerHeld && drawer == panel
        case .window: windows.contains(panel)
        }
    }

    /// Zamknięcie okna panelu jego własnym przyciskiem.
    public func closeWindow(_ panel: Panel) {
        windows.remove(panel)
    }

    // MARK: - Szerokość

    /// Szerokość zapamiętana dla tego panelu — każdy ma własną, bo lista patchy
    /// potrzebuje innej niż klawiatura.
    public func width(of panel: Panel) -> CGFloat {
        widths[panel] ?? panel.defaultWidth
    }

    public func setWidth(_ width: CGFloat, for panel: Panel) {
        let clamped = min(max(width, Self.minPanelWidth), Self.maxPanelWidth)
        guard widths[panel] != clamped else { return }
        widths[panel] = clamped
        defaults.set(Double(clamped), forKey: Self.widthKey(panel))
    }
}
