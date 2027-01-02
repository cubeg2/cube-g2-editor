import AppKit
import G2Core
import G2EditorCore
import SwiftUI

/// Okno główne: pokazuje tę sesję, którą wybrano w menu Norda (`NordSessions.main`).
struct RootView: View {
    private let sessions = NordSessions.shared

    var body: some View {
        SessionView(session: sessions.main)
            // Inna sesja = inny patch i inne połączenie, więc widok buduje się od nowa,
            // zamiast przenosić zaznaczenia i zaczęte gesty na cudzy patch.
            .id(sessions.main.id)
            // Systemowy pas zakładek okien zdejmujemy z samego okna — sama flaga klasy
            // `NSWindow` nie wystarczyła. Ten sam widok rejestruje okno główne.
            .background(EditorWindowSetup().frame(width: 0, height: 0))
            .background {
                ForEach(sessions.all) { SessionLifeline(session: $0) }
            }
            .onChange(of: sessions.panels.windows) { _, _ in sessions.syncPanels() }
            .onAppear { sessions.syncPanels() }
            .task { sessions.start() }
    }
}

/// Cały edytor dla jednego Norda — treść okna głównego i okien kolejnych Nordów.
struct SessionView: View {
    @Bindable var session: NordSession
    /// Układ slotów — okna slotów (`SlotWindows`) trzeba otwierać i zamykać stąd,
    /// bo tylko tu jest komplet stanu, który dostają.
    @AppStorage(SlotLayout.storageKey) private var slotLayoutRaw = SlotLayout.single.rawValue

    private let sessions = NordSessions.shared

    private var state: PatchState {
        session.state
    }

    private var device: DeviceConnection {
        session.device
    }

    private var slotLayout: SlotLayout {
        SlotLayout.stored(slotLayoutRaw)
    }

    init(session: NordSession) {
        self.session = session
    }

    var body: some View {
        ContentView(
            state: state,
            viewState: session.viewState,
            zoomPanController: session.zoomPanController,
            selections: session.selections,
            device: device,
            panels: sessions.panels,
            library: sessions.library,
            typing: sessions.typing,
            fileOpenRequest: $session.showFileImporter
        )
        // `.pch2`/`.prf2` z Findera upuszczony gdziekolwiek w oknie otwiera się jak z File ▸ Open
        // (kanwa ma własny cel w `DropTargetNSView`, który robi to samo).
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            guard let provider = providers.first else { return false }
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url, FinderOpen.patchFile(in: [url]) != nil else { return }
                DispatchQueue.main.async {
                    // Plik można upuścić na okno, które nie jest na wierzchu.
                    sessions.show(session)
                    FinderOpen.shared.open(url)
                }
            }
            return true
        }
        .fileImporter(
            isPresented: $session.showFileImporter,
            allowedContentTypes: [.data],
            allowsMultipleSelection: false
        ) { result in
            // Cel zdejmujemy zawsze — także po anulowaniu okna, żeby kolejne zwykłe Open
            // nie poleciało do slotu wybranego przed chwilą.
            let targetSlot = session.openIntoSlot
            session.openIntoSlot = nil
            guard case let .success(urls) = result, let url = urls.first else { return }
            let guardian = UnsavedChangesGuard.shared
            guard targetSlot.map({ guardian.confirmDiscard(slot: $0, in: state) })
                ?? guardian.confirmDiscard(opening: url, in: state) else { return }
            if let targetSlot {
                // „Open To ▸ Slot X": zmienia się jeden slot, więc tylko on jedzie do Norda —
                // trzy pozostałe grają dalej, tak jak przy New Patch.
                state.load(url: url, intoSlot: targetSlot)
                guard state.errorMessage == nil else { return }
                Task { await device.send(state, onlyFocusedSlot: true) }
                return
            }
            let ext = url.pathExtension.lowercased()
            guard ext == "pch2" || ext == "prf2" else {
                state.errorMessage = "Please open a .pch2 or .prf2 file.\nSelected: \(url.lastPathComponent)"
                return
            }
            let onlySlot = state.load(url: url)
            // Otwarty plik ma wylądować także w Nordzie — jego slot jest buforem roboczym
            // edytora, tak jak w oryginale Clavii. Bez podłączonego G2 `send` cicho odmawia.
            guard state.errorMessage == nil else { return }
            Task { await device.send(state, onlyFocusedSlot: onlySlot, followDocument: true) }
        }
        .alert("Parse Error", isPresented: .init(
            get: { state.errorMessage != nil },
            set: { if !$0 { state.errorMessage = nil } }
        )) {
            Button("OK") { state.errorMessage = nil }
        } message: {
            Text(state.errorMessage ?? "")
        }
        // Bardzo duży patch: pytamy przed wysyłką, bo Nord może przestać odpowiadać (obserwacja
        // z cudzego edytora, nie fakt z oryginału) → DeviceConnection.largeUploadThreshold.
        .alert(device.largeUploadPrompt?.title ?? "Large Patch", isPresented: .init(
            get: { device.largeUploadPrompt != nil },
            set: { _ in }
        ), presenting: device.largeUploadPrompt) { _ in
            Button("Send Anyway", role: .destructive) { device.answerLargeUpload(send: true) }
            Button("Don't Send", role: .cancel) { device.answerLargeUpload(send: false) }
        } message: { prompt in
            Text(prompt.message)
        }
        // Wystaw state + binding do menu commands (MainMenu.swift).
        .focusedSceneValue(\.patchState, state)
        .focusedSceneValue(\.canvasViewState, session.viewState)
        .focusedSceneValue(\.canvasSelections, session.selections)
        .focusedSceneValue(\.fileOpenRequest, $session.showFileImporter)
        .focusedSceneValue(\.openIntoSlotRequest, $session.openIntoSlot)
        .focusedSceneValue(\.deviceConnection, device)
        .focusedSceneValue(\.panelController, sessions.panels)
        // Okna slotów żyją poza drzewem SwiftUI, tak jak pływające panele — otwiera
        // i zamyka je jedno miejsce, przy każdej zmianie tego, od czego zależą.
        .onChange(of: slotLayoutRaw) { _, _ in syncSlotWindows() }
        // `slotCount`, nie `slots.count`: odczyt `slots` w tym `body` budziłby cały
        // widok przy każdym ruchu gałki (patrz `PatchBoundViews.swift`).
        .onChange(of: state.slotCount) { _, _ in syncSlotWindows() }
        .onChange(of: state.isLoaded) { _, _ in syncSlotWindows() }
        .onAppear { syncSlotWindows() }
    }

    private func syncSlotWindows() {
        session.slotWindows.sync(layout: state.isLoaded ? slotLayout : .single,
                                 context: session.panelContext(in: sessions),
                                 openIntoSlot: $session.openIntoSlot)
    }
}

