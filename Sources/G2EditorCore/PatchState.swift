import Combine
import Foundation
import G2Core
import Observation

@MainActor
@Observable
public final class PatchState {
    @ObservationIgnored public let undoManager = UndoManager()

    /// Liczba slotów — zawsze cztery, jak pasek slotów Clavii (TB Window): edytor pokazuje
    /// syntezator, a nie plik, więc `.pch2` wchodzi do slotu z focusem, a nie zastępuje
    /// dokumentu (decyzja użytkownika 2026-09-25).
    public static let slotTotal = G2UsbProtocol.maxSlots

    /// Cztery sloty A–D jako osobne stored properties: pod `@Observable` zmiana w slocie N
    /// budzi obserwatorów tylko tej jednej właściwości — kanwa slotu M nie przerysowuje się
    /// przy ruchu gałki w N. Każdy slot ma własny plik `.pch2` (`slotFileURLs`).
    public var slot0: G2Patch = .init()
    public var slot1: G2Patch = .init()
    public var slot2: G2Patch = .init()
    public var slot3: G2Patch = .init()

    /// Tablica-fasada: wewnętrzny kod i zewnętrzny legacy mogą nadal pisać `slots[n]`.
    /// `didSet` synchronizuje per-slot stored properties — tylko zmieniony slot budzi obserwatorów.
    ///
    /// Akcesor pisany ręcznie, bo część okien słucha innego dzwonka niż reszta (`restRevision`).
    public var slots: [G2Patch] {
        get {
            if Self.isReadingAtRest { _ = restRevision } else { access(keyPath: \.slots) }
            return slotStorage
        }
        set {
            withMutation(keyPath: \.slots) { slotStorage = newValue }
        }
        _modify {
            access(keyPath: \.slots)
            _$observationRegistrar.willSet(self, keyPath: \.slots)
            defer { _$observationRegistrar.didSet(self, keyPath: \.slots) }
            yield &slotStorage
        }
    }

    @ObservationIgnored private var slotStorage: [G2Patch] = Array(repeating: G2Patch(), count: PatchState.slotTotal) {
        didSet {
            var changed: [Int] = []
            if slots.indices.contains(0), slots[0] != slot0 { slot0 = slots[0]
                changed.append(0)
            }
            if slots.indices.contains(1), slots[1] != slot1 { slot1 = slots[1]
                changed.append(1)
            }
            if slots.indices.contains(2), slots[2] != slot2 { slot2 = slots[2]
                changed.append(2)
            }
            if slots.indices.contains(3), slots[3] != slot3 { slot3 = slots[3]
                changed.append(3)
            }
            refreshSlotSummaries(changed: changed)
            slotsChangedForRestingReaders()
        }
    }

    /// Budzi okna, które czekają, aż gałka się zatrzyma → `PatchState+RestingReaders.swift`.
    var restRevision = 0
    @ObservationIgnored var isKnobTurning = false
    @ObservationIgnored var knobRest: ContinuousClock.Instant?
    static var isReadingAtRest = false

    /// Liczba slotów i nagłówki pasów jako OSOBNE właściwości: kto potrzebuje tylko
    /// ich (okna slotów, pasy slotów), nie może czytać `slots` — pod `@Observable`
    /// każdy ruch gałki to zapis do `slots` i unieważnienie wszystkich, którzy je
    /// przeczytali, choćby po `.count`. Podmieniane wyłącznie przy realnej zmianie,
    /// bo sam zapis tej samej wartości też budzi obserwatorów → `SlotHeader`.
    public private(set) var slotCount = PatchState.slotTotal
    @ObservationIgnored private let slotHeaders = (0 ..< PatchState.slotTotal).map { _ in ObservedSlotHeader() }

    /// Nagłówek liczy się z całego patcha (m.in. porównuje wariacje), więc tylko dla slotów, które się zmieniły.
    private func refreshSlotSummaries(changed: [Int]) {
        var changed = changed
        if slots.count != slotCount {
            slotCount = slots.count
            changed = Array(slotHeaders.indices)
        }
        for slot in changed { slotHeaders[slot].show(slots.indices.contains(slot) ? SlotHeader(patch: slots[slot]) : .empty) }
    }

    /// Nagłówek pasa slotu — pusty, gdy slotu (jeszcze) nie ma, żeby pas nie miał
    /// prawa wywrócić aplikacji, bo dokument zmienił liczbę slotów.
    public func header(slot: Int) -> SlotHeader {
        slotHeaders.indices.contains(slot) ? slotHeaders[slot].header : .empty
    }

    /// Index of the currently selected slot (0 = A, 1 = B, …).
    public var selectedSlot: Int = 0 {
        didSet { refreshShownFile() }
    }

    /// Nazwa zawartości edytora bez własnego pliku: `.prf2`, „Nord G2", „Empty perf",
    /// „No name". Pusta = nic jeszcze nie wczytano (ekran powitalny). Tytuł okna → `title`.
    public var fileName: String = ""
    public var errorMessage: String?

    // MARK: - Sheets (Patch/Performance/Synth menu)

    public var showPatchSettings: Bool = false
    public var showPatchNotes: Bool = false
    /// Kreator „Assign Wizard…" automatycznego przypisania gałek (menu Patch, Parameter Overview).
    public var showKnobAutoAssignWizard: Bool = false
    public var showPerformanceSettings: Bool = false
    /// Ustawienia samego urządzenia — okno żyje danymi z Norda (`DeviceConnection`),
    /// a nie patchem; tu jest tylko przełącznik, żeby menu miało co zapalić.
    public var showSynthSettings: Bool = false
    /// Okno Synth ▸ Bank Upload… — tak samo tylko przełącznik, dane bierze z Norda.
    public var showBankUpload: Bool = false
    /// Okno Synth ▸ Upload Banks to G2… — folder z dysku do banku Norda.
    public var showBankDownload: Bool = false
    /// Okno Synth ▸ Save In Synth… — zapis slotu albo performance'u do banku Norda.
    public var showSaveInSynth: Bool = false
    /// Bank wskazany przed otwarciem okna Save In Synth (pusty bank w panelu Banks);
    /// okno bierze go raz przy otwarciu i zeruje.
    /// Sam rodzaj (`bank == nil`) ustawia pytanie o zapis przy wychodzeniu z edytora.
    public var saveInSynthBank: (kind: G2BankEntry.Kind, bank: Int?)?

    /// Ustawienia performance'u z sekcji 0x11 pliku `.prf2` (BPM, zegar, zakres
    /// klawiatury, cztery sloty). `hasPerformanceSettings` mówi, czy plik faktycznie
    /// tę sekcję miał — bez tego zapis wpisałby wartości domyślne do pliku,
    /// którego sekcji nie udało się rozczytać.
    public var performance = G2PerformanceSettings() {
        didSet {
            let used = performance.globalKnobPagesUsed
            if globalKnobPagesUsed != used { globalKnobPagesUsed = used }
        }
    }

    /// For the Global Assign menus: the canvas builds them with every redraw and must not wake
    /// with every change of the performance.
    public private(set) var globalKnobPagesUsed = G2PerformanceSettings().globalKnobPagesUsed
    public private(set) var hasPerformanceSettings = false

    /// Nazwa performance'u — **to samo pole, które Nord pokazuje na wyświetlaczu**.
    /// Plik jej nie ma (nie zapisuje jej ani BVerhue `SaveToFile`, ani g2ools), więc
    /// bierze się z nazwy pliku: tak samo robi oryginał, gdzie `CPerformance::LoadFromFile`
    /// woła `Utils::MakePerformanceNameFromFileName`. Nowa performance dostaje
    /// „Empty perf" (`CPerformanceManager::CreateNewPerformance`), a użytkownik może ją
    /// zmienić — u Clavii w oknie Performance Settings (Performance dialog (TrySendData))
    /// albo klikając nazwę w pasku (TB Window → dialog „Performance Name").
    ///
    /// Urządzenie przyjmuje 16 znaków i tyle samo przyjmuje okno oryginału, więc dłuższe
    /// przycinamy w miejscu — inaczej ekran obiecywałby coś, czego Nord nie pokaże.
    /// Przycinanie siedzi w akcesorze, a nie w `didSet`: pod makrem `@Observable`
    /// przypisanie z `didSet` wraca do tego samego settera i pętli się bez końca.
    public var performanceName: String {
        get { storedPerformanceName }
        set { storedPerformanceName = String(newValue.prefix(G2UsbProtocol.performanceNameLength)) }
    }

    private var storedPerformanceName = ""

    /// Plik `.pch2` każdego slotu — jak u Clavii, gdzie każdy patch ma własny plik,
    /// a Save zapisuje patch slotu z focusem (`CPatch::SavePatch`).
    /// `nil` = slot bez pliku: nowy patch, zawartość z Norda, slot z otwartego `.prf2`.
    public private(set) var slotFileURLs: [URL?] = Array(repeating: nil, count: PatchState.slotTotal) {
        didSet { refreshShownFile() }
    }

    /// Oryginalne bajty pliku slotu — zapis i wysyłka idą patch-in-place, więc sekcje,
    /// których model nie zna, przeżywają. Zostają też po szablonie Init bez pliku.
    @ObservationIgnored public private(set) var slotFileData: [Data?] =
        Array(repeating: nil, count: PatchState.slotTotal)

    /// Plik `.prf2` otwartego performance'u (File ▸ Save Performance).
    public private(set) var performanceFileURL: URL? {
        didSet { refreshShownFile() }
    }

    /// Oryginalne bajty `.prf2` — potrzebne do zapisu patch-in-place i pełnego zrzutu.
    public private(set) var performanceFileData: Data?

    /// Plik tego, na co patrzy użytkownik: `.pch2` slotu z focusem, a bez niego `.prf2`.
    ///
    /// `didSet` dopisuje nagłówek do logu USB. Ustawia go wyłącznie `refreshShownFile()`,
    /// więc jedno miejsce wystarcza za wszystkie drogi zmiany pliku albo slotu.
    public private(set) var fileURL: URL? {
        didSet {
            USBLogFile.shared.setPatch(name: title, path: fileURL?.path)
            fileURLChanges.send(fileURL)
        }
    }

    /// `fileURL` na bieżąco — przeglądarka patchy podświetla otwarty plik. Osobny kanał,
    /// bo `@Published` z `private(set)` i `didSet` nie kompiluje się w Swift 5.9.
    public let fileURLChanges = CurrentValueSubject<URL?, Never>(nil)

    private func refreshShownFile() {
        let slotFile = slotFileURLs.indices.contains(selectedSlot) ? slotFileURLs[selectedSlot] : nil
        let shown = slotFile ?? performanceFileURL
        if shown != fileURL { fileURL = shown }
    }

    /// Tytuł okna: plik oglądanego slotu albo performance'u, inaczej nazwa zawartości.
    /// Zawartość Norda (podłączenie, performance z banku) bierze nazwę performance'u
    /// z urządzenia — do 2026-11-04 stało tam zawsze „Nord G2”, a performance z pliku
    /// pokazywał swoją nazwę. W trybie Patch zamiast niej jest nazwa patcha z oglądanego
    /// slotu, a „Nord G2” zostaje, gdy Nord żadnej nie podał.
    public var title: String {
        if let fileURL { return fileURL.lastPathComponent }
        let name = performanceName.trimmingCharacters(in: .whitespaces)
        guard mirrorsDevice, !name.isEmpty else { return fileName }
        guard name.allSatisfy({ $0 == "-" }) else { return name }
        // Nord w trybie Patch nie ma performance'u i zamiast nazwy podaje „-----”.
        let patchName = header(slot: selectedSlot).name.trimmingCharacters(in: .whitespaces)
        return patchName.isEmpty || patchName == Self.emptyPatchName ? fileName : patchName
    }

    public var isLoaded: Bool {
        !fileName.isEmpty
    }

    /// Czy `save()` ma co nadpisać: slot z focusem ma własny `.pch2`. Bez niego Save pyta
    /// o plik, tak jak `CPatch::SavePatch` otwiera `SaveAsPatchDialog`.
    public var canSave: Bool {
        canSave(slot: selectedSlot)
    }

    public func canSave(slot: Int) -> Bool {
        slotFileURLs.indices.contains(slot) && slotFileURLs[slot] != nil
    }

    /// Czy Save Performance ma plik `.prf2` do nadpisania.
    public var canSavePerformance: Bool {
        performanceFileURL != nil
    }

    /// Nazwy, którymi oryginał chrzci świeżo utworzone rzeczy — u nas służą też za tytuł
    /// dokumentu bez pliku na dysku:
    /// • patch — BVerhue `TG2FileSlot.Init` (`FPatchName := 'No name'`), tę samą nazwę
    ///   wysyła po Init patch do urządzenia;
    /// • performance — Clavia `CPerformanceManager::CreateNewPerformance` woła
    ///   `SetName("Empty perf")`, a BVerhue tym samym stringiem odpowiada w
    ///   `USBInitPerfSeq` (`SendSetPerformanceMessage('Empty perf')`).
    static let emptyPatchName = "No name"
    static let emptyPerformanceName = "Empty perf"

    /// Convenience accessor for the currently visible patch (read/write).
    public var patch: G2Patch {
        get { slots[selectedSlot] }
        set { slots[selectedSlot] = newValue }
    }

    /// Slot z focusem — ten, który edytuje Nord (`0x09`) i na który idą operacje bez
    /// jawnego slotu. Focus idzie za OSTATNIM KLIKNIĘCIEM (decyzja użytkownika
    /// 2026-09-10): pas slotu B i okno slotu B wołają to przed każdą swoją akcją,
    /// więc gałka w cudzym pasie najpierw przenosi focus, a dopiero potem kręci.
    /// Poza zakresem i bez zmiany nic nie robi — przełączenie slotu ma skutki uboczne
    /// (komenda do urządzenia, czyszczenie wskaźników), więc nie wolno go powtarzać.
    public func focusSlot(_ slot: Int) {
        guard slots.indices.contains(slot), slot != selectedSlot else { return }
        selectedSlot = slot
    }

    public init() {
        watchUndoManagerForChanges()
    }

    // MARK: - Niezapisane zmiany

    /// Każdy slot ma własny plik, więc i „niezapisane zmiany" liczymy per slot: slot różni się
    /// od zdjęcia z chwili wczytania albo zapisu. Cofnięcie zmian do tego stanu znów daje
    /// „czysty", a cofnięcie za zapis — „zmieniony", jak w `NSDocument`. Zmiany przychodzące
    /// z Norda nie brudzą czystego slotu (`followingDevice`) — nie ma w nich pracy do zapisania.
    @ObservationIgnored private var savedSlots: [G2Patch] = Array(repeating: G2Patch(), count: PatchState.slotTotal)

    /// Zdjęcie tego, co leży w `.prf2`: cztery sloty, nagłówek i nazwa.
    private struct SavedPerformance {
        var slots: [G2Patch]
        var settings: G2PerformanceSettings
        var name: String
    }

    @ObservationIgnored private var savedPerformance = SavedPerformance(
        slots: Array(repeating: G2Patch(), count: PatchState.slotTotal),
        settings: G2PerformanceSettings(), name: ""
    )

    public func slotHasUnsavedChanges(_ slot: Int) -> Bool {
        slots.indices.contains(slot) && savedSlots.indices.contains(slot) && slots[slot] != savedSlots[slot]
    }

    /// `.prf2` na dysku różni się od tego, co w edytorze. Bez pliku performance'u nie ma
    /// czego pilnować — sloty pilnują wtedy własnych plików.
    public var performanceHasUnsavedChanges: Bool {
        guard performanceFileURL != nil else { return false }
        return slots != savedPerformance.slots || performance != savedPerformance.settings
            || performanceName != savedPerformance.name
    }

    /// Sloty, o które trzeba zapytać przed ich podmianą. Slot bez własnego pliku przy
    /// otwartym `.prf2` pomijamy — jego zmiany obejmuje pytanie o performance.
    public func unsavedSlots(among candidates: [Int]) -> [Int] {
        candidates.filter { slot in
            slotHasUnsavedChanges(slot) && !(slotFileURLs[slot] == nil && performanceFileURL != nil)
        }
    }

    /// Cokolwiek do zapisania — pytanie przy ⌘Q i zamknięciu okna.
    public var hasUnsavedChanges: Bool {
        !unsavedSlots(among: Array(slots.indices)).isEmpty || performanceHasUnsavedChanges
    }

    /// Zmiana z Norda (gałka, wariacja, strona) to nie praca użytkownika: slot, który był
    /// czysty wobec pliku albo `.prf2`, zostaje czysty.
    private func followingDevice(slot: Int, _ change: () -> Void) {
        guard slots.indices.contains(slot) else { return }
        let wasClean = savedSlots[slot] == slots[slot]
        let performanceWasClean = savedPerformance.slots[slot] == slots[slot]
        change()
        if wasClean { savedSlots[slot] = slots[slot] }
        if performanceWasClean { savedPerformance.slots[slot] = slots[slot] }
    }

    /// Zmiana z automatyki DAW-a (wtyczka, Etap 4): idzie do Norda jak ruch gałki w edytorze,
    /// ale nie jest edycją patcha — bez undo i bez „Save changes?" przy zamykaniu, tak samo
    /// jak ruch gałki na Nordzie (decyzja użytkownika 2026-09-25).
    public func automate(slot: Int, _ change: () -> Void) {
        undoManager.disableUndoRegistration()
        defer { undoManager.enableUndoRegistration() }
        followingDevice(slot: slot, change)
    }

    /// Zawartość slotu to teraz jego „zapisany" stan (wczytanie, zapis, zawartość z Norda).
    private func markSlotSaved(_ slot: Int) {
        guard slots.indices.contains(slot) else { return }
        savedSlots[slot] = slots[slot]
    }

    /// Zapis do banku Norda, gdy użytkownik chce, żeby liczył się tak samo jak zapis pliku
    /// (Settings ▸ General). Plik na dysku, jeśli jest, zostaje przy starej zawartości.
    public func markSavedInDevice(_ kind: G2BankEntry.Kind) {
        if kind == .patch {
            markSlotSaved(selectedSlot)
        } else {
            savedSlots = slots
            markPerformanceSaved()
        }
    }

    private func markPerformanceSaved() {
        savedPerformance = SavedPerformance(slots: slots, settings: performance, name: performanceName)
    }

    /// Nowa zawartość wszystkich slotów bez plików — nic w niej nie jest „niezapisane".
    private func forgetFiles() {
        slotFileURLs = Array(repeating: nil, count: Self.slotTotal)
        slotFileData = Array(repeating: nil, count: Self.slotTotal)
        performanceFileURL = nil
        performanceFileData = nil
        savedSlots = slots
        markPerformanceSaved()
    }

    /// Selekcja slotów ustawiona przyciskami slotów (Shift/Ctrl-klik) i przyjęta przez Norda.
    /// U Clavii to jedno pole `CPerformance` — to samo, które zapisuje Save Performance —
    /// więc i u nas trafia do ustawień performance'u, a dokument staje się zmieniony.
    /// Dawniej szła tylko do stanu urządzenia i zapis jej nie widział (bug #174).
    public func applySlotSelection(enabled: [Bool], keyboard: [Bool]) {
        guard hasPerformanceSettings else { return }
        for index in performance.slots.indices {
            if enabled.indices.contains(index) { performance.slots[index].enabled = enabled[index] }
            if keyboard.indices.contains(index) { performance.slots[index].keyboard = keyboard[index] }
        }
    }

    @ObservationIgnored private var undoObservers: [NSObjectProtocol] = []

    /// Licznik zmian w historii undo — jedyne, co menu Edit może obserwować. `UndoManager`
    /// nie jest obserwowalny, więc pozycje „Undo …/Redo …" czytane wprost z niego stały na
    /// stanie sprzed kilku operacji, a wyszarzone po cofnięciu Redo połykało ⇧⌘Z
    /// (zgłoszenie użytkownika 2026-09-24). Widok czyta go w `body` i odświeża się z nim.
    public private(set) var undoRevision = 0

    private func watchUndoManagerForChanges() {
        let center = NotificationCenter.default
        let manager = undoManager
        // `queue: nil` = synchronicznie na wątku nadawcy, a `PatchState` żyje na głównym,
        // więc `assumeIsolated` jest bezpieczne.
        undoObservers = [
            center.addObserver(forName: .NSUndoManagerDidCloseUndoGroup, object: manager, queue: nil) { [weak self] _ in
                guard let self else { return }
                MainActor.assumeIsolated {
                    self.undoRevision += 1
                }
            },
            center.addObserver(forName: .NSUndoManagerDidUndoChange, object: manager, queue: nil) { [weak self] _ in
                guard let self else { return }
                MainActor.assumeIsolated {
                    self.undoRevision += 1
                }
            },
            center.addObserver(forName: .NSUndoManagerDidRedoChange, object: manager, queue: nil) { [weak self] _ in
                guard let self else { return }
                MainActor.assumeIsolated {
                    self.undoRevision += 1
                }
            },
        ]
    }

    /// ⌘Z. An undone change of another slot brings that slot to the front, as loading undone does (`restoreSlot`):
    /// the user sees what went back, and the G2, which takes edits only for the focused slot, gets it (#266).
    public func undo() {
        showingSlotOfHistoryStep { undoManager.undo() }
    }

    /// ⇧⌘Z, the same way.
    public func redo() {
        showingSlotOfHistoryStep { undoManager.redo() }
    }

    private func showingSlotOfHistoryStep(_ step: () -> Void) {
        let (before, focus) = (slots, selectedSlot)
        step()
        guard selectedSlot == focus, slots.count == before.count else { return }
        let changed = slots.indices.filter { slots[$0] != before[$0] }
        guard let slot = changed.first, !changed.contains(focus) else { return }
        focusMovedByHistory = true
        selectedSlot = slot
    }

    @ObservationIgnored private var focusMovedByHistory = false

    /// Did ⌘Z choose the slot shown now, and not a click? Asked once, by whoever passes the focus on to the G2.
    public func takeFocusMovedByHistory() -> Bool {
        defer { focusMovedByHistory = false }
        return focusMovedByHistory
    }

    // MARK: - Parametry i tryby

    /// Klucz pojedynczej edytowanej wartości — służy tylko do sklejania zmian w obrębie gestu.
    private struct ParameterKey: Hashable {
        let slot: Int
        let moduleID: Int
        let index: Int
        let isMode: Bool
        let isVoice: Bool
    }

    /// Klucz jednego zakresu morfu — do sklejania zmian w obrębie gestu, jak wyżej.
    private struct MorphKey: Hashable {
        let slot: Int
        let location: UInt8
        let moduleID: Int
        let paramIndex: Int
        let morph: Int
    }

    /// Sloty z włączonym „Edit all": ruch gałki trafia do wszystkich ośmiu wariacji naraz,
    /// nie tylko do grającej. Przycisk z edytora BVerhue (`EditAllVariations`) — Clavia
    /// go nie ma. Nie idzie do pliku; świeci na pomarańczowo, póki jest włączony.
    public private(set) var editAllVariationSlots: Set<Int> = []

    /// Kłódki `Lock Across Variations` pamiętane przez edytor pod ścieżką pliku — zapis
    /// przy Save, odczyt przy Open. Testy podmieniają ją na własne `UserDefaults`.
    @ObservationIgnored public var variationLockMemory = VariationLockMemory()

    public func toggleEditAllVariations(slot: Int) {
        if !editAllVariationSlots.insert(slot).inserted { editAllVariationSlots.remove(slot) }
    }

    /// Wariacja porównywana z grającą, osobno dla każdego slotu (Shift-klik w pasku
    /// wariacji). Kanwa przygasza wtedy wszystko, co w obu jest takie samo, a różnice
    /// pokazuje na turkusowo. Nie idzie do pliku i nie zmienia dźwięku.
    private var comparedVariations: [Int: Int] = [:]

    /// Porównywana wariacja slotu; `nil`, gdy porównanie jest wyłączone albo gdy
    /// porównywana wariacja właśnie gra (np. przełączona z Norda).
    public func comparedVariation(slot: Int) -> Int? {
        // Nagłówek, nie `slots` — pas wariacji pyta o to w `body` (canvas-performance).
        guard let variation = comparedVariations[slot],
              variation != header(slot: slot).activeVariation else { return nil }
        return variation
    }

    /// Shift-klik w wariację: włącza porównanie z nią, a ponowny Shift-klik je wyłącza.
    public func toggleCompare(with variation: Int, slot: Int) {
        guard (0 ..< G2Patch.initVariation).contains(variation) else { return }
        if comparedVariation(slot: slot) == variation || slots[slot].activeVariation == variation {
            comparedVariations[slot] = nil
        } else {
            comparedVariations[slot] = variation
        }
    }

    public func endCompare(slot: Int) {
        comparedVariations[slot] = nil
    }

    /// Fader wariacji (#13), osobno dla każdego slotu — logika w `PatchState+VariationFader`.
    /// Wpis jest ważny tylko, póki slot gra bufor odsłuchu (zestaw 9) z fadera.
    var variationFaders: [Int: VariationFaderState] = [:]
    /// Slot, którego fader ciągnie teraz mysz; `nil` poza gestem.
    @ObservationIgnored var faderGestureSlot: Int?
    @ObservationIgnored var faderFlushPending = false

    /// Fader wariacji z DAW-a — logika w `PatchState+VariationAutomation`. Ustawienia slotu
    /// (tryb, para, położenie); ruch suwaka myszą też je zapisuje, żeby DAW mógł go nagrać.
    var variationFades: [Int: VariationFade] = [:]
    /// Sloty, w których przejście właśnie trwa.
    var fadingSlots: Set<Int> = []
    /// Wariacja, którą przejście zostawiło w slocie (bufor albo przystanek).
    @ObservationIgnored var fadePlayed: [Int: Int] = [:]
    /// Ostatni dźwięk policzony dla linii DAW-a — co się w nim nie zmienia, tego nie ruszamy.
    @ObservationIgnored var fadeSounds: [Int: G2Individual] = [:]
    @ObservationIgnored var fadeFlushes: Set<Int> = []
    @ObservationIgnored var fadeEnds: [Int: Task<Void, Never>] = [:]

    /// Czy trwa gest ciągły (przeciąganie gałki/fadera, przytrzymany +/−).
    private(set) var gestureActive = false
    /// Wartości, dla których w tym geście zarejestrowano już undo.
    private var gestureRegistered: Set<ParameterKey> = []
    private var morphGestureRegistered: Set<MorphKey> = []
    /// Cofnięcia zebrane w trakcie gestu — trafiają do historii RAZEM, przy jego końcu.
    /// `UndoManager` skleja w jeden krok tylko to, co przyszło w jednym obiegu pętli
    /// zdarzeń, a pociągnięcie ołówkiem z wtyczki przychodzi w kilku wiadomościach:
    /// każda nowa kratka była osobnym ⌘Z (wykrył to test na CI GitHuba, 2026-10-16).
    private var gestureUndos: [(PatchState) -> Void] = []
    private var gestureActionName = ""

    /// Wywoływane po każdej ZMIENIONEJ wartości parametru (nie trybu) — bezpośrednia edycja
    /// I undo/redo, bo oba przechodzą przez `applyParameter`. `PatchState` nic nie wie o
    /// USB/G2Core — most do warstwy sprzętu podłącza ktoś z zewnątrz (`RootView`).
    public var onLiveParameterChange: ((_ slot: Int, _ area: PatchArea, _ moduleID: Int, _ paramIndex: Int, _ value: Int, _ variation: Int) -> Void)?
    /// Wszystkie parametry jednej gałki Patch Adjustera naraz — jedną ramką, jak
    /// `RealTimeBubbleOutput` oryginału; osobno od `onLiveParameterChange`, bo tamta
    /// droga to jedna komenda na parametr.
    public var onLiveParameterBatch: ((_ slot: Int, _ changes: [G2ParameterChange], _ variation: Int) -> Void)?

    /// Wywoływane po każdej zmianie STRUKTURY patcha — dodaniu/skasowaniu modułu albo
    /// kabla, wklejeniu, podmianie modułu i po każdym cofnięciu takiej zmiany. Most do
    /// urządzenia podłącza `RootView`, tak samo jak przy parametrach; `PatchState` nadal
    /// nic nie wie o USB.
    ///
    /// Przekazujemy cały patch, a nie opis zmiany: różnicę wobec stanu, który urządzenie
    /// naprawdę ma w slocie, liczy dopiero warstwa USB (`G2PatchDiff`). Dzięki temu jedno
    /// zgłoszenie obsługuje wszystkie drogi edycji — łącznie z undo/redo, które przywraca
    /// cały patch ze zdjęcia stanu i nie wie, co się w nim zmieniło.
    public var onLiveStructureChange: ((_ slot: Int, _ patch: G2Patch) -> Void)?

    /// A running ClkGen has to stop and start once on the device, after the cables sent before it: its Active output
    /// restarts what hangs on it only when it rises. The patch itself does not change → [[Docs/ui/sequencer-chains]].
    public var onClockRestart: ((_ slot: Int, _ area: PatchArea, _ moduleID: Int, _ variation: Int) -> Void)?

    /// Przesłuchanie z Mutatora — CAŁY bufor odsłuchu naraz, a po nim przełączenie
    /// patcha na zestaw `variation`. Osobno od `onLiveParameterChange` i od
    /// `onVariationChange`, bo to jedna molekuła oryginału (Muta Param Dump)
    /// i jej kolejność względem `0x6A` musi być pewna → [[Docs/usb/mutator-dump]].
    public var onMutatorAudition: ((_ slot: Int, _ patch: G2Patch, _ variation: Int) -> Void)?

    /// Dźwięk z Mutatora zapisany do wariacji (albo cofnięty) — urządzenie dostaje ten sam
    /// zrzut co przy odsłuchu, tylko z numerem zestawu `variations` zamiast 9, i BEZ
    /// przełączenia wariacji. Tak robi oryginał: Muta Synth Data (GetCopyIndividMolecules)
    /// dla celu „wariacja" pcha `CreateDumpMolecule` z nowymi wartościami (redo) i z dawnymi
    /// (undo). Do 2026-09-28 szło to `onLiveStructureChange`, które wartości nie niesie —
    /// wariacja zmieniała się tylko na ekranie (#129).
    public var onVariationDump: ((_ slot: Int, _ patch: G2Patch, _ variations: [Int]) -> Void)?

    /// Wariacja przełączona w edytorze — Nord ma grać tę samą (`0x6A`). Most, jak wyżej,
    /// podłącza `RootView`.
    public var onVariationChange: ((_ slot: Int, _ variation: Int) -> Void)?

    /// Wariacja przepisana na inną (`0x44`) — urządzenie kopiuje u siebie tak samo, jak
    /// edytor u siebie, więc nie ma potrzeby odsyłania wartości parametr po parametrze.
    public var onVariationCopy: ((_ slot: Int, _ from: Int, _ to: Int) -> Void)?

    /// Prawda, gdy to, co widać w edytorze, jest też w Nordzie — bo stamtąd przyszło
    /// albo bo właśnie tam poleciało (`markSentToDevice`). Tylko taką zawartość wolno
    /// urządzeniu podmienić; plik otwarty przy odłączonym Nordzie zostaje nietknięty.
    ///
    /// Do 2026-09-05 nazywało się to `isFromDevice` i zapalało się WYŁĄCZNIE przy
    /// odczycie z urządzenia. Odkąd otwarcie pliku od razu go do Norda wgrywa, flaga
    /// zostawała na `false` i edytor po otwarciu pliku głuchł na wszystko ze sprzętu:
    /// patch załadowany z frontu Norda nie miał jak wejść na ekran.
    public private(set) var mirrorsDevice = false {
        didSet {
            isUntouchedStart = false
            contentAtDeviceLoss = nil
            if mirrorsDevice { slotsAwaitingDevice = [] }
        }
    }

    /// Slots with new content (a file, New, undo of a load) the G2 has not confirmed yet. Until then its knobs still
    /// belong to the patch it holds: written into the new one they changed it, and went back to the G2 with it (#264).
    private var slotsAwaitingDevice: Set<Int> = []

    /// The G2 has confirmed the content of these slots — from now on its knobs are about what the editor shows.
    public func slotsReachedDevice(_ slots: some Sequence<Int>) {
        slotsAwaitingDevice.subtract(slots)
    }

    /// Zawartość z chwili, gdy Nord zniknął (`deviceLost`). Zmiana zrobiona potem do niego
    /// nie doszła, więc `mirrorsDevice` przestaje być prawdą — bez tego ponowne podłączenie
    /// kabla po cichu zastępowało ją zawartością Norda (znalezione 2026-10-15).
    private var contentAtDeviceLoss: (slots: [G2Patch], performance: G2PerformanceSettings)?

    /// Połączenie z urządzeniem się urwało.
    public func deviceLost() {
        guard mirrorsDevice else { return }
        contentAtDeviceLoss = (slots, performance)
    }

    /// Pusty dokument, od którego startuje aplikacja (`startEmpty`), jeszcze nietknięty.
    /// Nie ma w nim niczyjej pracy, więc podłączony Nord może go zastąpić swoją
    /// zawartością — tak jak dawniej ekran powitalny, który ten dokument zastąpił
    /// (decyzja użytkownika 2026-09-26). Gaśnie przy każdym otwarciu pliku, odczycie
    /// z urządzenia i wysyłce do niego (każde przypisanie `mirrorsDevice`).
    public private(set) var isUntouchedStart = false

