// NordSessions.swift
// Kilka Nordów naraz: komplet edytora (patch, połączenie, widok) na każdego z nich.
//
// Pierwsza sesja istnieje zawsze — to ona pracuje bez Norda i z wirtualnym G2, a przy
// jednym Nordzie jest jedyna, więc edytor zachowuje się wtedy jak dawniej. Następne
// powstają, gdy w gnieździe USB pojawi się kolejny Nord (`NordRoster` rozdziela, który
// należy do kogo). Przełączenie Norda pokazuje inną sesję i niczego nie wczytuje ani
// nie wysyła: każda trzyma swój patch i swoje połączenie, także gdy jej nie widać.
//
// Okna: w głównym stoi `main`, pozostałe sesje czekają w menu na początku górnego paska
// albo mają własne okna (`NordSession.window`). Pływające panele, Settings, klawiatura
// komputera i menu główne idą za `active`, czyli za oknem, w którym użytkownik pracuje.
// Wtyczki DAW i wirtualny G2 zostają przy pierwszej sesji → [[Docs/usb/kilka-nordow]].

import AppKit
import G2Core
import G2EditorCore
import SwiftUI

/// Jeden Nord i wszystko, co edytor o nim trzyma.
@MainActor
@Observable
final class NordSession: Identifiable {
    let id = UUID()
    /// 1 = pierwsza sesja; numery się nie powtarzają.
    let number: Int
    let state: PatchState
    let viewState = CanvasViewState()
    let zoomPanController = CanvasZoomPanController()
    /// Zaznaczenie modułów obu kanw — czyta je menu Edit (patrz `CanvasSelectionHub`).
    let selections = CanvasSelectionHub()
    let device = DeviceConnection()
    let slotWindows = SlotWindows()
    var showFileImporter = false
    /// Slot, do którego ma trafić otwierany plik („Open To ▸" w menu File). `nil` = zwykłe
    /// Open, czyli plik zastępuje cały dokument.
    var openIntoSlot: Int?
    /// Nazwa Norda z Synth Settings. Zostaje po odłączeniu — w menu dalej wiadomo, o kogo
    /// chodzi, a po powrocie widać, czy to ten sam.
    fileprivate(set) var deviceName: String?
    /// Własne okno tego Norda; `nil` = pokazuje go okno główne (albo czeka w menu).
    fileprivate(set) var window: NSWindow?
    /// Gniazdo przydzielone tej sesji przy kilku Nordach (`NordRoster`).
    @ObservationIgnored fileprivate var assigned: G2DeviceAddress?

    fileprivate init(number: Int, assigned: G2DeviceAddress? = nil) {
        self.number = number
        self.assigned = assigned
        // Startuje od pustego dokumentu, nie od ekranu powitalnego — patrz `startEmpty`.
        state = PatchState()
        state.startEmpty()
        if number > 1 { device.usbLogTag = "[G2 #\(number)] " }
        NordBridge.connect(self)
    }

    var isConnected: Bool {
        device.status == .connected
    }

    /// Dopisek do nazwy w menu.
    var connectionNote: String {
        switch device.status {
        case .connected: ""
        case .connecting: " (connecting…)"
        default: " (not connected)"
        }
    }

    fileprivate var seat: NordRoster.Seat {
        let address = assigned ?? device.deviceAddress
        let onSocket = if case .socket = address { true } else { false }
        return NordRoster.Seat(address: address,
                               isLinked: isConnected || device.status == .connecting,
                               isConnecting: device.status == .connecting,
                               isStandIn: isConnected && device.isVirtualDevice && !onSocket)
    }

    /// To, czego potrzebują treści paneli — patrz `PanelContext`.
    func panelContext(in sessions: NordSessions) -> PanelContext {
        PanelContext(state: state, device: device, library: sessions.library, viewState: viewState,
                     fileOpenRequest: fileOpenRequest, panels: sessions.panels, typing: sessions.typing)
        { [state, device] url in
            guard UnsavedChangesGuard.shared.confirmDiscard(opening: url, in: state) else { return }
            let onlySlot = state.load(url: url)
            Task { await device.send(state, onlyFocusedSlot: onlySlot, followDocument: true) }
        }
    }

    var fileOpenRequest: Binding<Bool> {
        Binding(get: { self.showFileImporter }, set: { self.showFileImporter = $0 })
    }