/// Granica Voice / FX przy podzielonym oknie. Kursor „góra-dół" trzyma własny licznik
/// `push`/`pop`, żeby nieparzysta liczba zdjęć nie przywróciła kursora innej kontrolce —
/// SwiftUI potrafi zgłosić wyjście spod myszy bez wejścia (np. gdy widok znika).
struct CanvasSplitHandle: View {
    /// Height of the visible bar; this much room it takes between the canvases.
    static let barHeight: CGFloat = 8
    /// The mouse catches the bar this far above and below it too, over the edges of both canvases.
    private static let grabMargin: CGFloat = 5

    /// Where the top edge of the bar is now.
    let position: CGFloat
    /// The new place of the top edge, not limited to the window.
    let onMove: (CGFloat) -> Void

    @State private var pushedCursor = false
    @State private var isHovered = false
    /// `position` at the start of the drag; `nil` when nobody drags.
    @State private var dragStart: CGFloat?

    var body: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.35))
            .frame(maxWidth: .infinity)
            .frame(height: Self.barHeight)
            .overlay(
                Capsule()
                    .fill(Color.primary.opacity(0.55))
                    .frame(width: 40, height: 2)
            )
            .padding(.vertical, Self.grabMargin)
            .contentShape(Rectangle())
            .onHover { inside in
                isHovered = inside
                updateCursor()
            }
            .gesture(
                // Measured in the window: the bar moves with the drag, so in its own space
                // every step changed the measure of the next one and the line jumped.
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { value in
                        let start = dragStart ?? position
                        dragStart = start
                        updateCursor()
                        onMove(start + value.translation.height)
                    }
                    .onEnded { _ in
                        dragStart = nil
                        updateCursor()
                    }
            )
            .help("Drag to change how much room the Voice and FX areas get")
            .padding(.vertical, -Self.grabMargin)
    }

    /// The cursor stays "up-down" for the whole drag, also when the mouse runs ahead of the bar.
    private func updateCursor() {
        let wanted = isHovered || dragStart != nil
        guard wanted != pushedCursor else { return }
        if wanted { NSCursor.resizeUpDown.push() } else { NSCursor.pop() }
        pushedCursor = wanted
    }
}

// MARK: - Main editor view

struct ContentView: View {
    @Bindable var state: PatchState
    /// Zoom, obszar i widoczność kabli — współdzielone z menu (patrz CanvasViewState).
    @Bindable var viewState: CanvasViewState
    let zoomPanController: CanvasZoomPanController
    /// Druga kanwa (FX pod Voice) ma własny kontroler zoomu — jeden obsługuje jeden
    /// `NSView`, a przy podziale okna są dwa. Zoom pozostaje wspólny: obie połowy
    /// zapisują go do tego samego `viewState.zoom`.
    @State private var fxZoomPanController = CanvasZoomPanController()
    /// Zaznaczenie każdej z kanw — dzielone z menu Edit.
    let selections: CanvasSelectionHub
    let device: DeviceConnection
    @Bindable var panels: PanelController
    let library: DiskBankLibrary
    /// Klawiatura muzyczna pod Caps Lockiem — okno Virtual Keyboard dostaje ją z `PanelContext`.
    let typing: MusicalTyping
    /// Żądanie otwarcia pliku (File → Open) — panele w osobnych oknach muszą podać je
    /// menu głównemu, patrz `PanelBody`.
    let fileOpenRequest: Binding<Bool>

    /// Ghost drag preview — pozycja kursora w ContentView coords, typeID przeciąganego modułu.
    @State private var dragGhost: (typeID: Int, pos: CGPoint)?
    @AppStorage("standardZoom") private var standardZoom: Double = 2.0
    @AppStorage(RecentModules.storageKey) private var recentlyUsedRaw: String = ""
    /// Tryb sidebaru — potrzebny do obliczenia poprawnej granicy X dla ghosta.
    @AppStorage("g2_sidebar_view_mode") private var sidebarViewModeRaw: String = "visual"
    /// Pasek z obciążeniem pod modułem chwyconym z palety — przełącznik w menu View.
    @AppStorage("g2_show_drag_load") private var showDragLoad: Bool = true
    /// Dolna część paska narzędzi — „Extended Toolbar {Ctrl-T}" z instrukcji.
    @AppStorage("g2_extended_toolbar") private var extendedToolbar: Bool = true
    /// Układ slotów — View ▸ Slot Layout (`SlotLayout`).
    @AppStorage(SlotLayout.storageKey) private var slotLayoutRaw = SlotLayout.single.rawValue
    /// Slot, do którego to okno jest przypięte na stałe (okno slotu w układzie
    /// `.windows`). `nil` = okno główne: w układzie jednego pasa i czterech rzędów
    /// pokazuje slot z focusem, w układzie okien — slot A.
    var pinnedSlot: Int?
    /// Okno „Setup ▸ Options" — wygląd kabli i sposób kręcenia gałkami (str. 125).
    @AppStorage(CableStyle.storageKey) private var cableStyleRaw = CableStyle.curved3D.rawValue
    /// Spektrogram emulatora w tle kanwy — przełącznik siedzi w oknie „Spectrum".
    @AppStorage(SpectrogramSettings.inCanvasKey) private var spectrogramInCanvas = false
    @AppStorage(LiveAudioSource.kindKey) private var audioSourceKind = LiveAudioSource.virtualKind
    @AppStorage(KnobControl.storageKey) private var knobControlRaw = KnobControl.vertical.rawValue
    @AppStorage(KnobStyle.storageKey) private var knobStyleRaw = KnobStyle.light.rawValue
    @AppStorage(KnobRangeSegments.storageKey) private var knobRangeSegmentsRaw = KnobRangeSegments.line.rawValue
    @AppStorage(KnobRangeColor.storageKey) private var knobRangeColorRaw = KnobRangeColor.green.rawValue
    @AppStorage(GlowAmount.storageKey) private var glowAmount = 0.0
    @AppStorage(KnobPointerColor.storageKey) private var knobPointerColorRaw = KnobPointerColor.white.rawValue
    @AppStorage(KnobMorphRange.storageKey) private var knobMorphRangeRaw = KnobMorphRange.full.rawValue
    @AppStorage(PanelShading.storageKey) private var panelShading = true
    @StoredCanvasTheme private var canvasTheme
    @StoredCableTone private var cableTone
    @AppStorage(CableTone.transparentKey) private var cablesTransparent = false
    @State private var showOptions = false
    /// Czy to okno jest kluczowe albo główne. Przy slotach w oknach jest kilka
    /// `ContentView` naraz, a arkusz (Patch Settings, Notes…) ma wyjechać z JEDNEGO —
    /// tego, w którym użytkownik pracuje. Pytamy o to tylko w chwili otwarcia arkusza:
    /// pod wysuniętym arkuszem okno wprawdzie zostaje główne, ale SwiftUI zgłasza je
    /// jako `.inactive` — patrz `presentedSheets`.
    @Environment(\.controlActiveState) private var controlActiveState
    /// Arkusze, które wyjechały z TEGO okna. Decyzja „czy to moje okno" zapada raz,
    /// przy otwarciu. Do 2026-09-16 `sheetBinding` sprawdzał `controlActiveState` przy
    /// każdym przerysowaniu — a pod arkuszem jest `.inactive`, więc każde odświeżenie
    /// (mierniki z grającego G2 przychodzą kilka razy na sekundę) zamykało arkusz, okno
    /// wracało do `.key`, arkusz otwierał się od nowa — i tak w kółko (#99).
    @State private var presentedSheets: Set<SharedSheet> = []