    /// Czy urządzenie może podmienić to, co widać w edytorze — patrz `mirrorsDevice`
    /// i `isUntouchedStart`. Pierwsza zmiana w pustym dokumencie (moduł, nazwa, gałka)
    /// robi z niego pracę użytkownika i tej już nie oddajemy.
    public var mayBeReplacedByDevice: Bool {
        let unchangedOffline = contentAtDeviceLoss.map { $0.slots == slots && $0.performance == performance } ?? true
        return (mirrorsDevice && unchangedOffline) || (isUntouchedStart && !hasUnsavedChanges)
    }

    /// Co zrobić z zawartością edytora, gdy Nord właśnie się połączył — patrz `meetDevice`.
    public enum DeviceMeeting: Sendable {
        /// W edytorze nie ma niczyjej pracy: wchodzi zawartość Norda.
        case takeDevice
        /// Nord gra to, co widać: dokument zostaje, z plikiem i historią zmian.
        case alreadyThere
        /// Nord ma co innego: rozstrzyga ustawienie „When the G2 Connects".
        case editorDecides
    }

    /// Porównuje edytor z tym, co podłączony Nord naprawdę ma w slotach. Samo „nic się nie
    /// zmieniło, odkąd zniknął" nie wystarcza: po wyłączeniu zasilania Nord wstaje ze swoim
    /// patchem startowym, a ten zastępował otwarty performance bez pytania i bez ⌘Z (#241).
    public func meetDevice(holding patches: [G2Patch]) -> DeviceMeeting {
        guard isLoaded, !isUntouchedStart || hasUnsavedChanges else { return .takeDevice }
        let same = zip(slots, fourSlots(patches)).allSatisfy { $0.soundsLike($1) }
        mirrorsDevice = same
        return same ? .alreadyThere : .editorDecides
    }

    /// Start aplikacji: od razu pusta kanwa i cztery puste sloty zamiast ekranu powitalnego.
    public func startEmpty() {
        newPerformance()
        // Przed startem nie było czego przywracać.
        resetUndoHistory()
        isUntouchedStart = true
    }

    /// Zawartość edytora właśnie poleciała do Norda (otwarcie pliku wgrywa go od razu),
    /// więc ekran i urządzenie pokazują to samo — od tej chwili ruch na froncie Norda
    /// znów może przejąć widok.
    public func markSentToDevice() {
        mirrorsDevice = true
    }

    /// Nord odrzucił wysłany patch — jest tylko w edytorze i urządzenie nie może go podmienić.
    func markNotOnDevice() {
        mirrorsDevice = false
    }

    /// Otwiera serię zmian jednego gestu: wszystkie zmiany tej samej wartości skleją się
    /// w JEDEN wpis undo. Bez tego cofnięcie jednego ruchu gałką wymagałoby setek ⌘Z.
    public func beginParameterGesture() {
        flushGestureUndos()
        gestureActive = true
        gestureRegistered.removeAll()
        morphGestureRegistered.removeAll()
    }

    /// Zamyka serię — następna zmiana będzie znów osobnym wpisem undo.
    public func endParameterGesture() {
        flushGestureUndos()
        gestureActive = false
        gestureRegistered.removeAll()
        morphGestureRegistered.removeAll()
    }

    /// Wpis undo dla jednej zmiany. W trakcie gestu liczy się tylko pierwsza zmiana danej
    /// wartości (`first`) i czeka na koniec gestu; poza gestem idzie od razu.
    private func registerUndo(_ actionName: String, first: Bool, _ undo: @escaping (PatchState) -> Void) {
        guard gestureActive else {
            undoManager.registerUndo(withTarget: self, handler: undo)
            undoManager.setActionName(actionName)
            return
        }
        guard first else { return }
        gestureUndos.append(undo)
        gestureActionName = actionName
    }

    /// Cały gest jako JEDEN wpis: cofnięcie przywraca wartości w odwrotnej kolejności.
    private func flushGestureUndos() {
        guard !gestureUndos.isEmpty else { return }
        let undos = gestureUndos
        gestureUndos.removeAll()
        undoManager.registerUndo(withTarget: self) { target in
            for undo in undos.reversed() { undo(target) }
        }
        undoManager.setActionName(gestureActionName)
    }

    /// Aktualizuje wartość parametru modułu i publikuje zmianę (odświeża canvas).
    public func setParameter(moduleID: Int, paramIndex: Int, value: Int, area: PatchArea) {
        applyParameter(slot: selectedSlot, moduleID: moduleID, index: paramIndex,
                       value: value, area: area, isMode: false, undoable: true)
    }

    /// Aktualizuje parametr w jawnie wskazanym slocie. Używa tego panel globalnych
    /// stron, ponieważ jego osiem kontrolek może wskazywać różne sloty performance'u.
    public func setParameter(slot: Int, moduleID: Int, paramIndex: Int, value: Int, area: PatchArea) {
        applyParameter(slot: slot, moduleID: moduleID, index: paramIndex,
                       value: value, area: area, isMode: false, undoable: true)
    }

    /// Several parameters of one module in one go — a whole-pattern operation of the
    /// Sequence Editor (shift, Euclid, Clear…). Undone with a single ⌘Z, like one gesture.
    /// `values` maps parameter index → new value.
    public func setParameters(slot: Int? = nil, moduleID: Int, values: [Int: Int], area: PatchArea) {
        let alreadyInGesture = gestureActive
        if !alreadyInGesture { beginParameterGesture() }
        for (index, value) in values.sorted(by: { $0.key < $1.key }) {
            setParameter(slot: slot ?? selectedSlot, moduleID: moduleID, paramIndex: index,
                         value: value, area: area)
        }
        if !alreadyInGesture { endParameterGesture() }
    }

    /// Step values that are only being tried out (`SequenceAudition`): heard at once, without an undo entry —
    /// the audition registers one for all of them.
    func auditionParameters(slot: Int, moduleID: Int, values: [Int: Int], area: PatchArea) {
        for (index, value) in values.sorted(by: { $0.key < $1.key }) {
            applyParameter(slot: slot, moduleID: moduleID, index: index,
                           value: value, area: area, isMode: false, undoable: false)
        }
    }

    /// Zmiana chwilowa (przycisk Push Clavii: 1 na czas kliknięcia, zaraz potem z powrotem 0).
    /// Patch wraca po niej do stanu wyjściowego, więc nie ma czego cofać — pomijamy undo.
    public func setMomentaryParameter(moduleID: Int, paramIndex: Int, value: Int, area: PatchArea) {
        applyParameter(slot: selectedSlot, moduleID: moduleID, index: paramIndex,
                       value: value, area: area, isMode: false, undoable: false)
    }

    /// Aktualizuje tryb modułu (mode — np. DelayRange, Waveform) i publikuje zmianę.
    public func setMode(moduleID: Int, modeIndex: Int, value: Int, area: PatchArea) {
        applyParameter(slot: selectedSlot, moduleID: moduleID, index: modeIndex,
                       value: value, area: area, isMode: true, undoable: true)
    }

    /// Wspólna ścieżka zapisu parametru i trybu wraz z rejestracją undo.
    /// `slot` jest zapamiętany w akcji undo, żeby cofnięcie po przełączeniu slotu
    /// wróciło do tego samego patcha, w którym zmiana powstała.
    ///
    /// `fromAdjuster` = zmiana policzona przez gałkę Patch Adjustera: nie idzie do
    /// urządzenia pojedynczo (gałka wysyła całą paczkę sama) i nie rusza zdjęcia
    /// odniesienia. Każda inna zmiana parametru przy odkręconej gałce zdjęcie
    /// **przelicza** (`updateAdjusterBaseline`). Zwraca `true`, gdy wartość się zmieniła.
    @discardableResult
    private func applyParameter(slot: Int, moduleID: Int, index: Int, value: Int,
                                area: PatchArea, isMode: Bool, undoable: Bool,
                                fromAdjuster: Bool = false) -> Bool
    {
        guard slots.indices.contains(slot) else { return false }
        // Ten sam clamp co w G2Patch — inaczej ruch gałki na krańcu zakresu
        // rejestrowałby undo, które niczego nie zmienia.
        let clamped = max(0, min(127, value))
        guard let old = currentValue(slot: slot, moduleID: moduleID, index: index,
                                     area: area, isMode: isMode),
            old != clamped else { return false }

        // Chwilowe przyciski i gałki Patch Adjustera zostają przy grającej wariacji.
        if !isMode, undoable, !fromAdjuster,
           editAllVariationSlots.contains(slot)
           || isParameterVariationLocked(slot: slot, moduleID: moduleID, paramIndex: index, area: area)
        {
            setParameterInVariations(slot: slot, moduleID: moduleID, index: index, area: area,
                                     values: valuesForAllVariations(clamped, slot: slot, moduleID: moduleID,
                                                                    index: index, area: area))
            return true
        }

        if undoable {
            // Tryb modułu jest jeden dla wszystkich wariacji — nie ma do czego wracać.
            let back = isMode ? { _ in } : returningToAudition(slot: slot)
            let key = ParameterKey(slot: slot, moduleID: moduleID, index: index,
                                   isMode: isMode, isVoice: area == .voice)
            // W trakcie gestu rejestrujemy tylko pierwszą zmianę danej wartości —
            // undo wraca wtedy do stanu sprzed całego ruchu.
            registerUndo(isMode ? "Change Mode" : "Change Parameter",
                         first: !gestureActive || gestureRegistered.insert(key).inserted)
            { target in
                back(target)
                target.applyParameter(slot: slot, moduleID: moduleID, index: index,
                                      value: old, area: area, isMode: isMode, undoable: true)
            }
        }

        if isMode {
            slots[slot].setMode(moduleID: moduleID, modeIndex: index, value: clamped, in: area)
        } else {
            slots[slot].setParameter(moduleID: moduleID, paramIndex: index, value: clamped, in: area)
            storeInFocusedBox(slot: slot, variation: slots[slot].activeVariation) {
                $0[G2Individual.Key(area: area, moduleID: moduleID, paramIndex: index)] = Double(clamped)
            }
            if !fromAdjuster {
                updateAdjusterBaseline(slot: slot, area: area, moduleID: moduleID, paramIndex: index,
                                       value: clamped, variation: slots[slot].activeVariation)
                onLiveParameterChange?(slot, area, moduleID, index, clamped, slots[slot].activeVariation)
            }
        }
        return true
    }

    /// Zapis parametru do wariacji 1–8 naraz (`values[wariacja]`) — „Edit all" i jego undo.
    /// Undo pamięta wartości każdej wariacji osobno, bo przed ruchem mogły się różnić.
    /// Do urządzenia idzie osobny `SET_PARAM` na każdą wariację: Nord zapisuje zmianę także
    /// w wariacji, której nie gra (sprawdzone na sprzęcie 2026-09-04, [[Docs/usb/actor]]).
    private func setParameterInVariations(slot: Int, moduleID: Int, index: Int,
                                          area: PatchArea, values: [Int])
    {
        guard let module = slots[slot].modules(in: area).first(where: { $0.id == moduleID })
        else { return }
        let before = values.indices.map { variation in
            module.parameterVariations.indices.contains(variation)
                && module.parameterVariations[variation].indices.contains(index)
                ? module.parameterVariations[variation][index] : values[variation]
        }
        let key = ParameterKey(slot: slot, moduleID: moduleID, index: index,
                               isMode: false, isVoice: area == .voice)
        let back = returningToAudition(slot: slot)
        registerUndo("Change Parameter", first: !gestureActive || gestureRegistered.insert(key).inserted) { target in
            back(target)
            target.setParameterInVariations(slot: slot, moduleID: moduleID, index: index,
                                            area: area, values: before)
        }
        writeParameterVariations(slot: slot, moduleID: moduleID, index: index, area: area,
                                 values: values, before: before)
    }

    /// Jedna wartość do wybranych wariacji naraz, z cofaniem; pozostałe zachowują swoją.
    func setParameter(slot: Int, moduleID: Int, paramIndex: Int, value: Int, area: PatchArea, inVariations chosen: Set<Int>) {
        guard slots.indices.contains(slot), let module = slots[slot].modules(in: area).first(where: { $0.id == moduleID }) else { return }
        let old = module.parameterVariations.map { $0.indices.contains(paramIndex) ? $0[paramIndex] : value }
        let new = old.indices.map { chosen.contains($0) && ($0 != G2Patch.initVariation || slots[slot].activeVariation == $0) ? value : old[$0] }
        guard new != old else { return }
        setParameterInVariations(slot: slot, moduleID: moduleID, index: paramIndex, area: area, values: new)
    }

    /// Ta sama wartość dla zmiany „we wszystkie naraz” (blokada wariacji, „Edit all”):
    /// wariacje 1–8, a gdy gra bufor odsłuchu, także on — inaczej gałka przy słuchanym
    /// dziecku stała w miejscu. Init (pozycja 8) zostaje ze swoją wartością.
    private func valuesForAllVariations(_ value: Int, slot: Int, moduleID: Int, index: Int,
                                        area: PatchArea) -> [Int]
    {
        var values = Array(repeating: value, count: G2Patch.initVariation)
        guard slots[slot].activeVariation == G2Patch.mutatorVariation,
              let module = slots[slot].modules(in: area).first(where: { $0.id == moduleID }),
              module.parameterVariations.indices.contains(G2Patch.mutatorVariation),
              module.parameterVariations[G2Patch.initVariation].indices.contains(index)
        else { return values }
        values.append(module.parameterVariations[G2Patch.initVariation][index])
        values.append(value)
        return values
    }

    /// Wartości parametru w wariacjach 1–8; brakujące (patch bez sekcji wariacji) jak grająca.
    private func variationValues(of module: G2Module, index: Int) -> [Int] {
        (0 ..< G2Patch.initVariation).map { variation in
            module.parameterVariations.indices.contains(variation)
                && module.parameterVariations[variation].indices.contains(index)
                ? module.parameterVariations[variation][index] : module.parameters[index]
        }
    }

    /// Sam zapis `values[wariacja]` do modelu i urządzenia — bez undo.
    private func writeParameterVariations(slot: Int, moduleID: Int, index: Int, area: PatchArea,
                                          values: [Int], before: [Int])
    {
        for variation in values.indices where before[variation] != values[variation] {
            slots[slot].setParameter(moduleID: moduleID, paramIndex: index, value: values[variation],
                                     in: area, variation: variation)
            storeInFocusedBox(slot: slot, variation: variation) {
                $0[G2Individual.Key(area: area, moduleID: moduleID, paramIndex: index)] = Double(values[variation])
            }
            onLiveParameterChange?(slot, area, moduleID, index, values[variation], variation)
        }
        let active = slots[slot].activeVariation
        if values.indices.contains(active) {
            updateAdjusterBaseline(slot: slot, area: area, moduleID: moduleID, paramIndex: index,
                                   value: values[active], variation: active)
        }
    }

    private func currentValue(slot: Int, moduleID: Int, index: Int,
                              area: PatchArea, isMode: Bool) -> Int?
    {
        guard let module = slots[slot].modules(in: area).first(where: { $0.id == moduleID })
        else { return nil }
        let values = isMode ? module.modes : module.parameters
        return values.indices.contains(index) ? values[index] : nil
    }

    // MARK: - Lock Across Variations

    //
    // Gałka z blokadą ma tę samą wartość we wszystkich ośmiu wariacjach, więc przełączenie
    // wariacji jej nie rusza — także na samym Nordzie, bez edytora. Życzenie z forum
    // (wątek 8995: wyciszony patch ma zostać wyciszony po zmianie wariacji). Init zostaje
    // poza blokadą, jak przy „Edit all": to wzorzec przywoływany świadomie.

    private struct VariationLockChange {
        let moduleID: Int
        let paramIndex: Int
        let locked: Bool
        /// Wartości do wpisania w wariacje 1–8; `nil` = wartości zostają, jakie są.
        let values: [Int]?
    }

    public func isParameterVariationLocked(slot: Int, moduleID: Int, paramIndex: Int, area: PatchArea) -> Bool {
        guard slots.indices.contains(slot) else { return false }
        return slots[slot].modules(in: area).first { $0.id == moduleID }?
            .variationLockedParameters.contains(paramIndex) ?? false
    }

    /// `Lock Across Variations` z menu gałki albo modułu, w wybranym slocie. Zakładając
    /// blokadę, wartość z grającej wariacji przechodzi do pozostałych; jeden ⌘Z oddaje
    /// każdej wariacji jej dawną wartość i zdejmuje blokadę.
    public func setVariationLock(_ parameters: [(moduleID: Int, paramIndex: Int)], area: PatchArea,
                                 locked: Bool)
    {
        let slot = selectedSlot
        guard slots.indices.contains(slot) else { return }
        let modules = slots[slot].modules(in: area)
        let changes = parameters.compactMap { parameter -> VariationLockChange? in
            guard let module = modules.first(where: { $0.id == parameter.moduleID }),
                  module.parameters.indices.contains(parameter.paramIndex) else { return nil }
            let values = locked
                ? Array(repeating: module.parameters[parameter.paramIndex], count: G2Patch.initVariation)
                : nil
            return VariationLockChange(moduleID: parameter.moduleID, paramIndex: parameter.paramIndex,
                                       locked: locked, values: values)
        }
        guard !changes.isEmpty else { return }
        applyVariationLocks(changes, slot: slot, area: area,
                            actionName: locked ? "Lock Across Variations" : "Unlock Across Variations")
    }

    /// „Copy to Variation" of a knob or a module: the values heard now go to the given variations
    /// (0–7) once, unlike the lock, which keeps them equal. Locks and morph ranges stay as they are.
    /// One ⌘Z gives each variation its own values back.
    public func copyParameters(_ parameters: [(moduleID: Int, paramIndex: Int)], area: PatchArea,
                               toVariations variations: Set<Int>)
    {
        let slot = selectedSlot
        guard slots.indices.contains(slot) else { return }
        let modules = slots[slot].modules(in: area)
        let changes = parameters.compactMap { parameter -> VariationLockChange? in
            guard let module = modules.first(where: { $0.id == parameter.moduleID }),
                  module.parameters.indices.contains(parameter.paramIndex) else { return nil }
            let before = variationValues(of: module, index: parameter.paramIndex)
            let values = before.indices.map {
                variations.contains($0) ? module.parameters[parameter.paramIndex] : before[$0]
            }
            guard values != before else { return nil }
            return VariationLockChange(moduleID: parameter.moduleID, paramIndex: parameter.paramIndex,
                                       locked: module.variationLockedParameters.contains(parameter.paramIndex),
                                       values: values)
        }
        guard !changes.isEmpty else { return }
        applyVariationLocks(changes, slot: slot, area: area, actionName: "Copy to Variation")
    }

    private func applyVariationLocks(_ changes: [VariationLockChange], slot: Int, area: PatchArea,
                                     actionName: String)
    {
        var undo: [VariationLockChange] = []
        for change in changes {
            guard let module = slots[slot].modules(in: area).first(where: { $0.id == change.moduleID })
            else { continue }
            let before = variationValues(of: module, index: change.paramIndex)
            undo.append(VariationLockChange(
                moduleID: change.moduleID, paramIndex: change.paramIndex,
                locked: module.variationLockedParameters.contains(change.paramIndex),
                values: change.values == nil ? nil : before
            ))
            slots[slot].setVariationLock(moduleID: change.moduleID, paramIndex: change.paramIndex,
                                         locked: change.locked, in: area)
            if let values = change.values {
                writeParameterVariations(slot: slot, moduleID: change.moduleID, index: change.paramIndex,
                                         area: area, values: values, before: before)
            }
        }
        undoManager.registerUndo(withTarget: self) { target in
            target.applyVariationLocks(undo.reversed(), slot: slot, area: area, actionName: actionName)
        }
        undoManager.setActionName(actionName)
    }

    /// Zmiana całej wariacji (kopia, „Init"), po której gałki z blokadą wracają do swoich
    /// wartości — inaczej „Init" rozjechałby je z pozostałymi siedmioma wariacjami.
    private func keepingVariationLocks(slot: Int, variation: Int, _ change: () -> Void) {
        guard variation < G2Patch.initVariation else { return change() }
        var held: [(area: PatchArea, moduleID: Int, index: Int, value: Int)] = []
        for area in [PatchArea.voice, PatchArea.fx] {
            for module in slots[slot].modules(in: area) {
                for index in module.variationLockedParameters where module.parameters.indices.contains(index) {
                    held.append((area, module.id, index, variationValues(of: module, index: index)[variation]))
                }
            }
        }
        change()
        for lock in held {
            guard let module = slots[slot].modules(in: lock.area).first(where: { $0.id == lock.moduleID }),
                  variationValues(of: module, index: lock.index)[variation] != lock.value else { continue }
            slots[slot].setParameter(moduleID: lock.moduleID, paramIndex: lock.index, value: lock.value,
                                     in: lock.area, variation: variation)
            onLiveParameterChange?(slot, lock.area, lock.moduleID, lock.index, lock.value, variation)
        }
    }

    // MARK: - Patch Adjuster

    //
    // Osiem gałek, które ruszają wszystkimi parametrami jednej kategorii naraz
    // (instrukcja, str. 113). Gałki NIE są parametrami patcha: nie idą do pliku, nie
    // mają przypisań MIDI i nie zapisują się w wariacji — liczą tylko nowe wartości
    // parametrów względem ZDJĘCIA sprzed pierwszego ruchu, dokładnie jak
    // Module Param Data 11 u Clavii. Powrót gałki na środek przywraca patch co do bajtu.

    private struct AdjusterKey: Hashable {
        let area: PatchArea
        let moduleID: Int
        let paramIndex: Int
    }

    /// Jeden wpis zdjęcia: baza plus to, czego trzeba do przeliczenia jej w obie strony.
    private struct AdjusterBaseline {
        var base: Int
        let maxValue: Int
        let knob: G2AdjusterKnob
    }

    /// Położenia ośmiu gałek, −50…50. Brak wpisu = środek.
    public private(set) var adjuster: [G2AdjusterKnob: Int] = [:]
    /// Wartości parametrów sprzed ruszenia gałki — punkt odniesienia wszystkich przeliczeń.
    private var adjusterBaseline: [AdjusterKey: AdjusterBaseline] = [:]
    /// Patch, dla którego zdjęcie powstało.
    private var adjusterContext: String?

    /// Co unieważnia zdjęcie odniesienia: inny slot, inna wariacja, inny zestaw modułów.
    /// Instrukcja mówi to samo: „gdy przejdziesz do innej wariacji albo dodasz lub
    /// usuniesz moduł, zmiany zostają utrwalone, a gałki wracają na środek".
    public var adjusterContextID: String {
        guard slots.indices.contains(selectedSlot) else { return "-" }
        let patch = slots[selectedSlot]
        let modules = patch.modules(in: .voice).count + patch.modules(in: .fx).count
        return "\(selectedSlot)/\(patch.activeVariation)/\(modules)"
    }

    public func adjusterValue(_ knob: G2AdjusterKnob) -> Int {
        adjuster[knob] ?? 0
    }

    /// Ustawia gałkę i przelicza wszystkie parametry jej kategorii.
    public func setAdjuster(_ knob: G2AdjusterKnob, to value: Int) {
        guard slots.indices.contains(selectedSlot) else { return }
        if adjusterContext != adjusterContextID { commitAdjuster() }
        let clamped = max(G2PatchAdjuster.range.lowerBound,
                          min(G2PatchAdjuster.range.upperBound, value))
        guard adjusterValue(knob) != clamped else { return }

        let targets = G2PatchAdjuster.targets(in: slots[selectedSlot]).filter { $0.knob == knob }
        for target in targets {
            let key = AdjusterKey(area: target.area, moduleID: target.moduleID,
                                  paramIndex: target.paramIndex)
            if adjusterBaseline[key] == nil,
               let value = currentValue(slot: selectedSlot, moduleID: target.moduleID,
                                        index: target.paramIndex, area: target.area, isMode: false)
            {
                adjusterBaseline[key] = AdjusterBaseline(base: value, maxValue: target.maxValue, knob: knob)
            }
        }
        adjusterContext = adjusterContextID
        adjuster[knob] = clamped

        // Wszystkie zmiany jednej gałki lecą do Norda jedną ramką — jak bąbel oryginału.
        var changes: [G2ParameterChange] = []
        for target in targets {
            let key = AdjusterKey(area: target.area, moduleID: target.moduleID,
                                  paramIndex: target.paramIndex)
            guard let entry = adjusterBaseline[key] else { continue }
            let value = G2PatchAdjuster.adjusted(base: entry.base, maxValue: target.maxValue,
                                                 modifier: clamped)
            let isChanged = turningKnob {
                applyParameter(slot: selectedSlot, moduleID: target.moduleID, index: target.paramIndex,
                               value: value, area: target.area, isMode: false, undoable: true, fromAdjuster: true)
            }
            if isChanged {
                changes.append(G2ParameterChange(area: target.area, moduleID: target.moduleID,
                                                 paramIndex: target.paramIndex, value: value))
            }
        }
        if !changes.isEmpty {
            onLiveParameterBatch?(selectedSlot, changes, slots[selectedSlot].activeVariation)
        }
    }

    /// Ręczna zmiana parametru przy odkręconej gałce — z kanwy, ze strony parametrów,
    /// z frontu Norda albo przez undo. Oryginał (`CPatch::HandleParamChange`) nie nadpisuje
    /// wtedy wartości przy następnym ruchu gałki, tylko liczy **wstecz** nową bazę, tak
    /// żeby obecne położenie gałki dawało dokładnie to, co użytkownik ustawił.
    private func updateAdjusterBaseline(slot: Int, area: PatchArea, moduleID: Int, paramIndex: Int,
                                        value: Int, variation: Int)
    {
        guard slot == selectedSlot, adjusterContext == adjusterContextID,
              variation == slots[slot].activeVariation else { return }
        let key = AdjusterKey(area: area, moduleID: moduleID, paramIndex: paramIndex)
        guard let entry = adjusterBaseline[key] else { return }
        adjusterBaseline[key]?.base = G2PatchAdjuster.base(value: value, maxValue: entry.maxValue,
                                                           modifier: adjusterValue(entry.knob))
    }

    /// Utrwala to, co gałki zdążyły zrobić: zdjęcie odniesienia przepada, a gałki wracają
    /// na środek. Sam patch zostaje taki, jaki jest — nic tu nie zapisujemy.
    public func commitAdjuster() {
        guard !adjuster.isEmpty || adjusterContext != nil else { return }
        adjuster.removeAll()
        adjusterBaseline.removeAll()
        adjusterContext = nil
    }

    // MARK: - Nagłówek patcha: nazwa, kategoria, tryb głosów (pasek narzędzi)

    /// Nazwa patcha widocznego slotu. Instrukcja przycina ją do szesnastu znaków
    /// i zamienia „nielegalne" na spacje (str. 61) — robi to `G2PatchName.sanitized`.
    ///
    /// W performance nazwa należy do slotu (sekcja `0x11`), więc idzie w oba miejsca
    /// naraz; instrukcja opisuje to jako „Renaming single patches in Performances"
    /// (str. 97). Do urządzenia nie leci — komendy nagłówka patcha (`0x21`) jeszcze
    /// nie wysyłamy → [[Docs/usb/protocol-map]].
    public func setPatchName(_ raw: String, slot: Int? = nil) {
        let target = slot ?? selectedSlot
        guard slots.indices.contains(target) else { return }
        let name = G2PatchName.sanitized(raw)
        let old = slots[target].name
        guard old != name else { return }
        slots[target].name = name
        if performance.slots.indices.contains(target) {
            performance.slots[target].name = name
        }
        undoManager.registerUndo(withTarget: self) { [old] state in
            state.setPatchName(old, slot: target)
        }
        undoManager.setActionName("Rename Patch")
    }

    /// Opis patcha zmieniony w edytorze — liczba głosów, Poly/Mono/Legato i kategoria.
    /// Do urządzenia idzie całą sekcją `0x21`, bo Nord nie przyjmuje tych pól osobno.
    /// Most podłącza `ContentView`.
    public var onPatchDescriptionChange: ((_ slot: Int, _ description: G2PatchDescription) -> Void)?

    /// Kategoria dźwięku z rozwijanej listy w pasku (`G2PatchCategory`).
    public func setCategory(_ category: Int, slot: Int? = nil) {
        let target = slot ?? selectedSlot
        guard slots.indices.contains(target),
              G2PatchCategory.names.indices.contains(category) else { return }
        let old = slots[target].description.category
        guard old != category else { return }
        slots[target].description.category = category
        onPatchDescriptionChange?(target, slots[target].description)
        undoManager.registerUndo(withTarget: self) { [old] state in
            state.setCategory(old, slot: target)
        }
        undoManager.setActionName("Change Category")
    }

    /// Pozycja pokrętła Voice Mode — jedna liczba opisuje `voices` i `monopoly`
    /// naraz, patrz `G2VoiceMode`.
    public var voiceModeIndex: Int {
        voiceModeIndex(slot: selectedSlot)
    }

    /// Jak wyżej, ze wskazanego slotu — pas slotu B pokazuje głosy slotu B, nie tego
    /// z focusem.
    public func voiceModeIndex(slot: Int) -> Int {
        guard slots.indices.contains(slot) else { return 1 }
        let description = slots[slot].description
        return G2VoiceMode.index(voices: description.voices, monopoly: description.monopoly)
    }

    /// `undoable: false` — a correction of the change just made; ⌘Z then takes back both at once.
    public func setVoiceMode(index: Int, slot: Int? = nil, undoable: Bool = true) {
        let target = slot ?? selectedSlot
        guard slots.indices.contains(target),
              (G2VoiceMode.minIndex ... G2VoiceMode.maxIndex).contains(index) else { return }
        let old = G2VoiceMode.index(voices: slots[target].description.voices,
                                    monopoly: slots[target].description.monopoly)
        guard old != index else { return }
        let fields = G2VoiceMode.fields(index: index)
        slots[target].description.voices = fields.voices
        slots[target].description.monopoly = fields.monopoly
        onPatchDescriptionChange?(target, slots[target].description)
        guard undoable else { return }
        undoManager.registerUndo(withTarget: self) { [old] state in
            state.setVoiceMode(index: old, slot: target)
        }
        undoManager.setActionName("Change Voice Mode")
    }

    // MARK: - Wariacje

    /// Wariacja przełączona W EDYTORZE (okno Variations). Zmienia to, co pokazują gałki
    /// i dokąd trafiają kolejne zmiany parametrów, więc jest **cofalna** — tak samo robi
    /// oryginał, który przy każdym przełączeniu buduje parę undo/redo z molekuł
    /// Param Setting Focus (`CPatch::InternalSetFocusedParamSetting`).
    ///
    /// Wariacja init (8) nie jest wyborem użytkownika — do niej się kopiuje, na niej
    /// się nie gra, więc zakres kończy się na 7.
    public func selectVariation(_ variation: Int, slot: Int? = nil) {
        let target = slot ?? selectedSlot
        guard slots.indices.contains(target), (0 ... 7).contains(variation) else { return }
        let previous = slots[target].activeVariation
        // Od tej chwili gra wybrana wariacja, nie przystanek fadera — także gdy to ta sama.
        fadePlayed[target] = nil
        guard previous != variation else { return }
        // Zwykły klik w porównywaną wariację kończy porównanie — para zniknęłaby i tak,
        // a po powrocie nie powinna wracać sama.
        if comparedVariations[target] == variation { comparedVariations[target] = nil }
        variationFaders[target] = nil
        slots[target].setActiveVariation(variation)
        // Wybór wariacji kończy przesłuchiwanie w buforze mutatora — znacznik focusu
        // przenosi się na kratkę wariacji, tak jak w Muta Background dialog (SetupState).
        mutatorSlots[target].focus = G2MutatorBox(.variations, variation)
        // Z bufora mutatora (zestaw 9) nie ma powrotu tą drogą — taki krok cofania nic
        // by nie zrobił i zjadał jedno ⌘Z (#135).
        if (0 ... 7).contains(previous) {
            undoManager.registerUndo(withTarget: self) { state in
                state.selectVariation(previous, slot: target)
            }
            undoManager.setActionName("Select Variation")
        }
        onVariationChange?(target, variation)
    }

    /// Przepisanie jednej wariacji na drugą — przycisk „Init" (kopia z wariacji 8) i
    /// „Copy to" w oknie Variations. Kopia leci do urządzenia jedną komendą (`0x44`).
    /// Oryginał jej nie cofa, bo protokół nie ma komendy odwrotnej; u nas ⌘Z przywraca
    /// slot sprzed kopii i odsyła go do Norda w całości (`onSlotRestore`).
    public func copyVariation(from source: Int, to destination: Int, slot: Int? = nil) {
        let target = slot ?? selectedSlot
        let range = 0 ... 8
        guard slots.indices.contains(target), range.contains(source), range.contains(destination),
              source != destination else { return }
        let before = slotContents(target)
        keepingVariationLocks(slot: target, variation: destination) {
            slots[target].copyVariation(from: source, to: destination)
            onVariationCopy?(target, source, destination)
        }
        registerSlotRestore(before, slot: target,
                            actionName: source == 8 ? "Init Variation" : "Copy Variation")
    }