    var openIntoSlotRequest: Binding<Int?> {
        Binding(get: { self.openIntoSlot }, set: { self.openIntoSlot = $0 })
    }

    /// Wołane, gdy połączenie już rozstrzygnęło, co zrobić z patchem: od teraz ta sesja
    /// należy do Norda o tej nazwie.
    func rememberDeviceName() {
        if let name = device.synthSettings?.name, name != deviceName { deviceName = name }
    }

    /// W gnieździe siedzi Nord o innej nazwie niż ostatnio — jego patch to nie ten z ekranu.
    var isDifferentDevice: Bool {
        guard let deviceName, let now = device.synthSettings?.name else { return false }
        return now != deviceName
    }
}

@MainActor
@Observable
final class NordSessions {
    static let shared = NordSessions()

    private(set) var all: [NordSession]
    /// Sesja w oknie głównym.
    private(set) var main: NordSession
    /// Sesja okna, w którym użytkownik ostatnio pracował.
    private(set) var active: NordSession

    /// Wysyłka patcha na innego Norda (`SendPatch`): stoi na wskaźniku w górnym pasku, bo
    /// poza tym w oknie, z którego wychodzi, nic się nie zmienia.
    var sendNote: String?

    /// Panele boczne — jeden system dla wszystkich (patrz `PanelController`).
    @ObservationIgnored let panels = PanelController()
    /// Folder z patchami pokazywany w panelu Banks — niezależny od podłączonego Norda.
    /// Wspólny z Settings ▸ General, gdzie też da się go wskazać.
    @ObservationIgnored let library = DiskBankLibrary.patches
    /// Caps Lock → litery grają nuty na Nordzie, także przy zamkniętym oknie klawiatury.
    @ObservationIgnored let typing = MusicalTyping()

    /// Okno główne aplikacji — rejestruje je `EditorWindowSetup` z `RootView`.
    @ObservationIgnored weak var mainWindow: NSWindow? {
        didSet { main.slotWindows.editorWindow = mainWindow }
    }

    @ObservationIgnored private var roster = NordRoster()
    @ObservationIgnored private var scanTask: Task<Void, Never>?
    @ObservationIgnored private var keyObserver: NSObjectProtocol?
    @ObservationIgnored private var windowDelegates: [UUID: NordWindowDelegate] = [:]

    private init() {
        let first = NordSession(number: 1)
        all = [first]
        main = first
        active = first
    }

    /// Pierwsza sesja — wtyczki DAW i wirtualny G2 trzymają się jej niezależnie od tego,
    /// którego Norda użytkownik akurat ogląda: dźwięk w DAW nie może przeskoczyć na inny.
    var first: NordSession {
        all[0]
    }