    private var selectedArea: PatchArea {
        viewState.selectedArea
    }

    private var slotLayout: SlotLayout {
        SlotLayout.stored(slotLayoutRaw)
    }

    /// Slot, którego patch jest na kanwie tego okna. Okno przypięte pokazuje swój slot
    /// niezależnie od focusu; okno główne idzie za focusem, chyba że sloty siedzą
    /// w oknach — wtedy jest oknem slotu A.
    private var slot: Int {
        if let pinnedSlot { return pinnedSlot }
        return slotLayout == .windows ? 0 : state.selectedSlot
    }

    private var currentZoom: CGFloat {
        viewState.clampedZoom
    }

    var body: some View {
        // Pasek narzędzi idzie przez CAŁĄ szerokość okna, a biblioteka modułów siedzi
        // pod nim — inaczej wysunięcie biblioteki zabierało pasek z lewej strony
        // i ściskało go razem z zegarem i slotami.
        VStack(spacing: 0) {
            toolbar
            Divider()
            // Pas slotu: sloty, nazwa, wariacje, Vol, On/Off, Voices i morfy — wszystko
            // o JEDNYM patchu, w jednym rzędzie i w kolejności oryginału. Do 2026-09-10
            // było to rozbite na trzy rzędy i przemieszane z ustawieniami aplikacji.
            // Chowa go „Extended Toolbar {Ctrl-T}" (instrukcja, str. 130), u nas ⌘T
            // z menu View — wariacje mają wtedy nadal skróty 1–8.
            if extendedToolbar {
                slotBars
                Divider()
            }

            HStack(spacing: 0) {
                // Szuflada z lewej: biblioteka modułów ALBO przeglądarka patchy — jedna
                // naraz, bo obie zajmują ten sam pas ekranu i służą do tego samego
                // ruchu: wybrać coś i przenieść na patch.
                if panels.isOpen(.modules) {
                    ModuleSidebarView(
                        onAdd: { typeID in
                            if ModuleRefusalAlert.shown(for: [typeID], area: selectedArea, state: state) { return }
                            state.addModule(typeID: typeID, area: selectedArea)
                            trackRecentlyUsed(typeID)
                        },
                        onGhostMove: { typeID, pt in dragGhost = (typeID, pt) },
                        onGhostEnd: { dragGhost = nil },
                        // Wyłączony przełącznik = brak domknięcia, więc podgląd w palecie
                        // nawet nie pyta o liczby.
                        patchLoadPreview: showDragLoad ? { patchLoadAfterAdding(typeID: $0) } : nil
                    )
                    .environment(\.canvasZoom, currentZoom)
                    .transition(.move(edge: .leading).combined(with: .opacity))
                    // zIndex(1): overlay hover popup sidebaru renderuje się PONAD canvasem
                    // (w HStack bez zIndex canvas byłby na wierzchu i zasłaniał popup)
                    .zIndex(1)
                    Divider()
                }

                if panels.isOpen(.banks) {
                    DrawerPanel(panels: panels, panel: .banks, context: panelContext)
                        .transition(.move(edge: .leading).combined(with: .opacity))
                        .zIndex(1)
                }

                canvasArea
                    .overlay { TransferProgressStrip(device: device) }
                    .overlay(alignment: .top) { UploadFailureBar(device: device) }
                    .overlay(alignment: .topTrailing) {
                        PatchFindBar(state: state, viewState: viewState, selections: selections, slot: slot)
                    }
            }
        }
        // Skróty jednoklawiszowe z instrukcji (1–8, A–D, V, F, R, F5–F8) — patrz
        // `EditorKeyboardShortcuts`. Warstwa jest przezroczysta i nie łapie myszy.
        .background(EditorKeyboardShortcuts(state: state, viewState: viewState, device: device,
                                            selections: selections))
        .background(CanvasShortcutButtons(state: state, viewState: viewState, selections: selections))
        // Esc zamyka wysuniętą szufladę i oddaje fokus canvasowi.
        .onExitCommand { withAnimation(.easeInOut(duration: 0.18)) { panels.close() } }
        // Biblioteka z obrazkami czeka przy starcie schowana, aż podglądy będą gotowe,
        // i wtedy się wysuwa — puste kolorowe kategorie wyglądały źle (2026-10-09).
        .onAppear {
            guard pinnedSlot == nil, panels.drawer == .modules, sidebarViewModeRaw == "visual",
                  !ModulePreviewCache.shared.allReady else { return }
            panels.holdDrawer()
        }
        .onChange(of: ModulePreviewCache.shared.allReady) { _, ready in
            guard ready, panels.drawerHeld else { return }
            withAnimation(.easeInOut(duration: 0.25)) { panels.releaseDrawer() }
        }
        // A selection is a set of module numbers: carried over to another slot it marked modules nobody clicked,
        // and Delete removed them (#265).
        .onChange(of: slot) { selections.clear() }
        .overlay(alignment: .topLeading) { dragGhostOverlay }
        .focusedSceneValue(\.optionsRequest, $showOptions)
        // Okno slotu jest oknem AppKit poza sceną — tam menu Options… dostaje żądanie
        // tą samą drogą co panele w oknach (`PanelBody`).
        .focusedValue(\.optionsRequest, $showOptions)
        // Options (⌘,), Patch, Performance i Synth Settings to od 2026-10-15 jedno okno
        // z zakładkami (`SettingsWindow`), nie arkusze. Flagi zostają drogą z menu do okna.
        .onChange(of: showOptions) { _, on in openSettings(nil, on) { showOptions = false } }
        .onChange(of: state.showPatchSettings) { _, on in
            openSettings(.patch, on) { state.showPatchSettings = false }
        }
        .onChange(of: state.showPerformanceSettings) { _, on in
            openSettings(.performance, on) { state.showPerformanceSettings = false }
        }
        .onChange(of: state.showSynthSettings) { _, on in
            openSettings(.synth, on) { state.showSynthSettings = false }
        }
        .sheet(isPresented: sheetBinding(.patchNotes, $state.showPatchNotes)) {
            PatchNotesSheet(state: state)
        }
        .onChange(of: state.showPatchNotes) { _, on in claimSheet(.patchNotes, on) }
        // Kreator gałek ma własne okno nad panelami — patrz `KnobAutoAssignWizardWindow`.
        .onChange(of: state.showKnobAutoAssignWizard) { _, on in
            guard pinnedSlot == nil else { return }
            if on { KnobAutoAssignWizardWindow.show(state: state) } else { KnobAutoAssignWizardWindow.close() }
        }
        .sheet(isPresented: sheetBinding(.bankUpload, $state.showBankUpload)) {
            BankUploadSheet(isPresented: $state.showBankUpload, device: device)
        }
        .onChange(of: state.showBankUpload) { _, on in claimSheet(.bankUpload, on) }
        .sheet(isPresented: sheetBinding(.bankDownload, $state.showBankDownload)) {
            BankDownloadSheet(isPresented: $state.showBankDownload, device: device)
        }
        .onChange(of: state.showBankDownload) { _, on in claimSheet(.bankDownload, on) }
        .sheet(isPresented: sheetBinding(.saveInSynth, $state.showSaveInSynth)) {
            SaveInSynthSheet(isPresented: $state.showSaveInSynth, state: state, device: device)
        }
        .onChange(of: state.showSaveInSynth) { _, on in claimSheet(.saveInSynth, on) }
        // Tytuł i podtytuł liczy osobny widok — podtytuł czyta patch (liczby modułów).
        .background(DocumentTitles(state: state, slot: slot, layout: slotLayout))
        .frame(minWidth: 900, minHeight: 600)
        .onAppear {
            viewState.zoomRequester = zoomPanController
        }
        // Zoom z menu i skrótów kotwiczy się na kanwie okna kluczowego — przy kilku
        // oknach slotów każde ma własny kontroler, a `zoomRequester` jest jeden.
        .onChange(of: controlActiveState) { _, active in
            if active == .key { viewState.zoomRequester = zoomPanController }
        }
        // ⌘Z i ⇧⌘Z niesie teraz menu Edit (patrz `MainMenu.swift`). Zostaje samo ⌘Y,
        // którego menu macOS nie zna, a które ma na klawiaturze oryginalny edytor.
        .background { RedoShortcut(state: state, device: device) }
    }