    // MARK: - Morfy

    /// Morf „z focusem" — ten, którego dotyczą gesty na gałkach modułów i przyciski
    /// paska morfów. Oryginał trzyma dokładnie jedną taką wartość na cały edytor
    /// (Patch Manager (SetFocusedMorphGroup), ustawiana z paska morfów w TB Window).
    public var focusedMorph: Int = 0

    /// Zmieniony zakres morfu — do urządzenia idzie `0x43`. Most podłącza `RootView`.
    public var onMorphRangeChange: ((_ slot: Int, _ location: UInt8, _ moduleID: Int,
                                     _ paramIndex: Int, _ morph: Int, _ range: Int,
                                     _ variation: Int) -> Void)?

    /// Zmienione ustawienie patcha (obszar 2) — dziś gałka albo źródło morfu.
    public var onPatchSettingChange: ((_ slot: Int, _ moduleID: Int, _ paramIndex: Int,
                                       _ value: Int, _ variation: Int) -> Void)?

    /// Moduł ustawień patcha, w którym siedzą morfy (BVerhue `PATCH_MORPH`).
    /// Parametry 0–7 to gałki, 8–15 źródła.
    private static let morphSettingsModule = 1

    /// Ustawia zakres morfu dla parametru w bieżącej wariacji. Zakres 0 kasuje
    /// przypisanie — tak samo jak w oryginale, jedną i tą samą komendą.
    /// Cofalne i sklejane w obrębie gestu, jak zwykła gałka.
    public func setMorphRange(location: UInt8, moduleID: Int, paramIndex: Int,
                              morph: Int, range: Int, slot: Int? = nil)
    {
        let slot = slot ?? selectedSlot
        guard slots.indices.contains(slot) else { return }
        let variation = slots[slot].activeVariation
        let old = slots[slot].morphRange(variation: variation, location: location,
                                         moduleID: moduleID, paramIndex: paramIndex, morph: morph)
        let clamped = max(-128, min(127, range))
        guard old != clamped else { return }
        guard slots[slot].setMorphRange(variation: variation, location: location,
                                        moduleID: moduleID, paramIndex: paramIndex,
                                        morph: morph, range: clamped) else { return }

        let key = MorphKey(slot: slot, location: location, moduleID: moduleID,
                           paramIndex: paramIndex, morph: morph)
        let back = returningToAudition(slot: slot)
        registerUndo("Change Morph Range", first: !gestureActive || morphGestureRegistered.insert(key).inserted) { target in
            back(target)
            target.setMorphRange(location: location, moduleID: moduleID,
                                 paramIndex: paramIndex, morph: morph, range: old, slot: slot)
        }
        morphRangeChanged(slot: slot, location: location, moduleID: moduleID, paramIndex: paramIndex,
                          morph: morph, range: clamped, variation: variation)
    }

    /// Zakres morfu zmieniony w edytorze: kratka Mutatora (jeśli gra bufor) i urządzenie.
    private func morphRangeChanged(slot: Int, location: UInt8, moduleID: Int, paramIndex: Int,
                                   morph: Int, range: Int, variation: Int)
    {
        storeInFocusedBox(slot: slot, variation: variation) {
            $0.setMorphRange(G2Individual.Key(location: location, moduleID: moduleID, paramIndex: paramIndex),
                             morph: morph, range: range)
        }
        onMorphRangeChange?(slot, location, moduleID, paramIndex, morph, range, variation)
    }

    /// Zdejmuje wszystkie przypisania jednego morfu w bieżącej wariacji
    /// (Clavia: „Clear Group").
    public func clearMorph(_ morph: Int, slot: Int? = nil) {
        let slot = slot ?? selectedSlot
        guard slots.indices.contains(slot) else { return }
        editMorphs(in: [slots[slot].activeVariation], slot: slot, actionName: "Clear Morph") { patch, variation in
            patch.clearMorph(morph, in: variation)
        }
    }

    /// Zdejmuje wszystkie przypisania wszystkich ośmiu morfów — w bieżącej wariacji
    /// albo w każdej z ośmiu (bez wariacji init). Oryginał tego nie ma: tam trzeba
    /// czyścić morf po morfie i wariację po wariacji (życzenie z forum, wątek 19103).
    /// Jedno ⌘Z przywraca wszystko.
    public func clearAllMorphs(allVariations: Bool, slot: Int? = nil) {
        let slot = slot ?? selectedSlot
        guard slots.indices.contains(slot) else { return }
        let variations = allVariations ? Array(0 ..< 8) : [slots[slot].activeVariation]
        editMorphs(in: variations, slot: slot, actionName: "Clear All Morphs") { patch, variation in
            for morph in 0 ..< G2Morph.count {
                patch.clearMorph(morph, in: variation)
            }
        }
    }

    /// Kopiuje przypisania jednego morfu na inny (Clavia: „Copy To ▸ Group N").
    /// Źródło zostaje, tak jak w oryginale.
    public func copyMorph(from source: Int, to destination: Int, slot: Int? = nil) {
        let slot = slot ?? selectedSlot
        guard slots.indices.contains(slot) else { return }
        editMorphs(in: [slots[slot].activeVariation], slot: slot, actionName: "Copy Morph") { patch, variation in
            patch.copyMorph(from: source, to: destination, in: variation)
        }
    }

    /// Wspólna droga zbiorczych zmian morfów: zapamiętuje przypisania wskazanych
    /// wariacji, robi zmianę, odsyła do urządzenia wszystkie różnice razem (zbiorczej
    /// komendy protokół nie ma — zakres 0 kasuje wpis, ale ramka z potwierdzeniem może
    /// nieść wiele `0x43`) i rejestruje jedno cofnięcie, które przywraca stan sprzed zmiany
    /// tą samą drogą.
    private func editMorphs(in variations: [Int], slot: Int, actionName: String,
                            _ edit: (inout G2Patch, Int) -> Void)
    {
        let variations = variations.filter { slots[slot].morphAssignments.indices.contains($0) }
        let before = Dictionary(uniqueKeysWithValues: variations.map { ($0, slots[slot].morphs(in: $0)) })
        let back = variations.contains(G2Patch.mutatorVariation) ? returningToAudition(slot: slot) : { _ in }
        for variation in variations {
            edit(&slots[slot], variation)
        }
        var sent: [G2BlockMorph] = []
        var changed = false
        for variation in variations {
            let old = before[variation] ?? []
            let new = slots[slot].morphs(in: variation)
            guard old != new else { continue }
            changed = true
            sent += morphDifference(from: old, to: new, slot: slot, variation: variation)
        }
        guard changed else { return }
        // Wszystkie wariacje jedną paczką z potwierdzeniem, w kolejce urządzenia (`onAssignmentChanges`).
        var changes = G2AssignmentChanges()
        changes.morphs = sent
        publishAssignmentChanges(changes, slot: slot)
        undoManager.registerUndo(withTarget: self) { target in
            back(target)
            target.editMorphs(in: variations, slot: slot, actionName: actionName) { patch, variation in
                patch.morphAssignments[variation] = before[variation] ?? []
            }
        }
        undoManager.setActionName(actionName)
    }

    /// Różnica dwóch list przypisań jako wpisy do wysłania: wpis, którego już nie ma, dostaje
    /// zakres 0, nowy i zmieniony — swój zakres. Kratka Mutatora dostaje je od razu,
    /// na urządzenie idą dopiero razem (patrz `editMorphs`).
    private func morphDifference(from old: [G2MorphAssignment], to new: [G2MorphAssignment],
                                 slot: Int, variation: Int) -> [G2BlockMorph]
    {
        let key = { (a: G2MorphAssignment) in [Int(a.location), a.moduleID, a.paramIndex, a.morph] }
        let newKeys = Set(new.map(key))
        var entries: [G2BlockMorph] = []
        for entry in old where !newKeys.contains(key(entry)) {
            var cleared = entry
            cleared.range = 0
            entries.append(G2BlockMorph(variation: variation, assignment: cleared))
        }
        for entry in new where !old.contains(entry) {
            entries.append(G2BlockMorph(variation: variation, assignment: entry))
        }
        for entry in entries {
            let a = entry.assignment
            storeInFocusedBox(slot: slot, variation: variation) {
                $0.setMorphRange(G2Individual.Key(location: a.location, moduleID: a.moduleID, paramIndex: a.paramIndex),
                                 morph: a.morph, range: a.range)
            }
        }
        return entries
    }

    /// Wartość gałki morfu w bieżącej wariacji.
    public func setMorphDial(_ morph: Int, value: Int) {
        setMorphDial(morph, value: value, slot: selectedSlot)
    }

    /// Jak wyżej, ale w jawnie wskazanym slocie — tak jak `setParameter(slot:…)`.
    /// Potrzebne stronom parametrów: gałka może wskazywać morf w innym slocie
    /// performance'u (Global Pages).
    public func setMorphDial(_ morph: Int, value: Int, slot: Int) {
        guard slots.indices.contains(slot), (0 ..< G2Morph.count).contains(morph) else { return }
        let variation = slots[slot].activeVariation
        let old = slots[slot].morphDial(morph, in: variation)
        let clamped = max(0, min(127, value))
        guard old != clamped else { return }
        turningKnob { slots[slot].setMorphDial(morph, in: variation, value: clamped) }
        let key = MorphKey(slot: slot, location: 2, moduleID: Self.morphSettingsModule,
                           paramIndex: morph, morph: morph)
        let back = returningToAudition(slot: slot)
        registerUndo("Change Morph", first: !gestureActive || morphGestureRegistered.insert(key).inserted) { target in
            back(target)
            target.setMorphDial(morph, value: old, slot: slot)
        }
        patchSettingChanged(slot: slot, moduleID: Self.morphSettingsModule, paramIndex: morph,
                            value: clamped, variation: variation)
    }

    /// The knob of a morph moved by the hand in front of the camera (Hand Control): goes to the G2
    /// like `setMorphDial`, but thirty times a second, so the undo step comes once the hand is
    /// gone (`registerMorphMove`).
    public func playMorphDial(_ morph: Int, value: Int, slot: Int) {
        guard slots.indices.contains(slot) else { return }
        writeMorphDial(morph, value: value, slot: slot, variation: slots[slot].activeVariation)
    }

    /// One undo step for a whole move of the hand. `old` is the value from before it.
    public func registerMorphMove(_ morph: Int, from old: Int, slot: Int, variation: Int) {
        guard slots.indices.contains(slot), (0 ..< G2Morph.count).contains(morph) else { return }
        let moved = slots[slot].morphDial(morph, in: variation)
        guard moved != old else { return }
        undoManager.registerUndo(withTarget: self) { target in
            target.writeMorphDial(morph, value: old, slot: slot, variation: variation)
            target.registerMorphMove(morph, from: moved, slot: slot, variation: variation)
        }
        undoManager.setActionName("Hand Control")
    }

    private func writeMorphDial(_ morph: Int, value: Int, slot: Int, variation: Int) {
        guard slots.indices.contains(slot), (0 ..< G2Morph.count).contains(morph) else { return }
        let clamped = max(0, min(127, value))
        guard slots[slot].morphDial(morph, in: variation) != clamped else { return }
        turningKnob { slots[slot].setMorphDial(morph, in: variation, value: clamped) }
        patchSettingChanged(slot: slot, moduleID: Self.morphSettingsModule, paramIndex: morph,
                            value: clamped, variation: variation)
    }

    /// Źródło morfu (0 = tylko gałka, 1 = nazwane źródło, 2 = „G Wh 1" dla morfu 5).
    public func setMorphMode(_ morph: Int, value: Int) {
        setMorphMode(morph, value: value, slot: selectedSlot)
    }

    /// Jak wyżej, we wskazanym slocie.
    public func setMorphMode(_ morph: Int, value: Int, slot: Int) {
        guard slots.indices.contains(slot), (0 ..< G2Morph.count).contains(morph) else { return }
        let variation = slots[slot].activeVariation
        let old = slots[slot].morphMode(morph, in: variation)
        guard old != value else { return }
        let back = returningToAudition(slot: slot)
        slots[slot].setMorphMode(morph, in: variation, value: value)
        let new = slots[slot].morphMode(morph, in: variation)
        undoManager.registerUndo(withTarget: self) { target in
            back(target)
            target.setMorphMode(morph, value: old, slot: slot)
        }
        undoManager.setActionName("Change Morph Source")
        patchSettingChanged(slot: slot, moduleID: Self.morphSettingsModule,
                            paramIndex: morph + G2Morph.count, value: new, variation: variation)
    }

    /// Nazwa morfu (podwójny klik na nazwie w pasku morfów, jak u Clavii). Nord mieści
    /// 7 znaków ASCII (polskie litery bez ogonków); pusta nazwa wraca do domyślnej. Nazwy siedzą w sekcji 0x5B obszaru 2,
    /// więc do Norda idą zmianą struktury (`syncPatch` → `0x42`), nie zmianą parametru.
    public func setMorphName(_ morph: Int, name: String, slot: Int) {
        guard slots.indices.contains(slot), (0 ..< G2Morph.count).contains(morph),
              var labels = slots[slot].morphLabels else { return }
        // Nord zna tylko ASCII: ogonki zdejmujemy („Łódź" → „Lodz"), resztę spoza ASCII pomijamy.
        let plain = name.replacingOccurrences(of: "Ł", with: "L").replacingOccurrences(of: "ł", with: "l")
            .folding(options: .diacriticInsensitive, locale: nil)
        let printable = String(plain.unicodeScalars.filter { (0x20 ... 0x7E).contains($0.value) }.map(Character.init))
            .trimmingCharacters(in: .whitespaces)
        let clean = printable.isEmpty
            ? G2MorphLabelSection.defaultNames[morph]
            : String(printable.prefix(G2MorphLabelSection.nameLength))
        guard labels.name(morph) != clean else { return }
        // Brak sekcji = nazwy domyślne; cofnięcie wpisuje je jawnie, inaczej różnica patcha
        // nie miałaby czego wysłać i Nord zostałby przy nowej nazwie.
        let before = slots[slot].moduleCustomData[2] ?? G2MorphLabelSection.standard.raw
        labels.setName(clean, morph: morph)
        slots[slot].moduleCustomData[2] = labels.raw
        registerMorphNamesRestore(before, slot: slot)
        undoManager.setActionName("Rename Morph")
        structureChanged(slot: slot)
    }

    private func restoreMorphNames(_ raw: [UInt8], slot: Int) {
        guard slots.indices.contains(slot) else { return }
        let current = slots[slot].moduleCustomData[2] ?? G2MorphLabelSection.standard.raw
        slots[slot].moduleCustomData[2] = raw
        registerMorphNamesRestore(current, slot: slot)
        structureChanged(slot: slot)
    }

    private func registerMorphNamesRestore(_ raw: [UInt8], slot: Int) {
        undoManager.registerUndo(withTarget: self) { target in
            target.restoreMorphNames(raw, slot: slot)
        }
    }

    /// Ustawienie patcha z arkusza Patch Settings (Glide, Bend, Vibrato, Arpeggiator…)
    /// w bieżącej wariacji.
    ///
    /// Do 2026-09-09 suwaki tego arkusza były podpięte wprost do modelu i **nie wysyłały
    /// niczego** — Nord grał dalej po staremu. Idą tą samą drogą co gałka morfu, bo to
    /// ten sam obszar 2 i ten sam sposób adresowania: numer grupy sekcji `0x4d` jest
    /// numerem modułu, pozycja w grupie numerem parametru (`G2PatchSetting`).
    ///
    /// Cofalne i sklejane w obrębie gestu — przeciągnięcie suwaka ma być jedną pozycją
    /// w historii, nie setką.
    public func setPatchSetting(_ setting: G2PatchSetting, value: Int) {
        setPatchSetting(setting, value: value, slot: selectedSlot)
    }

    /// Jak wyżej, we wskazanym slocie — dla stron parametrów, których gałka może
    /// wskazywać ustawienie w innym slocie performance'u.
    public func setPatchSetting(_ setting: G2PatchSetting, value: Int, slot: Int) {
        guard slots.indices.contains(slot) else { return }
        let variation = slots[slot].activeVariation
        guard slots[slot].variationSettings.indices.contains(variation) else { return }

        let clamped = max(setting.range.lowerBound, min(setting.range.upperBound, value))
        let old = slots[slot].variationSettings[variation][keyPath: setting.keyPath]
        guard old != clamped else { return }
        turningKnob { slots[slot].variationSettings[variation][keyPath: setting.keyPath] = clamped }

        let key = MorphKey(slot: slot, location: 2, moduleID: setting.module,
                           paramIndex: setting.param, morph: -1)
        let back = returningToAudition(slot: slot)
        registerUndo("Change \(setting.label)",
                     first: !gestureActive || morphGestureRegistered.insert(key).inserted)
        { target in
            back(target)
            target.setPatchSetting(setting, value: old, slot: slot)
        }
        patchSettingChanged(slot: slot, moduleID: setting.module, paramIndex: setting.param,
                            value: clamped, variation: variation)
    }

    /// Ustawienie patcha albo gałka/źródło morfu zmienione w edytorze: kratka Mutatora
    /// (jeśli gra bufor) i urządzenie.
    private func patchSettingChanged(slot: Int, moduleID: Int, paramIndex: Int, value: Int, variation: Int) {
        storeInFocusedBox(slot: slot, variation: variation) {
            $0[G2Individual.Key.setting(module: moduleID, param: paramIndex)] = Double(value)
        }
        onPatchSettingChange?(slot, moduleID, paramIndex, value, variation)
    }

    /// Wartość ustawienia z grającej wariacji przepisana do wszystkich ośmiu
    /// (prawy klik na gałce Vol: „Set This Volume for All Variations", prośba
    /// użytkownika 2026-11-04). Oryginał tego nie ma. Jedno ⌘Z przywraca każdej
    /// wariacji jej własną wartość; do Norda idzie `SET_PARAM` tylko tam, gdzie
    /// wartość się zmieniła — Nord przyjmuje zapis do niegrającej wariacji
    /// (ta sama droga co fader wariacji).
    public func copyPatchSettingToAllVariations(_ setting: G2PatchSetting, slot: Int) {
        guard slots.indices.contains(slot) else { return }
        let variation = slots[slot].activeVariation
        guard slots[slot].variationSettings.indices.contains(variation) else { return }
        let value = slots[slot].variationSettings[variation][keyPath: setting.keyPath]
        let targets = (0 ..< G2Patch.initVariation).filter(slots[slot].variationSettings.indices.contains)
        setPatchSetting(setting, values: targets.map { ($0, value) }, slot: slot,
                        actionName: "Set \(setting.label) for All Variations")
    }

    /// Zapis ustawienia do wskazanych wariacji z jednym cofnięciem, które wraca
    /// do wartości sprzed zmiany tą samą drogą.
    private func setPatchSetting(_ setting: G2PatchSetting, values: [(variation: Int, value: Int)],
                                 slot: Int, actionName: String)
    {
        var before: [(variation: Int, value: Int)] = []
        for (variation, value) in values {
            let old = slots[slot].variationSettings[variation][keyPath: setting.keyPath]
            guard old != value else { continue }
            before.append((variation, old))
            slots[slot].variationSettings[variation][keyPath: setting.keyPath] = value
            onPatchSettingChange?(slot, setting.module, setting.param, value, variation)
        }
        guard !before.isEmpty else { return }
        undoManager.registerUndo(withTarget: self) { target in
            target.setPatchSetting(setting, values: before, slot: slot, actionName: actionName)
        }
        undoManager.setActionName(actionName)
    }

    /// Bieżąca wartość ustawienia patcha — arkusz czyta przez to, żeby nie sięgać
    /// do modelu z pominięciem `setPatchSetting`.
    public func patchSetting(_ setting: G2PatchSetting) -> Int {
        patchSetting(setting, slot: selectedSlot)
    }

    /// Jak wyżej, ze wskazanego slotu.
    public func patchSetting(_ setting: G2PatchSetting, slot: Int) -> Int {
        guard slots.indices.contains(slot) else { return 0 }
        let variation = slots[slot].activeVariation
        guard slots[slot].variationSettings.indices.contains(variation) else { return 0 }
        return slots[slot].variationSettings[variation][keyPath: setting.keyPath]
    }

    // MARK: - Mutator

    /// Each slot has its own Mutator, as each patch does in the original editor. The properties
    /// below read and write the one of the selected slot; `mutatorPanel` is an editor preference.
    @ObservationIgnored private let mutatorSlots = (0 ..< PatchState.slotTotal).map { _ in MutatorSlot() }
    private var mutatorSlot: MutatorSlot {
        mutatorSlots[selectedSlot]
    }

    /// Prawdopodobieństwo, zasięg, prawdopodobieństwo krzyżowania i `Link`.
    public var mutatorSettings: G2MutatorSettings {
        get { mutatorSlot.settings }
        set { mutatorSlot.settings = newValue }
    }

    /// Rząd `Quick Locks` pod oknem — siedem kategorii i solo pod każdą.
    public var mutatorLocks: G2MutatorLocks {
        get { mutatorSlot.locks }
        set { mutatorSlot.locks = newValue }
    }

    /// Ustawienia panelu „Mutation settings", które obowiązują TERAZ — okno podaje tu
    /// `PanelController.effectiveMutatorSettings`, więc przy zwiniętym panelu to Standard.
    public var mutatorPanel = G2MutatorPanelSettings.standard

    /// Osiem kratek górnego rzędu: 0…5 to dzieci, 6 Mother, 7 Father.
    public private(set) var mutatorParents: [G2Individual?] {
        get { mutatorSlot.parents }
        set { mutatorSlot.parents = newValue }
    }

    /// Temporary Storage — trzy rzędy po osiem kratek.
    public private(set) var mutatorStorage: [G2Individual?] {
        get { mutatorSlot.storage }
        set { mutatorSlot.storage = newValue }
    }

    /// Kratka, której dźwięk jest w tej chwili w patchu.
    public private(set) var mutatorFocus: G2MutatorBox? {
        get { mutatorSlot.focus }
        set { mutatorSlot.focus = newValue }
    }

    /// Ilu rodziców zrobiło obecne dzieci — 1 albo 2. Oryginał tym maluje kratki
    /// dzieci: granatowo po `Mutate`/`Randomize`, oliwkowo po `Interpolate`/`Cross`.
    public private(set) var mutatorParentCount: Int {
        get { mutatorSlot.parentCount }
        set { mutatorSlot.parentCount = newValue }
    }

    /// Drzewo ewolucji — każdy dźwięk, który tu powstał, z rodzicami i przyciskiem.
    /// Tylko rośnie: undo cofa kratki, nie historię; czyści je dopiero inny patch.
    public private(set) var mutatorTree: G2MutatorTree {
        get { mutatorSlot.tree }
        set { mutatorSlot.tree = newValue }
    }

    /// Genom bieżącego slotu. Przeliczany, gdy zmieni się układ modułów — sam
    /// spis parametrów jest drogi, a kratki odświeżają się przy każdym rysowaniu.
    public var mutatorGenome: G2MutatorGenome {
        let signature = mutatorGenomeSignature
        if let cached = cachedGenome, cached.signature == signature { return cached.genome }
        let genome = G2MutatorGenome(patch: patch)
        cachedGenome = (signature, genome)
        return genome
    }

    @ObservationIgnored private var cachedGenome: (signature: Int, genome: G2MutatorGenome)?

    private var mutatorGenomeSignature: Int {
        Self.genomeSignature(of: patch, slot: selectedSlot)
    }

    /// Genom dowolnego slotu — linia DAW-a prowadzi fader także w slocie spoza ekranu.
    func mutatorGenome(slot: Int) -> G2MutatorGenome {
        guard slot != selectedSlot, slots.indices.contains(slot) else { return mutatorGenome }
        let signature = Self.genomeSignature(of: slots[slot], slot: slot)
        if let cached = slotGenomes[slot], cached.signature == signature { return cached.genome }
        let genome = G2MutatorGenome(patch: slots[slot])
        slotGenomes[slot] = (signature, genome)
        return genome
    }

    @ObservationIgnored private var slotGenomes: [Int: (signature: Int, genome: G2MutatorGenome)] = [:]

    private static func genomeSignature(of patch: G2Patch, slot: Int) -> Int {
        var hasher = Hasher()
        hasher.combine(slot)
        for area in [PatchArea.voice, PatchArea.fx] {
            for module in patch.modules(in: area) {
                hasher.combine(module.id)
                hasher.combine(module.typeID)
                hasher.combine(module.parameters.count)
                hasher.combine(module.excludedFromMutation)
                hasher.combine(module.variationLockedParameters)
            }
        }
        return hasher.finalize()
    }

    /// Zawartość kratki. Wariacje czytamy wprost z patcha — to one są prawdą.
    public func mutatorIndividual(at box: G2MutatorBox) -> G2Individual? {
        switch box.kind {
        case .parents:
            return mutatorParents.indices.contains(box.index) ? mutatorParents[box.index] : nil
        case .storage:
            return mutatorStorage.indices.contains(box.index) ? mutatorStorage[box.index] : nil
        case .variations:
            guard box.index < 8 else { return nil }
            return G2Mutator.individual(from: patch, variation: box.index, genome: mutatorGenome)
        }
    }

    /// Kratka tak, jak zabrzmi: moduły wyłączone z mutacji ręcznie i parametry
    /// z `Lock Across Variations` wzięte z tego, co gra teraz — tak samo jak przy
    /// odsłuchu (`audition`) i przy „v" / przeciągnięciu na wariację. Rysunek kratki
    /// pokazuje więc ten sam dźwięk, który po „v" pokaże kratka wariacji.
    public func mutatorSoundingIndividual(at box: G2MutatorBox) -> G2Individual? {
        guard let individual = shownIndividual(at: box) else { return nil }
        return box.kind == .variations && !mutatorDrawsAmount(box) ? individual : keepingHeldModules(individual)
    }

    /// The lit box while the Amount fader plays: it draws the sound of the fader, not its own,
    /// until the two are the same. Any box, Mother and the variations too (Kuba 2026-12-31).
    public func mutatorDrawsAmount(_ box: G2MutatorBox) -> Bool {
        // The box first: only the lit one then follows every step of the fader.
        guard box == mutatorFocus, let heard = amountSound(slot: selectedSlot) else { return false }
        // A variation holds bytes, a box holds fractions: the first is compared with the buffer.
        guard box.kind == .variations else { return mutatorIndividual(at: box) != heard }
        let buffer = G2Mutator.individual(from: patch, variation: G2Patch.mutatorVariation, genome: mutatorGenome)
        return mutatorIndividual(at: box) != buffer
    }

    /// The sound of the Amount fader as it plays, for the small box next to it; `nil` once a box plays.
    public var mutatorAmountSound: G2Individual? {
        amountSound(slot: selectedSlot).map(keepingHeldModules)
    }

    /// What a box draws, so what a mouse gesture takes from it.
    private func shownIndividual(at box: G2MutatorBox) -> G2Individual? {
        mutatorDrawsAmount(box) ? amountSound(slot: selectedSlot) : mutatorIndividual(at: box)
    }

    public func mutatorHasData(at box: G2MutatorBox) -> Bool {
        box.kind == .variations ? box.index < 8 : mutatorIndividual(at: box) != nil
    }

    // MARK: Operacje

    /// `Mutate` — sześcioro dzieci z Mother. Kratka w argumencie (podwójny klik,
    /// klawisz `E`) wędruje najpierw na miejsce Mother.
    public func mutatorMutate(from source: G2MutatorBox? = nil) {
        mutatorMutate(seed: source.flatMap { shownIndividual(at: $0) })
    }

    /// Podwójny klik w kratkę drzewa: ten dźwięk zostaje Mother i od razu ma dzieci.
    public func mutatorMutate(from node: G2MutatorTree.NodeID) {
        guard mutatorTree.contains(node) else { return }
        mutatorMutate(seed: mutatorTree.sound(of: node))
    }

    /// Klawisz `E`, gdy gra fader Amount: hodowla z tego, co słychać.
    public func mutatorMutateHeardSound() {
        mutatorMutate(seed: mutatorHeardSound)
    }

    private func mutatorMutate(seed: G2Individual?) {
        beginMutatorEdit("Mutate")
        if let seed {
            mutatorParents[G2Mutator.motherIndex] = knowingAllModules(seed)
        } else if mutatorParents[G2Mutator.motherIndex] == nil {
            mutatorParents[G2Mutator.motherIndex] = currentIndividual()
        }
        if let mother = mutatorParents[G2Mutator.motherIndex] { breedMutations(of: mother) }
    }

    /// Six mutated children of Mother in their boxes; `playing` is the box heard afterwards.
    private func breedMutations(of mother: G2Individual, playing: G2MutatorBox = .child(0)) {
        var generator = SystemRandomNumberGenerator()
        let audibility = mutatorAudibility(of: mother)
        let anchoring = mutatorAnchoring()
        let protect = loudnessProtection(mother: mother)
        let children = pooled(.mutate, parents: [mother], audibility: audibility) {
            anchoring.apply(G2Mutator.mutate(parent: mother, genome: mutatorGenome, settings: mutatorSettings,
                                             locks: mutatorLocks, audibility: audibility,
                                             groups: mutatorPanel.groupWeights, using: &generator),
                            mother: mother).map(protect)
        }
        finishBreeding(keepAudible(children, parents: [mother]) {
            protect(anchoring.apply(G2Mutator.mutateOnce(parent: mother, genome: mutatorGenome,
                                                         settings: mutatorSettings, locks: mutatorLocks,
                                                         audibility: audibility,
                                                         groups: mutatorPanel.groupWeights, using: &generator),
                                    mother: mother))
        }, parents: [mother], origin: .mutate, playing: playing)
    }

    /// `Randomize` — sześcioro dzieci o wartościach losowanych od zera. Parametry
    /// zablokowane przepisujemy z dźwięku, który ma focus (tak jak `CopyRandomizeContext`).
    public func mutatorRandomize() {
        beginMutatorEdit("Randomize")
        let base = amountSound(slot: selectedSlot)
            ?? mutatorFocus.flatMap { mutatorIndividual(at: $0) } ?? currentIndividual()
        mutatorParents[G2Mutator.motherIndex] = base
        var generator = SystemRandomNumberGenerator()
        let audibility = mutatorAudibility(of: base)
        let anchoring = mutatorAnchoring()
        let protect = loudnessProtection(mother: base)
        let children = pooled(.randomize, parents: [base], audibility: audibility) {
            anchoring.apply(G2Mutator.randomize(base: base, genome: mutatorGenome, locks: mutatorLocks,
                                                audibility: audibility, groups: mutatorPanel.groupWeights,
                                                using: &generator),
                            mother: base).map(protect)
        }
        finishBreeding(keepAudible(children, parents: [base]) {
            protect(anchoring.apply(G2Mutator.randomize(base: base, genome: mutatorGenome, locks: mutatorLocks,
                                                        audibility: audibility, groups: mutatorPanel.groupWeights,
                                                        using: &generator)[0],
                                    mother: base))
        }, parents: [base], origin: .randomize)
    }

    /// `Interpolate` — sześcioro dzieci po drodze z Mother do Father.
    public func mutatorInterpolate(_ first: G2MutatorBox? = nil, _ second: G2MutatorBox? = nil) {
        mutatorInterpolate(first.flatMap { shownIndividual(at: $0) }, second.flatMap { shownIndividual(at: $0) })
    }

    /// ⇧-przeciągnięcie kratki drzewa na kratkę okna: dźwięk z drzewa jako Mother.
    public func mutatorInterpolate(node: G2MutatorTree.NodeID, with box: G2MutatorBox) {
        guard mutatorTree.contains(node) else { return }
        mutatorInterpolate(mutatorTree.sound(of: node), mutatorIndividual(at: box))
    }

    private func mutatorInterpolate(_ first: G2Individual?, _ second: G2Individual?) {
        beginMutatorEdit("Interpolate")
        guard placeParents(first, second),
              let mother = mutatorParents[G2Mutator.motherIndex],
              let father = mutatorParents[G2Mutator.fatherIndex] else { return }
        finishBreeding(mutatorAnchoring().apply(G2Mutator.interpolate(mother: mother, father: father,
                                                                      genome: mutatorGenome),
                                                mother: mother),
                       parents: [mother, father], origin: .interpolate)
    }

    /// `Cross` — sześcioro dzieci ze skrzyżowania Mother i Father.
    public func mutatorCross(_ first: G2MutatorBox? = nil, _ second: G2MutatorBox? = nil) {
        mutatorCross(first.flatMap { shownIndividual(at: $0) }, second.flatMap { shownIndividual(at: $0) })
    }

    /// ⌥-przeciągnięcie kratki drzewa na kratkę okna: dźwięk z drzewa jako Mother.
    public func mutatorCross(node: G2MutatorTree.NodeID, with box: G2MutatorBox) {
        guard mutatorTree.contains(node) else { return }
        mutatorCross(mutatorTree.sound(of: node), mutatorIndividual(at: box))
    }