    /// Wołane raz, gdy powstaje okno główne.
    func start() {
        guard scanTask == nil else { return }
        PluginHost.bridge.state = first.state
        PluginHost.bridge.device = first.device
        first.device.startAutoConnect()
        VirtualDeviceLauncher.shared.watch(first.device)
        typing.start(device: active.device)
        keyObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main
        ) { note in
            MainActor.assumeIsolated {
                guard let window = note.object as? NSWindow else { return }
                NordSessions.shared.activate(window: window)
                if NordSessions.shared.hasSeveral { NordSessions.shared.keyWindowRevision += 1 }
            }
        }
        scanTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                await self?.scan()
            }
        }
        // Na końcu: plik z Findera, który uruchomił edytor, wchodzi do gotowego mostu.
        FinderOpen.shared.attach(state: active.state, device: active.device)
    }

    // MARK: - Przydział Nordów

    /// Nordy w gniazdach; `nil` = najwyżej jeden przy jednej sesji, czyli nie ma czego
    /// rozdzielać i wszystko idzie zwykłą drogą.
    private func pluggedNords() async -> [G2DeviceAddress]? {
        let virtual = G2HardwareProbe.testDevices
        if !virtual.isEmpty { return virtual }
        if all.count == 1, G2HardwareProbe.nordCount() < 2 { return nil }
        return await Task.detached { G2HardwareProbe.nordAddresses() }.value
    }

    fileprivate func target(for session: NordSession) async -> G2ConnectionTarget? {
        guard let plugged = await pluggedNords() else {
            session.assigned = nil
            return .automatic
        }
        guard let index = all.firstIndex(where: { $0 === session }) else { return nil }
        let target = NordRoster.target(for: index, seats: all.map(\.seat), plugged: plugged)
        // Zajęte od tej chwili, nie od udanego połączenia: drugi pytający w tym czasie
        // nie może dostać tego samego Norda.
        if case let .device(address) = target { session.assigned = address }
        return target
    }

    private func scan() async {
        guard let plugged = await pluggedNords() else {
            roster = NordRoster()
            return
        }
        for address in roster.newcomers(seats: all.map(\.seat), plugged: plugged) {
            add(address)
        }
    }

    private func add(_ address: G2DeviceAddress) {
        let number = (all.map(\.number).max() ?? 0) + 1
        let session = NordSession(number: number, assigned: address)
        session.device.usbLogEnabled = first.device.usbLogEnabled
        all.append(session)
        session.device.startAutoConnect()
        if ExtraNordMode.stored == .ownWindow, !PluginHost.isBackground { openWindow(for: session) }
    }

    /// Nord, którego już nie ma, schodzi z listy. Pierwsza sesja zostaje zawsze.
    func remove(_ session: NordSession) {
        guard session !== first, !session.isConnected,
              UnsavedChangesGuard.shared.confirmDiscard(everythingIn: session.state) else { return }
        closeWindow(of: session)
        if main === session, let next = all.first(where: { $0 !== session && $0.window == nil }) ?? all.first {
            closeWindow(of: next)
            showInMainWindow(next)
        }
        if active === session { setActive(main) }
        session.slotWindows.release()
        all.removeAll { $0 === session }
        Task { await session.device.disconnect() }
    }

    // MARK: - Nazwy

    var hasSeveral: Bool {
        all.count > 1
    }

    /// Nazwa do menu i tytułów okien; przy dwóch Nordach o tej samej nazwie drugi ma numer.
    func label(of session: NordSession) -> String {
        let labels = NordRoster.labels(names: all.map(\.deviceName))
        return all.firstIndex { $0 === session }.map { labels[$0] } ?? "Nord G2"
    }

    var hasRepeatedNames: Bool {
        let names = all.map { $0.deviceName ?? "" }
        return Set(names).count < names.count
    }

    /// Przedrostek tytułu okna — tylko przy kilku Nordach.
    func titlePrefix(for state: PatchState) -> String {
        guard hasSeveral, let session = session(of: state) else { return "" }
        return label(of: session) + " — "
    }

    func session(of state: PatchState) -> NordSession? {
        all.first { $0.state === state }
    }

    /// Czyje banki pokazuje panel Patches — jedzie z wierszem banku przy przeciąganiu
    /// (`SlotPatchDrag`), bo okna dwóch Nordów mogą stać obok siebie.
    func bankOwner(of state: PatchState) -> String {
        session(of: state)?.id.uuidString ?? "-"
    }

    // MARK: - Okna

    /// Wybór w menu: Nord z własnym oknem wychodzi na wierzch, pozostałe pokazuje okno główne.
    func show(_ session: NordSession) {
        if let window = session.window {
            window.makeKeyAndOrderFront(nil)
        } else {
            showInMainWindow(session)
            if mainWindow?.isKeyWindow == false, !session.slotWindows.isKey { mainWindow?.makeKeyAndOrderFront(nil) }
        }
        setActive(session)
    }

    func isOnScreen(_ session: NordSession) -> Bool {
        session === main || session.window != nil
    }

    private func showInMainWindow(_ session: NordSession) {
        guard main !== session else { return }
        // Okna slotów poprzedniego Norda schodzą razem z nim — układ zakładek należy do
        // okna, a nowa sesja buduje swój (`SessionView.onAppear`).
        main.slotWindows.release()
        KnobAutoAssignWizardWindow.close()
        main = session
        session.slotWindows.editorWindow = mainWindow
    }

    var hasSeparateWindows: Bool {
        all.contains { $0.window != nil }
    }

    /// Każdy Nord we własnym oknie; ten z okna głównego zostaje na miejscu.
    func openSeparateWindows() {
        for session in all where session !== main && session.window == nil {
            openWindow(for: session)
        }
    }

    /// Z powrotem jedno okno — pozostałe Nordy czekają w menu.
    func closeSeparateWindows() {
        let current = active
        for session in all { closeWindow(of: session) }
        show(current)
    }

    private func openWindow(for session: NordSession) {
        guard session.window == nil, session !== main else { return }
        let controller = NSHostingController(rootView: NordWindowRoot(session: session))
        controller.sizingOptions = []
        let window = NSWindow(contentViewController: controller)
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        window.tabbingMode = .disallowed
        window.isReleasedWhenClosed = false
        window.contentMinSize = NSSize(width: 900, height: 600)
        let delegate = NordWindowDelegate { [weak self, weak session] in
            if let session { self?.userClosesWindow(of: session) }
        }
        window.delegate = delegate
        windowDelegates[session.id] = delegate
        // Pierwszy raz obok okna głównego, potem tam, gdzie użytkownik je zostawił.
        let name = "g2_nord_window_\(session.number)"
        if !window.setFrameUsingName(name) {
            if let editor = mainWindow { window.setFrame(editor.frame.offsetBy(dx: 40, dy: -40), display: false) }
        }
        window.setFrameAutosaveName(name)
        session.window = window
        session.slotWindows.editorWindow = window
        window.orderFront(nil)
    }

    private func closeWindow(of session: NordSession) {
        guard let window = session.window else { return }
        session.slotWindows.release()
        session.window = nil
        windowDelegates[session.id] = nil
        window.delegate = nil
        window.close()
    }

    /// Czerwony przycisk okna Norda: podłączony Nord wraca do menu okna głównego razem ze
    /// swoim patchem, odłączony znika z listy (po pytaniu o zapis).
    private func userClosesWindow(of session: NordSession) {
        guard session.isConnected || session.device.status == .connecting else {
            remove(session)
            return
        }
        closeWindow(of: session)
        if active === session { setActive(main) }
    }

    // MARK: - Okno, w którym użytkownik pracuje

    /// Okno edytora stało się kluczowe (albo upuszczono na nie plik) — menu, panele
    /// i klawiatura idą za jego Nordem. Panele i Settings niczego tu nie zmieniają.
    func activate(window: NSWindow?) {
        guard let window else { return }
        if let session = all.first(where: { $0.window === window || $0.slotWindows.isSlotWindow(window) }) {
            setActive(session)
        } else if window === mainWindow {
            setActive(main)
        }
    }

    private func setActive(_ session: NordSession) {
        guard active !== session else { return }
        active = session
        typing.follow(session.device)
        FinderOpen.shared.attach(state: session.state, device: session.device)
        SettingsWindow.follow(state: session.state, device: session.device)
        syncPanels()
    }

    /// Pływające okna paneli żyją poza drzewem SwiftUI, więc ktoś musi je doprowadzić
    /// do zgodności ze stanem. Robi to jedno miejsce, przy każdej zmianie zbioru
    /// i przy zmianie Norda, którego mają pokazywać.
    func syncPanels() {
        PanelWindows.shared.sync(panels: panels, context: active.panelContext(in: self))
        let (selections, viewState) = (active.selections, active.viewState)
        panels.onSelectModule = { area, moduleID in
            if viewState.isAreaVisible(area) { viewState.selectedArea = area } else { viewState.toggleArea(area) }
            selections.selection(for: area == .voice ? .fx : .voice).clear()
            let selection = selections.selection(for: area)
            selection.cables = []
            selection.moduleIDs = [moduleID]
            selection.activeID = moduleID
        }
    }

    /// Rośnie, gdy inne okno dostaje klawiaturę — menu główne liczy się wtedy od nowa.
    private var keyWindowRevision = 0

    /// Stan dla menu głównego przy kilku Nordach: zawsze ten, w którego oknie użytkownik
    /// pracuje. `nil` przy jednym — menu idzie wtedy swoją zwykłą drogą.
    var menuContext: KeyWindowContext? {
        guard hasSeveral else { return nil }
        _ = keyWindowRevision
        let key = NSApp.keyWindow
        let selections: CanvasSelectionHub? = if let key, active.slotWindows.isSlotWindow(key) {
            active.slotWindows.selections(of: key)
        } else if key is FloatingPanel {
            // W panelu ⌘C i Delete nie dotyczą modułów na kanwie.
            nil
        } else {
            active.selections
        }
        return KeyWindowContext(context: active.panelContext(in: self),
                                openIntoSlot: active.openIntoSlotRequest, selections: selections)
    }

    struct KeyWindowContext {
        let context: PanelContext
        let openIntoSlot: Binding<Int?>
        let selections: CanvasSelectionHub?
    }

    /// Stan dla menu głównego, gdy kluczowe jest okno AppKit (kolejny Nord, slot B–D)
    /// albo pływający panel edytora — patrz `MainMenuCommands.fallback`. W innych oknach
    /// `nil`: tam menu ma swoje wartości.
    ///
    /// Panel też: po kliknięciu przycisku w Parameter Overview (np. Clear Selected) nic w panelu
    /// nie ma fokusu klawiatury, więc `focusedValue` nie dochodził do menu i ⌘Z stało szare
    /// (zgłoszenie użytkownika 2026-12-01). Zaznaczenie kanwy zostaje przy oknie edytora.
    var keyWindowContext: KeyWindowContext? {
        guard let key = NSApp.keyWindow else { return nil }
        func context(_ session: NordSession, _ selections: CanvasSelectionHub?) -> KeyWindowContext {
            KeyWindowContext(context: session.panelContext(in: self),
                             openIntoSlot: session.openIntoSlotRequest, selections: selections)
        }
        if key is FloatingPanel { return context(active, nil) }
        for session in all {
            if session.window === key { return context(session, session.selections) }
            if session.slotWindows.isSlotWindow(key) {
                return context(session, session.slotWindows.selections(of: key))
            }
        }
        return nil
    }
}