    /// Arkusze wspólne dla wszystkich okien slotów — ich flagi mieszkają w `PatchState`,
    /// bo otwiera je menu, a to nie wie, które okno ma je pokazać.
    private enum SharedSheet: Hashable {
        case patchNotes, bankUpload, bankDownload, saveInSynth
    }

    /// Flaga z menu otwiera okno Settings na zakładce i od razu gaśnie — przy oknach
    /// slotów obserwuje ją kilka widoków, ale okno jest jedno.
    private func openSettings(_ tab: SettingsTab?, _ on: Bool, reset: () -> Void) {
        guard on else { return }
        SettingsWindow.show(tab, state: state, device: device)
        reset()
    }

    /// Arkusz wyjeżdża tylko z okna, w którym użytkownik pracuje — patrz `presentedSheets`.
    /// Zamknięcie z klawiatury (Esc) zdejmuje też flagę w `PatchState`; przycisk Done
    /// zdejmuje ją sam, a `claimSheet` sprząta wtedy nasz zbiór.
    private func sheetBinding(_ sheet: SharedSheet, _ flag: Binding<Bool>) -> Binding<Bool> {
        Binding(
            get: { presentedSheets.contains(sheet) },
            set: { if !$0 { presentedSheets.remove(sheet)
                flag.wrappedValue = false
            } }
        )
    }

    /// Flaga w `PatchState` zmieniła się: okno, w którym użytkownik pracuje, bierze
    /// arkusz na siebie; zdjęta flaga zamyka go wszędzie.
    private func claimSheet(_ sheet: SharedSheet, _ on: Bool) {
        if on {
            // Gdy arkusz zamawia pływający panel (przycisk w panelu, nie w oknie edytora),
            // żadne okno edytora nie jest aktywne — wtedy bierze go okno główne. Bez tego
            // przycisk w panelu nic nie robił (zgłoszenie użytkownika 2026-12-01).
            // Tak samo, gdy na wierzchu jest inny program: zamykanie edytora z Docka
            // i „Save in G2…” w pytaniu o zapis.
            let noEditorWindow = NSApp.keyWindow is FloatingPanel || !NSApp.isActive
            if controlActiveState != .inactive || (pinnedSlot == nil && noEditorWindow) {
                presentedSheets.insert(sheet)
            }
        } else {
            presentedSheets.remove(sheet)
        }
    }

    // MARK: - Pasy slotów

    /// Pasy slotów wg układu (View ▸ Slot Layout): jeden dla slotu tego okna albo
    /// cztery rzędy, po jednym na slot. Zwykły patch ma jeden slot, więc cztery rzędy
    /// sprowadzają się do jednego. Ten sam komponent w każdym układzie — różni się
    /// tylko liczba pasów i miejsce litery slotu → [[Docs/ui/slot-layout]].
    @ViewBuilder
    private var slotBars: some View {
        switch slotLayout {
        case .single, .windows:
            SlotBarView(state: state, device: device, slot: slot, layout: slotLayout)
        case .fourRows:
            SlotBarRows(state: state, device: device)
        }
    }

    // MARK: - Kanwa: jeden obszar albo oba jeden pod drugim

    /// Wciśnięte oba przyciski Area → okno dzieli się wzdłuż: Voice u góry, FX pod
    /// spodem, a granicę między nimi da się przeciągnąć myszą.
    @ViewBuilder
    private var canvasArea: some View {
        let areas = viewState.orderedVisibleAreas
        if areas.count > 1 {
            GeometryReader { geo in
                // Uchwyt zabiera wysokość swojej belki, reszta idzie do obu kanw wg `splitFraction`.
                let usable = max(geo.size.height - CanvasSplitHandle.barHeight, 0)
                let top = (usable * viewState.splitFraction).rounded()
                VStack(spacing: 0) {
                    canvasPane(.voice, controller: zoomPanController)
                        .frame(height: top)
                    CanvasSplitHandle(position: top) { newTop in
                        guard usable > 0 else { return }
                        viewState.setSplitFraction(newTop / usable)
                    }
                    // Above both canvases, because its grab area reaches over their edges.
                    .zIndex(1)
                    canvasPane(.fx, controller: fxZoomPanController)
                        .frame(height: max(usable - top, 0))
                }
            }
        } else {
            canvasPane(areas.first ?? .voice, controller: zoomPanController)
        }
    }

    /// Tło kanwy: zwykle jednolita szarość, a przy włączonym spektrogramie — warstwa
    /// z obrazem. **Leży POD `ScrollView`**, więc odświeża się sama, nie budząc kanwy
    /// z modułami (patrz nagłówek `SpectrogramPanel.swift`).
    @ViewBuilder
    private var canvasBackdrop: some View {
        if showsSpectrumBackdrop {
            SpectrogramBackdrop()
        } else {
            canvasTheme.canvasBackground
        }
    }

    /// Spektrogram pod patchem: dźwięk emulatora albo wejść interfejsu (Nord).
    private var showsSpectrumBackdrop: Bool {
        spectrogramInCanvas && (device.isVirtualDevice || audioSourceKind == LiveAudioSource.interfaceKind)
    }