    private func mutatorCross(_ first: G2Individual?, _ second: G2Individual?) {
        beginMutatorEdit("Cross")
        guard placeParents(first, second),
              let mother = mutatorParents[G2Mutator.motherIndex],
              let father = mutatorParents[G2Mutator.fatherIndex] else { return }
        var generator = SystemRandomNumberGenerator()
        let anchoring = mutatorAnchoring()
        let protect = loudnessProtection(mother: mother)
        let children = pooled(.cross, parents: [mother, father], audibility: nil) {
            anchoring.apply(G2Mutator.cross(mother: mother, father: father, genome: mutatorGenome,
                                            settings: mutatorSettings, using: &generator),
                            mother: mother).map(protect)
        }
        finishBreeding(keepAudible(children, parents: [mother, father]) {
            protect(anchoring.apply(G2Mutator.cross(mother: mother, father: father, genome: mutatorGenome,
                                                    settings: mutatorSettings, using: &generator)[0],
                                    mother: mother))
        }, parents: [mother, father], origin: .cross)
    }

    /// „Anchors" z panelu dla bieżącego patcha — przy zwiniętym panelu nic nie poprawiają.
    func mutatorAnchoring() -> G2MutatorAnchoring {
        G2MutatorAnchoring(patch: patch, genome: mutatorGenome, anchors: mutatorPanel.anchors)
    }

    /// Mapa słyszalności dla „Only audible" — `nil`, gdy ustawienie nie obowiązuje.
    /// `Active` bierzemy z rodzica, bo to jego dzieci powstają.
    func mutatorAudibility(of parent: G2Individual) -> G2AudibilityMap? {
        mutatorPanel.onlyAudible ? G2AudibilityMap(patch: patch, sound: parent) : nil
    }

    /// „Pool & Diversity": zamiast sześciorga dzieci losujemy całą pulę (`batch` daje po
    /// sześcioro) i zostawiamy sześcioro najbardziej różnych od rodziców i od siebie.
    /// Przy „Not silent" ciche odpadają przed wyborem, jeśli zostaje ich dość — wtedy
    /// sześcioro najbardziej różnych nie jest przypadkiem sześciorgiem głuchych.
    func pooled(_ operation: G2MutatorPanelSettings.PoolOperation, parents: [G2Individual],
                audibility: G2AudibilityMap?, batch: () -> [G2Individual]) -> [G2Individual]
    {
        guard let size = mutatorPanel.pool(for: operation) else { return batch() }
        var pool: [G2Individual] = []
        while pool.count < size {
            pool += batch()
        }
        pool.removeLast(pool.count - size)
        if mutatorSettings.notSilent {
            let silence = silenceGuard()
            let loud = pool.filter { !silence.isSilent($0) }
            if parents.contains(where: { !silence.isSilent($0) }), loud.count >= G2Mutator.childCount {
                pool = loud
            }
        }
        return G2EngineSpace(patch: patch, genome: mutatorGenome)
            .mostDifferent(G2Mutator.childCount, from: pool, parents: parents, audibility: audibility)
    }

    public var mutatorHasBothParents: Bool {
        mutatorParents[G2Mutator.motherIndex] != nil && mutatorParents[G2Mutator.fatherIndex] != nil
    }

    private func placeParents(_ first: G2Individual?, _ second: G2Individual?) -> Bool {
        if let first { mutatorParents[G2Mutator.motherIndex] = knowingAllModules(first) }
        if let second { mutatorParents[G2Mutator.fatherIndex] = knowingAllModules(second) }
        return mutatorHasBothParents
    }

    /// Przycisk „Not silent": ciche dziecko losujemy od nowa, najwyżej `silentRetries` razy
    /// (potem zostaje ostatnie — lepiej ciche dziecko niż zawieszony przycisk). Działa tylko,
    /// gdy któryś rodzic gra wg `G2SilenceGuard`; Interpolate nie ma czego losować.
    func keepAudible(_ children: [G2Individual], parents: [G2Individual],
                     retry: () -> G2Individual) -> [G2Individual]
    {
        guard mutatorSettings.notSilent else { return children }
        let silence = silenceGuard()
        guard parents.contains(where: { !silence.isSilent($0) }) else { return children }
        return children.map { child in
            var candidate = child
            var attempts = 0
            while silence.isSilent(candidate), attempts < Self.silentRetries {
                candidate = retry()
                attempts += 1
            }
            return candidate
        }
    }

    static let silentRetries = 24

    /// „Not silent": zawory głośności na drodze do wyjścia (poziomy, filtry, obwiednie VCA…)
    /// idą w stronę ciszy najwyżej o połowę wylosowanej drogi już przy samym przycisku,
    /// a gałka skraca ten krok do zera. Pomiar 2026-10-29 (96 dzieci Randomize):
    /// cichych 21 % bez ochrony, 11 % przy połowie, 8 % przy pełnej. Punktem odniesienia
    /// jest Mother, jak przy anchorach.
    func loudnessProtection(mother: G2Individual) -> (G2Individual) -> G2Individual {
        guard mutatorSettings.notSilent else { return { $0 } }
        let amount = Self.baseLoudnessProtection
            + (1 - Self.baseLoudnessProtection) * mutatorSettings.silenceSensitivity
        let silence = silenceGuard()
        return { silence.protect($0, parent: mother, amount: amount) }
    }

    static let baseLoudnessProtection = 0.5

    /// Strażnik ciszy z progiem spod gałki „Not silent sensitivity".
    func silenceGuard() -> G2SilenceGuard {
        G2SilenceGuard(patch: patch,
                       strictness: .init(sensitivity: mutatorSettings.silenceSensitivity))
    }

    /// Wspólny ogon każdej operacji: dzieci na miejsca, do drzewa ewolucji pod rodziców
    /// (rodzic, którego drzewo jeszcze nie zna, zostaje korzeniem), focus na pierwsze
    /// i od razu je słychać — tak samo kończy każda `Get…ChildrenMolecules` oryginału
    /// (`GetFocusIndividMolecules(…, {0, 0})`). „Next Gen" zostaje przy Mother (`playing`).
    private func finishBreeding(_ children: [G2Individual], parents: [G2Individual],
                                origin: G2MutatorTree.Origin, playing: G2MutatorBox = .child(0))
    {
        for (index, child) in children.enumerated() where index < G2Mutator.childCount {
            mutatorParents[index] = child
        }
        mutatorParentCount = parents.count
        recordBreeding(children, parents: parents, origin: origin)
        mutatorSetFocus(playing)
    }

    /// Dopisuje hodowlę do drzewa ewolucji.
    private func recordBreeding(_ children: [G2Individual], parents: [G2Individual],
                                origin: G2MutatorTree.Origin)
    {
        let ids = parents.map { mutatorTree.root($0) }
        mutatorTree.breed(children, parents: ids, origin: origin)
    }

    /// Kopiuje dźwięk na miejsce rodzica — klawisze `O` (Mother) i `T` (Father).
    public func mutatorCopyToParent(_ source: G2MutatorBox, mother: Bool) {
        if mutatorDrawsAmount(source) {
            mutatorStoreHeardSound(in: mother ? .mother : .father)
            return
        }
        guard let individual = mutatorIndividual(at: source) else { return }
        beginMutatorEdit(mother ? "Copy To Mother" : "Copy To Father")
        mutatorParents[mother ? G2Mutator.motherIndex : G2Mutator.fatherIndex] = individual
    }

    // MARK: Amount axis

    /// Droga fadera Amount; `nil`, dopóki fader nie ruszył. Cel losuje się raz — fader
    /// już nie losuje, tylko przesuwa się po tej samej drodze.
    public private(set) var mutatorAxis: G2MutationAxis? {
        get { mutatorSlot.axis }
        set { mutatorSlot.axis = newValue }
    }

    /// Położenie fadera, 0…1.
    public private(set) var mutatorAxisAmount: Double {
        get { mutatorSlot.axisAmount }
        set { mutatorSlot.axisAmount = newValue }
    }

    /// Co ile najwyżej dźwięk spod fadera idzie do Norda — ruch myszy jest dużo gęstszy.
    static let axisSendInterval: Duration = .milliseconds(40)
    @ObservationIgnored private var axisFlushPending = false
    /// Czy bieżący gest fadera zapisał już swój krok undo.
    @ObservationIgnored private var axisGestureUndone = false
    /// Fader sprzed bieżącego gestu — do niego wraca ⌘Z.
    @ObservationIgnored private var axisBeforeGesture: MutatorSlot.AmountFader?

    /// Dźwięk spod fadera Amount, dopóki to on gra — nie kratka i nie fader wariacji.
    private func amountSound(slot: Int) -> G2Individual? {
        guard mutatorSlots.indices.contains(slot), variationFaders[slot] == nil,
              header(slot: slot).activeVariation == G2Patch.mutatorVariation else { return nil }
        return mutatorSlots[slot].axisSound
    }

    /// Czy słychać dźwięk spod fadera Amount.
    public var mutatorAmountPlaying: Bool {
        amountSound(slot: selectedSlot) != nil
    }

    /// Miejsce na drodze Mother → cel, w którym leży to, co słychać: pod faderem jego
    /// położenie, dla Mother 0, dla kratki będącej celem (Focus) 1. `nil`, gdy gra coś spoza
    /// tej drogi — inaczej fader pokazywałby procent poprzedniego dźwięku.
    public var mutatorAxisShownAmount: Double? {
        if mutatorAmountPlaying {
            guard let repair = mutatorSlot.repair, !repair.onAxis else { return mutatorAxisAmount }
            guard repair.amounts.isZero else { return nil }
        }
        if mutatorParents[G2Mutator.motherIndex] == nil || mutatorHighlight == .mother { return 0 }
        guard mutatorPanel.axisTarget == .focus, let focus = mutatorFocus,
              mutatorHighlight == focus, mutatorHasData(at: focus) else { return nil }
        return 1
    }

    /// W trybie Focus: czy jest kratka, do której można jechać (inna niż Mother).
    public var mutatorAxisHasTarget: Bool {
        mutatorPanel.axisTarget != .focus || focusTarget() != nil
    }

    /// Ruch fadera. Model i napis zmieniają się od razu, dźwięk dogania co `axisSendInterval`.
    public func mutatorAxisSetAmount(_ amount: Double) {
        if axisBeforeGesture == nil { axisBeforeGesture = mutatorSlot.amountFader }
        mutatorAxisAmount = min(1, max(0, amount))
        sendFaderSoon { $0.mutatorAxisFlush() }
    }