/// Czerwony przycisk okna Norda — decyduje `NordSessions`, okno samo się nie zamyka.
private final class NordWindowDelegate: NSObject, NSWindowDelegate {
    private let onClose: () -> Void

    init(onClose: @escaping () -> Void) {
        self.onClose = onClose
    }

    func windowShouldClose(_: NSWindow) -> Bool {
        // Po powrocie z pytania AppKitu: zamknięcie zwalnia tego delegata.
        DispatchQueue.main.async { [onClose] in onClose() }
        return false
    }
}

/// Treść okna kolejnego Norda: ten sam edytor co w oknie głównym.
private struct NordWindowRoot: View {
    let session: NordSession

    var body: some View {
        let sessions = NordSessions.shared
        SessionView(session: session)
            // Okno AppKit nie należy do sceny SwiftUI — menu główne dostaje stan tą samą
            // drogą co z okien slotów (`SlotWindowRoot`).
            .focusedValue(\.patchState, session.state)
            .focusedValue(\.canvasViewState, session.viewState)
            .focusedValue(\.canvasSelections, session.selections)
            .focusedValue(\.fileOpenRequest, session.fileOpenRequest)
            .focusedValue(\.openIntoSlotRequest, session.openIntoSlotRequest)
            .focusedValue(\.deviceConnection, session.device)
            .focusedValue(\.panelController, sessions.panels)
            .background(NordWindowTitle(session: session))
    }
}