    private func canvasPane(_ area: PatchArea, controller: CanvasZoomPanController) -> some View {
        GeometryReader { geo in
            ScrollView([.horizontal, .vertical]) {
                canvasContent(area: area, minSize: geo.size, controller: controller)
            }
            .background(canvasBackdrop)
            .onAppear { reportViewport(area: area, size: geo.size) }
            .onChange(of: geo.size) { _, new in reportViewport(area: area, size: new) }
            // Przy podzielonym oknie celem poleceń (nowy moduł z palety, „Zoom to Fit",
            // odczyt liczby modułów) jest ta połowa, nad którą stoi kursor.
            .onHover { inside in
                guard inside, viewState.isSplit, viewState.selectedArea != area else { return }
                viewState.selectedArea = area
                reportViewport(area: area, size: geo.size)
            }
        }
    }

    /// „Zoom to Fit" mierzy okno tego obszaru, którego dotyczy — czyli tego z fokusem.
    private func reportViewport(area: PatchArea, size: CGSize) {
        guard area == viewState.selectedArea else { return }
        viewState.viewportSize = size
    }

    private func canvasContent(area: PatchArea,
                               minSize: CGSize,
                               controller: CanvasZoomPanController) -> some View
    {
        // Patch czyta dopiero `CanvasPane` — tick gałki budzi kanwę, nie całe okno
        // (patrz `PatchBoundViews.swift`).
        CanvasPane(
            state: state,
            viewState: viewState,
            selections: selections,
            device: device,
            panels: panels,
            slot: slot,
            area: area,
            zoom: currentZoom,
            minSize: minSize,
            controller: controller,
            cableStyle: CableStyle(rawValue: cableStyleRaw) ?? .curved3D,
            cableTone: cableTone,
            knobControl: KnobControl(rawValue: knobControlRaw) ?? .vertical,
            knobStyle: KnobLook(style: KnobStyle(rawValue: knobStyleRaw) ?? .light,
                                rangeSegments: KnobRangeSegments(rawValue: knobRangeSegmentsRaw) ?? .line,
                                rangeColor: KnobRangeColor(rawValue: knobRangeColorRaw) ?? .green,
                                glow: glowAmount,
                                pointerColor: KnobPointerColor(rawValue: knobPointerColorRaw) ?? .white,
                                morphRange: KnobMorphRange(rawValue: knobMorphRangeRaw) ?? .full),
            panelShading: panelShading,
            theme: canvasTheme,
            showsBackdrop: showsSpectrumBackdrop,
            onModuleAdded: trackRecentlyUsed
        )
    }

    /// To, czego potrzebują treści paneli — patrz `PanelContext`.
    private var panelContext: PanelContext {
        PanelContext(state: state, device: device, library: library,
                     viewState: viewState, fileOpenRequest: fileOpenRequest,
                     panels: panels, typing: typing)
        { url in
            guard UnsavedChangesGuard.shared.confirmDiscard(opening: url, in: state) else { return }
            let onlySlot = state.load(url: url)
            Task { await device.send(state, onlyFocusedSlot: onlySlot, followDocument: true) }
        }
    }

    /// Górna belka aplikacji — wszystko, co dotyczy CAŁEGO edytora, a nie jednego
    /// patcha (ten ma własny pas, `SlotBarView`). Kolejność sekcji i wygląd wg szkicu
    /// użytkownika z 2026-09-10: jedna ramka dla wszystkich przycisków, jedna para
    /// strzałek dla wszystkich liczb → `TopBarControls.swift`.
    private var toolbar: some View {
        // Belka ZAWIJA SIĘ: przy wąskim oknie grupa, która się nie mieści, przechodzi
        // w całości do rzędu niżej (TopBar 1A) zamiast ściskać się do zera.
        TopBarFlowLayout(spacing: 10) {
            // Dwie szuflady lewej krawędzi obok siebie: moduły i patche. Jedna naraz —
            // klik w drugą podmienia pierwszą. Open/Save tu nie ma: te same polecenia
            // (i te same skróty) siedzą w menu File, a pasek ma zostać wąski.
            HStack(spacing: 3) {
                drawerButton(.modules)
                drawerButton(.banks)
            }

            topBarFlowDivider()

            deviceConnectionControl


            topBarFlowDivider()

            // Zegar główny — w oryginale i w obu odtworzonych edytorach siedzi dokładnie
            // tu: w globalnej belce, między nazwą performance'u a paskiem slotów.
            MasterClockView(state: state, device: device)

            topBarFlowDivider()

            // Sloty A/B/C/D i wariacje przeniosły się do `SlotBarView` — ten pasek
            // trzyma już tylko to, co dotyczy CAŁEJ aplikacji, nie jednego patcha.
            areaControls

            topBarFlowDivider()

            zoomControls

            topBarFlowDivider()

            cableControls

            topBarFlowDivider()

            // Panele we własnych oknach, a za nimi odczyt obciążenia oglądanego slotu
            // (VA / FX / Cycles / Memory). Do 2026-09-10 stał tu `Spacer()`, który
            // odrzucał jedno i drugie na prawą krawędź — teraz idą dalej w lewo,
            // razem z resztą opcji.
            // Which ones stand here is the user's choice (`TopBarButtonsMenuItems`); with all of them
            // hidden the group goes away together with its line.
            // Spectrum i X-Y słuchają wirtualnego G2 albo wejść interfejsu audio (wybór w oknie),
            // więc działają też bez emulatora — z Nordem podpiętym do interfejsu.
            if !panels.visibleTopBarButtons.isEmpty {
                HStack(spacing: 3) {
                    ForEach(panels.visibleTopBarButtons) { windowButton($0) }
                }
                .contentShape(Rectangle())
                .contextMenu { TopBarButtonsMenuItems(panels: panels) }

                topBarFlowDivider()
            }

            // Oba odczyty czytają patch, więc są osobnymi widokami — tick gałki
            // odświeża je, ale nie resztę belki (patrz `PatchBoundViews.swift`).
            ToolbarPatchLoad(state: state, device: device, slot: slot)

            topBarFlowDivider()

            ToolbarPatchStats(state: state, slot: slot, area: selectedArea)
        }
        .padding(.horizontal, 12)
        // Belkę mierzy najwyższy element — tabelka Cycles / Memory. Odstęp nad nią
        // i pod nią jest tu celowo minimalny: użytkownik zgłosił belkę jako za wysoką.
        .padding(.vertical, 3)
    }

    /// Voice i FX to DWA ZWYKŁE przyciski, nie przełącznik radiowy: wciśnięte oba
    /// dzielą kanwę wzdłuż (Voice u góry, FX pod spodem). Ostatniego widocznego nie
    /// da się zgasić — kanwa nie miałaby czego pokazać.
    private var areaControls: some View {
        HStack(spacing: 6) {
            TopBarCaption(text: "Area")
            VStack(spacing: 2) {
                areaButton(.voice, title: "Voice")
                areaButton(.fx, title: "FX")
            }
        }
    }

    private func areaButton(_ area: PatchArea, title: String) -> some View {
        let visible = viewState.isAreaVisible(area)
        let last = visible && viewState.visibleAreas.count == 1
        return TopBarSmallButton(title: title, width: 44, isOn: visible) {
            viewState.toggleArea(area)
        }
        .help(last
            ? "\(title) area — press FX or Voice to show both, split top and bottom"
            : (visible ? "Hide the \(title) area" : "Show the \(title) area"))
    }