    private func sendFaderSoon(_ flush: @escaping @MainActor (PatchState) -> Void) {
        guard !axisFlushPending else { return }
        axisFlushPending = true
        let slot = selectedSlot
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: Self.axisSendInterval)
            guard let self else { return }
            guard selectedSlot == slot else {
                axisFlushPending = false
                return
            }
            flush(self)
        }
    }

    /// Koniec gestu: ostatnie położenie słychać od razu, następny gest to nowy krok undo.
    public func mutatorAxisEndGesture() {
        mutatorAxisFlush()
        axisGestureUndone = false
        axisBeforeGesture = nil
    }

    // MARK: Repair sound

    /// Where a repair slider stands: 0 as soon as anything else plays.
    public func mutatorRepairAmount(_ kind: G2SoundRepair.Kind) -> Double {
        mutatorAmountPlaying ? mutatorSlot.repair?.amounts[kind] ?? 0 : 0
    }

    /// A repair slider moves: the heard sound follows it like the Amount fader, in the dashed box.
    public func mutatorRepairSetAmount(_ kind: G2SoundRepair.Kind, _ amount: Double) {
        if axisBeforeGesture == nil { axisBeforeGesture = mutatorSlot.amountFader }
        var repair = (mutatorAmountPlaying ? mutatorSlot.repair : nil)
            ?? MutatorSlot.Repair(base: mutatorHeardSound, amounts: .init(), onAxis: mutatorAmountPlaying)
        repair.amounts[kind] = amount
        // Until the first flush nothing repaired plays, and the slider would read 0 %.
        if !mutatorAmountPlaying {
            playRepaired(repair)
            return
        }
        mutatorSlot.repair = repair
        sendFaderSoon { $0.flushRepair() }
    }

    public func mutatorRepairEndGesture() {
        flushRepair()
        axisGestureUndone = false
        axisBeforeGesture = nil
    }

    private func flushRepair() {
        axisFlushPending = false
        if mutatorAmountPlaying, let repair = mutatorSlot.repair { playRepaired(repair) }
    }

    private func playRepaired(_ repair: MutatorSlot.Repair) {
        let box = mutatorAmountPlaying ? mutatorFocus : mutatorHighlight ?? mutatorFocus
        audition(repaired(repair), focus: box, registerUndo: !axisGestureUndone, fromAmount: true, repair: repair)
        axisGestureUndone = true
    }

    private func repaired(_ repair: MutatorSlot.Repair) -> G2Individual {
        repair.amounts.isZero ? repair.base : G2SoundRepair(patch: patch, sound: repair.base).apply(repair.amounts)
    }

    /// What was repaired is saved: it is the new base and the sliders return to 0 %.
    private func settleRepair(onAxis: Bool) {
        guard mutatorAmountPlaying, let sound = mutatorSlot.axisSound, mutatorSlot.repair != nil else { return }
        mutatorSlot.repair = MutatorSlot.Repair(base: sound, amounts: .init(), onAxis: onAxis)
    }

    /// „New target" — nowy cel, fader zostaje, gdzie był.
    public func mutatorAxisNewTarget() {
        axisBeforeGesture = mutatorSlot.amountFader
        mutatorAxis = nil
        mutatorAxisEndGesture()
    }

    /// „Latch" — dźwięk spod fadera zostaje nową Mother, fader wraca na 0 %, cel ten sam.
    public func mutatorAxisLatch() {
        guard let axis = mutatorAxis, let point = amountSound(slot: selectedSlot), point != axis.origin else { return }
        beginMutatorEdit("Latch")
        recordBreeding([point], parents: [axis.origin], origin: .amount)
        mutatorParents[G2Mutator.motherIndex] = point
        mutatorAxis = G2MutationAxis(origin: point, target: axis.target, kind: axis.kind, smooth: axis.smooth)
        mutatorAxisAmount = 0
        settleRepair(onAxis: true)
    }

    /// Whether „Next Gen" has a sound to breed from: one under the fader, away from Mother.
    public var mutatorCanGoNext: Bool {
        mutatorAmountPlaying && mutatorAxisShownAmount != 0
    }

    /// „Next Gen": the heard sound becomes Mother and gets six new children at once. Mother stays
    /// lit, so the sound does not jump; the fader is back at 0 % and its next move rolls a new target.
    /// Nothing goes to Temporary Storage (Kuba 2026-12-31): the Evolution Tree and ⌘Z keep the old sounds.
    public func mutatorNextGeneration() {
        guard mutatorCanGoNext, let heard = amountSound(slot: selectedSlot) else { return }
        beginMutatorEdit("Next Generation")
        let mother = knowingAllModules(heard)
        // A sound that was only repaired has no way from Mother yet, perhaps not even a Mother.
        if let previous = mutatorAxis?.origin ?? mutatorParents[G2Mutator.motherIndex] {
            recordBreeding([mother], parents: [previous], origin: .amount)
        }
        mutatorParents[G2Mutator.motherIndex] = mother
        mutatorAxis = nil
        mutatorAxisAmount = 0
        breedMutations(of: mother, playing: .mother)
    }

    /// Pierwsza wolna kratka magazynu; `nil`, gdy wszystkie są zajęte.
    public var mutatorFreeStorage: G2MutatorBox? {
        mutatorStorage.firstIndex { $0 == nil }.map { G2MutatorBox(.storage, $0) }
    }

    /// Whether „Save" has something to save: under the fader until the lit box holds it.
    public var mutatorCanStoreInPlace: Bool {
        guard mutatorAmountPlaying, let focus = mutatorFocus else { return mutatorFreeStorage != nil }
        return mutatorDrawsAmount(focus)
    }

    /// „Save": the sound of the fader goes to the box that changes with it (Kuba 2026-12-31).
    /// With no such box it goes to Temporary Storage, like `S`.
    public func mutatorStoreInPlace() {
        guard mutatorCanStoreInPlace else { return }
        if mutatorAmountPlaying, let focus = mutatorFocus {
            mutatorStoreHeardSound(in: focus)
        } else {
            mutatorAxisStore()
        }
    }

    /// Klawisz `S` — to, co słychać, do pierwszej wolnej kratki magazynu.
    public func mutatorAxisStore() {
        if let free = mutatorFreeStorage { mutatorStoreHeardSound(in: free) }
    }

    /// Przykłada dźwięk z bieżącego położenia fadera do bufora odsłuchu.
    func mutatorAxisFlush() {
        axisFlushPending = false
        guard let axis = preparedAxis() else { return }
        let point = axis.point(at: mutatorAxisAmount, genome: mutatorGenome, anchoring: mutatorAnchoring())
        // In a window just opened nothing was clicked yet, but the playing variation is lit.
        let box = axis.kind == .focus || mutatorAmountPlaying ? mutatorFocus : mutatorHighlight ?? mutatorFocus
        // Repair sliders stay on top of the moving fader.
        var repair = mutatorAmountPlaying ? mutatorSlot.repair : nil
        repair?.base = point
        repair?.onAxis = true
        audition(repair.map(repaired) ?? point, focus: box, registerUndo: !axisGestureUndone, fromAmount: true,
                 repair: repair)
        axisGestureUndone = true
    }

    /// Oś dla obecnej Mother i obecnego trybu celu — stara, jeśli dalej pasuje, inaczej nowa.
    private func preparedAxis() -> G2MutationAxis? {
        if mutatorParents[G2Mutator.motherIndex] == nil {
            beginMutatorEdit("Amount")
            mutatorParents[G2Mutator.motherIndex] = currentIndividual()
        }
        guard let mother = mutatorParents[G2Mutator.motherIndex] else { return nil }
        let kind = mutatorPanel.axisTarget
        let smooth = mutatorPanel.smoothAxis
        if kind == .focus {
            guard let picked = focusTarget() else { return nil }
            let target = smooth.hold(picked, at: mother, genome: mutatorGenome)
            if mutatorAxis?.origin != mother || mutatorAxis?.target != target
                || mutatorAxis?.kind != kind || mutatorAxis?.smooth != smooth
            {
                mutatorAxis = G2MutationAxis(origin: mother, target: target, kind: kind, smooth: smooth)
            }
            return mutatorAxis
        }
        if let axis = mutatorAxis, axis.origin == mother, axis.kind == kind, axis.smooth == smooth {
            return axis
        }
        var generator = SystemRandomNumberGenerator()
        let audibility = mutatorAudibility(of: mother)
        let target = kind == .random
            ? G2Mutator.randomize(base: mother, genome: mutatorGenome, locks: mutatorLocks, audibility: audibility,
                                  groups: mutatorPanel.groupWeights, using: &generator)[0]
            : G2Mutator.mutateOnce(parent: mother, genome: mutatorGenome, settings: mutatorSettings,
                                   locks: mutatorLocks, audibility: audibility, groups: mutatorPanel.groupWeights,
                                   using: &generator)
        mutatorAxis = G2MutationAxis(origin: mother, target: smooth.hold(target, at: mother,
                                                                         genome: mutatorGenome),
                                     kind: kind, smooth: smooth)
        return mutatorAxis
    }

    private func focusTarget() -> G2Individual? {
        guard let focus = mutatorFocus, focus != .mother else { return nil }
        return mutatorIndividual(at: focus)
    }

    // MARK: Family → Variations

    /// Rząd magazynu, do którego pójdzie rodzina — pierwszy całkiem pusty; `nil`, gdy
    /// każdy ma coś w środku (wtedy najpierw „x").
    public var mutatorFamilyRow: Int? {
        (0 ..< G2Mutator.storageCount / G2VariationFamily.count).first { row in
            (0 ..< G2VariationFamily.count).allSatisfy { mutatorStorage[row * G2VariationFamily.count + $0] == nil }
        }
    }

    /// „Make family" — osiem dźwięków od Mother do celu fadera Amount w pustym rzędzie
    /// magazynu. Do V1–V8 idą dopiero przyciskiem `v` przy rzędzie (reguła 2 w
    /// Docs/mutator/plan-ui): same wariacje, Init i bufor odsłuchu nic o tym nie wiedzą.
    ///
    /// Pierwsza rodzina jedzie po drodze, którą właśnie słychać pod faderem; potem cel
    /// jest zużyty — następne kliknięcie (i następny ruch fadera) losuje nowy, inaczej
    /// trzy kliknięcia dałyby trzy takie same rzędy. W trybie Focus cel to kratka, więc
    /// rodzina jest z natury powtarzalna.
    public func mutatorMakeFamily() {
        guard let row = mutatorFamilyRow, let axis = preparedAxis() else { return }
        let space = G2EngineSpace(patch: patch, genome: mutatorGenome)
        let audibility = mutatorAudibility(of: axis.origin)
        let sounds = G2VariationFamily.sounds(axis: axis, spacing: mutatorPanel.familySpacing,
                                              genome: mutatorGenome, anchoring: mutatorAnchoring())
        { space.distance($0, $1, audibility: audibility) }
        beginMutatorEdit("Make Family")
        recordBreeding(sounds, parents: [axis.origin], origin: .family)
        for (column, sound) in sounds.enumerated() {
            mutatorStorage[row * G2VariationFamily.count + column] = sound
        }
        if axis.kind != .focus { mutatorAxis = nil }
    }

    // MARK: Compare (A/B)

    /// Strona porównania A/B: A to Mother (albo Father), B kratka wybrana ⌘-klikiem.
    public enum CompareSide: Sendable {
        case a, b
    }

    private var compareBox: G2MutatorBox? {
        get { mutatorSlot.compareBox }
        set { mutatorSlot.compareBox = newValue }
    }

    /// Przełącznik „A = Father" z panelu; liczy się tylko, gdy Father ma dźwięk.
    public var mutatorCompareAgainstFather: Bool {
        get { mutatorSlot.compareAgainstFather }
        set { mutatorSlot.compareAgainstFather = newValue }
    }

    /// Kratka „A": Mother, albo Father, gdy tak ustawiono i Father nie jest pusty.
    public var mutatorCompareA: G2MutatorBox {
        mutatorCompareAgainstFather && mutatorHasData(at: .father) ? .father : .mother
    }

    /// Kratka „B". Zostaje, gdy zwykłe kliknięcia wędrują po innych kratkach; znika, gdy
    /// kratka opustoszeje (Delete, przeniesienie, „x", undo) albo stanie się stroną A.
    public var mutatorCompare: G2MutatorBox? {
        guard let box = compareBox, box != mutatorCompareA, mutatorHasData(at: box) else { return nil }
        return box
    }

    /// Co gra w tej chwili: A, B albo `nil`, gdy słychać coś innego.
    public var mutatorComparePlaying: CompareSide? {
        guard let compare = mutatorCompare, !mutatorAmountPlaying else { return nil }
        if mutatorFocus == compare { return .b }
        return mutatorFocus == mutatorCompareA ? .a : nil
    }

    /// ⌘-klik w kratkę: zostaje „B" i od razu ją słychać. Pusta Mother bierze bieżący
    /// dźwięk, żeby „A" zawsze było czym grać.
    public func mutatorSetCompare(_ box: G2MutatorBox) {
        guard box != .mother, mutatorHasData(at: box) else { return }
        if mutatorParents[G2Mutator.motherIndex] == nil {
            beginMutatorEdit("Compare")
            mutatorParents[G2Mutator.motherIndex] = currentIndividual()
        }
        compareBox = box
        mutatorSetFocus(box)
    }

    /// Przyciski A / B w panelu.
    public func mutatorComparePlay(_ side: CompareSide) {
        guard let compare = mutatorCompare else { return }
        mutatorSetFocus(side == .a ? mutatorCompareA : compare)
    }

    /// Przycisk A: gra stronę A, a gdy Father ma dźwięk, najpierw przełącza A na drugiego
    /// rodzica — klikanie w kółko daje Mother, Father, Mother…
    public func mutatorCompareSwitchA() {
        guard mutatorCompare != nil else { return }
        if mutatorHasData(at: .father) { mutatorCompareAgainstFather.toggle() }
        mutatorComparePlay(.a)
    }

    /// Spacja: druga strona niż ta, która gra; gdy gra coś innego — najpierw B.
    public func mutatorCompareToggle() {
        guard mutatorCompare != nil else { return }
        mutatorComparePlay(mutatorComparePlaying == .b ? .a : .b)
    }

    // MARK: Tree

    /// Węzeł drzewa, który gra spoza kratek okna (klik w drzewo); kratka z focusem
    /// ma pierwszeństwo, więc gaśnie przy każdej zmianie focusu.
    private var treePlayingNode: G2MutatorTree.NodeID? {
        get { mutatorSlot.treePlayingNode }
        set { mutatorSlot.treePlayingNode = newValue }
    }

    /// Który węzeł drzewa słychać: dźwięk kratki z focusem, a bez focusu — węzeł
    /// kliknięty w drzewie. `nil`, gdy gra coś, czego drzewo nie zna (fader w pół drogi).
    public var mutatorTreePlaying: G2MutatorTree.NodeID? {
        if let focus = mutatorFocus {
            return mutatorIndividual(at: focus).flatMap { mutatorTree.node(of: $0) }
        }
        return treePlayingNode
    }

    /// Kierunek ⌥ + strzałki: chodzenie po drzewie uchem.
    public enum TreeStep: Sendable {
        case up, down, left, right
    }

    /// Klik w kratkę drzewa. Gdy dźwięk siedzi w którejś kratce okna, to ona dostaje
    /// focus (żeby siatka pokazywała to samo); inaczej gra wprost z drzewa, a siatka
    /// nie świeci niczym.
    public func mutatorPlay(node: G2MutatorTree.NodeID) {
        guard mutatorTree.contains(node) else { return }
        if let box = mutatorBoxes(of: node).first {
            mutatorSetFocus(box)
            return
        }
        treePlayingNode = node
        audition(mutatorTree.sound(of: node))
    }

    /// ⌥↑ rodzic, ⌥↓ pierwsze dziecko najnowszej miotki, ⌥←/→ rodzeństwo.
    public func mutatorTreeStep(_ step: TreeStep) {
        guard let current = mutatorTreePlaying ?? mutatorTree.roots.last else { return }
        let target: G2MutatorTree.NodeID?
        switch step {
        case .up: target = mutatorTree.parent(of: current)
        case .down: target = mutatorTree.latestChild(of: current)
        case .left, .right:
            let siblings = mutatorTree.siblings(of: current)
            guard let index = siblings.firstIndex(of: current) else { return }
            let next = index + (step == .right ? 1 : -1)
            target = siblings.indices.contains(next) ? siblings[next] : nil
        }
        if let target { mutatorPlay(node: target) }
    }

    /// Dźwięk z drzewa do kratki okna: Mother, Father, magazyn albo wariacja (jak
    /// przeciągnięcie kratki na kratkę, ale z drzewa zawsze kopiuje).
    public func mutatorCopy(node: G2MutatorTree.NodeID, to box: G2MutatorBox) {
        guard mutatorTree.contains(node) else { return }
        let sound = mutatorTree.sound(of: node)
        if box.kind == .variations {
            guard box.index < 8 else { return }
            beginMutatorEdit("Copy To Variation")
            writeIndividualToVariation(keepingHeldModules(sound), variation: box.index)
            return
        }
        beginMutatorEdit("Copy Sound")
        setBox(box, to: sound)
    }

    /// Menu kratki drzewa: do pierwszej wolnej kratki magazynu.
    public func mutatorStore(node: G2MutatorTree.NodeID) {
        guard let free = mutatorStorage.firstIndex(where: { $0 == nil }) else { return }
        mutatorCopy(node: node, to: G2MutatorBox(.storage, free))
    }

    /// To, co słychać w oglądanym slocie: fader Amount, fader wariacji, kratka, węzeł drzewa
    /// albo grająca wariacja.
    public var mutatorHeardSound: G2Individual {
        if let sound = amountSound(slot: selectedSlot) { return sound }
        if activeVariationFader(slot: selectedSlot) == nil {
            if let sound = mutatorHighlight.flatMap({ mutatorIndividual(at: $0) }) { return sound }
            if mutatorFocus == nil, let node = treePlayingNode { return mutatorTree.sound(of: node) }
        }
        return currentIndividual()
    }

    /// Czy „Save Sound Here” coś zmieni: słychać fader albo inną kratkę niż wskazana.
    public func mutatorCanStoreHeardSound(in box: G2MutatorBox) -> Bool {
        guard box.kind != .variations || box.index < G2Patch.initVariation else { return false }
        return mutatorAmountPlaying || activeVariationFader(slot: selectedSlot) != nil
            || mutatorHighlight != box || !mutatorHasData(at: box)
    }

    /// Menu kratki ▸ „Save Sound Here” (prośby Kuby 2026-11-04 i 2026-12-31): to, co słychać,
    /// do dowolnej kratki — magazyn, rodzic, dziecko albo wariacja.
    ///
    /// Spod fadera Amount do kratki zapalonej przy celu Focus: gra odtąd ona i jest nowym
    /// celem. Do Mother: to samo co „Latch”.
    public func mutatorStoreHeardSound(in box: G2MutatorBox) {
        let slot = selectedSlot
        guard slots.indices.contains(slot), mutatorCanStoreHeardSound(in: box) else { return }
        if box.kind == .variations {
            if activeVariationFader(slot: slot) != nil {
                storeVariationFaderSound(to: box.index, slot: slot)
            } else {
                let sound = keepingHeldModules(mutatorHeardSound)
                let lit = mutatorAmountPlaying && box == mutatorFocus
                // ⌘Z brings back the fader together with the variation.
                if lit { beginMutatorEdit("Save Sound") }
                writeIndividualToVariation(sound, variation: box.index)
                if lit { settleAfterSaving() }
            }
            return
        }
        let fromAmount = mutatorAmountPlaying
        if fromAmount, box == .mother, mutatorAxis != nil {
            mutatorAxisLatch()
            return
        }
        let sound = mutatorHeardSound
        beginMutatorEdit("Save Sound")
        if fromAmount, let axis = mutatorAxis {
            recordBreeding([sound], parents: [mutatorSlot.repair.flatMap { $0.onAxis ? nil : $0.base } ?? axis.origin],
                           origin: .amount)
        } else if fromAmount, let repair = mutatorSlot.repair {
            recordBreeding([sound], parents: [repair.base], origin: .amount)
        }
        setBox(box, to: sound)
        // With a rolled target the fader plays on where it stands.
        if fromAmount, box == mutatorFocus { settleAfterSaving() }
    }

    /// The lit box holds now what is heard. A repaired sound that is not on the way of the
    /// fader, or one that was the target, is from now on simply the box.
    private func settleAfterSaving() {
        let onAxis = mutatorSlot.repair?.onAxis ?? true
        if mutatorFocus?.kind == .variations {
            if onAxis, mutatorAxis?.kind == .focus { mutatorAxisAmount = 1 }
            settleRepair(onAxis: onAxis)
        } else if !onAxis || mutatorAxis?.kind == .focus {
            mutatorSlot.axisSound = nil
            mutatorSlot.repair = nil
        } else {
            settleRepair(onAxis: true)
        }
    }

    /// Kratki okna, w których siedzi dźwięk węzła — znaczki `M`, `F`, `1`…`6`, `S`
    /// na kratkach drzewa. Wariacji nie sprawdzamy: drzewo trzyma ułamki, patch bajty.
    public func mutatorBoxes(of node: G2MutatorTree.NodeID) -> [G2MutatorBox] {
        guard mutatorTree.contains(node) else { return [] }
        var boxes: [G2MutatorBox] = []
        for index in mutatorParents.indices where mutatorParents[index].map({ mutatorTree.node(of: $0) }) == node {
            boxes.append(G2MutatorBox(.parents, index))
        }
        for index in mutatorStorage.indices where mutatorStorage[index].map({ mutatorTree.node(of: $0) }) == node {
            boxes.append(G2MutatorBox(.storage, index))
        }
        return boxes
    }

    // MARK: Focus

    /// Klik w kratkę. Kratka wariacji przełącza wariację patcha (jak przycisk
    /// wariacji na Nordzie); każda inna trafia do **bufora mutatora** i od razu ją
    /// słychać — żadna z ośmiu zapisanych wariacji się przy tym nie rusza.
    public func mutatorSetFocus(_ box: G2MutatorBox?) {
        treePlayingNode = nil
        guard let box else {
            mutatorFocus = nil
            return
        }
        if box.kind == .variations {
            mutatorFocus = box
            selectVariation(box.index)
            return
        }
        guard let individual = mutatorIndividual(at: box) else { return }
        audition(individual, focus: box)
    }

    /// Zmiana brzmienia, gdy slot gra z bufora odsłuchu, trafia też do kratki z focusem
    /// — jak `SetParamValue` i `SetMorphDelta` oryginału: gałki modułów, ustawienia
    /// patcha (Octave Shift, Vol, Glide…) i morfy, z edytora i z Norda. Bez tego kratka
    /// pamiętała dźwięk sprzed zmiany i wracał on przy następnym kliknięciu w nią.
    private func storeInFocusedBox(slot: Int, variation: Int, _ change: (inout G2Individual) -> Void) {
        guard variation == G2Patch.mutatorVariation, mutatorSlots.indices.contains(slot) else { return }
        // The box of the slot that changed, which need not be the shown one.
        let mutator = mutatorSlots[slot]
        // Pod faderem Amount gra dźwięk spoza kratek — zmiana należy do niego, nie do celu.
        if var sound = amountSound(slot: slot) {
            change(&sound)
            mutator.axisSound = sound
            // The repair sliders count from the turned knob.
            if var repair = mutator.repair {
                change(&repair.base)
                mutator.repair = repair
            }
            return
        }
        guard let box = playingBox(slot: slot) else { return }
        let path: ReferenceWritableKeyPath<MutatorSlot, [G2Individual?]> =
            box.kind == .parents ? \.parents : \.storage
        guard mutator[keyPath: path].indices.contains(box.index),
              var sound = mutator[keyPath: path][box.index] else { return }
        change(&sound)
        mutator[keyPath: path][box.index] = sound
    }

    /// Rodzic, dziecko albo kratka magazynu, której dźwięk slot ma w buforze. `nil`, gdy
    /// buforem rządzi fader wariacji — wtedy nie gra żadna kratka.
    private func playingBox(slot: Int) -> G2MutatorBox? {
        guard mutatorSlots.indices.contains(slot), variationFaders[slot] == nil,
              let focus = mutatorSlots[slot].focus,
              focus.kind != .variations else { return nil }
        return focus
    }

    /// Pierwszy krok cofnięcia zmiany zrobionej przy słuchanej kratce: z powrotem do niej.
    /// Wybór wariacji z kratki nie ma własnego kroku undo (#135), więc bez tego ⌘Z
    /// wpisywało dawną wartość w wybraną wariację zamiast w kratkę.
    private func returningToAudition(slot: Int) -> (PatchState) -> Void {
        if let sound = amountSound(slot: slot) {
            let (box, repair) = (mutatorSlots[slot].focus, mutatorSlots[slot].repair)
            return { state in state.resumeAmount(sound, focus: box, repair: repair, slot: slot) }
        }
        guard let box = playingBox(slot: slot),
              slots[slot].activeVariation == G2Patch.mutatorVariation else { return { _ in } }
        return { state in state.resumeAudition(box, slot: slot) }
    }

    private func resumeAmount(_ sound: G2Individual, focus: G2MutatorBox?, repair: MutatorSlot.Repair?, slot: Int) {
        if selectedSlot != slot { selectedSlot = slot }
        guard amountSound(slot: slot) == nil else { return }
        audition(sound, focus: focus, registerUndo: false, fromAmount: true, repair: repair)
    }

    private func resumeAudition(_ box: G2MutatorBox, slot: Int) {
        if selectedSlot != slot { selectedSlot = slot }
        guard playingBox(slot: slot) != box || slots[slot].activeVariation != G2Patch.mutatorVariation,
              let sound = mutatorIndividual(at: box) else { return }
        treePlayingNode = nil
        audition(sound, focus: box, registerUndo: false)
    }

    /// Kratka uzupełniona o moduły dodane do patcha po jej powstaniu — z ich bieżącymi
    /// wartościami, jak `AddModule` oryginału. Bez tego Mutate i Randomize
    /// pomijały taki moduł w całości, bo rodzic nie miał jego parametrów.
    private func knowingAllModules(_ individual: G2Individual) -> G2Individual {
        let genome = mutatorGenome
        guard genome.genes.contains(where: { individual[$0.key] == nil }) else { return individual }
        let current = currentIndividual()
        var result = individual
        for gene in genome.genes where result[gene.key] == nil {
            result[gene.key] = current[gene.key]
        }
        return result
    }

    /// Kratka zapalona w oknie mutatora — to, co gra oglądany slot. Gra wariację: zapalona
    /// ta sama kratka co w górnym pasku, także w świeżo otwartym oknie. Gra bufor
    /// odsłuchu: kratka, z której ten dźwięk przyszedł.
    ///
    /// The playing variation comes from the slot itself, so a newly shown slot lights its own (#145).
    public var mutatorHighlight: G2MutatorBox? {
        // Nagłówek, nie `patch` — kratki czytają to w `body`, a `patch` zmienia się
        // przy każdym ruchu gałki (canvas-performance).
        let variation = header(slot: selectedSlot).activeVariation
        if (0 ... 7).contains(variation) { return G2MutatorBox(.variations, variation) }
        // Bufor gra dźwięk spod fadera wariacji, nie z żadnej kratki.
        if variationFaders[selectedSlot] != nil { return nil }
        // Ani wariacji: spod fadera Amount gra dźwięk pomiędzy, a wariacja jest tylko jego celem.
        return mutatorFocus?.kind == .variations ? nil : mutatorFocus
    }

    /// Czy kratka świeci: `mutatorHighlight`, a w trakcie przejścia fadera także kratka
    /// wariacji, na której kropce stoi suwak — od razu, nie dopiero po puszczeniu myszy
    /// (prośba Kuby 2026-11-04); pominięte kopie razem ze swoim przystankiem, jak w belce.
    public func mutatorLit(_ box: G2MutatorBox) -> Bool {
        if mutatorHighlight == box || (box == mutatorFocus && mutatorAmountPlaying) { return true }
        guard box.kind == .variations else { return false }
        return variationFaderWeight(of: box.index, slot: selectedSlot).map { $0 >= 1 } ?? false
    }

    /// Czy patch gra w tej chwili z bufora mutatora — wtedy żaden przycisk wariacji
    /// nie jest zapalony, tak samo jak w oryginale.
    public var isAuditioningMutation: Bool {
        // Nagłówek, nie `patch`: czyta to pas wariacji w `body`, a ruch gałki zmienia
        // `patch`, nie numer wariacji (canvas-performance).
        header(slot: selectedSlot).activeVariation == G2Patch.mutatorVariation
    }

    /// Wkłada dźwięk do **dziesiątego zestawu parametrów** (`G2Patch.mutatorVariation`)
    /// i przełącza na niego patch. Tak robi oryginał: `GetFocusIndividMolecules` zrzuca
    /// wartości do zestawu 9 i wysyła Param Setting Focus(9), czyli `0x6A` z numerem 9
    /// — dlatego przesłuchiwanie dzieci nie niszczy ośmiu zapisanych wariacji, a Init
    /// (zestaw 8) zostaje Initem.
    ///
    /// Bufor nie idzie do pliku: zapis wysyła dziewięć zestawów, a numer aktywnej
    /// wariacji przycina do 0…7.
    ///
    /// Fader „Amount axis" woła to wiele razy w jednym geście: undo zapisuje tylko
    /// pierwszy krok.
    ///
    /// `focus` — kratka, z której dźwięk przyszedł (`nil` = spoza kratek). Cofnięcie
    /// przywraca poprzednią razem z dźwiękiem, jak molekuła Set Marker oryginału.
    ///
    /// `fromAmount` — dźwięk spod fadera Amount, więc `focus` jest tylko jego celem.
    func audition(_ individual: G2Individual, focus: G2MutatorBox? = nil, registerUndo: Bool = true,
                  fromAmount: Bool = false, repair: MutatorSlot.Repair? = nil)
    {
        let slot = selectedSlot
        guard slots.indices.contains(slot) else { return }
        let buffer = G2Patch.mutatorVariation
        let previousVariation = slots[slot].description.variation
        let previousSound = G2Mutator.individual(from: slots[slot], variation: buffer,
                                                 genome: mutatorGenome)

        let previousFocus = mutatorFocus
        let previousFader = axisBeforeGesture ?? mutatorSlot.amountFader
        mutatorFocus = focus
        mutatorSlot.axisSound = fromAmount ? individual : nil
        mutatorSlot.repair = repair
        // Bufor przejmuje Mutator — fader wariacji przestaje w nim grać.
        variationFaders[slot] = nil
        slots[slot].apply(keepingHeldModules(individual), variation: buffer)
        slots[slot].setActiveVariation(buffer)

        if registerUndo {
            undoManager.registerUndo(withTarget: self) { target in
                target.restoreAudition(previousSound, variation: previousVariation, slot: slot,
                                       focus: previousFocus, fader: previousFader)
            }
            undoManager.setActionName("Mutator")
        }

        sendMutatorBuffer(slot: slot, variation: buffer)
    }

    private func restoreAudition(_ sound: G2Individual, variation: Int, slot: Int, focus: G2MutatorBox?,
                                 fader: MutatorSlot.AmountFader)
    {
        guard slots.indices.contains(slot) else { return }
        // The sound is read with the genome of the shown slot, so the undone one comes first.
        if selectedSlot != slot { selectedSlot = slot }
        let buffer = G2Patch.mutatorVariation
        let redoSound = G2Mutator.individual(from: slots[slot], variation: buffer,
                                             genome: mutatorGenome)
        let redoVariation = slots[slot].description.variation
        let redoFocus = mutatorSlots[slot].focus
        let redoFader = mutatorSlots[slot].amountFader
        slots[slot].apply(sound, variation: buffer)
        slots[slot].setActiveVariation(variation)
        mutatorSlots[slot].focus = focus
        mutatorSlots[slot].amountFader = fader
        mutatorSlots[slot].treePlayingNode = nil
        undoManager.registerUndo(withTarget: self) { target in
            target.restoreAudition(redoSound, variation: redoVariation, slot: slot, focus: redoFocus,
                                   fader: redoFader)
        }
        undoManager.setActionName("Mutator")
        sendMutatorBuffer(slot: slot, variation: variation)
    }

    /// Bufor odsłuchu do urządzenia — **zawsze w całości, jedną paczką**, jak molekuła
    /// Muta Param Dump oryginału: wartości obu obszarów, ustawienia patcha i mapa
    /// morfów zestawu 9, a po nich `0x6A` z jego numerem.
    ///
    /// Do 2026-09-22 szło to parametr po parametrze: pierwsze przesłuchanie wysyłało
    /// kilkaset komend `0x40`, a każde następne **tylko różnice** — więc jedna zgubiona
    /// ramka zostawała rozbieżnością do końca sesji (zgłoszenie „Mother brzmi inaczej
    /// niż ta sama wariacja") → [[Docs/usb/mutator-dump]], [[Docs/context/bug-history]] #109.
    /// Zrzut naprawia się sam: każde przesłuchanie niesie komplet.
    ///
    /// Gdy mostu przesłuchania nikt nie podłączył (testy, brak urządzenia), zostaje samo
    /// przełączenie zestawu — tak samo jak przy kliknięciu w kratkę wariacji.
    private func sendMutatorBuffer(slot: Int, variation: Int) {
        if let onMutatorAudition {
            onMutatorAudition(slot, slots[slot], variation)
        } else {
            onVariationChange?(slot, variation)
        }
    }

    /// Wartości bieżącej wariacji jako osobnik — punkt wyjścia, gdy Mother jest pusta.
    public func currentIndividual() -> G2Individual {
        G2Mutator.individual(from: patch, variation: patch.activeVariation, genome: mutatorGenome)
    }

    /// Dźwięk z kratki albo z drzewa w drodze do patcha: moduły wyłączone z mutacji
    /// ręcznie zostają takie, jakie grają teraz — kratka mogła je zapamiętać sprzed zmiany.
    private func keepingHeldModules(_ individual: G2Individual) -> G2Individual {
        let genome = mutatorGenome
        // Bez takich parametrów nie ma czego podmieniać — i nie budujemy osobnika
        // z patcha, bo kratki rysują się przy każdym ruchu gałki.
        guard genome.genes.contains(where: { $0.moduleHeld || $0.variationLocked }) else { return individual }
        return G2Mutator.keepingHeldModules(individual, from: currentIndividual(), genome: genome)
    }

    // MARK: Przenoszenie między kratkami

    /// Przeciągnięcie kratki na kratkę. W magazynie tymczasowym dźwięk się
    /// PRZENOSI, wszędzie indziej KOPIUJE — jak Muta Background dialog (EndDrag).
    public func mutatorDrag(from source: G2MutatorBox, to destination: G2MutatorBox) {
        guard source != destination else { return }
        if mutatorDrawsAmount(source) {
            mutatorStoreHeardSound(in: destination)
            return
        }
        guard let individual = mutatorIndividual(at: source) else { return }
        if destination.kind == .variations {
            guard destination.index < 8 else { return }
            beginMutatorEdit("Copy To Variation")
            // Kratka wariacji jest czytana z patcha na bieżąco — nie ma w niej nic starego.
            writeIndividualToVariation(source.kind == .variations ? individual : keepingHeldModules(individual),
                                       variation: destination.index)
            return
        }
        beginMutatorEdit("Move Sound")
        setBox(destination, to: individual)
        if source.kind == .storage, destination.kind == .storage {
            setBox(source, to: nil)
        }
    }

    /// Kratka → pierwsza wolna kratka magazynu (klawisz `S`).
    public func mutatorStore(_ source: G2MutatorBox) {
        if mutatorDrawsAmount(source) {
            mutatorAxisStore()
            return
        }
        guard let individual = mutatorIndividual(at: source),
              let free = mutatorStorage.firstIndex(where: { $0 == nil }) else { return }
        beginMutatorEdit("Save Sound")
        mutatorStorage[free] = individual
    }

    public func mutatorDelete(_ box: G2MutatorBox) {
        guard box.kind != .variations else { return }
        beginMutatorEdit("Delete Sound")
        setBox(box, to: nil)
    }

    /// Przycisk „x" z prawej strony rzędu magazynu.
    public func mutatorClearStorageRow(_ row: Int) {
        beginMutatorEdit("Clear Row")
        for column in 0 ..< 8 {
            let index = row * 8 + column
            if mutatorStorage.indices.contains(index) { mutatorStorage[index] = nil }
        }
    }

    /// Przycisk „v" z prawej strony rzędu magazynu — rząd ląduje w ośmiu wariacjach.
    public func mutatorCopyStorageRowToVariations(_ row: Int) {
        let slot = selectedSlot
        guard slots.indices.contains(slot) else { return }
        let before = slots[slot]
        let playing = currentIndividual()
        var written: [Int] = []
        for column in 0 ..< 8 {
            let index = row * 8 + column
            guard mutatorStorage.indices.contains(index),
                  let individual = mutatorStorage[index] else { continue }
            slots[slot].apply(G2Mutator.keepingHeldModules(individual, from: playing, genome: mutatorGenome),
                              variation: column)
            written.append(column)
        }
        guard !written.isEmpty else { return }
        slots[slot].syncParametersToActiveVariation()
        registerVariationsUndo(before, slot: slot, variations: written)
        undoManager.setActionName("Copy Row To Variations")
        onVariationDump?(slot, slots[slot], written)
    }

    func writeIndividualToVariation(_ individual: G2Individual, variation: Int) {
        let slot = selectedSlot
        guard slots.indices.contains(slot) else { return }
        let before = slots[slot]
        slots[slot].apply(individual, variation: variation)
        slots[slot].syncParametersToActiveVariation()
        registerVariationsUndo(before, slot: slot, variations: [variation])
        undoManager.setActionName("Copy To Variation")
        onVariationDump?(slot, slots[slot], [variation])
    }

    /// What the click being handled does next gets a ⌘Z of its own. Something has to follow, or that step is empty.
    public func startNewUndoStep() {
        guard undoManager.groupsByEvent, undoManager.groupingLevel == 1 else { return }
        undoManager.endUndoGrouping()
        undoManager.beginUndoGrouping()
    }

    /// Other values in several variations at once; `patch` is the slot with nothing else changed. One ⌘Z. The device
    /// gets each variation as one message.
    public func replaceVariations(_ variations: [Int], with patch: G2Patch, slot: Int, actionName: String) {
        guard slots.indices.contains(slot), !variations.isEmpty else { return }
        let before = slots[slot]
        var new = patch
        new.syncParametersToActiveVariation()
        guard new != before else { return }
        slots[slot] = new
        registerVariationsUndo(before, slot: slot, variations: variations)
        undoManager.setActionName(actionName)
        onVariationDump?(slot, new, variations)
    }

    /// Cofnięcie zapisu do wariacji: patch wraca ze zdjęcia, a urządzenie dostaje dawne
    /// wartości tych samych zestawów — `restorePatch` wysłałby tylko różnicę struktury,
    /// czyli nic. Grająca wariacja zostaje ta sama — zapis jej nie przełączał, a do
    /// urządzenia idą same wartości (#135).
    private func registerVariationsUndo(_ snapshot: G2Patch, slot: Int, variations: [Int]) {
        undoManager.registerUndo(withTarget: self) { target in
            guard target.slots.indices.contains(slot) else { return }
            let current = target.slots[slot]
            var restored = snapshot
            restored.setActiveVariation(current.activeVariation)
            target.slots[slot] = restored
            target.registerVariationsUndo(current, slot: slot, variations: variations)
            target.onVariationDump?(slot, restored, variations)
        }
    }

    private func setBox(_ box: G2MutatorBox, to individual: G2Individual?) {
        switch box.kind {
        case .parents:
            if mutatorParents.indices.contains(box.index) { mutatorParents[box.index] = individual }
        case .storage:
            if mutatorStorage.indices.contains(box.index) { mutatorStorage[box.index] = individual }
        case .variations:
            break
        }
    }

    // MARK: Wyłączanie modułów z mutacji

    /// `Exclude From Mutations` z menu pod prawym przyciskiem na module.
    public func setModulesExcludedFromMutation(_ ids: Set<Int>, excluded: Bool) {
        let slot = selectedSlot
        guard slots.indices.contains(slot), !ids.isEmpty else { return }
        let before = slots[slot]
        for index in slots[slot].voiceModules.indices where ids.contains(slots[slot].voiceModules[index].id) {
            slots[slot].voiceModules[index].excludedFromMutation = excluded
        }
        for index in slots[slot].fxModules.indices where ids.contains(slots[slot].fxModules[index].id) {
            slots[slot].fxModules[index].excludedFromMutation = excluded
        }
        undoManager.registerUndo(withTarget: self) { target in
            target.restorePatch(before, slot: slot)
        }
        undoManager.setActionName("Exclude From Mutations")
    }

    public func isModuleExcludedFromMutation(_ id: Int) -> Bool {
        patch.voiceModules.first { $0.id == id }?.excludedFromMutation
            ?? patch.fxModules.first { $0.id == id }?.excludedFromMutation
            ?? false
    }

    // MARK: Undo zawartości kratek

    /// Kratki mutatora są stanem sesji, nie patcha — cofamy je własnym zapisem.
    private func beginMutatorEdit(_ name: String) {
        let parents = mutatorParents
        let storage = mutatorStorage
        let focus = mutatorFocus
        let parentCount = mutatorParentCount
        let fader = axisBeforeGesture ?? mutatorSlot.amountFader
        let slot = selectedSlot
        undoManager.registerUndo(withTarget: self) { target in
            if target.selectedSlot != slot { target.selectedSlot = slot }
            target.restoreMutatorBoxes(parents: parents, storage: storage,
                                       focus: focus, parentCount: parentCount, fader: fader, name: name)
        }
        undoManager.setActionName(name)
        // Kratki poznają moduły dodane od ich powstania; po zapisie undo, więc
        // cofnięcie wraca do kratek sprzed uzupełnienia.
        mutatorParents = mutatorParents.map { $0.map(knowingAllModules) }
        mutatorStorage = mutatorStorage.map { $0.map(knowingAllModules) }
    }

    private func restoreMutatorBoxes(parents: [G2Individual?], storage: [G2Individual?],
                                     focus: G2MutatorBox?, parentCount: Int,
                                     fader: MutatorSlot.AmountFader, name: String)
    {
        beginMutatorEdit(name)
        mutatorParents = parents
        mutatorStorage = storage
        mutatorFocus = focus
        mutatorParentCount = parentCount
        mutatorSlot.amountFader = fader
    }

    /// Counts the patches each slot has held, for what a window remembers about the modules of one.
    @ObservationIgnored public private(set) var patchGenerations = Array(repeating: 0, count: PatchState.slotTotal)

    /// A whole performance was replaced: every slot's breeding belonged to other modules.
    public func clearMutations() {
        patchGenerations = patchGenerations.map { $0 + 1 }
        mutatorSlots.forEach { $0.clear() }
        cachedGenome = nil
    }

    /// One patch was replaced: only its slot's Mutator goes, the others keep theirs.
    private func clearMutations(slot: Int) {
        if patchGenerations.indices.contains(slot) { patchGenerations[slot] += 1 }
        guard mutatorSlots.indices.contains(slot) else { return }
        mutatorSlots[slot].clear()
        cachedGenome = nil
    }

    /// A patch read back from the synth with the same modules is the same patch, so its Mutator
    /// stays; other modules mean another patch was loaded on the synth.
    private func clearMutations(slot: Int, ifReplacing old: G2Patch, with new: G2Patch) {
        let layout = { (patch: G2Patch) in
            [PatchArea.voice, PatchArea.fx].map { area in
                Set(patch.modules(in: area).map { [$0.id, Int($0.typeID)] })
            }
        }
        if layout(old) != layout(new) { clearMutations(slot: slot) }
    }

    // MARK: - Strony parametrów (gałki panelu)

    /// Strona parametrów „z focusem" — ta, na którą trafia ⌘-klik gałki w patchu
    /// i którą pokazuje panel stron. Oryginał trzyma to samo pojedynczo
    /// (`CParameterPages::SetFocusedParameterPage`, 15 stron = 5 grup × 3).
    ///
    /// Wybór strony jest **dwustronny**: idzie do Norda (`0x2D`/`0x1E`), żeby osiem gałek
    /// panelu sterowało tym samym, co osiem gałek okna, i wraca stamtąd, gdy stronę
    /// wybierze się przyciskiem na froncie → [[Docs/ui/parameter-pages]].
    ///
    /// Strony są **dwie i niezależne** — tak jak u Clavii, gdzie własne `CParameterPages`
    /// ma `CPatch` i osobne `CPerformance`. Widoczna jest ta, którą wskazuje
    /// `showsGlobalParameterPages`; druga czeka nietknięta na powrót.
    public var focusedParameterPage: Int {
        get { showsGlobalParameterPages ? storedGlobalParameterPage : storedParameterPage }
        set {
            if showsGlobalParameterPages {
                guard storedGlobalParameterPage != newValue else { return }
                storedGlobalParameterPage = newValue
            } else {
                guard storedParameterPage != newValue else { return }
                storedParameterPage = newValue
            }
            notifyParameterPage()
        }
    }

    /// Strona patcha i strona performance'u. Przypisanie z `didSet` wracałoby pod makrem
    /// `@Observable` do tego samego settera, stąd magazyn obok akcesora — ten sam układ
    /// co przy `performanceName`.
    private var storedParameterPage = 0
    private var storedGlobalParameterPage = 0

    /// Strona patcha — także wtedy, gdy na ekranie są Global Pages. Według niej wtyczka DAW-a
    /// liczy „gałki bieżącej strony" (`PluginAutomation`).
    public var patchParameterPage: Int {
        storedParameterPage
    }

    /// `Global Pages` przełącza zestaw 0x62 bieżącego patcha na wspólną mapę 0x5F
    /// performance'u. Dla pojedynczego patcha globalna mapa jest pusta, ale sam
    /// przełącznik nadal zachowuje się jak w oryginalnym oknie.
    ///
    /// U Clavii to pole nagłówka performance'u (Performance Header Param z indeksem 2),
    /// więc przełącznik też jedzie do urządzenia i wraca z niego — a że nagłówek trafia
    /// do pliku, **`.prf2` pamięta wciśnięty przycisk** i przywraca go po otwarciu.
    /// Dlatego stanem jest tu wprost pole performance'u, a nie osobna kopia w oknie.
    public var showsGlobalParameterPages: Bool {
        get { performance.globalPagesEnabled }
        set {
            guard performance.globalPagesEnabled != newValue else { return }
            performance.globalPagesEnabled = newValue
            guard !applyingDeviceParameterPage else { return }
            onGlobalParameterPagesChange?(newValue)
        }
    }

    /// Zmiana strony parametrów zrobiona W EDYTORZE — `global` mówi, czy dotyczy stron
    /// performance'u (`0x1E`), czy stron slotu (`0x2D`).
    public var onParameterPageChange: ((_ slot: Int, _ page: Int, _ global: Bool) -> Void)?
    /// A module or its control clicked in the editor — the G2 puts it in focus (`0x2F`).
    public var onParameterFocusChange: ((_ slot: Int, _ area: PatchArea, _ moduleID: Int,
                                         _ paramIndex: Int) -> Void)?
    /// Przełącznik `Global Pages` przestawiony w edytorze.
    public var onGlobalParameterPagesChange: ((Bool) -> Void)?

    /// Trwa przepisywanie stanu Z URZĄDZENIA — wtedy nic nie wraca do Norda, bo to on
    /// jest źródłem tej zmiany. Bez tego jedno naciśnięcie przycisku na froncie odbijało
    /// się z powrotem tą samą komendą.
    private var applyingDeviceParameterPage = false

    private func notifyParameterPage() {
        guard !applyingDeviceParameterPage else { return }
        onParameterPageChange?(selectedSlot, focusedParameterPage, showsGlobalParameterPages)
    }

    /// Strona parametrów wybrana NA PANELU Norda. Urządzenie trzyma osobno stronę slotu
    /// i stronę performance'u — i my tak samo, więc każdy z dwóch odczytów ląduje na
    /// swoim miejscu niezależnie od tego, który jest akurat widoczny. Strona slotu liczy
    /// się tylko dla slotu na ekranie: pozostałe trzy mają w oknie własne, nieoglądane strony.
    public func applyDeviceParameterPage(_ page: Int, slot: Int?, global: Bool) {
        guard (0 ..< G2KnobPages.pageCount).contains(page) else { return }
        if global {
            storedGlobalParameterPage = page
        } else if slot == selectedSlot {
            storedParameterPage = page
        }
    }

    /// Przełącznik `Global Pages` przestawiony na urządzeniu.
    public func applyDeviceGlobalParameterPages(_ enabled: Bool) {
        withoutParameterPageEcho { showsGlobalParameterPages = enabled }
    }

    /// Zmiana stanu stron parametrów, która **nie ma wracać do Norda** — bo to on ją
    /// zgłosił, albo bo cała zawartość edytora właśnie została z niego przepisana.
    func withoutParameterPageEcho(_ body: () -> Void) {
        let previous = applyingDeviceParameterPage
        applyingDeviceParameterPage = true
        defer { applyingDeviceParameterPage = previous }
        body()
    }

    /// Zmiana przypisania gałki panelu — `nil` znaczy „zwolniona".
    public var onKnobAssignmentChange: ((_ slot: Int, _ knob: Int,
                                         _ assignment: G2KnobAssignment?) -> Void)?

    /// Called after one MIDI CC assignment changes. A nil assignment means deassignment.
    public var onMidiControllerAssignmentChange: ((_ slot: Int, _ cc: Int,
                                                   _ assignment: G2MidiControllerAssignment?) -> Void)?

    /// Przypina parametr do gałki panelu. Zwolnione przy okazji gałki (bo parametr
    /// wisiał już gdzie indziej albo gałka była zajęta) jadą do urządzenia osobno —
    /// tak samo robi oryginał, wysyłając najpierw odpięcie.
    public func assignKnob(index: Int, location: UInt8, moduleID: Int, paramIndex: Int) {
        let slot = selectedSlot
        guard slots.indices.contains(slot),
              (0 ..< G2KnobPages.knobCount).contains(index) else { return }
        let before = slots[slot].knobAssignments
        let freed = slots[slot].assignKnob(index: index, location: location,
                                           moduleID: moduleID, paramIndex: paramIndex)
        guard slots[slot].knobAssignments != before else { return }
        registerKnobUndo(before, slot: slot, actionName: "Assign Knob")
        for knob in freed where knob != index {
            onKnobAssignmentChange?(slot, knob, nil)
        }
        onKnobAssignmentChange?(slot, index, slots[slot].knobAssignment(at: index))
    }

    /// Assigns a patch parameter to the requested overview display in local or global mode.
    public func assignParameterPageKnob(index: Int, location: UInt8,
                                        moduleID: Int, paramIndex: Int)
    {
        guard (0 ..< G2KnobPages.knobCount).contains(index) else { return }
        if showsGlobalParameterPages {
            let before = performance.globalKnobAssignments
            performance.assignGlobalKnob(
                index: index,
                slot: selectedSlot,
                location: location,
                moduleID: moduleID,
                paramIndex: paramIndex
            )
            guard performance.globalKnobAssignments != before else { return }
            registerGlobalKnobUndo(before, actionName: "Assign Global Knob")
        } else {
            assignKnob(index: index, location: location, moduleID: moduleID, paramIndex: paramIndex)
        }
    }

    /// Moves an assignment between overview displays, matching Clavia's display-to-display drop.
    public func moveParameterPageKnob(from source: Int, to target: Int) {
        guard source != target,
              (0 ..< G2KnobPages.knobCount).contains(source),
              (0 ..< G2KnobPages.knobCount).contains(target) else { return }
        if showsGlobalParameterPages {
            guard let assignment = performance.globalKnobAssignments[source] else { return }
            let before = performance.globalKnobAssignments
            performance.globalKnobAssignments[source] = nil
            performance.assignGlobalKnob(
                index: target,
                slot: assignment.slot,
                location: assignment.location,
                moduleID: assignment.moduleID,
                paramIndex: assignment.paramIndex,
                isLed: assignment.isLed
            )
            registerGlobalKnobUndo(before, actionName: "Move Global Knob")
        } else {
            let slot = selectedSlot
            guard slots.indices.contains(slot),
                  let assignment = slots[slot].knobAssignment(at: source) else { return }
            let before = slots[slot].knobAssignments
            slots[slot].knobAssignments[source] = nil
            slots[slot].assignKnob(
                index: target,
                location: assignment.location,
                moduleID: assignment.moduleID,
                paramIndex: assignment.paramIndex,
                isLed: assignment.isLed
            )
            registerKnobUndo(before, slot: slot, actionName: "Move Knob")
            publishKnobChanges(from: before, slot: slot)
        }
    }

    /// Przypina parametr do pierwszej wolnej gałki strony z focusem — to nasz
    /// odpowiednik ⌘-przeciągnięcia gałki na okno stron w oryginale
    /// (Control (TryKnobAssign)) → [[Docs/ui/parameter-pages]].
    /// Zwraca numer gałki albo `nil`, gdy strona jest pełna.
    @discardableResult
    public func assignKnobToFocusedPage(location: UInt8, moduleID: Int, paramIndex: Int) -> Int? {
        assignKnob(toPage: focusedParameterPage, location: location,
                   moduleID: moduleID, paramIndex: paramIndex)
    }

    /// To samo na WSKAZANEJ stronie — tak działa „Assign ▸ Page A ▸ Column 2" oryginału
    /// (Knob Assign Menu (CreateKnobAssignMenu): pięć liter, w każdej trzy wiersze).
    /// Parametr ląduje na pierwszej wolnej gałce tego wiersza.
    @discardableResult
    public func assignKnob(toPage page: Int, location: UInt8, moduleID: Int,
                           paramIndex: Int) -> Int?
    {
        let slot = selectedSlot
        guard slots.indices.contains(slot),
              (0 ..< G2KnobPages.pageCount).contains(page) else { return nil }
        // Parametr już przypięty na tej stronie → nic nie rób (drugi ⌘-klik nie
        // ma zajmować kolejnej gałki tym samym parametrem).
        if let existing = slots[slot].knobIndex(location: location, moduleID: moduleID,
                                                paramIndex: paramIndex),
            existing / G2KnobPages.knobsPerPage == page
        {
            return existing
        }
        guard let index = slots[slot].firstFreeKnob(onPage: page) else { return nil }
        assignKnob(index: index, location: location, moduleID: moduleID, paramIndex: paramIndex)
        return index
    }

    public func clearKnob(index: Int) {
        let slot = selectedSlot
        guard slots.indices.contains(slot),
              slots[slot].knobAssignment(at: index) != nil else { return }
        let before = slots[slot].knobAssignments
        slots[slot].clearKnob(index: index)
        registerKnobUndo(before, slot: slot, actionName: "Clear Knob")
        onKnobAssignmentChange?(slot, index, nil)
    }

    /// Gałka panelu, na której wisi ten parametr — `nil`, gdy na żadnej.
    public func knobIndex(location: UInt8, moduleID: Int, paramIndex: Int) -> Int? {
        guard slots.indices.contains(selectedSlot) else { return nil }
        return slots[selectedSlot].knobIndex(location: location, moduleID: moduleID,
                                             paramIndex: paramIndex)
    }

    /// „Assign ▸ Disable" z menu nad parametrem — zdejmuje go z gałki panelu.
    public func clearKnob(location: UInt8, moduleID: Int, paramIndex: Int) {
        guard let index = knobIndex(location: location, moduleID: moduleID,
                                    paramIndex: paramIndex) else { return }
        clearKnob(index: index)
    }

    /// Gałka globalna performance'u, na której wisi ten parametr bieżącego slotu.
    public func globalKnobIndex(location: UInt8, moduleID: Int, paramIndex: Int) -> Int? {
        performance.globalKnobIndex(slot: selectedSlot, location: location,
                                    moduleID: moduleID, paramIndex: paramIndex)
    }

    /// „Global Assign ▸ Page X" — to samo co `assignKnob(toPage:)`, tylko na wspólnej
    /// mapie performance'u (sekcja `0x5F`), gdzie każdy wpis niesie jeszcze numer slotu.
    @discardableResult
    public func assignGlobalKnob(toPage page: Int, location: UInt8, moduleID: Int,
                                 paramIndex: Int) -> Int?
    {
        guard (0 ..< G2KnobPages.pageCount).contains(page) else { return nil }
        if let existing = globalKnobIndex(location: location, moduleID: moduleID,
                                          paramIndex: paramIndex),
            existing / G2KnobPages.knobsPerPage == page
        {
            return existing
        }
        guard let index = (0 ..< G2KnobPages.knobsPerPage)
            .map({ G2KnobPages.knobIndex(page: page, slot: $0) })
            .first(where: { performance.globalKnobAssignments[$0] == nil })
        else { return nil }
        let before = performance.globalKnobAssignments
        performance.assignGlobalKnob(index: index, slot: selectedSlot, location: location,
                                     moduleID: moduleID, paramIndex: paramIndex)
        guard performance.globalKnobAssignments != before else { return nil }
        registerGlobalKnobUndo(before, actionName: "Assign Global Knob")
        return index
    }

    /// „Global Assign ▸ Disable".
    public func clearGlobalKnob(location: UInt8, moduleID: Int, paramIndex: Int) {
        guard let index = globalKnobIndex(location: location, moduleID: moduleID,
                                          paramIndex: paramIndex) else { return }
        let before = performance.globalKnobAssignments
        performance.clearGlobalKnob(index: index)
        registerGlobalKnobUndo(before, actionName: "Clear Global Knob")
    }

    /// „Assign ▸ Page X ▸ Multi Column" z menu nad tłem modułu: wszystkie parametry
    /// modułu (`ModuleKnobOrder`: najważniejsze pierwsze, przyciski pod swoimi gałkami) lądują na kolejnych gałkach, zaczynając od wskazanej strony i wchodząc
    /// na następne, gdy jedna nie starcza (instrukcja, str. 91).
    ///
    /// Zwraca liczbę faktycznie przypiętych parametrów.
    @discardableResult
    public func assignAllParameters(ofModule moduleID: Int, area: PatchArea,
                                    toPage page: Int, global: Bool) -> Int
    {
        let slot = selectedSlot
        guard slots.indices.contains(slot),
              let module = slots[slot].modules(in: area).first(where: { $0.id == moduleID })
        else { return 0 }
        let location = area.rawValue
        var assigned = 0
        var candidatePage = page
        for paramIndex in ModuleKnobOrder.parameters(ofModuleType: module.typeID, count: module.parameters.count) {
            var placed = false
            while candidatePage < G2KnobPages.pageCount, !placed {
                let index = global
                    ? assignGlobalKnob(toPage: candidatePage, location: location,
                                       moduleID: moduleID, paramIndex: paramIndex)
                    : assignKnob(toPage: candidatePage, location: location,
                                 moduleID: moduleID, paramIndex: paramIndex)
                if index != nil {
                    placed = true
                    assigned += 1
                } else {
                    candidatePage += 1
                }
            }
            if !placed { break } // strony się skończyły
        }
        return assigned
    }

    /// Undo dla stron parametrów działa na zdjęciu całej tablicy 120 gałek — jedno
    /// przypisanie potrafi zwolnić dwie inne, więc odtwarzanie po jednym byłoby
    /// łatwe do pomylenia. Po przywróceniu wysyłamy do urządzenia tylko to, co się
    /// faktycznie różni.
    func registerKnobUndo(_ before: [G2KnobAssignment?], slot: Int, actionName: String) {
        undoManager.registerUndo(withTarget: self) { target in
            target.restoreKnobAssignments(before, slot: slot, actionName: actionName)
        }
        undoManager.setActionName(actionName)
    }

    private func restoreKnobAssignments(_ snapshot: [G2KnobAssignment?], slot: Int, actionName: String) {
        guard slots.indices.contains(slot) else { return }
        let current = slots[slot].knobAssignments
        registerKnobUndo(current, slot: slot, actionName: actionName)
        slots[slot].knobAssignments = snapshot
        for index in 0 ..< min(current.count, snapshot.count) where current[index] != snapshot[index] {
            onKnobAssignmentChange?(slot, index, snapshot[index])
        }
    }

    func publishKnobChanges(from previous: [G2KnobAssignment?], slot: Int) {
        guard slots.indices.contains(slot) else { return }
        let current = slots[slot].knobAssignments
        for index in 0 ..< min(previous.count, current.count) where previous[index] != current[index] {
            onKnobAssignmentChange?(slot, index, current[index])
        }
    }

    private func registerGlobalKnobUndo(_ before: [G2GlobalKnobAssignment?], actionName: String) {
        undoManager.registerUndo(withTarget: self) { target in
            target.restoreGlobalKnobAssignments(before, actionName: actionName)
        }
        undoManager.setActionName(actionName)
    }

    private func restoreGlobalKnobAssignments(_ snapshot: [G2GlobalKnobAssignment?],
                                              actionName: String)
    {
        let current = performance.globalKnobAssignments
        registerGlobalKnobUndo(current, actionName: actionName)
        performance.globalKnobAssignments = snapshot
    }

    private struct MidiParameterTarget: Hashable {
        let location: UInt8
        let moduleID: Int
        let paramIndex: Int
    }

    /// Returns the main parameters and implicit linked buttons represented by the knob map.
    private func midiTargets(for slot: Int) -> [MidiParameterTarget] {
        guard slots.indices.contains(slot) else { return [] }
        let patch = slots[slot]
        var targets: [MidiParameterTarget] = []
        var seen: Set<MidiParameterTarget> = []
        for assignment in patch.knobAssignments.compactMap(\.self) {
            let main = MidiParameterTarget(
                location: assignment.location,
                moduleID: assignment.moduleID,
                paramIndex: assignment.paramIndex
            )
            if seen.insert(main).inserted { targets.append(main) }

            guard let area = PatchArea(rawValue: assignment.location),
                  let module = patch.modules(in: area).first(where: { $0.id == assignment.moduleID }),
                  let button = ModuleParameterLinks.buttonParameter(
                      moduleTypeID: module.typeID,
                      knobParameter: assignment.paramIndex
                  ),
                  patch.knobIndex(location: assignment.location,
                                  moduleID: assignment.moduleID,
                                  paramIndex: button) == nil else { continue }
            let linked = MidiParameterTarget(
                location: assignment.location,
                moduleID: assignment.moduleID,
                paramIndex: button
            )
            if seen.insert(linked).inserted { targets.append(linked) }
        }
        return targets
    }

    /// Assigns the first available non-reserved CCs in knob order, as Clavia does.
    public func autoAssignMidiControllersFromParameterPages() {
        guard !showsGlobalParameterPages, slots.indices.contains(selectedSlot) else { return }
        let slot = selectedSlot
        let before = slots[slot].midiControllerAssignments
        var nextCC = 0
        for target in midiTargets(for: slot) {
            if slots[slot].midiController(
                for: target.location,
                moduleID: target.moduleID,
                paramIndex: target.paramIndex
            ) != nil { continue }
            while nextCC < G2MidiControllers.count,
                  !G2MidiControllers.isAutoAssignable(nextCC)
                  || slots[slot].midiControllerAssignments[nextCC] != nil
            {
                nextCC += 1
            }
            guard nextCC < G2MidiControllers.count else { break }
            slots[slot].assignMidiController(
                cc: nextCC,
                location: target.location,
                moduleID: target.moduleID,
                paramIndex: target.paramIndex
            )
            nextCC += 1
        }
        guard slots[slot].midiControllerAssignments != before else { return }
        registerMidiControllerUndo(before, slot: slot, actionName: "Assign MIDI Controllers")
        publishMidiControllerChanges(from: before, slot: slot)
    }

    /// Clears automatically assignable CCs represented by the current knob map.
    public func clearMidiControllersFromParameterPages() {
        guard !showsGlobalParameterPages, slots.indices.contains(selectedSlot) else { return }
        let slot = selectedSlot
        let before = slots[slot].midiControllerAssignments
        for target in midiTargets(for: slot) {
            guard let cc = slots[slot].midiController(
                for: target.location,
                moduleID: target.moduleID,
                paramIndex: target.paramIndex
            ), !G2MidiControllers.isPreassigned(cc) else { continue }
            slots[slot].clearMidiController(cc: cc)
        }
        guard slots[slot].midiControllerAssignments != before else { return }
        registerMidiControllerUndo(before, slot: slot, actionName: "Clear MIDI Controllers")
        publishMidiControllerChanges(from: before, slot: slot)
    }

    /// „MIDI Controller ▸ Assign" z menu pod prawym przyciskiem nad parametrem.
    /// Parametr może wisieć tylko na jednym CC i jedno CC tylko na jednym parametrze —
    /// pilnuje tego `G2Patch.assignMidiController`, które zwalnia poprzednie.
    public func assignMidiController(cc: Int, location: UInt8, moduleID: Int, paramIndex: Int) {
        let slot = selectedSlot
        guard slots.indices.contains(slot), G2MidiControllers.isValid(cc) else { return }
        let before = slots[slot].midiControllerAssignments
        slots[slot].assignMidiController(cc: cc, location: location,
                                         moduleID: moduleID, paramIndex: paramIndex)
        guard slots[slot].midiControllerAssignments != before else { return }
        registerMidiControllerUndo(before, slot: slot, actionName: "Assign MIDI Controller")
        publishMidiControllerChanges(from: before, slot: slot)
    }

    /// „MIDI Controller ▸ Remove" — zdejmuje CC z tego parametru.
    public func clearMidiController(location: UInt8, moduleID: Int, paramIndex: Int) {
        let slot = selectedSlot
        guard slots.indices.contains(slot),
              let cc = slots[slot].midiController(for: location, moduleID: moduleID,
                                                  paramIndex: paramIndex) else { return }
        let before = slots[slot].midiControllerAssignments
        slots[slot].clearMidiController(cc: cc)
        registerMidiControllerUndo(before, slot: slot, actionName: "Remove MIDI Controller")
        publishMidiControllerChanges(from: before, slot: slot)
    }

    /// „Assign MIDI to Selection" z menu Tools — wszystkie parametry wskazanych modułów
    /// dostają kolejne wolne numery CC, w kolejności modułów i parametrów.
    public func assignMidiControllers(toModules moduleIDs: Set<Int>, area: PatchArea) {
        let slot = selectedSlot
        guard slots.indices.contains(slot), !moduleIDs.isEmpty else { return }
        let before = slots[slot].midiControllerAssignments
        let location = area.rawValue
        var nextCC = 0
        for module in slots[slot].modules(in: area) where moduleIDs.contains(module.id) {
            for paramIndex in module.parameters.indices {
                if slots[slot].midiController(for: location, moduleID: module.id,
                                              paramIndex: paramIndex) != nil { continue }
                while nextCC < G2MidiControllers.count,
                      !G2MidiControllers.isAutoAssignable(nextCC)
                      || slots[slot].midiControllerAssignments[nextCC] != nil
                {
                    nextCC += 1
                }
                guard nextCC < G2MidiControllers.count else { break }
                slots[slot].assignMidiController(cc: nextCC, location: location,
                                                 moduleID: module.id, paramIndex: paramIndex)
                nextCC += 1
            }
        }
        guard slots[slot].midiControllerAssignments != before else { return }
        registerMidiControllerUndo(before, slot: slot, actionName: "Assign MIDI Controllers")
        publishMidiControllerChanges(from: before, slot: slot)
    }

    /// „Deassign MIDI from Selection" — zdejmuje CC ze wszystkich parametrów tych modułów.
    public func clearMidiControllers(forModules moduleIDs: Set<Int>, area: PatchArea) {
        let slot = selectedSlot
        guard slots.indices.contains(slot), !moduleIDs.isEmpty else { return }
        let before = slots[slot].midiControllerAssignments
        let location = area.rawValue
        for cc in slots[slot].midiControllerAssignments.indices {
            guard let assignment = slots[slot].midiControllerAssignments[cc],
                  assignment.location == location,
                  moduleIDs.contains(assignment.moduleID) else { continue }
            slots[slot].clearMidiController(cc: cc)
        }
        guard slots[slot].midiControllerAssignments != before else { return }
        registerMidiControllerUndo(before, slot: slot, actionName: "Remove MIDI Controllers")
        publishMidiControllerChanges(from: before, slot: slot)
    }

    /// „Deassign All MIDI" z menu Tools — czyści całą mapę CC patcha.
    public func clearAllMidiControllers() {
        let slot = selectedSlot
        guard slots.indices.contains(slot) else { return }
        let before = slots[slot].midiControllerAssignments
        guard before.contains(where: { $0 != nil }) else { return }
        slots[slot].midiControllerAssignments = Array(repeating: nil,
                                                      count: G2MidiControllers.count)
        registerMidiControllerUndo(before, slot: slot, actionName: "Remove All MIDI Controllers")
        publishMidiControllerChanges(from: before, slot: slot)
    }

    private func registerMidiControllerUndo(_ before: [G2MidiControllerAssignment?],
                                            slot: Int, actionName: String)
    {
        undoManager.registerUndo(withTarget: self) { target in
            target.restoreMidiControllerAssignments(before, slot: slot, actionName: actionName)
        }
        undoManager.setActionName(actionName)
    }

    private func restoreMidiControllerAssignments(_ snapshot: [G2MidiControllerAssignment?],
                                                  slot: Int, actionName: String)
    {
        guard slots.indices.contains(slot) else { return }
        let current = slots[slot].midiControllerAssignments
        registerMidiControllerUndo(current, slot: slot, actionName: actionName)
        slots[slot].midiControllerAssignments = snapshot
        publishMidiControllerChanges(from: current, slot: slot)
    }

    private func publishMidiControllerChanges(from previous: [G2MidiControllerAssignment?],
                                              slot: Int)
    {
        guard slots.indices.contains(slot) else { return }
        let current = slots[slot].midiControllerAssignments
        for cc in 0 ..< min(previous.count, current.count) where previous[cc] != current[cc] {
            onMidiControllerAssignmentChange?(slot, cc, current[cc])
        }
    }

    /// Jedno miejsce, z którego struktura widocznego slotu jedzie do urządzenia.
    /// Wołane na końcu każdej operacji zmieniającej moduły albo kable — po zapisie
    /// do modelu, żeby most dostał stan już zmieniony.
    ///
    /// Tu też, jak w oryginale po każdej zmianie kabli, przeliczamy uprate: Nord go
    /// nie liczy, a bez niego obwiednia dopięta do piły grała z aliasingiem.
    private func structureChanged(slot: Int) {
        guard slots.indices.contains(slot) else { return }
        var patch = slots[slot]
        patch.recomputeUprates()
        if patch != slots[slot] { slots[slot] = patch }
        if changesStructureAtOnce { return }
        onLiveStructureChange?(slot, slots[slot])
    }

    /// Set while `asOneStructureChange` runs: nothing goes to the device until its end.
    private(set) var changesStructureAtOnce = false

    /// Modules, cables and values changed together: one change for the device instead of a dozen steps in between, new
    /// modules with their final values, and one ⌘Z. Then `pattern`, the first module of a chain of sequencers, starts
    /// again, also after ⌘Z and ⇧⌘Z.
    func asOneStructureChange(_ actionName: String, slot: Int, area: PatchArea, pattern: Int? = nil, _ change: () -> Void) {
        // A change made of smaller ones: the outer one sends it.
        if changesStructureAtOnce { return change() }
        let before = slots[slot]
        undoManager.disableUndoRegistration()
        changesStructureAtOnce = true
        change()
        changesStructureAtOnce = false
        undoManager.enableUndoRegistration()
        guard slots[slot] != before else { return }
        undoManager.beginUndoGrouping()
        undoManager.registerUndo(withTarget: self) { target in
            target.restorePatch(before, slot: slot, pattern: pattern.map { (area, $0) })
        }
        undoManager.setActionName(actionName)
        undoManager.endUndoGrouping()
        structureChanged(slot: slot)
        sendChangedValues(since: before, slot: slot)
        if let pattern { restartRunningClock(of: pattern, slot: slot, area: area) }
    }

    /// Values of the modules that stay: a structure change carries only those of new modules.
    private func sendChangedValues(since old: G2Patch, slot: Int) {
        for area in PatchArea.allCases {
            let before = Dictionary(old.modules(in: area).map { ($0.id, $0) }) { first, _ in first }
            for module in slots[slot].modules(in: area) {
                guard let was = before[module.id], was.typeID == module.typeID,
                      was.parameterVariations != module.parameterVariations else { continue }
                for variation in 0 ..< min(G2Patch.initVariation, was.parameterVariations.count, module.parameterVariations.count) {
                    for (index, values) in zip(was.parameterVariations[variation], module.parameterVariations[variation]).enumerated()
                        where values.0 != values.1
                    {
                        onLiveParameterChange?(slot, area, module.id, index, values.1, variation)
                    }
                }
            }
        }
    }

    private func structureChanged() {
        structureChanged(slot: selectedSlot)
    }

    /// Przepięcie kabla to dla modelu dwa ruchy — wyrwanie starego i wpięcie nowego —
    /// a dla użytkownika jeden. Widok otwiera serię przed wyrwaniem i zamyka po wpięciu;
    /// w środku `addCable`/`removeCable` niczego nie rejestrują, a na koniec idzie JEDEN
    /// wpis ze zdjęciem sprzed całego gestu. Bez tego ⌘Z cofało samo wpięcie i zostawiało
    /// kabel wyrwany — wyglądało to jak zepsute cofanie → [[Docs/ui/gestures]].
    private var structureGesture: (slot: Int, snapshot: G2Patch, actionName: String)?

    public func beginStructureGesture(_ actionName: String) {
        guard structureGesture == nil, slots.indices.contains(selectedSlot) else { return }
        structureGesture = (selectedSlot, slots[selectedSlot], actionName)
    }

    /// Zamyka serię. Gest, który niczego nie zmienił (upuszczenie kabla tam, skąd go
    /// wzięliśmy), nie zostawia wpisu — inaczej ⌘Z nie robiłoby nic widocznego.
    public func endStructureGesture() {
        guard let gesture = structureGesture else { return }
        structureGesture = nil
        guard slots.indices.contains(gesture.slot), slots[gesture.slot] != gesture.snapshot else { return }
        undoManager.registerUndo(withTarget: self) { [snapshot = gesture.snapshot] target in
            target.restorePatch(snapshot, slot: gesture.slot)
        }
        undoManager.setActionName(gesture.actionName)
    }

    public func addCable(_ cable: G2Cable, slot: Int? = nil) {
        let slot = slot ?? selectedSlot
        guard slots.indices.contains(slot) else { return }
        let snapshot = slots[slot]
        slots[slot].add(cable: cable)
        // Kabel z wyjścia ożywia cały łańcuch, w który wpadł — a „kable jednego
        // łańcucha mają zawsze ten sam kolor" (instrukcja, str. 71). Bez tego
        // szereg wejść zostawał biały mimo podłączonego źródła.
        if cable.sourceIsOutput {
            slots[slot].setCableColor(cable.color, forChainContaining: cable,
                                      in: cable.area)
        } else if let fed = slots[slot].cableChain(containing: cable, in: cable.area)
            .first(where: \.sourceIsOutput)
        {
            // Kabel wejście→wejście dopięty do łańcucha, który już ma źródło.
            slots[slot].setCableColor(fed.color, forChainContaining: cable, in: cable.area)
        }
        if structureGesture == nil {
            undoManager.registerUndo(withTarget: self) { [snapshot] target in
                target.restorePatch(snapshot, slot: slot)
            }
            undoManager.setActionName("Add Cable")
        }
        structureChanged(slot: slot)
    }

    public func removeCable(_ cable: G2Cable) {
        let slot = selectedSlot
        guard slots.indices.contains(slot) else { return }
        slots[slot].remove(cable: cable)
        if structureGesture == nil {
            undoManager.registerUndo(withTarget: self) { target in
                target.addCable(cable, slot: slot)
            }
            undoManager.setActionName("Remove Cable")
        }
        structureChanged(slot: slot)
    }

    // MARK: - Menu pod prawym przyciskiem nad kablem (instrukcja, str. 70–71)

    /// „Disconnect" — odpina gniazdo docelowe i zszywa łańcuch, żeby to, co szło
    /// dalej, dostało sygnał prosto ze źródła.
    public func disconnectCable(_ cable: G2Cable, area: PatchArea) {
        mutateCables("Disconnect Cable") { $0.disconnectCable(cable, in: area) }
    }

    /// Zaznaczone kable (⇧-klik) skasowane klawiszem Delete — jak „Disconnect", jeden krok undo.
    public func disconnectCables(_ cables: [G2Cable], area: PatchArea) {
        mutateCables(cables.count == 1 ? "Disconnect Cable" : "Disconnect Cables") {
            $0.disconnectCables(cables, in: area)
        }
    }

    /// „Break" — usuwa sam kabel; reszta łańcucha zostaje wpięta, ale bez sygnału.
    public func breakCable(_ cable: G2Cable, area: PatchArea) {
        mutateCables("Break Cable") { patch in
            patch.breakCable(cable)
            patch.recolorUnusedChains(in: area)
        }
    }

    /// „Delete" — cały łańcuch szeregowy, którego częścią jest ten kabel.
    public func deleteCableChain(_ cable: G2Cable, area: PatchArea) {
        mutateCables("Delete Cables") { $0.deleteCableChain(containing: cable, in: area) }
    }

    /// „Color" — kolor całego łańcucha, bo w jednym łańcuchu jest zawsze jeden kolor.
    public func setCableColor(_ color: CableColor, forChainContaining cable: G2Cable,
                              area: PatchArea)
    {
        mutateCables("Change Cable Color") {
            $0.setCableColor(color, forChainContaining: cable, in: area)
        }
    }

    /// „Delete Unused Cables" — wszystkie łańcuchy wejście→wejście, do których
    /// nie dochodzi żadne wyjście.
    public func deleteUnusedCables(area: PatchArea) {
        guard !slots[selectedSlot].unusedCables(in: area).isEmpty else { return }
        mutateCables("Delete Unused Cables") { patch in
            for cable in patch.unusedCables(in: area) {
                patch.remove(cable: cable)
            }
        }
    }

    /// „Disconnect Cables ▸" z menu modułu — kable zaznaczonych modułów, jeden krok undo.
    public func disconnectCables(ofModules moduleIDs: Set<Int>, scope: CableDisconnectScope,
                                 area: PatchArea)
    {
        mutateCables("Disconnect Cables") {
            $0.disconnectCables(of: moduleIDs, scope: scope, in: area)
        }
    }

    /// „Disconnect All Cables" z menu tła — cały patch, Voice i FX.
    public func disconnectAllCables() {
        mutateCables("Disconnect All Cables") { $0.disconnectAllCables() }
    }

    /// Wspólna oprawa operacji na kablach: zdjęcie stanu na undo + zgłoszenie zmiany.
    private func mutateCables(_ actionName: String, _ body: (inout G2Patch) -> Void) {
        let slot = selectedSlot
        let snapshot = slots[slot]
        body(&slots[slot])
        guard slots[slot].cablesDiffer(from: snapshot) else { return }
        undoManager.registerUndo(withTarget: self) { [snapshot] target in
            target.restorePatch(snapshot, slot: slot)
        }
        undoManager.setActionName(actionName)
        structureChanged(slot: slot)
    }

    public func deleteModule(moduleID: Int, area: PatchArea) {
        deleteModules(moduleIDs: [moduleID], area: area)
    }

    public func deleteModules(moduleIDs: Set<Int>, area: PatchArea) {
        let slot = selectedSlot
        let existingIDs = moduleIDs.intersection(Set(slots[slot].modules(in: area).map(\.id)))
        guard !existingIDs.isEmpty else { return }
        let snapshot = slots[slot]
        // A chain of cables that went through them is joined again, as in the original editor.
        slots[slot].disconnectCables(of: existingIDs, scope: .all, in: area)
        slots[slot].deleteModules(moduleIDs: existingIDs, in: area)
        let changes = G2AssignmentChanges.split(snapshot, slots[slot])
        publishAssignmentChanges(changes.beforeStructure, slot: slot)
        undoManager.registerUndo(withTarget: self) { [snapshot] target in
            target.restorePatch(snapshot, slot: slot)
        }
        undoManager.setActionName(existingIDs.count == 1 ? "Delete Module" : "Delete Modules")
        structureChanged()
        publishAssignmentChanges(changes.afterStructure, slot: slot)
    }

    /// „Delete Unused Modules" z menu Patch — moduły, do których nie dochodzi ani nie
    /// wychodzi żaden kabel. Moduły, które gniazd w ogóle nie mają (Name, część MIDI),
    /// zostają: nie da się ich podłączyć, więc „nieużywany" nic by o nich nie mówiło.
    public func deleteUnusedModules(area: PatchArea) {
        let ids = unusedModuleIDs(area: area)
        guard !ids.isEmpty else { return }
        deleteModules(moduleIDs: ids, area: area)
        undoManager.setActionName("Delete Unused Modules")
    }

    /// Moduły bez jednego kabla — do wyszarzenia pozycji menu i do samego kasowania.
    public func unusedModuleIDs(area: PatchArea) -> Set<Int> {
        guard slots.indices.contains(selectedSlot) else { return [] }
        return Self.unusedModuleIDs(of: slots[selectedSlot], area: area)
    }

    public static func unusedModuleIDs(of patch: G2Patch, area: PatchArea) -> Set<Int> {
        var connected: Set<Int> = []
        for cable in patch.cables(in: area) {
            connected.insert(cable.fromModule)
            connected.insert(cable.toModule)
        }
        return Set(patch.modules(in: area).filter { module in
            guard !connected.contains(module.id) else { return false }
            guard let ui = ModuleUIDatabase.shared.uiDef(forID: module.typeID) else { return false }
            return !ui.inputs.isEmpty || !ui.outputs.isEmpty
        }.map(\.id))
    }

    /// „Paste Params" — same wartości parametrów ze schowka, bez tworzenia modułów.
    /// Instrukcja (str. 69): wartości lecą na inne moduły **tego samego typu**, albo na
    /// te same moduły w innej wariacji. Cele bierzemy w kolejności patcha, źródła
    /// w kolejności schowka; gdy źródeł danego typu jest mniej niż celów, lista się zapętla
    /// — dzięki temu jeden skopiowany moduł obsadza całą zaznaczoną grupę.
    ///
    /// Zwraca liczbę modułów, które faktycznie dostały wartości.
    @discardableResult
    public func pasteParameters(_ content: G2ClipboardContent, into moduleIDs: Set<Int>,
                                area: PatchArea) -> Int
    {
        let slot = selectedSlot
        guard slots.indices.contains(slot), !moduleIDs.isEmpty else { return 0 }
        var sourcesByType: [Int: [G2ClipboardContent.ClipModule]] = [:]
        for module in content.modules {
            sourcesByType[module.typeID, default: []].append(module)
        }
        guard !sourcesByType.isEmpty else { return 0 }

        let snapshot = slots[slot]
        var nextIndex: [Int: Int] = [:]
        var pasted = 0
        let variation = slots[slot].activeVariation
        let targets = slots[slot].modules(in: area).filter { moduleIDs.contains($0.id) }
        // The same modules in another variation: each one gets its own values back,
        // also when only some of the copied modules are selected.
        let areTheCopiedOnes = targets.allSatisfy { module in
            sourcesByType[module.typeID]?.contains { $0.originalID == module.id } ?? false
        }

        for module in targets {
            guard let sources = sourcesByType[module.typeID], !sources.isEmpty else { continue }
            let cursor = nextIndex[module.typeID, default: 0]
            let own = areTheCopiedOnes ? sources.first { $0.originalID == module.id } : nil
            let source = own ?? sources[cursor % sources.count]
            nextIndex[module.typeID] = cursor + 1

            for index in module.parameters.indices where source.parameters.indices.contains(index) {
                let value = max(0, min(127, source.parameters[index]))
                guard module.parameters[index] != value else { continue }
                slots[slot].setParameter(moduleID: module.id, paramIndex: index,
                                         value: value, in: area, variation: variation)
                // Diff strukturalny nie niesie wartości parametrów istniejących modułów,
                // więc każdą zmienioną trzeba podać urządzeniu osobno — tak jak przy gałce.
                onLiveParameterChange?(slot, area, module.id, index, value, variation)
            }
            for index in module.modes.indices where source.modes.indices.contains(index) {
                slots[slot].setMode(moduleID: module.id, modeIndex: index,
                                    value: source.modes[index], in: area)
            }
            pasted += 1
        }

        guard pasted > 0 else { return 0 }
        undoManager.registerUndo(withTarget: self) { [snapshot] target in
            target.restorePatch(snapshot, slot: slot)
        }
        undoManager.setActionName("Paste Params")
        structureChanged(slot: slot)
        return pasted
    }

    public func replaceModule(moduleID: Int, targetTypeID: Int, area: PatchArea) {
        let slot = selectedSlot
        let snapshot = slots[slot]
        guard slots[slot].replaceModule(
            moduleID: moduleID,
            with: targetTypeID,
            in: area
        ) else { return }
        undoManager.registerUndo(withTarget: self) { [snapshot] target in
            target.restorePatch(snapshot, slot: slot)
        }
        undoManager.setActionName("Replace Module")
        structureChanged()
    }

    public func setModuleColor(moduleID: Int, color: UInt8, area: PatchArea, slot: Int? = nil) {
        let slot = slot ?? selectedSlot
        guard slots.indices.contains(slot) else { return }
        let old = slots[slot].modules(in: area).first { $0.id == moduleID }?.color ?? 0
        slots[slot].setModuleColor(moduleID: moduleID, color: color, in: area)
        undoManager.registerUndo(withTarget: self) { [old] target in
            target.setModuleColor(moduleID: moduleID, color: old, area: area, slot: slot)
        }
        undoManager.setActionName("Change Module Color")
        structureChanged(slot: slot)
    }

    /// Przywraca zdjęcie CAŁEGO patcha we wskazanym slocie — wspólny krok undo operacji
    /// strukturalnych. Slot jest argumentem, nie `selectedSlot`: cofnięcie ma wracać do
    /// slotu, w którym zmiana powstała, także gdy użytkownik zdążył przełączyć się na
    /// inny — przy czterech pasach albo oknach slotów to codzienność. Do 2026-09-11
    /// zdjęcie lądowało w slocie z focusem, czyli ⌘Z po zmianie slotu podmieniało
    /// cudzy patch.
    /// `pattern`: sequencers in series that have to start again → `asOneStructureChange`.
    private func restorePatch(_ snapshot: G2Patch, slot: Int, pattern: (area: PatchArea, first: Int)? = nil) {
        guard slots.indices.contains(slot) else { return }
        let current = slots[slot]
        let changes = G2AssignmentChanges.split(current, snapshot)
        publishAssignmentChanges(changes.beforeStructure, slot: slot)
        slots[slot] = snapshot
        undoManager.registerUndo(withTarget: self) { [current] target in
            target.restorePatch(current, slot: slot, pattern: pattern)
        }
        structureChanged(slot: slot)
        sendChangedValues(since: current, slot: slot)
        publishAssignmentChanges(changes.afterStructure, slot: slot)
        if let pattern { restartRunningClock(of: pattern.first, slot: slot, area: pattern.area) }
    }

    /// Gałki, CC, morfy i ustawienia patcha, które zmieniły się razem ze strukturą — po ⌘Z / ⇧⌘Z
    /// (np. ponowione wstawienie bloku) i po skasowaniu modułów. Różnica struktury ich nie niesie.
    /// Zgłaszane dwa razy: zwolnienia przypisań kasowanych modułów PRZED zmianą struktury,
    /// reszta PO niej (`G2AssignmentChanges.split`) — kolejka urządzenia zachowuje tę kolejność.
    public var onAssignmentChanges: ((_ slot: Int, _ changes: G2AssignmentChanges) -> Void)?

    private func publishAssignmentChanges(_ changes: G2AssignmentChanges, slot: Int) {
        guard !changes.isEmpty else { return }
        var changes = changes
        changes.refreshPage = shownParameterPage(slot: slot, touching: changes.knobs.keys)
        onAssignmentChanges?(slot, changes)
    }

    /// Strona gałek, którą Nord pokazuje dla tego slotu, jeśli któraś z `knobs` na niej leży.
    /// Nord nie odświeża ekranu bieżącej strony po (od)pięciu gałki — dopiero po ponownym
    /// wybraniu strony, więc wysyłka kończy się jej wybraniem (sprawdzone na Nordzie 2026-10-24).
    private func shownParameterPage(slot: Int, touching knobs: some Sequence<Int>) -> Int? {
        guard slot == selectedSlot, !showsGlobalParameterPages else { return nil }
        let page = storedParameterPage
        return knobs.contains { $0 / G2KnobPages.knobsPerPage == page } ? page : nil
    }

    /// Cały patch do slotu (przeglądarka plików, mosty z zewnątrz): jeden krok Undo, bez wysyłki
    /// różnicy modułów. Różnica wobec zupełnie innego patcha to setki komend strukturalnych i
    /// zamrażała Norda (#192) — cały slot do Norda wysyła wołający (`DeviceConnection.sendWholeSlot`),
    /// cofnięcie i ponowienie idą `onSlotRestore`.
    public func replaceSlotWholeFromFile(slot: Int, patch: G2Patch, fileData: Data?, actionName: String) {
        guard slots.indices.contains(slot) else { return }
        let before = slotContents(slot)
        var incoming = patch
        incoming.ensureRuntimeVariations()
        clearMutations(slot: slot)
        slots[slot] = incoming
        slotsAwaitingDevice.insert(slot)
        slots[slot].syncParametersToActiveVariation()
        slotFileData[slot] = fileData
        registerSlotRestore(before, slot: slot, actionName: actionName)
    }


    /// A song's settings have just gone to the G2. A window that mirrors the device shows them,
    /// also when it took the device's older content while they were on their way (#209).
    func followSentPerformance(_ settings: G2PerformanceSettings, name: String) {
        guard mirrorsDevice else { return }
        if performance != settings { performance = settings }
        hasPerformanceSettings = true
        if performanceName != name { performanceName = name }
    }

    /// Ustawienia performance'u z wtyczki DAW (piosenka przywraca zegar, zakresy klawiszy, Hold…)
    /// w jednym kroku Undo. Od tej chwili edytor ma ustawienia, które zapisze do `.prf2`.
    public func applyPerformanceSettings(_ settings: G2PerformanceSettings, name: String?, actionName: String) {
        let before = performance
        let hadSettings = hasPerformanceSettings
        let previousName = performanceName
        performance = settings
        hasPerformanceSettings = true
        if let name { performanceName = name }
        undoManager.registerUndo(withTarget: self) { target in
            target.applyPerformanceSettings(before, name: previousName, actionName: actionName)
            target.hasPerformanceSettings = hadSettings
        }
        undoManager.setActionName(actionName)
    }

    /// Bajty `.prf2` wczytanego przez wtyczkę — baza, na której `DeviceConnection.send` składa
    /// cały performance jedną komendą (#192), zamiast różnicy modułów.
    public func rememberPerformanceFile(data: Data) {
        performanceFileData = data
    }

    public func renameModule(moduleID: Int, label: String, area: PatchArea, slot: Int? = nil) {
        let slot = slot ?? selectedSlot
        guard slots.indices.contains(slot) else { return }
        let old = slots[slot].modules(in: area).first(where: { $0.id == moduleID })?.label ?? ""
        slots[slot].setLabel(moduleID: moduleID, label: label, in: area)
        undoManager.registerUndo(withTarget: self) { [old] target in
            target.renameModule(moduleID: moduleID, label: old, area: area, slot: slot)
        }
        undoManager.setActionName("Rename Module")
        structureChanged(slot: slot)
    }

    /// The name on a button of a mixer, switch or constant; `position` counts the buttons of a switch.
    /// Names sit in section 0x5B, so they go to the G2 as a change of the structure, like names of morphs.
    public func setButtonName(_ name: String, moduleID: Int, paramIndex: Int, position: Int, area: PatchArea,
                              slot: Int? = nil)
    {
        let slot = slot ?? selectedSlot
        guard slots.indices.contains(slot),
              let module = slots[slot].modules(in: area).first(where: { $0.id == moduleID }),
              var names = slots[slot].buttonNames(of: module, in: area) else { return }
        // Undo writes the names printed on the panel: without an entry the G2 would keep the new one.
        let before = names
        names.setName(name, parameter: paramIndex, position: position)
        guard names != before else { return }
        setLabelContent(names.content, before: before.content, moduleID: moduleID, area: area, slot: slot)
    }

    private func setLabelContent(_ content: [UInt8], before: [UInt8], moduleID: Int, area: PatchArea, slot: Int) {
        slots[slot].setLabelContent(content, moduleID: moduleID, in: area)
        undoManager.registerUndo(withTarget: self) { target in
            target.setLabelContent(before, before: content, moduleID: moduleID, area: area, slot: slot)
        }
        undoManager.setActionName("Edit Name")
        structureChanged(slot: slot)
    }

    /// Dlaczego moduł nie wejdzie do obszaru.
    public enum ModuleRefusal: Equatable {
        /// Fx-In działa tylko w obszarze FX.
        case onlyInFX
        /// Razem byłoby w obszarze więcej niż `G2Patch.maxModulesPerArea` modułów.
        case areaFull
    }

    /// `nil` = moduły tych typów można dodać do obszaru w slocie z focusem (Fx-In w grupie
    /// jest pomijany, samo Fx-In w Voice to odmowa).
    public func refusal(ofModules typeIDs: [Int], in area: PatchArea) -> ModuleRefusal? {
        let allowed = typeIDs.filter { G2Patch.allows(typeID: $0, in: area) }
        if allowed.isEmpty, !typeIDs.isEmpty { return .onlyInFX }
        return patch.freeModuleIDs(allowed.count, in: area) == nil ? .areaFull : nil
    }

    /// Dodaje nowy moduł do patcha z domyślnymi parametrami i zwraca jego numer.
    /// Gdy column/row == nil → auto-pozycja (kolumna 0, za ostatnim modułem).
    ///
    /// Numer (`G2Module.id`) jest jedynym stałym i niepowtarzalnym kluczem modułu: kable
    /// w pliku i komendy do urządzenia wskazują moduł numerem, a etykietę użytkownik może
    /// zmienić na dowolną, także powtarzającą się. Kto po dodaniu musi coś z modułem zrobić
    /// (połączyć, ustawić), bierze numer stąd, zamiast szukać „nowego" modułu w patchu.
    /// `nil`, gdy typ modułu jest nieznany, slot nie istnieje albo obszar go nie przyjmie
    /// (`refusal(ofModules:in:)`) — wtedy nic nie dodano.
    @discardableResult
    public func addModule(typeID: Int, area: PatchArea, column: Int? = nil, row: Int? = nil) -> Int? {
        guard let def = ModuleDatabase.module(id: typeID) else { return nil }
        let slot = selectedSlot
        guard slots.indices.contains(slot), G2Patch.allows(typeID: typeID, in: area),
              let newID = slots[slot].freeModuleIDs(1, in: area)?.first
        else { return nil }
        let snapshot = slots[slot]

        // Pozycja: jawna (drag & drop) lub auto (kolumna 0, za ostatnim modułem)
        let mods = slots[slot].modules(in: area)
        let targetColumn: Int
        let targetRow: Int
        if let col = column, let r = row {
            targetColumn = max(0, col)
            targetRow = max(0, r)
        } else {
            targetColumn = 0
            let col0 = mods.filter { $0.column == 0 }
            if let last = col0.max(by: { $0.row < $1.row }) {
                targetRow = last.row + (ModuleDatabase.module(id: last.typeID)?.height ?? 2)
            } else {
                targetRow = 0
            }
        }

        var mod = G2Module(id: newID, typeID: typeID, area: area)
        mod.column = targetColumn
        mod.row = targetRow
        // Domyślna etykieta z numerem rosnącym osobno dla każdego typu (OscB1, OscB2…)
        mod.label = ModuleAutoLabel.next(
            shortName: def.shortName,
            existingLabels: mods.filter { $0.typeID == typeID }.map(\.label)
        )
        // Domyślne parametry z ModuleDef.xml + wszystkie 9 wariacji
        let defaults = ModuleDefaultsDatabase.defaults(forTypeID: typeID)
        mod.parameters = defaults.isEmpty ? Array(repeating: 0, count: def.paramNames.count) : defaults
        mod.parameterVariations = Array(repeating: mod.parameters, count: 9)
        mod.modes = Array(repeating: 0, count: def.modeNames.count)

        slots[slot].insert(module: mod)
        undoManager.registerUndo(withTarget: self) { [snapshot] target in
            target.restorePatch(snapshot, slot: slot)
        }
        undoManager.setActionName("Add Module")
        structureChanged(slot: slot)
        return newID
    }

    /// Wkleja moduły ze schowka do patcha.
    /// Z `column`/`row` (⌘V jak u Clavii: klik w kanwę) lewy górny róg wklejonej grupy ląduje
    /// tam, a kolumna rozsuwa się jak przy upuszczeniu; bez nich moduły wracają na swoje
    /// pozycje ze schowka.
    /// Fx-In wklejany do Voice jest pomijany. Gdy reszta nie mieści się w obszarze, nie wchodzi
    /// żaden moduł, jak w oryginalnym edytorze.
    /// Zwraca zestaw nowo dodanych ID modułów (żeby canvas mógł je zaznaczyć).
    @discardableResult
    public func pasteModules(_ content: G2ClipboardContent, area: PatchArea,
                             column: Int? = nil, row: Int? = nil,
                             actionName: String = "Paste Modules") -> Set<Int>
    {
        let slot = selectedSlot
        guard slots.indices.contains(slot) else { return [] }
        let incoming = content.modules.filter { G2Patch.allows(typeID: $0.typeID, in: area) }
        guard !incoming.isEmpty, let newIDs = slots[slot].freeModuleIDs(incoming.count, in: area) else { return [] }
        let snapshot = slots[slot]

        // Remapuj originalID → newID
        var idMap: [Int: Int] = [:]
        for (clip, newID) in zip(incoming, newIDs) {
            idMap[clip.originalID] = newID
        }

        // Dodaj moduły z nowymi ID
        var pasted: [G2Module] = []
        for clip in incoming {
            guard let newID = idMap[clip.originalID],
                  let def = ModuleDatabase.module(id: clip.typeID) else { continue }
            var mod = G2Module(id: newID, typeID: clip.typeID, area: area)
            mod.column = clip.column
            mod.row = clip.row
            mod.color = clip.color
            mod.label = clip.label
            mod.parameters = clip.parameters.isEmpty
                ? Array(repeating: 0, count: def.paramNames.count)
                : clip.parameters
            mod.parameterVariations = clip.parameterVariations.isEmpty
                ? Array(repeating: mod.parameters, count: 9)
                : clip.parameterVariations
            mod.modes = clip.modes.isEmpty
                ? Array(repeating: 0, count: def.modeNames.count)
                : clip.modes
            pasted.append(mod)
        }
        if let column, let row {
            slots[slot].insert(modules: pasted, column: column, row: row, in: area)
        } else {
            pasted.forEach { slots[slot].add(module: $0) }
        }

        // Podpisy modułów (sekcja 0x5B) pod nowe numery — bez tego wklejony mikser tracił nazwy kanałów.
        let labels = content.modules.compactMap { clip in
            clip.labelData.map { G2ModuleLabelSection.Entry(moduleID: clip.originalID, content: $0) }
        }
        slots[slot].addModuleLabels(labels, idMap: idMap, in: area)

        // Dodaj kable (tylko te których oba końce są w clipboardzie)
        for clip in content.cables {
            guard let fromID = idMap[clip.fromModule],
                  let toID = idMap[clip.toModule],
                  let color = CableColor(rawValue: UInt8(clip.cableColor))
            else { continue }
            let cable = G2Cable(
                fromModule: fromID, fromConnector: clip.fromConnector,
                toModule: toID, toConnector: clip.toConnector,
                color: color, area: area,
                sourceIsOutput: clip.sourceIsOutput
            )
            slots[slot].add(cable: cable)
        }

        undoManager.registerUndo(withTarget: self) { [snapshot] target in
            target.restorePatch(snapshot, slot: slot)
        }
        undoManager.setActionName(actionName)
        structureChanged(slot: slot)

        return Set(idMap.values)
    }

    /// Kopia modułów razem z kablami między nimi, jako jeden krok Undo; schowek zostaje nietknięty.
    /// `offset` = przesunięcie kopii względem oryginałów (⌥ + przeciąganie). Bez niego (⌘D)
    /// kopia staje tuż pod oryginałami, a to, co tam stoi, zjeżdża niżej.
    /// Zwraca numery kopii — zostają zaznaczone.
    @discardableResult
    public func duplicateModules(_ ids: Set<Int>, area: PatchArea,
                                 offset: (columns: Int, rows: Int)? = nil) -> Set<Int>
    {
        guard slots.indices.contains(selectedSlot) else { return [] }
        let patch = slots[selectedSlot]
        let originals = patch.modules(in: area).filter { ids.contains($0.id) }
        guard let left = originals.map(\.column).min(), let top = originals.map(\.row).min(),
              let bottom = originals.map({ $0.row + (ModuleDatabase.module(id: $0.typeID)?.height ?? 2) }).max(),
              let content = G2ClipboardContent.make(modules: originals, cables: patch.cables(in: area), ids: ids,
                                                    labels: patch.moduleLabels(in: area))
        else { return [] }
        return pasteModules(content, area: area,
                            column: left + (offset?.columns ?? 0),
                            row: offset.map { top + $0.rows } ?? bottom,
                            actionName: originals.count == 1 ? "Duplicate Module" : "Duplicate Modules")
    }

    /// Wstawia cały patch z pliku (Building Block) do slotu z focusem jako jeden krok Undo,
    /// razem z wybranymi rodzajami jego przypisań (morfy, gałki, CC).
    /// Zwraca numery nowych modułów w każdym obszarze — kanwa zostawia je zaznaczone.
    @discardableResult
    public func insertBlock(_ block: G2Patch, area: PatchArea, column: Int, row: Int,
                            carrying kinds: Set<G2BlockAssignmentKind> = []) -> [PatchArea: Set<Int>]
    {
        let slot = selectedSlot
        guard slots.indices.contains(slot) else { return [:] }
        let snapshot = slots[slot]
        let insertion = slots[slot].insertBlock(block, dropArea: area, column: column, row: row,
                                                carrying: kinds)
        guard !insertion.modules.isEmpty else { return [:] }
        undoManager.registerUndo(withTarget: self) { [snapshot] target in
            target.restorePatch(snapshot, slot: slot)
        }
        undoManager.setActionName("Insert Block")
        structureChanged(slot: slot)
        if insertion.hasAssignments {
            var insertion = insertion
            insertion.refreshPage = shownParameterPage(slot: slot, touching: insertion.knobs.keys)
            onBlockAssignmentsInsert?(slot, insertion)
        }
        return insertion.modules
    }

    /// Przypisania, które przyszły z wstawionym blokiem. Zmiana struktury ich nie niesie
    /// (`syncPatch` wysyła moduły i kable), więc jadą osobno — po modułach, do których należą.
    public var onBlockAssignmentsInsert: ((_ slot: Int, _ insertion: G2BlockInsertion) -> Void)?

    public func moveModule(moduleID: Int, newColumn: Int, newRow: Int,
                           area: PatchArea, push: G2Patch.PushDirection = .down)
    {
        let slot = selectedSlot
        guard slots.indices.contains(slot) else { return }
        let snapshot = slots[slot].modules(in: area)
        slots[slot].moveModule(moduleID: moduleID, newColumn: newColumn,
                               newRow: newRow, in: area, push: push)
        undoManager.registerUndo(withTarget: self) { [snapshot] target in
            target.restoreModulePositions(snapshot, area: area, slot: slot)
        }
        undoManager.setActionName("Move Module")
        structureChanged(slot: slot)
    }

    /// Moduły przeciągnięte po kanwie (jeden albo zaznaczona grupa) — jeden krok Undo.
    /// Kładzie je jak wstawiane: `G2Patch.moveModules`.
    public func moveModules(_ ids: Set<Int>, columns: Int, rows: Int, area: PatchArea) {
        let slot = selectedSlot
        guard slots.indices.contains(slot), !ids.isEmpty else { return }
        let snapshot = slots[slot].modules(in: area)
        slots[slot].moveModules(ids, columns: columns, rows: rows, in: area)
        undoManager.registerUndo(withTarget: self) { [snapshot] target in
            target.restoreModulePositions(snapshot, area: area, slot: slot)
        }
        undoManager.setActionName(ids.count == 1 ? "Move Module" : "Move Modules")
        structureChanged(slot: slot)
    }

    private func restoreModulePositions(_ snapshot: [G2Module], area: PatchArea, slot: Int) {
        guard slots.indices.contains(slot) else { return }
        let current = slots[slot].modules(in: area)
        undoManager.registerUndo(withTarget: self) { [current] target in
            target.restoreModulePositions(current, area: area, slot: slot)
        }
        if area == .voice {
            slots[slot].voiceModules = snapshot
        } else {
            slots[slot].fxModules = snapshot
        }
        structureChanged(slot: slot)
    }

    /// File → New Patch. U Clavii `CEditorApp::HandleMenuFileNew(false)` rozgałęzia się na
    /// `DoesSlotFocusExist`: bez focusu na slocie robi wolny patch (`CreateEmptyLocalPatch`),
    /// a z focusem — `CreateEmptyDownloadPatch(port, focusedSlot)`, czyli pusty patch
    /// **wyłącznie w slocie z focusem**, od razu wepchnięty do urządzenia. BVerhue robi to
    /// samo krócej: `G2.SelectedPatch.Init` + `SendSetPatchMessage('No name', …)`.
    ///
    /// U nas focus na slocie jest zawsze, więc czyści się jeden slot, a pozostałe trzy grają
    /// dalej. Slot traci swój plik — inaczej ⌘S zaraz po ⌘N nadpisałby czyjś patch pustką.
    public func newPatch() {
        newPatch(inSlot: selectedSlot)
    }

    /// File → New To ▸ Slot X. U Clavii `CEditorApp::HandleMenuFileNewTo(slot)` sprowadza się
    /// do `CreateEmptyPerformancePatch(topPerformance, slot)`: pusty patch ląduje we
    /// **wskazanym** slocie, a przy podłączonym syncie od razu tam jedzie
    /// (`ConnectSynth(patch, synth, slot, 1)`).
    ///
    /// Focus przenosimy na ten slot, czego oryginał nie robi: tam nowy patch dostaje własne
    /// okno i sam staje przed oczami. W jednym oknie nie ma innego sposobu, żeby pokazać, co
    /// wybór z menu zrobił.
    /// Patch z innego Norda, razem z niezapisanymi zmianami. Pliku tu nie ma, więc slot jest
    /// od razu „niezapisany" i edytor zapyta o niego przy zamykaniu. Wysyłka należy do wywołującego.
    /// `fileData` — bajty pliku źródła: niosą do Norda także to, czego `G2Patch` nie modeluje.
    public func receivePatch(_ patch: G2Patch, fileData: Data?, intoSlot slot: Int) {
        guard slots.indices.contains(slot) else { return }
        let before = slotContents(slot)
        clearMutations(slot: slot)
        slots[slot] = patch
        slotsAwaitingDevice.insert(slot)
        comparedVariations[slot] = nil
        slotFileURLs[slot] = nil
        slotFileData[slot] = fileData
        savedSlots[slot] = emptyPatch()
        if hasPerformanceSettings, performance.slots.indices.contains(slot) {
            performance.slots[slot].name = patch.name
        }
        if !isLoaded { fileName = patch.name }
        mirrorsDevice = false
        selectedSlot = slot
        errorMessage = nil
        endParameterGesture()
        focusFirstAssignedParameterPage()
        registerSlotRestore(before, slot: slot, actionName: "Patch from Another G2")
    }

    /// Cały performance z innego Norda: cztery sloty, nazwa i ustawienia (zakresy klawiszy,
    /// grające sloty, zegar, gałki globalne). Jak `receivePatch`: bez pliku, więc „niezapisany",
    /// a ⌘Z oddaje całą poprzednią zawartość.
    public func receivePerformance(from source: PatchState) {
        guard source.hasPerformanceSettings, source.slots.count == Self.slotTotal else { return }
        let before = documentContents()
        endParameterGesture()
        clearMutations()
        comparedVariations = [:]
        resetPerformanceSettings()
        slots = source.slots
        slotsAwaitingDevice.formUnion(slots.indices)
        performance = source.performance
        hasPerformanceSettings = true
        performanceName = source.performanceName
        fileName = performanceName.isEmpty ? Self.emptyPerformanceName : performanceName
        forgetFiles()
        slotFileData = source.slotFileData
        // Performance odczytany z Norda nie ma pliku. Składamy go, bo dopiero z nim cały
        // performance jedzie jedną komendą, razem z Hold i zakresami klawiszy (#192).
        performanceFileData = source.performanceFileData
            ?? (try? PatchParser.saveAll(originalData: PatchParser.emptyPerformanceFile,
                                         patches: slots, performance: performance))
        savedSlots = Array(repeating: emptyPatch(), count: Self.slotTotal)
        mirrorsDevice = false
        selectedSlot = source.selectedSlot
        errorMessage = nil
        focusFirstAssignedParameterPage()
        registerDocumentRestore(before, actionName: "Performance from Another G2")
    }

    /// Bajty pliku, z którego pochodzi slot — do wysłania razem z patchem na innego Norda.
    public func fileData(ofSlot slot: Int) -> Data? {
        slotFileData.indices.contains(slot) ? slotFileData[slot] : nil
    }

    public func newPatch(inSlot slot: Int) {
        guard slots.indices.contains(slot) else { return }
        let before = slotContents(slot)
        clearMutations(slot: slot)
        slots[slot] = emptyPatch()
        slotsAwaitingDevice.insert(slot)
        slotFileURLs[slot] = nil
        slotFileData[slot] = nil
        markSlotSaved(slot)
        if hasPerformanceSettings, performance.slots.indices.contains(slot) {
            performance.slots[slot].name = Self.emptyPatchName
        }
        if !isLoaded { fileName = Self.emptyPatchName }
        selectedSlot = slot
        errorMessage = nil
        endParameterGesture()
        registerSlotRestore(before, slot: slot, actionName: "New Patch")
    }

    /// File → New Performance (i start aplikacji). Za `CPerformanceManager::CreateNewPerformance`
    /// u Clavii: nazwa „Empty perf", pusty patch w każdym z czterech slotów, `EnableKeyboard(kOne)`,
    /// pole wybranego slotu = `kOne` i `PatchViewSelect` na jego patchu — klawiatura i focus
    /// lądują na A. BVerhue `TG2FilePerformance.Init` dokłada zegar: `FMasterClock := $78`
    /// (120 BPM), `FMasterClockRun := 0`.
    ///
    /// ⚠️ **Świadome odstępstwo od oryginału (decyzja użytkownika 2026-09-26):** Clavia i BVerhue
    /// włączają (`EnableSlot`) wszystkie cztery sloty, u nas **gra tylko A**. Cztery puste,
    /// a grające sloty nie dawały nic poza ryzykiem: patch otwarty potem do B–D grał od razu
    /// razem z A.
    ///
    /// Krok undo (prośba użytkownika 2026-11-25): ⌘Z przywraca całą poprzednią zawartość.
    public func newPerformance() {
        let before = documentContents()
        clearMutations()
        slots = Array(repeating: emptyPatch(), count: Self.slotTotal)
        slotsAwaitingDevice.formUnion(slots.indices)
        selectedSlot = 0
        fileName = Self.emptyPerformanceName
        mirrorsDevice = false
        errorMessage = nil
        endParameterGesture()
        resetPerformanceSettings()
        performance = Self.emptyPerformanceSettings()
        hasPerformanceSettings = true
        performanceName = Self.emptyPerformanceName
        forgetFiles()
        registerDocumentRestore(before, actionName: "New Performance")
    }

    /// Pusty patch pod nazwą, którą urządzenie pokazuje po Init — patrz `emptyPatchName`.
    private func emptyPatch() -> G2Patch {
        var patch = G2Patch()
        patch.name = Self.emptyPatchName
        // Factory patch settings, not zeros: with zeros a patch built from scratch played two octaves
        // down on the G2, with Sustain and Bend off (#198).
        patch.ensureRuntimeVariations()
        patch.variationSettings = patch.variationSettings.map { _ in .factory }
        return patch
    }

    private static func emptyPerformanceSettings() -> G2PerformanceSettings {
        var settings = G2PerformanceSettings()
        settings.focusedSlot = 0
        for index in settings.slots.indices {
            settings.slots[index].name = emptyPatchName
            settings.slots[index].enabled = index == 0
            settings.slots[index].keyboard = index == 0
        }
        return settings
    }

    /// Wczytuje 4 sloty właśnie odczytane z podłączonego urządzenia (`DeviceConnection.connect`).
    /// Bez plików — to nie jest nic z dysku, więc Save pyta najpierw o miejsce.
    ///
    /// `performanceName` przychodzi z urządzenia (odpowiedź `0x29`) — tu na ekranie stoi
    /// zawartość Norda, więc i nazwa ma być jego, a nie zastępcza nazwa dokumentu.
    public func loadFromDevice(patches: [G2Patch], performanceName: String = "",
                               performance: G2PerformanceSettings? = nil)
    {
        slots = fourSlots(patches)
        mirrorsDevice = true
        selectedSlot = 0
        fileName = "Nord G2"
        errorMessage = nil
        resetUndoHistory()
        withoutParameterPageEcho {
            resetPerformanceSettings()
            adoptDevicePerformance(performance)
            focusFirstAssignedParameterPage()
        }
        self.performanceName = performanceName
        forgetFiles()
    }

    /// Ustawienia performance'u odczytane z Norda (nagłówek `0x10` + gałki globalne `0x5E`).
    /// Bez tego dokument z zawartością Norda miał ustawienia domyślne, a Save Performance
    /// zapisywał je zamiast prawdziwych: sloty, zakresy klawiatury, tempo i gałki globalne.
    private func adoptDevicePerformance(_ device: G2PerformanceSettings?) {
        guard let device else { return }
        performance = device
        hasPerformanceSettings = true
    }

    /// Dokładnie cztery sloty — brakujące dopełnia pusty patch.
    private func fourSlots(_ patches: [G2Patch]) -> [G2Patch] {
        let count = min(patches.count, Self.slotTotal)
        return Array(patches.prefix(count))
            + Array(repeating: emptyPatch(), count: Self.slotTotal - count)
    }

    /// Sheety i ustawienia performance'u nie powinny przetrwać wczytania innego pliku.
    private func resetPerformanceSettings() {
        let globalPages = performance.globalPagesEnabled
        showPatchSettings = false
        showPatchNotes = false
        showPerformanceSettings = false
        performance = G2PerformanceSettings()
        hasPerformanceSettings = false
        performanceName = ""
        // `Global Pages` przeżywa wczytanie zawartości: u Clavii to stan performance'u,
        // a wczytanie patcha (`CPatch::LoadFromFile`) w ogóle go nie dotyka. Plik `.prf2`
        // ma ten przycisk zapisany i nadpisze go zaraz potem swoją wartością.
        performance.globalPagesEnabled = globalPages
    }

    /// Czyści historię tam, gdzie zawartość slotów podmienia się bez kroku undo (start
    /// aplikacji, odczyt z Norda): akcje z poprzedniej, zwłaszcza snapshotowe (usunięcie,
    /// wklejenie), nadpisałyby wtedy świeżo wczytany patch. Wczytanie pliku, New Patch
    /// i New Performance są krokiem undo, więc starsza historia przy nich zostaje.
    private func resetUndoHistory() {
        undoManager.removeAllActions()
        endParameterGesture()
        undoRevision += 1
    }

    /// Wszystko, co wczytanie patcha, New, Init 1/2 i Init wariacji podmieniają w slocie —
    /// do ⌘Z. Oryginał tych operacji nie cofa; jeden zły klik kasował patch (prośba
    /// użytkownika G2 z FB, 2026-09-25; wczytanie pliku — 2026-11-25).
    private struct SlotContents {
        var patch: G2Patch
        var fileURL: URL?
        var fileData: Data?
        var saved: G2Patch
        var performanceSlotName: String?
        var playState: SlotPlayState?
    }

    /// The slots that played, followed the keyboard and had the focus on the G2 — remembered
    /// with a slot load, so that ⌘Z can give back what the load had changed.
    public struct SlotPlayState: Equatable, Sendable {
        public let playing: [Bool]
        public let keyboard: [Bool]
        public let focus: Int

        public init(playing: [Bool], keyboard: [Bool], focus: Int) {
            self.playing = playing
            self.keyboard = keyboard
            self.focus = focus
        }
    }

    /// What plays on the G2 right now; `nil` without one. Connected by `RootView`.
    public var devicePlayingSlots: (() -> (playing: [Bool], keyboard: [Bool])?)?

    private var currentPlayState: SlotPlayState? {
        devicePlayingSlots?().map { SlotPlayState(playing: $0.playing, keyboard: $0.keyboard, focus: selectedSlot) }
    }

    /// Cofnięta albo ponowiona podmiana slotu — Nord ma dostać z powrotem cały slot, bo różnica
    /// może obejmować wszystko naraz. Most do urządzenia podłącza `RootView`.
    /// `giveBack` — the undone load had changed the playing slots or the keyboard: those
    /// from before come back.
    public var onSlotRestore: ((_ slot: Int, _ giveBack: SlotPlayState?) -> Void)?

    private func slotContents(_ slot: Int) -> SlotContents {
        SlotContents(
            patch: slots[slot],
            fileURL: slotFileURLs[slot],
            fileData: slotFileData[slot],
            saved: savedSlots[slot],
            performanceSlotName: performance.slots.indices.contains(slot) ? performance.slots[slot].name : nil,
            playState: currentPlayState
        )
    }

    /// Para undo/redo dla podmiany slotu: każdy krok zapamiętuje stan, który zastępuje.
    private func registerSlotRestore(_ contents: SlotContents, slot: Int, actionName: String) {
        registerReplacementUndo(actionName) { state in
            let replaced = state.slotContents(slot)
            state.restoreSlot(contents, slot: slot)
            state.registerSlotRestore(replaced, slot: slot, actionName: actionName)
        }
    }

    /// Grupa własna, gdy żadna nie jest otwarta — podmiana zawartości przychodzi też spoza
    /// pętli zdarzeń (odczyt z Norda, mosty).
    private func registerReplacementUndo(_ actionName: String, _ undo: @escaping (PatchState) -> Void) {
        let ownGroup = undoManager.groupingLevel == 0
        if ownGroup { undoManager.beginUndoGrouping() }
        undoManager.registerUndo(withTarget: self, handler: undo)
        undoManager.setActionName(actionName)
        if ownGroup { undoManager.endUndoGrouping() }
    }

    private func restoreSlot(_ contents: SlotContents, slot: Int) {
        endParameterGesture()
        clearMutations(slot: slot)
        slots[slot] = contents.patch
        slotsAwaitingDevice.insert(slot)
        slotFileURLs[slot] = contents.fileURL
        slotFileData[slot] = contents.fileData
        savedSlots[slot] = contents.saved
        if let name = contents.performanceSlotName, performance.slots.indices.contains(slot) {
            performance.slots[slot].name = name
        }
        // What a load had switched on or given the keyboard to goes back, with the focus where
        // it was — a focus left on a silent slot would switch it on once more.
        let giveBack = contents.playState.flatMap { before -> SlotPlayState? in
            guard before.playing.indices.contains(slot) else { return nil }
            let loaded = DeviceConnection.slotSelectionAfterPatchUpload(
                playing: before.playing, keyboard: before.keyboard, target: slot, emptySlots: [],
                loadedKeyboard: .stored
            )
            return loaded != (before.playing, before.keyboard) ? before : nil
        }
        selectedSlot = giveBack?.focus ?? slot
        onSlotRestore?(slot, giveBack)
    }

    /// Wszystko, co wczytanie performance'u (albo patcha „jak oryginał”) podmienia — do ⌘Z.
    private struct DocumentContents {
        var slots: [G2Patch]
        var slotFileURLs: [URL?]
        var slotFileData: [Data?]
        var savedSlots: [G2Patch]
        var performanceFileURL: URL?
        var performanceFileData: Data?
        var savedPerformance: SavedPerformance
        var performance: G2PerformanceSettings
        var hasPerformanceSettings: Bool
        var performanceName: String
        var fileName: String
        var selectedSlot: Int
        /// Tryb Norda z tamtej chwili. Z samej zawartości go nie widać: Nord podaje
        /// ustawienia performance'u także w trybie Patch.
        var devicePerformanceMode: Bool?
    }

    /// Cofnięta albo ponowiona podmiana całej zawartości — Nord ma dostać cztery sloty,
    /// ustawienia performance'u i tryb (`nil` = nieznany). Most do urządzenia podłącza `RootView`.
    public var onDocumentRestore: ((_ performanceMode: Bool?) -> Void)?

    /// Tryb Norda teraz; `nil` bez Norda. Podłącza `RootView`.
    public var devicePerformanceMode: (() -> Bool?)?

    private func documentContents() -> DocumentContents {
        DocumentContents(
            slots: slots, slotFileURLs: slotFileURLs, slotFileData: slotFileData, savedSlots: savedSlots,
            performanceFileURL: performanceFileURL, performanceFileData: performanceFileData,
            savedPerformance: savedPerformance, performance: performance,
            hasPerformanceSettings: hasPerformanceSettings, performanceName: performanceName,
            fileName: fileName, selectedSlot: selectedSlot,
            devicePerformanceMode: devicePerformanceMode?()
        )
    }

    private func registerDocumentRestore(_ contents: DocumentContents, actionName: String) {
        registerReplacementUndo(actionName) { state in
            let replaced = state.documentContents()
            state.restoreDocument(contents)
            state.registerDocumentRestore(replaced, actionName: actionName)
        }
    }

    private func restoreDocument(_ contents: DocumentContents) {
        endParameterGesture()
        clearMutations()
        comparedVariations = [:]
        errorMessage = nil
        slots = contents.slots
        slotsAwaitingDevice.formUnion(slots.indices)
        slotFileURLs = contents.slotFileURLs
        slotFileData = contents.slotFileData
        savedSlots = contents.savedSlots
        savedPerformance = contents.savedPerformance
        performance = contents.performance
        hasPerformanceSettings = contents.hasPerformanceSettings
        performanceName = contents.performanceName
        fileName = contents.fileName
        performanceFileData = contents.performanceFileData
        performanceFileURL = contents.performanceFileURL
        selectedSlot = contents.selectedSlot
        onDocumentRestore?(contents.devicePerformanceMode)
    }

    // MARK: - Wczytanie z Norda na prośbę użytkownika

    private enum RequestedDeviceLoad {
        /// Wysłana prośba o patch z banku — jego odczyt będzie krokiem undo.
        case waiting
        /// Krok undo już jest; kolejne odczyty tego samego wczytania nic nie dopisują.
        case recorded
    }

    @ObservationIgnored private var requestedDeviceLoad: RequestedDeviceLoad?

    /// Voice mode of a slot before a sequencer's "By itself" made it Mono — given back when the sequencer
    /// plays with the keys again (`PatchState+AddSequencer`). Memory of the session, not of the patch.
    @ObservationIgnored public internal(set) var voiceModeBeforeSequencer: [Int: Int] = [:]

    /// Użytkownik wybrał patch albo performance z banku Norda (panel Banks, wtyczka).
    public func expectBankLoad() {
        guard requestedDeviceLoad == nil else { return }
        requestedDeviceLoad = .waiting
        playStateBeforeBankLoad = currentPlayState
    }

    public func endBankLoad() {
        requestedDeviceLoad = nil
        playStateBeforeBankLoad = nil
    }

    /// Taken when the load is asked for: by the time the patch is read back, the G2 may
    /// already play the slot it went into.
    @ObservationIgnored private var playStateBeforeBankLoad: SlotPlayState?

    /// Co z historią po podmianie zawartości odczytanej z Norda: wczytanie, o które prosił
    /// użytkownik, można cofnąć; zmiana zrobiona na samym urządzeniu czyści historię.
    private func settleDeviceReplacement(changed: Bool, requested: Bool = false, record: () -> Void) {
        guard changed, requestedDeviceLoad != .recorded else { return }
        guard requested || requestedDeviceLoad == .waiting else {
            resetUndoHistory()
            return
        }
        endParameterGesture()
        record()
        if requestedDeviceLoad != nil { requestedDeviceLoad = .recorded }
    }

    // MARK: - Zmiany przychodzące Z URZĄDZENIA

    /// Gałka ruszona ostatnio NA FRONCIE Norda. Kanwa daje jej focus (obwódkę) tak samo
    /// jak po kliknięciu, więc strzałki dostrajają potem właśnie ją. Nord sam nie zgłasza
    /// zaznaczonego parametru (`0x2F` tylko na pytanie `0x2E`, podsłuch 2026-11-04), ale
    /// każdy ruch gałki przychodzi z pełnym adresem → [[Docs/usb/notifications]].
    public struct DeviceParameterTouch: Equatable {
        public let slot: Int
        public let area: PatchArea
        public let moduleID: Int
        public let paramIndex: Int
        /// Kolejny numer ruchu — ta sama gałka kręcona dalej to nowa wartość, więc kanwa
        /// odświeża czas, przez który trzyma jej ramkę.
        public let serial: Int

        public init(slot: Int, area: PatchArea, moduleID: Int, paramIndex: Int, serial: Int) {
            self.slot = slot
            self.area = area
            self.moduleID = moduleID
            self.paramIndex = paramIndex
            self.serial = serial
        }
    }

    /// Każdy slot ma własną property — zmiana w slocie N nie wyzwala re-renderu kanwy
    /// innych slotów (@Observable śledzi na poziomie property, nie indeksu tablicy).
    public private(set) var deviceParameterTouch0: DeviceParameterTouch?
    public private(set) var deviceParameterTouch1: DeviceParameterTouch?
    public private(set) var deviceParameterTouch2: DeviceParameterTouch?
    public private(set) var deviceParameterTouch3: DeviceParameterTouch?

    /// Gdy true, `applyDeviceParameter` pomija aktualizację touch —
    /// wywoływacz ustawi ją raz na końcu batcha. Nie obserwowane → nie wyzwala @Observable.
    @ObservationIgnored private var _suppressingAllTouches = false

    private func touchSerial(slot: Int) -> Int {
        switch slot {
        case 0: deviceParameterTouch0?.serial ?? 0
        case 1: deviceParameterTouch1?.serial ?? 0
        case 2: deviceParameterTouch2?.serial ?? 0
        default: deviceParameterTouch3?.serial ?? 0
        }
    }

    private func setTouch(_ touch: DeviceParameterTouch) {
        switch touch.slot {
        case 0: deviceParameterTouch0 = touch
        case 1: deviceParameterTouch1 = touch
        case 2: deviceParameterTouch2 = touch
        default: if touch.slot == 3 { deviceParameterTouch3 = touch }
        }
    }

    /// Zacznij batch: kolejne `applyDeviceParameter` nie aktualizują touch.
    public func beginDeviceParameterBatch() {
        _suppressingAllTouches = true
    }

    /// Zakończ batch: odblokuj touch i ustaw go raz dla ostatniego parametru.
    public func endDeviceParameterBatch(slot: Int, area: PatchArea, moduleID: Int,
                                        paramIndex: Int, batchCount: Int)
    {
        _suppressingAllTouches = false
        setTouch(DeviceParameterTouch(slot: slot, area: area, moduleID: moduleID,
                                      paramIndex: paramIndex,
                                      serial: touchSerial(slot: slot) + batchCount))
    }

    /// Parametr zmieniony NA FRONCIE Norda. Zapisujemy do modelu, ale **nie** odsyłamy
    /// z powrotem (`onLiveParameterChange` pominięty) — inaczej powstałaby pętla echa —
    /// i **nie** rejestrujemy undo: to lustro stanu sprzętu, a nie edycja użytkownika,
    /// więc ⌘Z cofałoby coś, czego na urządzeniu i tak już nie ma.
    public func applyDeviceParameter(slot: Int, area: PatchArea, moduleID: Int,
                                     paramIndex: Int, value: Int, variation: Int)
    {
        guard slots.indices.contains(slot), !slotsAwaitingDevice.contains(slot) else { return }
        if !_suppressingAllTouches {
            setTouch(DeviceParameterTouch(slot: slot, area: area, moduleID: moduleID,
                                          paramIndex: paramIndex,
                                          serial: touchSerial(slot: slot) + 1))
        }
        turningKnob(of: [moduleID], slot: slot, area: area) {
            followingDevice(slot: slot) {
                slots[slot].setParameter(moduleID: moduleID, paramIndex: paramIndex,
                                         value: value, in: area, variation: variation)
            }
        }
        storeInFocusedBox(slot: slot, variation: variation) {
            $0[G2Individual.Key(area: area, moduleID: moduleID, paramIndex: paramIndex)]
                = Double(max(0, min(127, value)))
        }
        updateAdjusterBaseline(slot: slot, area: area, moduleID: moduleID, paramIndex: paramIndex,
                               value: max(0, min(127, value)), variation: variation)
        // Gałka z blokadą wariacji ruszona na Nordzie: Nord zmienił tylko grającą wariację,
        // pozostałe siedem dostaje tę samą wartość od nas.
        guard variation < G2Patch.initVariation || variation == G2Patch.mutatorVariation,
              isParameterVariationLocked(slot: slot, moduleID: moduleID, paramIndex: paramIndex, area: area)
        else { return }
        let clamped = max(0, min(127, value))
        for other in 0 ..< G2Patch.initVariation where other != variation {
            turningKnob(of: [moduleID], slot: slot, area: area) {
                slots[slot].setParameter(moduleID: moduleID, paramIndex: paramIndex,
                                         value: clamped, in: area, variation: other)
            }
            onLiveParameterChange?(slot, area, moduleID, paramIndex, clamped, other)
        }
    }

    /// Ustawienie patcha (obszar 2) zmienione NA FRONCIE Norda: gałka albo źródło morfu
    /// (moduł 1) oraz Glide/Bend/Vibrato/Arp (moduły 3–7). Te same zasady co przy
    /// `applyDeviceParameter` — bez odsyłania z powrotem i bez undo.
    ///
    /// Do 2026-09-09 obszar 2 w ogóle tu nie docierał: dekoder sprowadzał numer obszaru
    /// do `PatchArea`, więc ustawienie patcha przebierało się za moduł FX o tym samym
    /// numerze → [[Docs/usb/notifications]].
    public func applyDeviceSetting(slot: Int, moduleID: Int, paramIndex: Int,
                                   value: Int, variation: Int)
    {
        guard slots.indices.contains(slot), !slotsAwaitingDevice.contains(slot),
              slots[slot].variationSettings.indices.contains(variation) else { return }
        let clamped = max(0, min(127, value))
        let key = G2Individual.Key.setting(module: moduleID, param: paramIndex)
        if moduleID == Self.morphSettingsModule {
            storeInFocusedBox(slot: slot, variation: variation) { $0[key] = Double(clamped) }
            followingDevice(slot: slot) {
                if paramIndex < G2Morph.count {
                    turningKnob { slots[slot].setMorphDial(paramIndex, in: variation, value: clamped) }
                } else if paramIndex < G2Morph.count * 2 {
                    slots[slot].setMorphMode(paramIndex - G2Morph.count, in: variation, value: clamped)
                }
            }
            return
        }
        guard let setting = G2PatchSetting.allCases.first(where: {
            $0.module == moduleID && $0.param == paramIndex
        }) else { return }
        storeInFocusedBox(slot: slot, variation: variation) { $0[key] = Double(clamped) }
        followingDevice(slot: slot) {
            turningKnob { slots[slot].variationSettings[variation][keyPath: setting.keyPath] = clamped }
        }
    }

    /// Inny patch załadowany NA URZĄDZENIU — podmieniamy zawartość tego slotu.
    /// Tylko gdy w edytorze jest widok urządzenia: otwarty plik użytkownika ma
    /// pierwszeństwo i nie może zostać skasowany przez ruch na froncie Norda.
    ///
    /// Zmiana zrobiona na urządzeniu czyści historię — ten sam powód co przy `loadFromDevice`;
    /// patch z banku wybrany w edytorze i Get Active Slot można cofnąć
    /// (`settleDeviceReplacement`). Slot traci swój plik: jego zawartość przyszła z Norda.
    ///
    /// `force` — Synth ▸ Get Active Slot from G2: użytkownik sam prosi o patch z Norda,
    /// więc podmieniamy slot także wtedy, gdy edytor pokazywał coś innego.
    public func replaceSlotFromDevice(slot: Int, patch: G2Patch, force: Bool = false) {
        guard force || mirrorsDevice, slots.indices.contains(slot) else { return }
        var before = slotContents(slot)
        if let remembered = playStateBeforeBankLoad { before.playState = remembered }
        let changed = patch != slots[slot]
        clearMutations(slot: slot, ifReplacing: slots[slot], with: patch)
        slots[slot] = patch
        slotsAwaitingDevice.remove(slot)
        slotFileURLs[slot] = nil
        slotFileData[slot] = nil
        markSlotSaved(slot)
        settleDeviceReplacement(changed: changed, requested: force) {
            registerSlotRestore(before, slot: slot, actionName: "Load from G2")
        }
        if slot == selectedSlot {
            withoutParameterPageEcho { focusFirstAssignedParameterPage() }
        }
    }

    /// Wszystkie sloty odczytane na nowo po zmianie na urządzeniu. W odróżnieniu od
    /// `loadFromDevice` **nie ruszamy wybranego slotu** — użytkownik patrzy na konkretny
    /// i przeskok na A po każdym załadowaniu patcha byłby dla niego zmianą widoku,
    /// o którą nie prosił.
    ///
    /// Na ekranie ląduje wtedy zawartość Norda, a nie plik: żadnego pliku do zapisania.
    /// Trzymanie starych plików znaczyłoby, że Save wpisuje do pliku użytkownika patche,
    /// które przyszły z urządzenia.
    ///
    /// `force` — zmiana trybu z edytora (przycisk Perf): użytkownik sam prosi o zawartość
    /// Norda, więc wchodzi zawsze i można ją cofnąć.
    public func replaceSlotsFromDevice(patches: [G2Patch], performanceName: String = "",
                                       performance: G2PerformanceSettings? = nil, force: Bool = false)
    {
        guard force || mirrorsDevice, !patches.isEmpty else { return }
        let before = documentContents()
        let changed = fourSlots(patches) != slots
        for (slot, patch) in fourSlots(patches).enumerated() where slots.indices.contains(slot) {
            clearMutations(slot: slot, ifReplacing: slots[slot], with: patch)
        }
        slots = fourSlots(patches)
        fileName = "Nord G2"
        withoutParameterPageEcho {
            resetPerformanceSettings()
            adoptDevicePerformance(performance)
            focusFirstAssignedParameterPage()
        }
        self.performanceName = performanceName
        forgetFiles()
        mirrorsDevice = true
        settleDeviceReplacement(changed: changed, requested: force) {
            registerDocumentRestore(before, actionName: "Load from G2")
        }
    }

    /// Wariacja przełączona na froncie Norda — gałki mają pokazać wartości tej wariacji.
    public func applyDeviceVariation(slot: Int, variation: Int) {
        guard slots.indices.contains(slot), !slotsAwaitingDevice.contains(slot),
              slots[slot].activeVariation != variation else { return }
        followingDevice(slot: slot) { slots[slot].setActiveVariation(variation) }
    }

    /// File ▸ Open Patch, Open Recent, biblioteka plików i polecenia z zewnątrz. `.pch2` wchodzi do
    /// slotu z focusem — jak u Clavii przy Nordzie w trybie Patch
    /// (`CreateDownloadPatchFromFile(slot z focusem)`), a sloty są u nas zawsze. `.prf2`
    /// zastępuje wszystkie cztery sloty.
    ///
    /// Zwraca `true`, gdy zmienił się tylko slot z focusem — wtedy do Norda jedzie sam on.
    @discardableResult
    public func load(url: URL, patchOpenMode: PatchOpenMode = .stored) -> Bool {
        if url.pathExtension.lowercased() == "prf2" {
            loadPerformance(url: url)
            return false
        }
        if patchOpenMode == .likeOriginal {
            loadAsOnlyPatch(url: url)
            return false
        }
        load(url: url, intoSlot: selectedSlot)
        return true
    }

    /// Opcja „jak oryginał” (`CreateDownloadPerformanceFromPatch`): plik do slotu A, B–D
    /// puste, ustawienia performance'u porzucone — do Norda jadą wszystkie cztery sloty.
    /// Pliku, którego nie da się odczytać, nie ma czym zastąpić, więc wtedy nic nie znika.
    private func loadAsOnlyPatch(url: URL) {
        let before = documentContents()
        guard readPatch(url: url, intoSlot: 0) else { return }
        // B–D are emptied below, their Mutators with them.
        clearMutations()
        let patch = slots[0]
        let data = slotFileData[0]
        resetPerformanceSettings()
        slots = fourSlots([patch])
        slotsAwaitingDevice.formUnion(slots.indices)
        forgetFiles()
        slotFileURLs[0] = url
        slotFileData[0] = data
        fileName = url.lastPathComponent
        selectedSlot = 0
        registerDocumentRestore(before, actionName: "Load Patch")
    }

    /// Patch z banku Norda przy opcji „jak oryginał” (#137): cztery puste sloty, focus na A,
    /// bez ustawień performance'u. Puste B–D jadą potem do Norda, a slot A wypełnia sam Nord
    /// (`0x0A`) — patrz `DeviceConnection.loadFromBankAsOnlyPatch`.
    public func clearSlotsForBankPatch() {
        let before = documentContents()
        clearMutations()
        resetPerformanceSettings()
        slots = fourSlots([])
        selectedSlot = 0
        comparedVariations = [:]
        fileName = "Nord G2"
        errorMessage = nil
        endParameterGesture()
        forgetFiles()
        registerDocumentRestore(before, actionName: "Load Patch")
        // Patch z banku, który zaraz przyjdzie do slotu A, należy do tego samego kroku.
        requestedDeviceLoad = .recorded
    }

    /// Wczytanie innego patcha unieważnia potomstwo mutatora — dotyczyło tamtych modułów.
    private func loadPerformance(url: URL) {
        clearMutations()
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            let parsed = try PatchParser.parseFile(data: data)
            let before = documentContents()
            slots = fourSlots(parsed.patches.enumerated().map { index, patch in
                var patch = patch
                patch.upgradeLegacyModules()
                patch.fillMissingParameters()
                patch.recomputeUprates()
                patch.removeOverlaps()
                variationLockMemory.restore(into: &patch, key: VariationLockMemory.key(for: url, slot: index))
                return patch
            })
            slotsAwaitingDevice.formUnion(slots.indices)
            selectedSlot = 0
            comparedVariations = [:]
            fileName = url.lastPathComponent
            mirrorsDevice = false
            errorMessage = nil
            endParameterGesture()
            resetPerformanceSettings()
            // Nazwą performance'u jest nazwa pliku bez rozszerzenia — pola na nią plik nie
            // ma, a oryginał robi dokładnie to samo (`MakePerformanceNameFromFileName`).
            performanceName = url.deletingPathExtension().lastPathComponent
            if let loaded = parsed.performance {
                performance = loaded
                performance.shiftGlobalKnobsOfReshapedParameters(original: parsed.patches)
                performance.dropGlobalKnobs(removedFrom: parsed.patches, upgraded: slots)
                performance.swapMorphGlobalKnobs(original: parsed.patches)
                hasPerformanceSettings = true
                // Pole `focus` mówi, na którym slocie performance ma się otworzyć.
                selectedSlot = min(max(loaded.focusedSlot, 0), slots.count - 1)
                switchOffEmptySlots()
            }
            forgetFiles()
            performanceFileURL = url
            performanceFileData = data
            focusFirstAssignedParameterPage()
            RecentFiles.remember(url)
            registerDocumentRestore(before, actionName: "Load Performance")
        } catch {
            errorMessage = "[\(url.lastPathComponent)]\n\(error.localizedDescription)\n\nTechnical: \(error)"
            print("Parse error for \(url.path): \(error)")
            if let data = try? Data(contentsOf: url) {
                let preview = data.prefix(100).map { String(format: "%02x", $0) }.joined(separator: " ")
                print("First 100 bytes: \(preview)")
            }
        }
    }

    /// A `.prf2` often marks slots as playing although they hold no modules; the green button
    /// then promises a sound that cannot come. Those slots open switched off (our choice,
    /// 2026-11-26; the original editor shows the file as it is). A performance with nothing
    /// in any slot is left alone — one slot has to play.
    private func switchOffEmptySlots() {
        let empty = slots.indices.filter { slots[$0].voiceModules.isEmpty && slots[$0].fxModules.isEmpty }
        let filled = performance.slots.indices.filter { !empty.contains($0) }
        guard !empty.isEmpty,
              let first = filled.first(where: { performance.slots[$0].enabled }) ?? filled.first
        else { return }
        for index in empty where performance.slots.indices.contains(index) {
            performance.slots[index].enabled = false
            performance.slots[index].keyboard = false
        }
        performance.slots[first].enabled = true
        if !performance.slots.contains(where: { $0.enabled && $0.keyboard }) {
            performance.slots[first].keyboard = true
        }
        if empty.contains(selectedSlot) {
            selectedSlot = first
            performance.focusedSlot = first
        }
    }

    /// File → Open To ▸ Slot X. Clavia `HandleMenuFileOpenTo(slot)`: okno wyboru pliku,
    /// sprawdzenie File Data (GetFileType)() == 1 (**tylko patch**, performance odpada) i
    /// `CreatePerformancePatchFromFile(topPerformance, slot, …)` — wczytany patch wchodzi do
    /// wskazanego slotu, a pozostałe trzy grają dalej.
    ///
    /// Plik staje się plikiem tego slotu (Save pisze do niego), a `.prf2`, jeśli jest otwarty,
    /// zostaje plikiem performance'u — Save Performance zapisze go już z nowym slotem.
    /// Focus przenosimy na slot z tego samego powodu co w `newPatch(inSlot:)`.
    public func load(url: URL, intoSlot slot: Int) {
        guard slots.indices.contains(slot) else { return }
        let before = slotContents(slot)
        guard readPatch(url: url, intoSlot: slot) else { return }
        registerSlotRestore(before, slot: slot, actionName: "Load Patch")
    }

    /// Plik do slotu, bez kroku undo — ten rejestruje wołający. `false` = slot nietknięty.
    private func readPatch(url: URL, intoSlot slot: Int) -> Bool {
        guard url.pathExtension.lowercased() == "pch2" else {
            errorMessage = "Open To takes a single patch (.pch2).\nSelected: \(url.lastPathComponent)"
            return false
        }
        clearMutations(slot: slot)
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            guard var patch = try PatchParser.parseFile(data: data).patches.first else { return false }
            // Moduły ze starych OS-ów w postaci, którą Nord zna (#168) — jak oryginał przy otwarciu.
            patch.upgradeLegacyModules()
            patch.fillMissingParameters()
            // Pliki z bety 0.1 mają uprate 0 tam, gdzie oryginał ma 1 (bug-history #141).
            // Poprawiamy po cichu, zanim slot zostanie oznaczony jako zapisany.
            patch.recomputeUprates()
            // Plik z zachodzącymi modułami (np. zbudowany poza edytorem) rozsuwamy po cichu.
            patch.removeOverlaps()
            variationLockMemory.restore(into: &patch, key: VariationLockMemory.key(for: url))
            // `.pch2` nie niesie nazwy patcha — u oryginału slot nazywa się jak plik. To samo
            // robi już wysyłka do Norda (`performUpload`), a w `.prf2` nazwę trzyma sekcja 0x11.
            // Odstępstwo: ozdobniki „ — Autor [hash]” z plików z internetu odpadają przed obcięciem.
            if patch.name.isEmpty {
                patch.name = PluginBrowser.nameFromFile(url)
            }
            slots[slot] = patch
            slotsAwaitingDevice.insert(slot)
            comparedVariations[slot] = nil
            slotFileData[slot] = data
            slotFileURLs[slot] = url
            markSlotSaved(slot)
            if hasPerformanceSettings, performance.slots.indices.contains(slot) {
                performance.slots[slot].name = patch.name
            }
            if !isLoaded { fileName = url.lastPathComponent }
            mirrorsDevice = false
            selectedSlot = slot
            errorMessage = nil
            endParameterGesture()
            focusFirstAssignedParameterPage()
            RecentFiles.remember(url)
            return true
        } catch {
            errorMessage = "[\(url.lastPathComponent)]\n\(error.localizedDescription)\n\nTechnical: \(error)"
            return false
        }
    }

    /// File ▸ Save — patch slotu z focusem do jego `.pch2` (`CPatch::SavePatch`). Bez pliku
    /// menu pyta najpierw o miejsce (`save(as:)`).
    public func save() {
        save(slot: selectedSlot)
    }

    public func save(slot: Int) {
        guard slotFileURLs.indices.contains(slot), let url = slotFileURLs[slot] else {
            errorMessage = "There is no file to save into. Use Save As instead."
            return
        }
        writeSlot(slot, to: url)
    }

    /// „Save As" — patch slotu z focusem do wskazanego `.pch2`, który od tej chwili jest
    /// plikiem tego slotu. Slot bez pliku (nowy patch, zawartość z Norda) dostaje szkielet
    /// z `PatchParser`, więc zapisać da się wszystko, co widać na ekranie.
    public func save(as url: URL) {
        save(slot: selectedSlot, as: url)
    }

    public func save(slot: Int, as url: URL) {
        guard writeSlot(slot, to: url) else { return }
        slotFileURLs[slot] = url
        RecentFiles.remember(url)
    }

    /// File ▸ Save Performance — cztery sloty i nagłówek do otwartego `.prf2`
    /// (`CPerformanceManager::SavePerformance`). Bez pliku menu pyta o miejsce.
    public func savePerformance() {
        guard let url = performanceFileURL else {
            errorMessage = "There is no performance file to save into. Use Save Performance As instead."
            return
        }
        writePerformance(to: url)
    }

    /// Save Performance do wskazanego `.prf2`, który od tej chwili jest plikiem performance'u.
    /// Nazwa performance'u idzie za nazwą pliku, jak u Clavii (`SetPerformanceNameWhenPossible`).
    public func savePerformance(as url: URL) {
        let name = url.deletingPathExtension().lastPathComponent
        let previousName = performanceName
        performanceName = name
        guard writePerformance(to: url) else {
            performanceName = previousName
            return
        }
        // Nazwa przed URL-em: nagłówek logu USB powstaje w `fileURL.didSet`.
        fileName = url.lastPathComponent
        performanceFileURL = url
        RecentFiles.remember(url)
    }

    /// „Save From ▸ Slot X" (instrukcja, str. 116) — jeden slot jako osobny plik `.pch2`.
    /// Plik slotu zostaje przy swoim: instrukcja mówi wprost „leaving any original Patch
    /// intact on the disk".
    public func saveSlot(_ slot: Int, to url: URL) {
        guard slots.indices.contains(slot) else { return }
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        do {
            let tags = FinderTags.read(at: url)
            let data = try PatchParser.saveAll(originalData: slotFileData[slot] ?? PatchParser.emptyPatchFile,
                                               patches: [slots[slot]])
            try data.write(to: url, options: .atomic)
            FinderTags.restore(tags, at: url)
            variationLockMemory.store(slots[slot], key: VariationLockMemory.key(for: url))
            RecentFiles.remember(url)
        } catch {
            errorMessage = "Could not save: \(error.localizedDescription)"
        }
    }

    /// „Save InitPatch1 & 2" (instrukcja, str. 116) — bieżący patch jako szablon,
    /// który przyciski „Init 1"/„Init 2" wczytują jednym kliknięciem.
    public func saveInitPatch(slot: Int) {
        do {
            let data = try PatchParser.saveAll(
                originalData: slotFileData[selectedSlot] ?? PatchParser.emptyPatchFile,
                patches: [patch]
            )
            if !InitPatchLibrary.store(data, slot: slot) {
                errorMessage = "Could not write Init Patch \(slot)."
            }
        } catch {
            errorMessage = "Could not build Init Patch \(slot): \(error.localizedDescription)"
        }
    }

    /// Przycisk „Init 1"/„Init 2" — szablon wchodzi do slotu z focusem, tak jak
    /// otwarcie pliku „Open To ▸". Bez zapisanego szablonu nic się nie dzieje. Szablon nie
    /// zostaje plikiem slotu — inaczej ⌘S nadpisałby go edytowanym patchem.
    public func recallInitPatch(slot: Int) {
        guard let url = InitPatchLibrary.url(slot),
              FileManager.default.fileExists(atPath: url.path)
        else {
            errorMessage = "Init Patch \(slot) has not been saved yet."
            return
        }
        let target = selectedSlot
        let before = slotContents(target)
        guard readPatch(url: url, intoSlot: target) else { return }
        slotFileURLs[target] = nil
        registerSlotRestore(before, slot: target, actionName: "Init Patch \(slot)")
    }

    /// Nazwa proponowana w oknie zapisu slotu: pełna nazwa jego pliku, bo nazwa patcha jest
    /// skrócona do 16 znaków. Nazwa patcha zmieniona od otwarcia albo zapisu ma pierwszeństwo.
    public var suggestedFileName: String {
        suggestedFileName(slot: selectedSlot)
    }

    public func suggestedFileName(slot: Int) -> String {
        let name = slots.indices.contains(slot) ? slots[slot].name : ""
        if canSave(slot: slot), let url = slotFileURLs[slot], name == savedSlots[slot].name {
            return url.deletingPathExtension().lastPathComponent
        }
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? Self.emptyPatchName : trimmed
    }

    /// Folder, w którym otwiera się okno zapisu slotu: tam, skąd pochodzi plik slotu, a bez
    /// niego — plik performance'u. `nil` = brak pliku, macOS pokaże ostatnio używany.
    public func saveFolder(slot: Int) -> URL? {
        let slotFile = slotFileURLs.indices.contains(slot) ? slotFileURLs[slot] : nil
        return (slotFile ?? performanceFileURL)?.deletingLastPathComponent()
    }

    /// To samo dla okna zapisu performance'u: najpierw jego `.prf2`, potem oglądany plik.
    public var performanceSaveFolder: URL? {
        (performanceFileURL ?? fileURL)?.deletingLastPathComponent()
    }

    /// Nazwa proponowana w oknie zapisu performance'u.
    public var suggestedPerformanceFileName: String {
        let trimmed = performanceName.trimmingCharacters(in: .whitespaces)
        guard trimmed.isEmpty || trimmed == Self.emptyPerformanceName else { return trimmed }
        // Gdy performance nie ma własnej nazwy, zaproponuj nazwę otwartego pliku slotu.
        if let url = slotFileURLs.compactMap({ $0 }).first {
            return url.deletingPathExtension().lastPathComponent
        }
        return trimmed.isEmpty ? Self.emptyPerformanceName : trimmed
    }

    /// Zapis jednego slotu jako `.pch2`: na bajtach jego pliku, a bez niego na szkielecie.
    @discardableResult
    private func writeSlot(_ slot: Int, to url: URL) -> Bool {
        guard slots.indices.contains(slot) else { return false }
        let original = slotFileData[slot] ?? PatchParser.emptyPatchFile
        guard !original.isEmpty else {
            errorMessage = "The empty-file template is missing, so there is nothing to save into."
            return false
        }
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        do {
            let tags = FinderTags.read(at: url)
            let newData = try PatchParser.saveAll(originalData: original, patches: [slots[slot]])
            try newData.write(to: url, options: .atomic)
            FinderTags.restore(tags, at: url)
            variationLockMemory.store(slots[slot], key: VariationLockMemory.key(for: url))
            slotFileData[slot] = newData
            markSlotSaved(slot)
            errorMessage = nil
            return true
        } catch {
            errorMessage = "Could not save: \(error.localizedDescription)"
            return false
        }
    }

    /// Zapis `.prf2`. Bez pliku źródłowego bierzemy pusty szkielet, a `saveAll` wpisuje w niego
    /// to, co jest w modelu — łącznie z ustawieniami performance'u, nawet gdy nie przyszły
    /// z pliku (zawartość odczytana z Norda): sekcja `0x11` szkieletu jest pusta, więc bez
    /// tego nowy plik nie miałby ani nazw slotów, ani zegara.
    @discardableResult
    private func writePerformance(to url: URL) -> Bool {
        let original = performanceFileData ?? PatchParser.emptyPerformanceFile
        guard !original.isEmpty else {
            errorMessage = "The empty-file template is missing, so there is nothing to save into."
            return false
        }
        let settings = (hasPerformanceSettings || performanceFileData == nil) ? performance : nil
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        do {
            let tags = FinderTags.read(at: url)
            let newData = try PatchParser.saveAll(originalData: original, patches: slots,
                                                  performance: settings)
            try newData.write(to: url, options: .atomic)
            FinderTags.restore(tags, at: url)
            for slot in slots.indices {
                variationLockMemory.store(slots[slot], key: VariationLockMemory.key(for: url, slot: slot))
            }
            performanceFileData = newData
            markPerformanceSaved()
            // Sloty bez własnego pliku mieszkają teraz w `.prf2` — są zapisane.
            for slot in slots.indices where slotFileURLs[slot] == nil {
                markSlotSaved(slot)
            }
            errorMessage = nil
            return true
        } catch {
            errorMessage = "Could not save: \(error.localizedDescription)"
            return false
        }
    }

    /// Plik nie przechowuje aktywnej strony. Po otwarciu wybieramy pierwszą stronę,
    /// która rzeczywiście ma przypisanie, żeby użytkownik nie dostał pustego A1 przy
    /// poprawnie wczytanej mapie zaczynającej się np. od B2.
    public func focusFirstAssignedParameterPage() {
        let index = slots.indices.contains(selectedSlot)
            ? slots[selectedSlot].knobAssignments.firstIndex(where: { $0 != nil })
            : nil
        let page = (index ?? 0) / G2KnobPages.knobsPerPage
        guard storedParameterPage != page else { return }
        // Dotyczy zawsze strony PATCHA — mapa globalna należy do performance'u i wczytanie
        // patcha jej nie rusza. Gdy okno pokazuje właśnie ją, Nord nie ma się o czym dowiadywać.
        storedParameterPage = page
        guard !applyingDeviceParameterPage, !showsGlobalParameterPages else { return }
        onParameterPageChange?(selectedSlot, page, false)
    }
}