private struct NordWindowTitle: View {
    let session: NordSession
    @AppStorage(SlotLayout.storageKey) private var slotLayoutRaw = SlotLayout.single.rawValue

    var body: some View {
        WindowTitle(title: DocumentTitles.title(state: session.state, slot: 0,
                                                layout: SlotLayout.stored(slotLayoutRaw)))
    }
}

/// To, co ma działać dla każdego Norda także wtedy, gdy nie pokazuje go żadne okno.
/// Niewidoczny widok w oknie głównym, po jednym na sesję.
struct SessionLifeline: View {
    let session: NordSession

    var body: some View {
        let sessions = NordSessions.shared
        Color.clear
            .frame(width: 0, height: 0)
            // Bez tego zmiany na żywo dalej leciałyby do slotu sprzed przełączenia A/B/C/D.
            // Siedzi tu, nie w `ContentView`: przy slotach w oknach jest kilka `ContentView`
            // naraz, a komenda do Norda ma pójść raz. W układzie okien zmiana focusu
            // (Nord, menu File ▸ New To) wysuwa też zakładkę tego slotu.
            .onChange(of: session.state.selectedSlot) { _, newSlot in
                let clicked = !session.state.takeFocusMovedByHistory()
                Task { await session.device.selectTargetSlot(newSlot, wakesSilentSlot: clicked) }
                session.slotWindows.reveal(slot: newSlot)
            }
            // Pytanie o duży patch wstrzymuje wysyłkę, więc musi być gdzie je zobaczyć.
            .onChange(of: session.device.largeUploadPrompt != nil) { _, asks in
                if asks, session !== sessions.main, session.window == nil { sessions.show(session) }
            }
            // Zmiana nazwy w Settings ▸ Synth. Nazwę z chwili połączenia zapisuje most,
            // dopiero gdy wiadomo, czy to ten sam Nord.
            .onChange(of: session.device.synthSettings?.name) { _, _ in
                if session.isConnected { session.rememberDeviceName() }
            }
            // Log USB jest jeden plik na cały edytor.
            .onChange(of: session.device.usbLogEnabled) { _, on in
                for other in sessions.all { other.device.usbLogEnabled = on }
            }
    }
}