    /// Skala kanwy. Pierwszy przycisk wraca do skali ustalonej (prawy klawisz = wybór
    /// z listy), drugi dopasowuje widok do wszystkich modułów, dalej odczyt ze
    /// strzałkami. Skróty klawiszowe siedzą w menu View (MainMenu.swift), nie tutaj,
    /// żeby nie było dwóch komend na ten sam skrót.
    private var zoomControls: some View {
        HStack(spacing: 6) {
            TopBarButton(content: .icon("arrow.down.right.and.arrow.up.left")) {
                viewState.requestZoom(CGFloat(standardZoom))
            }
            .help(helpTip("Standard zoom — \(Int(standardZoom * 50))%",
                          "Right-click: choose the standard zoom"))
            // Prawy klawisz na przycisku wybiera, do jakiej skali on wraca.
            .contextMenu {
                ForEach(Self.standardZoomChoices, id: \.self) { percent in
                    Toggle("\(percent)%", isOn: Binding(
                        get: { isStandardZoom(percent) },
                        set: { _ in
                            standardZoom = Double(percent) / 50.0
                            viewState.requestZoom(CGFloat(percent) / 50.0)
                        }
                    ))
                }
            }

            TopBarButton(content: .icon("arrow.up.left.and.arrow.down.right")) {
                zoomToFit()
            }
            .help("Fit all modules in the window" + ShortcutStore.shared.hint(.zoomToFit))

            Group {
                Text("\(Int(currentZoom * 50))%")
                    .font(.system(size: TopBarMetrics.labelSize))
                    .monospacedDigit()
                    .frame(width: 42, alignment: .trailing)

                TopBarStepper(
                    canIncrement: currentZoom < CanvasViewState.maxZoom,
                    canDecrement: currentZoom > CanvasViewState.minZoom,
                    onIncrement: { viewState.zoomIn() },
                    onDecrement: { viewState.zoomOut() }
                )
            }
            .help(helpTip("Zoom of the patch",
                          "Pinch, or ⌘ and scroll, over the patch: zoom at the pointer",
                          "Hold Space and drag: move the patch"))
        }
    }

    private static let standardZoomChoices = [100, 120, 140]

    private func isStandardZoom(_ percent: Int) -> Bool {
        abs(standardZoom - Double(percent) / 50.0) < 0.001
    }

    private var cableControls: some View {
        HStack(spacing: 6) {
            TopBarCaption(text: "Cables:")

            // Sztywna szerokość, bo napis się zmienia: bez niej „Show" był szerszy od
            // „Hide" i każdy klik przesuwał w bok całą resztę belki.
            TopBarButton(content: .text(viewState.allCablesHidden ? "Show" : "Hide"),
                         isOn: viewState.allCablesHidden,
                         fixedWidth: 46)
            {
                if NSEvent.modifierFlags.contains(.command) {
                    // Przy schowanych kablach nie byłoby widać, co się przełączyło.
                    viewState.allCablesHidden = false
                    cablesTransparent.toggle()
                } else {
                    viewState.allCablesHidden.toggle()
                }
            }
            .help(helpTip(viewState.allCablesHidden ? "Show all cables" : "Hide all cables",
                          cablesTransparent ? "⌘-click: full cables" : "⌘-click: transparent cables",
                          "How transparent: Settings ▸ Display"))

            // Skrót „S" siedzi w `EditorKeyboardShortcuts`, a nie tutaj: gołe litery
            // jako skróty SwiftUI wyprzedzają pole tekstowe i nie dałoby się wpisać
            // „s" w nazwie patcha.
            TopBarButton(content: .icon("waveform.path.ecg"), isOn: viewState.signalFlowStart != nil) {
                if NSEvent.modifierFlags.contains(.command) {
                    viewState.toggleSignalFlow()
                } else {
                    viewState.shakeCables()
                }
            }
            .help(helpTip("Shake cables" + ShortcutStore.shared.hint(.shakeCables),
                          viewState.signalFlowStart == nil ? "⌘-click: show how the signal flows" : "⌘-click: stop the signal animation",
                          "How strong: Settings ▸ Display"))

            HStack(spacing: 4) {
                ForEach(CableColor.allCases, id: \.self) { color in
                    cableColorButton(color)
                }
            }
            .padding(.leading, 2)
        }
    }

    /// Przycisk szuflady (moduły, patche). Podświetlony = ta szuflada jest wysunięta.
    private func drawerButton(_ panel: PanelController.Panel) -> some View {
        let open = panels.isOpen(panel)
        let hint = "\(open ? "Hide" : "Show") \(panel.title.lowercased())\(shortcutHint(panel))"
        return TopBarButton(content: .icon(panel.symbol), isOn: open) {
            withAnimation(.easeInOut(duration: 0.2)) { panels.toggle(panel) }
        }
        .help(hint)
    }

    /// Przycisk panelu, który mieszka we własnym oknie — klik otwiera je i zamyka.
    private func windowButton(_ panel: PanelController.Panel) -> some View {
        let open = panels.isOpen(panel)
        return TopBarButton(content: .icon(panel.symbol), isOn: open) {
            if panel == .sequenceEditor, !open { prepareSequenceEditor() }
            panels.toggle(panel)
        }
        .help(helpTip("\(panel.title) — \(open ? "close the window" : "open in a window")\(shortcutHint(panel))",
                      "Right-click: choose which buttons to show"))
    }

    /// The top-bar button opens the Sequence Editor on its All tab. The window needs a sequencer
    /// to show, so without one picked yet it takes the first sequencer of the watched slot.
    private func prepareSequenceEditor() {
        panels.sequenceOpensOnAll = true
        guard panels.sequenceTarget == nil, slot < state.slotCount else { return }
        let patch = state.patch(inSlot: slot)
        for area in [selectedArea, selectedArea == .voice ? PatchArea.fx : PatchArea.voice] {
            if let module = patch.modules(in: area).first(where: { SequencerLayout.isSequencer(typeID: $0.typeID) }) {
                panels.sequenceTarget = .init(slot: slot, area: area, moduleID: module.id)
                return
            }
        }
    }

    private func shortcutHint(_ panel: PanelController.Panel) -> String {
        ShortcutCommand.panel(panel).map { ShortcutStore.shared.hint($0) } ?? ""
    }

    /// Obciążenie do paska pod modułem chwyconym z palety — liczone w chwili
    /// najechania, nie przy każdym przerysowaniu.
    private func dspLoad(area: PatchArea) -> G2PatchLoad? {
        if let reported = device.patchLoad(slot: slot, area: area) { return reported }
        guard slot < state.slotCount else { return nil }
        let patch = state.patch(inSlot: slot)
        return .estimate(area: area, modules: patch.modules(in: area), cables: patch.cables(in: area))
    }

    /// Dodaje typeID na początek listy ostatnio używanych (max 10, bez duplikatów).
    private func trackRecentlyUsed(_ typeID: Int) {
        recentlyUsedRaw = RecentModules.adding(typeID, to: recentlyUsedRaw)
    }