// MARK: - Most PatchState ↔ USB

/// Kierunek „w dół" (edycja i undo/redo) idzie dwiema ścieżkami: `onLiveParameterChange`
/// dla wartości i `onLiveStructureChange` dla modułów i kabli; kierunek „w górę" to
/// powiadomienia, które Nord nadaje sam z siebie — ruch gałki na froncie, przełączenie
/// slotu i wariacji.
@MainActor
private enum NordBridge {
    static func connect(_ session: NordSession) {
        let (state, device) = (session.state, session.device)
        state.onLiveParameterChange = { [device] slot, area, moduleID, paramIndex, value, variation in
            device.sendParameterLive(slot: slot, area: area, moduleID: moduleID,
                                     paramIndex: paramIndex, value: value, variation: variation)
        }
        state.onLiveParameterBatch = { [device] slot, changes, variation in
            device.sendParametersLive(slot: slot, changes: changes, variation: variation)
        }
        state.onLiveStructureChange = { [device] slot, patch in
            device.syncStructure(slot: slot, patch: patch)
        }
        state.onClockRestart = { [device] slot, area, moduleID, variation in
            device.restartClock(slot: slot, area: area, moduleID: moduleID, variation: variation)
        }
        state.onMutatorAudition = { [device] slot, patch, variation in
            device.sendMutatorAudition(slot: slot, patch: patch, variation: variation)
        }
        state.onVariationDump = { [device] slot, patch, variations in
            device.sendVariationDump(slot: slot, patch: patch, variations: variations)
        }
        state.onVariationChange = { [device] slot, variation in
            device.sendVariation(slot: slot, variation: variation)
        }
        state.onVariationCopy = { [device] slot, from, to in
            device.sendVariationCopy(slot: slot, from: from, to: to)
        }
        // ⌘Z po wczytaniu / New / Init / kopii wariacji: slot wraca w całości.
        state.onSlotRestore = { [device, weak state] slot, giveBack in
            guard let state else { return }
            Task { await device.resend(slot: slot, of: state, giveBack: giveBack) }
        }
        state.devicePlayingSlots = { [weak device] in
            guard let device, device.status == .connected, !device.playingSlots.isEmpty else { return nil }
            return (device.playingSlots, device.keyboardSlots)
        }
        // ⌘Z po performance albo patchu „jak oryginał”: wraca cała zawartość.
        state.onDocumentRestore = { [device, weak state] mode in
            guard let state else { return }
            Task { await device.send(state, followDocument: true, performanceMode: mode) }
        }
        state.devicePerformanceMode = { [weak device] in
            device?.status == .connected ? device?.performanceMode : nil
        }
        device.onBankLoadWillStart = { [weak state] in state?.expectBankLoad() }
        device.onBankLoadDidEnd = { [weak state] in state?.endBankLoad() }
        state.onMorphRangeChange = { [device] slot, location, moduleID, paramIndex, morph, range, variation in
            device.sendMorphRange(slot: slot, location: location, moduleID: moduleID,
                                  paramIndex: paramIndex, morph: morph,
                                  range: range, variation: variation)
        }
        state.onKnobAssignmentChange = { [device] slot, knob, assignment in
            device.sendKnobAssignment(slot: slot, knob: knob, assignment: assignment)
        }
        state.onMidiControllerAssignmentChange = { [device] slot, cc, assignment in
            device.sendMidiControllerAssignment(slot: slot, cc: cc, assignment: assignment)
        }
        state.onBlockAssignmentsInsert = { [device] slot, insertion in
            device.sendBlockAssignments(slot: slot, insertion: insertion)
        }
        state.onAssignmentChanges = { [device] slot, changes in
            device.sendAssignmentChanges(slot: slot, changes: changes)
        }
        state.onParameterPageChange = { [device] slot, page, global in
            device.sendParameterPage(slot: slot, page: page, global: global)
        }
        state.onParameterFocusChange = { [device] slot, area, moduleID, paramIndex in
            device.sendParameterFocus(slot: slot, area: area, moduleID: moduleID, paramIndex: paramIndex)
        }
        state.onGlobalParameterPagesChange = { [device] enabled in
            device.sendGlobalPages(enabled)
        }
        state.onPatchDescriptionChange = { [device] slot, description in
            device.sendPatchDescription(slot: slot, description: description)
        }
        state.onPatchSettingChange = { [device] slot, moduleID, paramIndex, value, variation in
            device.sendPatchSetting(slot: slot, moduleID: moduleID,
                                    paramIndex: paramIndex, value: value, variation: variation)
        }
        device.onPatchesDownloaded = { [state, device, weak session] patches in
            // Nazwę bierzemy z nagłówka, który `connect` przeczytał chwilę wcześniej —
            // na ekranie stoi zawartość Norda, więc i nazwa ma być jego.
            state.loadFromDevice(patches: patches,
                                 performanceName: device.devicePerformanceName ?? "",
                                 performance: device.devicePerformance)
            session?.rememberDeviceName()
        }
        device.onSlotsDelivered = { [state] slots in
            state.slotsReachedDevice(slots)
        }
        device.onDeviceParameterChange = { [state] slot, area, moduleID, paramIndex, value, variation in
            state.applyDeviceParameter(slot: slot, area: area, moduleID: moduleID,
                                       paramIndex: paramIndex, value: value, variation: variation)
        }
        device.onDeviceParameterBatchWillStart = { [state] in
            state.beginDeviceParameterBatch()
        }
        device.onDeviceParameterBatchDidEnd = { [state] slot, area, moduleID, paramIndex, count in
            state.endDeviceParameterBatch(slot: slot, area: area, moduleID: moduleID,
                                          paramIndex: paramIndex, batchCount: count)
        }
        device.onDeviceSettingChange = { [state] slot, moduleID, paramIndex, value, variation in
            state.applyDeviceSetting(slot: slot, moduleID: moduleID, paramIndex: paramIndex,
                                     value: value, variation: variation)
        }
        device.onDeviceSlotChange = { [state] slot in
            guard state.slots.indices.contains(slot) else { return }
            state.selectedSlot = slot
        }
        device.onSlotSelectionEdited = { [state] enabled, keyboard in
            state.applySlotSelection(enabled: enabled, keyboard: keyboard)
        }
        device.onDeviceVariationChange = { [state] slot, variation in
            state.applyDeviceVariation(slot: slot, variation: variation)
        }
        device.onDeviceParameterPageChange = { [state] slot, page, global in
            state.applyDeviceParameterPage(page, slot: slot, global: global)
        }
        device.onDeviceGlobalPagesChange = { [state] enabled in
            state.applyDeviceGlobalParameterPages(enabled)
        }
        device.onDevicePatchReloaded = { [state] slot, patch in
            state.replaceSlotFromDevice(slot: slot, patch: patch)
        }
        device.onDevicePatchesReloaded = { [state, device] patches, requested in
            state.replaceSlotsFromDevice(patches: patches,
                                         performanceName: device.devicePerformanceName ?? "",
                                         performance: device.devicePerformance, force: requested)
        }
        device.patchForSlot = { [state] slot in
            state.slots.indices.contains(slot) ? state.slots[slot] : nil
        }
        // Plik otwarty przy odłączonym Nordzie ma pierwszeństwo — samo podłączenie
        // kabla nie może skasować czyjejś pracy. Gdy jednak plik już poleciał do
        // urządzenia (a otwarcie wgrywa go od razu), ekran i Nord pokazują to samo
        // i zmiana na jego froncie ma prawo przejąć widok.
        device.mayReplaceEditorContent = { [state] in !state.isLoaded || state.mayBeReplacedByDevice }
        device.onDeviceMet = { [state] patches in state.meetDevice(holding: patches) }
        device.onEditorContentAtConnect = { [weak session] virtualDevice in
            guard let session else { return }
            await EditorContentAtConnect.resolve(session, virtualDevice: virtualDevice)
            session.rememberDeviceName()
        }
        device.onDeviceLost = { [state] in state.deviceLost() }
        device.connectionTarget = { [weak session] in
            guard let session else { return nil }
            return await NordSessions.shared.target(for: session)
        }
    }
}