    /// Sam wskaźnik, bez przycisku: edytor łączy się z Nordem samoczynnie, tak jak
    /// oryginał Clavii. Nie ma czego klikać — jest albo nie ma urządzenia.
    /// Wskaźnik połączenia jest też menu diagnostyki USB. Przełącznika „Live Meters"
    /// tu NIE MA: wskaźniki chodzą zawsze, bo ich wyłączenie tylko odbierało edytorowi
    /// podgląd sygnału, nic w zamian nie przyspieszając.
    private var deviceConnectionControl: some View {
        // `device` przychodzi tu jako `let` — bez `@Bindable` nie ma z czego zrobić
        // `$device.usbLogEnabled` dla przełącznika.
        @Bindable var device = device
        return Menu {
            NordMenuItems(device: device)
            // Zbieranie chodzi cały czas w pamięci, więc przełącznik ZAPISUJE, a nie
            // „włącza" — i zapisze też to, co wydarzyło się przed kliknięciem (2026-09-19).
            Toggle("Write USB Log to File", isOn: $device.usbLogEnabled)
                .help("Save raw USB traffic to a file, including what happened before you switched this on.")
            if device.usbLogEnabled {
                Button("Reveal USB Log in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: device.usbLogPath)])
                }
            }
        } label: {
            HStack(spacing: 6) {
                // W miejscu kropki stanu kręci się kółko, gdy trwa transfer: wgranie patcha
                // i odczyt z Norda zajmują sekundy, a bez tego wyglądają jak zawieszenie.
                // Stała ramka trzyma szerokość paska, żeby nic nie podskakiwało.
                ZStack {
                    if device.isBusy {
                        ProgressView()
                            .controlSize(.small)
                            .scaleEffect(0.7)
                    } else {
                        Circle()
                            .fill(deviceStatusColor)
                            .frame(width: 8, height: 8)
                    }
                }
                .frame(width: 14, height: 14)
                Text(NordSessions.shared.sendNote ?? deviceStatusTitle)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help(deviceStatusHelp)
    }

    /// Wirtualny G2 świeci NIEBIESKO, nie na zielono. Zielone „G2 Live" ma znaczyć
    /// „sprzęt odpowiada" i nic innego — atrapa odpowiada tak, jak MY rozumiemy
    /// protokół, więc pomylenie jej ze sprzętem przebiera nasz własny błąd za sukces
    /// → [[Docs/usb/emulator]].
    private var deviceStatusColor: Color {
        switch device.status {
        case .searching: .secondary
        case .connecting: .yellow
        case .connected: device.isVirtualDevice ? .cyan : .green
        case .error: .red
        }
    }

    private var deviceStatusTitle: String {
        // Wysyłka slotu to kilkaset komend, a odczyt po patchu załadowanym na froncie
        // Norda to do ~72 kB — bez tego wskaźnik przez te kilka sekund pokazywałby
        // „G2 Live", choć edytor akurat jest zajęty transferem.
        if let progress = device.sendProgress ?? device.loadProgress { return progress }
        if let upload = device.bankUpload { return "Downloading Banks \(upload.done)/\(upload.total)" }
        let status = switch device.status {
        case .searching: "No G2"
        case .connecting: "Connecting…"
        case .connected: device.isVirtualDevice ? "Virtual G2" : "G2 Live"
        case .error: "G2 Error"
        }
        // Przy kilku Nordach najważniejsze jest, KTÓREGO się edytuje; kolor kropki dalej
        // mówi, czy odpowiada.
        guard NordSessions.shared.hasSeveral, let session = NordSessions.shared.session(of: state) else {
            return status
        }
        let name = NordSessions.shared.label(of: session)
        return device.status == .connected ? name : "\(name): \(status)"
    }

    private var deviceStatusHelp: String {
        if case let .error(message) = device.status { return message }
        return switch device.status {
        case .searching: "Waiting for a Nord G2 on USB — the editor connects on its own."
        case .connecting: "Reading the four slots from the Nord G2…"
        default: device.isVirtualDevice
            ? "Connected to the virtual G2, not to hardware. It answers the way this editor expects, so it proves nothing about a real Nord."
            : "Connected to \(connectedDeviceName). Knob moves play live on the Nord, and its front panel plays back here."
        }
    }

    /// Model i firmware tak, jak urządzenie samo się przedstawiło w handshake.
    private var connectedDeviceName: String {
        guard let identity = device.deviceIdentity else { return "a Nord G2" }
        guard let firmware = identity.firmwareText else { return identity.displayName }
        return "\(identity.displayName) \(firmware)"
    }

    private func cableColorButton(_ color: CableColor) -> some View {
        let isHidden = !viewState.isCableColorVisible(color)
        return Button {
            viewState.toggleCableColor(color)
        } label: {
            // Widoczny kolor: przygaszone wnętrze i obwódka w pełnym kolorze; ukryty: sama
            // obwódka (prośba użytkownika 2026-10-13; wcześniej widoczny był pełną kropką).
            Circle()
                .fill(isHidden ? Color.clear : color.swatch.opacity(0.35))
                .frame(width: TopBarMetrics.colorDotSize, height: TopBarMetrics.colorDotSize)
                .overlay(
                    Circle().strokeBorder(color.swatch, lineWidth: 1.5)
                )
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help("\(isHidden ? "Show" : "Hide") \(color.displayName.lowercased()) cables")
    }

    private func zoomToFit() {
        let modules = state.patch(inSlot: slot).modules(in: selectedArea)
        guard !modules.isEmpty else { return }
        let rowOffset = PatchLayout.minRow(modules: modules)
        let contentSize = PatchLayout.canvasSize(
            modules: modules,
            defs: { ModuleDatabase.module(id: $0) },
            rowOffset: rowOffset
        )
        viewState.zoomToFit(contentSize: contentSize)
    }

    // MARK: - Drag ghost overlay

    /// Prawa krawędź wysuniętej szuflady w ContentView coords (+1 za divider).
    /// Ghost jest widoczny TYLKO gdy kursor jest po prawej stronie tej granicy.
    private var sidebarEdge: CGFloat {
        switch panels.drawerHeld ? nil : panels.drawer {
        case .modules: (sidebarViewModeRaw == "visual" ? PanelController.Panel.drawerWidth : 190) + 1
        case .banks: PanelController.Panel.drawerWidth
        default: 0
        }
    }

    /// Ghost preview podczas draga z sidebaru — renderowany nad całym oknem (sidebar + canvas).
    /// Lewy górny róg ghosta = pozycja kursora (spójne z drag image panelem).
    @ViewBuilder
    private var dragGhostOverlay: some View {
        if let g = dragGhost, g.pos.x > sidebarEdge, let mdef = ModuleDatabase.module(id: g.typeID) {
            let size = DragGhostView.size(of: mdef, zoom: currentZoom)
            DragGhostView(module: mdef, zoom: currentZoom)
                .position(x: g.pos.x + size.width / 2, y: g.pos.y + size.height / 2)
                .allowsHitTesting(false)
        }
    }

    /// Obciążenie po dorzuceniu modułu tego typu — dla paska pod podglądem w palecie.
    /// Moduł ląduje w obszarze oglądanym na canvasie, więc tylko ten się zmienia.
    private func patchLoadAfterAdding(typeID: Int) -> (voice: G2PatchLoad?, fx: G2PatchLoad?) {
        let voice = dspLoad(area: .voice)
        let fx = dspLoad(area: .fx)
        return (
            selectedArea == .voice ? voice?.adding(typeID: typeID) : voice,
            selectedArea == .fx ? fx?.adding(typeID: typeID) : fx
        )
    }
}

/// Kilka Nordów w menu na początku górnego paska i w menu Synth: który jest w oknie, i czy każdy ma mieć
/// własne. Przy jednym Nordzie nie ma tu nic — menu wygląda jak dawniej.
struct NordMenuItems: View {
    let device: DeviceConnection

    var body: some View {
        let sessions = NordSessions.shared
        if sessions.hasSeveral, let current = sessions.all.first(where: { $0.device === device }) {
            ForEach(sessions.all) { session in
                Toggle(isOn: Binding(get: { session === current }, set: { _ in sessions.show(session) })) {
                    Text(sessions.label(of: session) + session.connectionNote)
                }
            }
            Divider()
            if sessions.hasSeparateWindows {
                Button("Show All G2s in One Window") { sessions.closeSeparateWindows() }
            } else {
                Button("Open a Window for Each G2") { sessions.openSeparateWindows() }
            }
            Button(sessions.hasRepeatedNames ? "Rename This G2 to Tell Them Apart…" : "Rename This G2…") {
                SettingsWindow.show(.synth, state: current.state, device: current.device)
            }
            .disabled(!current.isConnected)
            if current !== sessions.first, !current.isConnected {
                Button("Remove \u{201C}\(sessions.label(of: current))\u{201D} from This List") {
                    sessions.remove(current)
                }
            }
            Divider()
        }
    }
}

/// Niewidzialny ⌘Y. Osobny widok, bo czyta `undoRevision` — w `ContentView` każda edycja
/// przeliczałaby całe okno, a bez tego odczytu wyszarzenie stało na starym stanie.
private struct RedoShortcut: View {
    let state: PatchState
    let device: DeviceConnection

    var body: some View {
        _ = state.undoRevision
        return Button("") {
            guard device.acceptsPatchChange else { return }
            state.redo()
        }
        .keyboardShortcut("y", modifiers: .command)
        .disabled(!state.undoManager.canRedo || !device.acceptsPatchChange)
        .opacity(0)
        .allowsHitTesting(false)
    }
}

/// Nord podłączył się, a edytor ma własny patch — opcja `ConnectContentMode` (decyzja
/// użytkownika 2026-10-15: domyślnie Send, bez pytania). Wcześniej ekran pokazywał patch
/// z edytora, a Nord grał swoje.
@MainActor
enum EditorContentAtConnect {
    static func resolve(_ session: NordSession, virtualDevice: Bool) async {
        let (state, device) = (session.state, session.device)
        var choice = virtualDevice ? .sendToDevice : ConnectContentMode.stored
        // Przy kilku Nordach kabel mógł trafić do innego egzemplarza niż ten, do którego
        // należy patch z ekranu — cudzego Norda nie nadpisujemy bez pytania.
        if NordSessions.shared.hasSeveral, session.isDifferentDevice { choice = .loadFromDevice }
        if choice == .ask { choice = ask(session) }
        switch choice {
        case .loadFromDevice:
            // Cancel w pytaniu o zapis = edytor zostaje przy swoim, Nord przy swoim.
            guard UnsavedChangesGuard.shared.confirmDiscard(in: state) else { return }
            await device.loadDeviceContentIntoEditor()
        case .sendToDevice, .ask:
            await device.sendAtConnect(state)
        }
    }

    private static func ask(_ session: NordSession) -> ConnectContentMode {
        let alert = NSAlert()
        let name = NordSessions.shared.hasSeveral ? session.device.synthSettings?.name : nil
        alert.messageText = "\(name ?? "The G2") is connected. Which patch should play?"
        alert.informativeText = "The editor has its own patch open. Send it to the G2, or load the G2's patch "
            + "into the editor. Sending replaces only the G2's current slots, not its memory banks."
        alert.addButton(withTitle: "Send to G2")
        alert.addButton(withTitle: "Load from G2")
        return alert.runModal() == .alertSecondButtonReturn ? .loadFromDevice : .sendToDevice
    }
}

/// Pasek postępu na środku kanwy na czas transferu z Norda i do Norda (prośba użytkownika
/// 2026-10-15): duży performance idzie kilka sekund, a samo kółko przy wskaźniku
/// połączenia łatwo przeoczyć. Widać go od pierwszej chwili transferu (decyzja
/// użytkownika). Postęp w procentach znamy tylko przy wysyłce slot po slocie — cały
/// performance to jedna komenda, więc wtedy pasek jedzie bez procentów. Na środku,
/// nie przy górnej krawędzi — tam ginął (prośba użytkownika 2026-10-15).
private struct TransferProgressStrip: View {
    let device: DeviceConnection

    var body: some View {
        if let message = device.sendProgress ?? device.loadProgress {
            VStack(spacing: 4) {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let fraction = device.transferFraction {
                    ProgressView(value: fraction)
                } else {
                    ProgressDashes().frame(height: ProgressDashes.height)
                }
            }
            .frame(width: 260)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            // Czarne okienko w obu motywach (wybór użytkownika z makiet 2026-10-15) —
            // ciemny schemat, żeby napis i pasek z procentami były jasne na czerni.
            .background(Color(white: 0.07), in: RoundedRectangle(cornerRadius: 8))
            .environment(\.colorScheme, .dark)
            .shadow(radius: 6)
            .allowsHitTesting(false)
        }
    }
}

/// Nord nie przyjął wysłanego patcha (#143). Do 2026-10-20 mówiła o tym tylko czerwona
/// kropka, gasnąca po 2 s, a slot milczał dalej. Pasek zostaje, dopóki slot nie zostanie
/// potwierdzony (następna udana wysyłka) albo użytkownik go nie zamknie. Wygląd jak pasek
/// błędu w panelu Banks — ten sam rodzaj wiadomości.
private struct UploadFailureBar: View {
    let device: DeviceConnection

    var body: some View {
        if let message = device.uploadFailure {
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                Text(message)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button {
                    device.dismissUploadFailure()
                } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.borderless)
                .help("Dismiss")
            }
            .font(.system(size: 11))
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .frame(maxWidth: 560)
            // Kryjące tło pod pomarańczowym odcieniem — pasek leży na kanwie z modułami.
            .background {
                RoundedRectangle(cornerRadius: 6).fill(.background)
                RoundedRectangle(cornerRadius: 6).fill(Color.orange.opacity(0.12))
            }
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.orange.opacity(0.5)))
            .padding(.top, 8)
        }
    }
}
