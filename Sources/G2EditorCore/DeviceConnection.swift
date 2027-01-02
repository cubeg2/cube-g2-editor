// DeviceConnection.swift
// Most między UI (PatchState/ContentView) a `G2MidiManager` (actor USB w G2Core).
// Nie zawiera logiki protokołu — tylko stan połączenia widoczny w SwiftUI, samoczynne
// łączenie z urządzeniem i rozdzielanie powiadomień, które Nord nadaje sam z siebie.
//
// Model połączenia jest taki jak w oryginalnym edytorze Clavii (sprawdzone na El Capitan,
// 2026-09-03): **nie ma przycisku Connect**. Edytor sam znajduje urządzenie, sam pokazuje
// to, co na nim jest, i na bieżąco śledzi zmiany robione na froncie Norda.

import Foundation
import G2Core
import Observation

@MainActor
@Observable
public final class DeviceConnection {
    public enum Status: Equatable {
        /// Szukamy urządzenia — nie jest podłączone albo właśnie zniknęło.
        /// To NIE jest błąd: brak Norda w gnieździe to normalny stan pracy z plikami.
        case searching
        case connecting
        case connected
        case error(String)
    }

    public private(set) var status: Status = .searching {
        didSet { if status == .connected { hasLiveDevice = true } }
    }

    /// Było połączenie i nikt jeszcze po nim nie posprzątał (`tick`, `disconnect`). Sam `status`
    /// tego nie powie: nieudana gałka zdąży przestawić go na `.error`, zanim pętla zauważy
    /// brak Norda (#227).
    @ObservationIgnored private var hasLiveDevice = false

    /// Slot AKTYWNY na urządzeniu. Zmienia się w obie strony: gdy użytkownik przełączy
    /// slot w edytorze (`selectTargetSlot`) i gdy przełączy go na froncie Norda
    /// (powiadomienie `SUB_COMMAND_SELECT_SLOT`).
    public private(set) var activeSlot: Int = 0

    /// Czym przedstawiło się urządzenie (model + firmware). `nil` bez połączenia.
    /// Oryginał pyta o to samo pierwszą komendą po otwarciu portu i dopiero wtedy wie,
    /// czym steruje — my dotąd tę odpowiedź wyrzucaliśmy → [[Docs/usb/protocol-map]].
    public private(set) var deviceIdentity: G2UsbProtocol.DeviceIdentity?

    /// Po drugiej stronie stoi wirtualny G2 (atrapa), a nie sprzęt. Belka pisze wtedy
    /// „Virtual G2" i świeci innym kolorem: bez tego emulator zapomniany w tle wygląda
    /// dokładnie jak podłączony Nord, bo przedstawia się tym samym modelem
    /// i firmware'em → [[Docs/usb/emulator]].
    public private(set) var isVirtualDevice = false

    /// Nagłówek performance'u odczytany Z URZĄDZENIA — stąd wiadomo, **które sloty grają
    /// i który dostaje klawiaturę**. `nil`, dopóki Nord tego nie powie; wtedy przyciski
    /// slotów pokazują tylko to, co wie otwarty plik → [[Docs/usb/slots]].
    public private(set) var devicePerformance: G2PerformanceSettings?

    /// Nazwa performance'u, którą urządzenie podało w tej samej odpowiedzi, co nagłówek
    /// (podkomenda `0x29`). Trzymamy ją, żeby nie wysyłać nazwy, którą Nord już ma —
    /// oryginał pilnuje tego samego (Performance dialog (TrySendData) porównuje przed
    /// wysłaniem) → [[Docs/usb/slots]].
    public private(set) var devicePerformanceName: String?

    /// Surowe bajty sekcji `0x11`, tak jak przyszły z urządzenia. To jedyny szkielet
    /// nagłówka, jaki mamy dla performance'u **bez pliku** (nowa performance, zawartość
    /// odczytana z Norda) — zapis idzie przez przepisanie gotowych bajtów, żeby pola,
    /// których nie rozumiemy, zostały takie, jakie urządzenie samo miało.
    public private(set) var devicePerformanceSection: [UInt8]?

    /// Czy Nord stoi w trybie **Performance** (cztery sloty razem), czy **Patch**
    /// (gra jeden). `nil`, dopóki urządzenie nie odpowie. Czytane przy łączeniu
    /// (`0x02` → bit trybu), przestawiane komendą `0x3E`.
    public private(set) var performanceMode: Bool? {
        didSet {
            if let performanceMode { synthSettings?.performanceMode = performanceMode }
        }
    }

    /// Ustawienia samego urządzenia (okno Synth Settings): nazwa Norda, kanały MIDI,
    /// strojenie, pedał, Memory Protect. `nil` bez połączenia — tych danych nie ma
    /// w żadnym pliku, więc bez Norda okno nie ma czego pokazać
    /// → [[Docs/usb/synth-settings]].
    public private(set) var synthSettings: G2SynthSettings?

    /// Surowy payload odpowiedzi `0x03`, tak jak przyszedł. Zapis przepisuje te bajty
    /// z podmienionymi polami — jak przy nagłówku performance'u, żeby pola, których
    /// nie rozumiemy, zostały takie, jakie urządzenie samo miało.
    private var synthSettingsRaw: [UInt8]?

    /// Które sloty grają (`slot enabled` nagłówka, aktualizowane powiadomieniem 0x07).
    /// Puste, gdy urządzenie jeszcze nic nie powiedziało.
    public var playingSlots: [Bool] {
        devicePerformance?.slots.map(\.enabled) ?? []
    }

    /// Które sloty dostają klawiaturę (czerwona kreska nad przyciskiem w oryginale).
    public var keyboardSlots: [Bool] {
        devicePerformance?.slots.map(\.keyboard) ?? []
    }

    // MARK: - Zegar główny

    /// Tempo zegara głównego zgłoszone przez urządzenie. `nil`, dopóki Nord nic nie
    /// powiedział — wtedy pasek pokazuje `---`, tak jak oryginał bez patcha.
    ///
    /// Dwa źródła, bo urządzenie ma dwa zegary: własny (nagłówek performance'u, potem
    /// powiadomienia `0x3F`) i zewnętrzny (`0x5D`, 16-bitowy). Oryginał wybiera między
    /// nimi tak samo, w `CSynth::GetClockRate` → [[Docs/ui/master-clock]] §6.1.
    public var clockBPM: Int? {
        clockIsExternal ? externalClockBPM ?? internalClockBPM : internalClockBPM
    }

    private var internalClockBPM: Int?
    private var externalClockBPM: Int?
    public private(set) var clockRunning = false
    /// Tempo przychodzi z zewnątrz (MIDI clock) — odczyt na czerwono, strzałki martwe.
    /// Fałsz, dopóki urządzenie nie odpowie na pytanie o zegar: tak samo zakłada oryginał
    /// → [[Docs/ui/master-clock]] §6.2.
    public private(set) var clockIsExternal = false

    /// Trwa wysyłka zawartości edytora do Norda — tekst do pokazania użytkownikowi
    /// (`nil`, gdy nic nie wysyłamy). Wysyłka jednego slotu to kilkaset komend, więc
    /// bez tego wygląda jak zawieszenie aplikacji.
    public private(set) var sendProgress: String?
    /// Ułamek wysyłki slot po slocie (0…1) dla paska nad kanwą; `nil` = postęp nieznany
    /// (cały performance jedną komendą, odczyt z Norda) — pasek jedzie wtedy bez procentów.
    public private(set) var transferFraction: Double?
    public var isSending: Bool {
        sendProgress != nil
    }

    /// Trwa odczyt Z Norda — patch załadowany na froncie urządzenia, przełączony slot,
    /// zwolniony performance. Cztery sloty to ~72 kB czytane przy zatrzymanym strumieniu,
    /// więc bez sygnału edytor przez tę chwilę wygląda na zawieszony.
    public private(set) var loadProgress: String?
    public var isLoading: Bool {
        loadProgress != nil
    }

    /// Czy urządzenie robi coś, na co użytkownik czeka: wysyłka, odczyt albo pierwsze
    /// czytanie slotów po podłączeniu. Stąd kręcące się kółko w pasku narzędzi.
    public var isBusy: Bool {
        isSending || isLoading || status == .connecting || bankUpload != nil
    }

    /// Patch z banku Norda w drodze: od `0x0A` do końca odczytu slotu, który Nord po nim
    /// ogłasza — a gdy odczyt nie przyjdzie, najwyżej `bankLoadHold`. Między nimi nic się
    /// nie dzieje, więc `isBusy` tej przerwy nie widział i dało się kliknąć następny patch.
    public private(set) var isLoadingFromBank = false
    /// Początek i koniec wczytania z banku — edytor robi z niego krok Undo.
    @ObservationIgnored public var onBankLoadWillStart: (() -> Void)?
    @ObservationIgnored public var onBankLoadDidEnd: (() -> Void)?
    @ObservationIgnored private var bankLoadRelease: Task<Void, Never>?
    private static let bankLoadHold: UInt64 = 4_000_000_000

    /// Czy wolno teraz zmienić patch (przeglądarka wyszarza listy, gdy nie — prośba
    /// użytkownika 2026-10-15). Bez Norda zawsze wolno.
    public var acceptsPatchChange: Bool {
        !isBusy && !isLoadingFromBank
    }

    /// Poziomy wskaźników VU odczytane ze strumienia urządzenia dla slotu `meterSlot`.
    /// Puste, dopóki nie ma połączenia — wtedy wskaźniki na panelach są wygaszone.
    public private(set) var meters: [G2MeterReading] = []
    /// Grupy diod z tego samego strumienia: który krok sekwencera (albo które wyjście
    /// multipleksera) świeci w tej chwili — patrz `G2LedGroupReading`.
    public private(set) var ledGroups: [G2LedGroupReading] = []
    /// Pojedyncze diody (obwiednie, LFO, „Link" sekwencera) — osobny komunikat `0x39`.
    public private(set) var leds: [G2LedReading] = []
    public private(set) var meterSlot: Int = 0
    /// What each slot sends out (0…`G2VisualStream.meterSegments`) — the meters under the
    /// slot buttons. The G2 reports a slot only when its meters change, so a value stands
    /// until the next report.
    public private(set) var slotLevels = [Int](repeating: 0, count: G2UsbProtocol.maxSlots)
    /// The last half minute of the meters of every slot, for the Levels window.
    public let levels = LevelRecorder()

    /// Obciążenie DSP każdego slotu, po jednym odczycie na obszar (`0x72`). Urządzenie
    /// nadaje je samo po każdej zmianie struktury patcha, więc panel pokazuje stan
    /// aktualny bez odpytywania. Puste, dopóki nie ma połączenia.
    public private(set) var patchLoad: [Int: [PatchArea: G2PatchLoad]] = [:]

    /// Ile głosów Nord NAPRAWDĘ dał slotom A–D (`0x05`) — `nil`, dopóki nie odpowiedział.
    /// Nord gra po cichu mniej głosów, gdy patch się nie mieści; pasek pokazuje to jak
    /// oryginał, „7 (32)" → [[Docs/context/firmware-resources]].
    public private(set) var assignedVoices: [Int]?
    private var voiceRefreshTask: Task<Void, Never>?

    /// Obciążenie jednego obszaru slotu, o ile urządzenie już je podało.
    public func patchLoad(slot: Int, area: PatchArea) -> G2PatchLoad? {
        patchLoad[slot]?[area]
    }

    /// Zawartość banków w pamięci Norda. Czytana sama na końcu każdego połączenia
    /// (`readBanksAfterConnect`), potem na żądanie z panelu (`refreshBankList()`).
    public private(set) var bankEntries: [G2BankEntry] = []
    public private(set) var isReadingBanks = false

    /// Co panel Banks ostatnio załadował i dokąd: slot (0–3, performance = 4) → `G2BankEntry.id`.
    /// Panel podświetla te wiersze literą slotu. Znacznik gaśnie, gdy edytor wyśle do slotu
    /// własną zawartość (`send`) — wtedy w slocie nie leży już to, co w banku.
    /// Ładowania z frontu Norda tu nie widać: urządzenie nie mówi, skąd wziął patch.
    public private(set) var bankLoads: [Int: String] = [:]

    /// Dlaczego ostatnie ładowanie z banku się nie udało — panel pokazuje to nad listą.
    /// Nieudane ładowanie to nie zerwane połączenie: do 2026-10-14 przestawiało cały
    /// `status` na `.error`, a panel chował wtedy listę za mylącym „No G2 connected”.
    public private(set) var bankLoadError: String?

    /// Dlaczego ostatnia wysyłka patcha do slotu się nie udała — kanwa pokazuje to na
    /// pasku, dopóki slot nie zostanie potwierdzony. Sam `status = .error` nie wystarczał:
    /// `tick` po 2 s przestawia go z powrotem na `.connected`, więc użytkownik widział
    /// najwyżej mignięcie czerwonej kropki, a slot milczał dalej → [[Docs/context/bug-history]] #143.
    public private(set) var uploadFailure: String?

    /// Patch, którego komunikat przekracza `largeUploadThreshold`: wysyłka czeka, aż użytkownik
    /// powie, czy go wysłać. `nil`, gdy nic nie czeka. Okno pytania pokazuje ContentView.
    public private(set) var largeUploadPrompt: LargeUploadPrompt?
    private var largeUploadAnswer: CheckedContinuation<Bool, Never>?
    /// Ostatnia próba wysłania całego performance'u skończyła się odmową użytkownika.
    private var declinedLargePerformance = false

    /// Powyżej tylu bajtów w jednym komunikacie `0x37` pytamy, zanim wyślemy.
    /// Zmierzone 2026-11-13 na G2 V1.62: pliki do 64 KB przyjmowane bez zawieszenia.
    /// Próg równa się twardemu limitowi ramki USB — okno w praktyce nie odpala dla żadnego
    /// realnego pliku (największy znany: 64 288 B < 65 535 B) → [[Docs/usb/protocol-map]].
    public nonisolated static let largeUploadThreshold = 65535

    /// Wysyłka, o którą pytamy: co to jest („Slot B” / „Performance”), czym jest („patch” /
    /// „performance”) i ile bajtów ma komunikat.
    public struct LargeUploadPrompt: Equatable {
        public let subject: String
        public let noun: String
        public let bytes: Int

        /// Tytuł okna: „Large Patch” albo „Large Performance”.
        public var title: String {
            "Large \(noun.prefix(1).uppercased() + noun.dropFirst())"
        }

        public var message: String {
            "\(subject): this \(noun) is \(bytes / 1024) KB. The G2 may stop responding to messages "
                + "larger than \(DeviceConnection.largeUploadThreshold / 1024) KB, and then has to be switched "
                + "off and on. Send it anyway?"
        }
    }

    /// Użytkownik odmówił wysyłki dużego patcha — idzie torem nieudanej wysyłki (slot zostaje
    /// niepotwierdzony, pasek mówi dlaczego).
    struct LargeUploadDeclined: Error {
        let bytes: Int
    }

    /// Sloty, których ostatniej wysyłki całości urządzenie NIE potwierdziło (odmowa `0x7E`
    /// albo cisza). Co w nich leży, nie wiadomo — Nord podbija numer sesji nawet patchowi,
    /// którego nie zbudował — więc różnica liczona wobec lustra `patches[]` byłaby
    /// zgadywaniem. Zamiast niej każda kolejna zmiana struktury wysyła slot od nowa
    /// w całości, a gałki do takiego slotu nie idą. Wartość: bajty `.pch2`, na których
    /// slot był budowany (baza ponownej wysyłki).
    private var unconfirmedSlots: [Int: Data?] = [:]

    /// Dokument w drodze do Norda (`send`, `resend`). „Wysłany" staje się dopiero wtedy, gdy
    /// Nord potwierdzi jego sloty — także później, gdy przyjmie dopiero poprawiony patch
    /// (`syncStructure`) albo gdy wysyłka czekała za inną → `settleDelivery` (#228).
    @ObservationIgnored private weak var awaitingDelivery: PatchState?

    /// Ile razy z rzędu łączenie urwało się po otwarciu urządzenia (#235).
    @ObservationIgnored var interruptedConnects = 0
    static let maxInterruptedConnects = 3

    /// Zmiana zrobiona, gdy Nord nie mógł jej przyjąć (#233, #234): w trakcie wysyłki, bo ta
    /// niesie kopię sprzed zmiany, albo po błędzie komunikacji, zanim `tick` uzna łącze za sprawne.
    private struct HeldEdit {
        let slot: Int
        /// Ten sam klucz pod rząd = ta sama gałka w ruchu: liczy się ostatnia wartość.
        let key: [Int]?
        let send: @MainActor (DeviceConnection) -> Void
    }

    /// W kolejności, w jakiej je zrobiono — zwolnienie morfu przed skasowaniem jego modułu
    /// i przypisanie po dodaniu modułu nie mogą zamienić się miejscami.
    @ObservationIgnored private var heldEdits: [HeldEdit] = []
    /// Ile wysyłek (`send`, `upload`) trwa, licząc przerwy między ich krokami.
    @ObservationIgnored private var deliveries = 0
    /// Slot wybrany w edytorze w trakcie wysyłki — jej koniec ustawia fokus Norda po swojemu.
    @ObservationIgnored private var slotChosenDuringDelivery: Int?

    /// Log surowych bajtów USB na konsolę. Domyślnie WYŁĄCZONY: `print` wykonuje się
    /// wewnątrz aktora USB, więc przy ruchu gałki (dziesiątki ramek/s) kosztuje na tym
    /// samym torze, którym lecą komendy. Włączany ręcznie, gdy trzeba zobaczyć transport.
    public var usbLogEnabled = false {
        didSet {
            guard usbLogEnabled != oldValue else { return }
            let enabled = usbLogEnabled
            Task { [weak self] in await self?.setLogging(enabled) }
        }
    }

    // MARK: - Wejścia z aplikacji (ustawia `RootView`)

    /// The G2 confirmed a whole patch in these slots: what it sends about them now concerns that patch.
    public var onSlotsDelivered: ((_ slots: Set<Int>) -> Void)?

    /// Zawartość slotów ściągnięta z urządzenia po połączeniu.
    public var onPatchesDownloaded: (([G2Patch]) -> Void)?
    /// Ruch gałki NA NORDZIE — parametr zmieniony na froncie urządzenia.
    public var onDeviceParameterChange: ((_ slot: Int, _ area: PatchArea, _ moduleID: Int, _ paramIndex: Int, _ value: Int, _ variation: Int) -> Void)?
    /// Wywoływane przed batchem ≥2 parametrów — odbiorca może wywołać `beginDeviceParameterBatch()`.
    public var onDeviceParameterBatchWillStart: (() -> Void)?
    /// Wywoływane po batchu — slot/area/moduleID/paramIndex ostatniego param, łączna liczba.
    public var onDeviceParameterBatchDidEnd: ((_ slot: Int, _ area: PatchArea, _ moduleID: Int, _ paramIndex: Int, _ count: Int) -> Void)?
    /// To samo dla obszaru USTAWIEŃ patcha (2): gałki i źródła morfów (moduł 1) oraz
    /// Glide/Bend/Vibrato/Arp (moduły 3–7).
    public var onDeviceSettingChange: ((_ slot: Int, _ moduleID: Int, _ paramIndex: Int, _ value: Int, _ variation: Int) -> Void)?
    /// Przełączenie slotu na froncie urządzenia.
    public var onDeviceSlotChange: ((Int) -> Void)?
    /// Selekcja slotów (grające, klawiatura) zmieniona przyciskami slotów w edytorze
    /// i przyjęta przez Norda albo zmieniona na panelu Norda — dokument ma ją zapisać
    /// razem z performance'em (bug #174, #211).
    public var onSlotSelectionEdited: ((_ enabled: [Bool], _ keyboard: [Bool]) -> Void)?
    /// Przełączenie wariacji na froncie urządzenia.
    public var onDeviceVariationChange: ((_ slot: Int, _ variation: Int) -> Void)?
    /// Strona parametrów wybrana NA PANELU Norda (przyciski A…E / 1…3). `global`
    /// rozróżnia stronę slotu (`0x2D`) od strony performance'u (`0x1E`); `slot` jest
    /// `nil` dla tej drugiej, bo dotyczy całego performance'u.
    public var onDeviceParameterPageChange: ((_ slot: Int?, _ page: Int, _ global: Bool) -> Void)?
    /// Przełącznik Global Pages przestawiony na urządzeniu (`0x3F`, pole 2).
    public var onDeviceGlobalPagesChange: ((Bool) -> Void)?
    /// Slot odczytany na nowo, bo patch zmienił się NA URZĄDZENIU (użytkownik załadował
    /// inny patch z pamięci Norda).
    public var onDevicePatchReloaded: ((_ slot: Int, _ patch: G2Patch) -> Void)?
    /// Wszystkie cztery sloty odczytane na nowo — Nord ogłosił zmianę, ale nie powiedział
    /// którego slotu dotyczy (patrz `G2UsbProtocol.subResponsePerformanceRelease`).
    /// `requested` — prosił o to użytkownik w edytorze, więc podmiana idzie do historii.
    public var onDevicePatchesReloaded: ((_ patches: [G2Patch], _ requested: Bool) -> Void)?
    /// Patch, który edytor trzyma dla danego slotu — potrzebny, żeby rozłożyć strumień
    /// VU na moduły (komunikat nie niesie żadnej adresacji, patrz `G2VisualStream`).
    public var patchForSlot: ((Int) -> G2Patch?)?
    /// Czy wolno nadpisać zawartość edytora tym, co jest na urządzeniu. `RootView`
    /// odmawia, gdy użytkownik ma otwarty własny plik — połączenie samo w sobie nie
    /// może kasować czyjejś pracy.
    public var mayReplaceEditorContent: (() -> Bool)?
    /// Nord właśnie się połączył i ma w slotach podane patche: co z zawartością edytora
    /// (`PatchState.meetDevice`).
    public var onDeviceMet: ((_ devicePatches: [G2Patch]) -> PatchState.DeviceMeeting)?
    /// Urządzenie wstało, a w edytorze jest patch użytkownika, którego ono nie ma
    /// (`PatchState.DeviceMeeting.editorDecides`). Argument: czy to wirtualny G2 — ten dostaje patch zawsze, przy Nordzie
    /// decyduje opcja `ConnectContentMode`.
    public var onEditorContentAtConnect: ((_ virtualDevice: Bool) async -> Void)?
    /// Połączenie się urwało (kabel, wyłączony Nord) — od tej chwili zmiany w edytorze
    /// do Norda nie docierają.
    public var onDeviceLost: (() -> Void)?

    /// Z którym G2 się połączyć — przydział przy kilku Nordach (`NordRoster`). `nil` z pytania
    /// = teraz z żadnym; bez przydziału łączymy się z pierwszym z brzegu.
    public var connectionTarget: (() async -> G2ConnectionTarget?)?
    /// Gniazdo, w którym siedzi Nord — zostaje po zerwaniu, żeby było wiadomo, do czyjej
    /// sesji wraca. Wirtualny G2 go nie zmienia.
    public private(set) var deviceAddress: G2DeviceAddress?
    /// Początek każdej linii logu USB; przy kilku Nordach log jest jeden na wszystkie.
    @ObservationIgnored public var usbLogTag = ""

    private let manager: G2MidiManager
    private var autoConnectTask: Task<Void, Never>?
    private var notificationTask: Task<Void, Never>?
    /// Ruch gałki na froncie Norda, jeszcze nieoddany aplikacji — patrz `queueParameter`.
    private var pendingParameters: [ParameterKey: (value: Int, variation: Int)] = [:]
    private var parameterFlushTask: Task<Void, Never>?
    /// Odłożone przeładowania slotów (klucz = numer slotu) — patrz `scheduleReload`.
    private var reloadTasks: [Int: Task<Void, Never>] = [:]
    private var reloadAllTask: Task<Void, Never>?
    /// Ile odczytów jest w locie. Przeładowania potrafią się nałożyć (powiadomienie
    /// o slocie w trakcie odczytu całości) — ten, który skończy pierwszy, nie może
    /// zgasić wskaźnika drugiemu.
    private var loadCount = 0
    /// Nord ogłasza nową wersję slotu (0x38) po NASZYM zapisie tak samo, jak po patchu
    /// załadowanym z jego frontu — a ogłoszenie potrafi dojść chwilę po tym, jak wysyłka
    /// się u nas skończyła. Bez tej karencji edytor zaraz po otwarciu pliku odczytywałby
    /// z powrotem to, co przed sekundą sam tam wpisał (przy `.prf2` cztery razy).
    private var ignoreDeviceReloadsUntil = Date.distantPast
    /// Ostatnia zgłoszona zmiana strukturalna — następna czeka na nią (patrz `syncStructure`).
    private var structureSyncTask: Task<Void, Never>?
    /// The last module clicked in the editor, on its way to the G2 (see `sendParameterFocus`).
    private var parameterFocusTask: Task<Void, Never>?
    /// Structure changes queued or on their way.
    private var structureSyncsInFlight = 0
    /// Values set meanwhile, in order → `waitForStructure`.
    private var waitingParameters: [(key: [Int], slot: Int, change: G2ParameterChange, variation: Int)] = []
    /// Przesłuchanie zgłoszone w trakcie innego — wygrywa najnowsze (patrz `sendMutatorAudition`).
    private var pendingAudition: (slot: Int, patch: G2Patch, variation: Int)?
    private var auditionTask: Task<Void, Never>?
    /// Ostatni zapis z Mutatora do wariacji — następny czeka na niego (`sendVariationDump`).
    private var variationDumpTask: Task<Void, Never>?
    /// Wysyłka zgłoszona w trakcie innej wysyłki — jedno miejsce, wygrywa najnowsza.
    private var pendingUpload: (patches: [G2Patch], activeSlot: Int, performance: G2PerformanceSettings?,
                                fileData: Data?, slotFiles: [Data?], fileName: String, firstSlot: Int,
                                headerSent: Bool, lights: SlotLights)?
    /// Slots a patch is being loaded into. The app follows the focus there meanwhile
    /// (`selectTargetSlot`), and that is not a click on a silent slot: the load itself
    /// switches the slot on and decides about the keyboard.
    private var loadingSlots: Set<Int> = []

    public init() {
        manager = G2MidiManager()
    }

    /// Testy: most nad aktorem z transportem w pamięci, od razu „połączony" — bez
    /// handshake'u, który wymaga urządzenia.
    init(connectedTo manager: G2MidiManager) {
        self.manager = manager
        status = .connected
        hasLiveDevice = true
    }

    /// Testy: przed połączeniem, z transportem w pamięci.
    init(connectingWith manager: G2MidiManager) {
        self.manager = manager
    }

    /// Testy: jeden obieg pętli samoczynnego łączenia, bez czekania na nią.
    func tickForTesting() async {
        await tick()
    }

    /// Testy: samo łączenie, bez pętli i jej czekania.
    func attemptConnectForTesting() async {
        await attemptConnect()
    }

    /// Testy: odbiór powiadomień, który normalnie rusza przy łączeniu.
    func startNotificationsForTesting() async throws {
        try await startNotifications()
    }

    var heldEditCountForTesting: Int {
        heldEdits.count
    }

    func awaitStructureSyncForTesting() async {
        await structureSyncTask?.value
    }

    /// Testy: odczyt `0x72`, jakby Nord przysłał go wcześniej.
    func setPatchLoadForTesting(_ reading: G2PatchLoad, slot: Int) {
        patchLoad[slot, default: [:]][reading.area] = reading
    }

    // MARK: - Samoczynne łączenie

    /// Uruchamia pętlę, która pilnuje połączenia: łączy, gdy Nord się pojawi, i wraca
    /// do szukania, gdy zniknie (odłączony kabel kończy `pollTask` błędem). Wołane raz,
    /// przy starcie aplikacji.
    public func startAutoConnect() {
        guard autoConnectTask == nil else { return }
        autoConnectTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.tick()
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
    }

    public func stopAutoConnect() {
        autoConnectTask?.cancel()
        autoConnectTask = nil
    }

    private func tick() async {
        let deviceState = await manager.state
        switch deviceState {
        case .polling:
            if status != .connected { status = .connected }
            releaseHeldEdits()
        case .connecting:
            return
        case .disconnected, .error:
            // `.error` po zerwanym kablu: aktor sam zamknął urządzenie, więc kolejne
            // `connect()` zacznie od zera. Nie pokazujemy tego jako błędu aplikacji —
            // z punktu widzenia użytkownika Nord po prostu zniknął.
            if hasLiveDevice {
                hasLiveDevice = false
                // Pytanie o duży patch nie może wisieć gdy urządzenia już nie ma.
                answerLargeUpload(send: false)
                clearVisuals()
                slotLevels = slotLevels.map { _ in 0 }
                levels.silence()
                patchLoad = [:]
                assignedVoices = nil
                bankEntries = []
                devicePerformance = nil
                devicePerformanceName = nil
                devicePerformanceSection = nil
                deviceIdentity = nil
                isVirtualDevice = false
                resetClock()
                confirmSlots(0 ..< G2UsbProtocol.maxSlots)
                awaitingDelivery = nil
                heldEdits = []
                status = .searching
                onDeviceLost?()
            }
            await attemptConnect()
        }
    }

    private func attemptConnect() async {
        // „Connecting…" dopiero, gdy Nord jest w gnieździe. Bez niego pętla co 2 s
        // otwiera port na ułamek sekundy — pokazywane wtedy „Connecting…" (dłuższe niż
        // „No G2") przesuwało co chwilę wszystko na prawo od wskaźnika w pasku.
        do {
            if let connectionTarget {
                guard let target = await connectionTarget() else {
                    status = .searching
                    return
                }
                await manager.setTarget(target)
            }
            await setLogging(usbLogEnabled)
            // Wskaźniki chodzą ZAWSZE. Przełącznik „Live Meters" zniknął z belki
            // 2026-09-11: wyłączenie ich nic nie przyspieszało, a odbierało edytorowi
            // jedyny podgląd tego, co naprawdę gra. Zawór u źródła
            // (`setVisualStreamEnabled`) zostaje — przyda się przy transferach hurtem.
            await manager.setVisualStreamEnabled(true)
            try await manager.connect(readPatches: true) { [weak self] in
                Task { @MainActor in self?.status = .connecting }
            }
            deviceIdentity = await manager.identity
            isVirtualDevice = await manager.isEmulator
            if let address = await manager.deviceAddress { deviceAddress = address }
            try await startNotifications()
            try await manager.selectSlot(UInt8(activeSlot))
            // Nagłówek performance'u — bez niego przyciski slotów po podłączeniu
            // pokazywałyby stan z pliku (albo nic), a nie stan urządzenia.
            let header = try await readDevicePerformanceHeader()
            devicePerformance = header?.settings
            devicePerformanceName = header?.name
            devicePerformanceSection = header?.section
            applyClock(from: devicePerformance)
            // Ustawienia samego urządzenia — jedna komenda (`0x02`), a w odpowiedzi
            // zarówno tryb Performance/Patch (w trybie Patch gra dokładnie jeden slot
            // i selekcja slotów nie ma czym sterować → [[Docs/usb/slots]]), jak i cała
            // zawartość okna Synth Settings → [[Docs/usb/synth-settings]].
            let synth = try await manager.readSynthSettings()
            synthSettings = synth?.settings
            synthSettingsRaw = synth?.raw
            performanceMode = synth?.settings.performanceMode
            await refreshClockInfo()
            interruptedConnects = 0
            status = .connected
            scheduleVoiceRefresh()
            let devicePatches = await manager.patches
            switch onDeviceMet?(devicePatches) ?? .takeDevice {
            case .takeDevice:
                onPatchesDownloaded?(devicePatches)
            case .alreadyThere:
                break
            case .editorDecides:
                // Edytor ma własny patch. Wirtualny G2 startuje pusty, więc dostaje go od razu
                // (#121). Przy Nordzie do 2026-10-15 nie robiliśmy nic — ekran pokazywał
                // patch z edytora, a Nord grał swoje; teraz rozstrzyga `ConnectContentMode`.
                await onEditorContentAtConnect?(isVirtualDevice)
            }
            // Strona parametrów, którą Nord ma na panelu — okno ma po podłączeniu
            // pokazywać jego stronę, nie własne A1 (handshake pyta o nią `0x58`/`0x59`).
            //
            // **Po pobraniu slotów, nie przed.** Wczytanie zawartości urządzenia ustawia
            // stronę po swojemu (`focusFirstAssignedParameterPage` — pierwsza z przypisaniem
            // albo A1), więc odczyt postawiony wcześniej był natychmiast nadpisywany
            // i okno startowało zawsze na A1 → [[Docs/context/bug-history]] #77.
            if let page = await manager.parameterPage {
                onDeviceParameterPageChange?(activeSlot, page, false)
            }
            if let page = await manager.globalParameterPage {
                onDeviceParameterPageChange?(nil, page, true)
            }
            // `Global Pages` niesie nagłówek performance'u (sekcja 0x11) — stąd wiadomo,
            // czy panel Norda pokazuje wspólną mapę, czy mapę patcha.
            if let globalPages = header?.settings.globalPagesEnabled {
                onDeviceGlobalPagesChange?(globalPages)
            }
            // Banki od razu, na końcu połączenia — prośba użytkownika 2026-09-26 („po co
            // Read banks?"). Odczyt wstrzymuje wskaźniki na chwilę (Nord: 723 pozycje
            // w ~40 wymianach), a przy podłączaniu i tak nic jeszcze nie gra na ekranie.
            await readBanksAfterConnect()
        } catch G2UsbError.deviceNotFound {
            status = .searching // Nord nie jest podłączony — czekamy dalej, bez alarmu
        } catch {
            // Urządzenie otwarte, a odczyt ustawień zawiódł (#235). Zostawione tak wyglądało
            // przy następnym obiegu jak gotowe połączenie, bez ustawień synta, banków i patcha
            // z Norda — więc zamykamy je i łączymy od nowa. Nordowi, który zawodzi za każdym
            // razem, zostaje połączenie niepełne: lepsze niż żadne.
            if case .polling = await manager.state {
                interruptedConnects += 1
                if interruptedConnects < Self.maxInterruptedConnects { await manager.disconnect() }
            }
            status = .error(error.localizedDescription)
        }
    }

    public func disconnect() async {
        // Pytanie o duży patch nie może wisieć na urządzeniu, którego już nie ma.
        answerLargeUpload(send: false)
        stopAutoConnect()
        notificationTask?.cancel()
        notificationTask = nil
        reloadTasks.values.forEach { $0.cancel() }
        reloadTasks.removeAll()
        reloadAllTask?.cancel()
        reloadAllTask = nil
        structureSyncTask?.cancel()
        structureSyncTask = nil
        auditionTask?.cancel()
        auditionTask = nil
        pendingAudition = nil
        await manager.disconnect()
        onDeviceLost?()
        clearVisuals()
        slotLevels = slotLevels.map { _ in 0 }
        levels.silence()
        patchLoad = [:]
        assignedVoices = nil
        bankEntries = []
        devicePerformance = nil
        devicePerformanceName = nil
        devicePerformanceSection = nil
        deviceIdentity = nil
        isVirtualDevice = false
        performanceMode = nil
        synthSettings = nil
        synthSettingsRaw = nil
        resetClock()
        confirmSlots(0 ..< G2UsbProtocol.maxSlots)
        awaitingDelivery = nil
        heldEdits = []
        hasLiveDevice = false
        status = .searching
    }

    // MARK: - Powiadomienia z urządzenia

    /// Strumień zamiast `Task { @MainActor in … }` przy każdym pakiecie: kolejność
    /// powiadomień musi być zachowana (dwie zmiany tej samej gałki w złej kolejności
    /// zostawiłyby złą wartość), a przy ~80 pakietach/s osobne zadania byłyby marnotrawstwem.
    /// Co `handle(_:)` niżej faktycznie obsługuje. Wszystko poza tą listą — obciążenie DSP
    /// (`0x72`), nuty (`0x69`), głosy (`0x05`), zaznaczony parametr (`0x2F`) — urządzenie
    /// nadaje gęsto, a u nas wpadało prosto w `default: break`. Przy grającym patchu były
    /// to dziesiątki przeskoków na `@MainActor` na sekundę, każdy w kolejce przed ruchem
    /// gałki. Oryginał też nie rozdaje po GUI tego, czego nie pokazuje.
    private static let handledSubCommands: Set<UInt8> = [
        G2UsbProtocol.subResponseParamChange,
        G2UsbProtocol.subResponseSelectSlot,
        G2UsbProtocol.subResponseSlotSelection,
        G2UsbProtocol.subResponseKeyboardFocus,
        G2UsbProtocol.subResponseSelectVariation,
        G2UsbProtocol.subResponseVolumeData,
        G2UsbProtocol.subResponseLedData,
        G2UsbProtocol.subResponseMasterClock,
        G2UsbProtocol.subSysClockInfoResponse,
        G2UsbProtocol.subResponsePatchVersionChange,
        G2UsbProtocol.subResponsePerformanceRelease,
        G2UsbProtocol.subPerformanceNameResponse,
        G2UsbProtocol.subResponsePatchLoad,
        G2UsbProtocol.subResponseParameterPageFocus,
        G2UsbProtocol.subResponseGlobalParameterPageFocus,
    ]

    private func startNotifications() async throws {
        notificationTask?.cancel()
        await manager.setNotificationFilter(Self.handledSubCommands)
        // Skrzynka zamiast długiej kolejki: gdy UI nie nadąża, zaległe wartości tej samej gałki
        // i wskaźnika sklejają się w jedną, a zmiana slotu, wariacji czy patcha czeka na swoją
        // kolej. Strumień tylko budzi — jedno „coś przyszło" wystarczy na wszystko, co leży.
        let mailbox = NotificationMailbox()
        let (stream, continuation) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        await manager.setNotificationHandler { note in
            mailbox.add(note)
            continuation.yield()
        }
        notificationTask = Task { @MainActor [weak self] in
            for await _ in stream {
                for note in mailbox.takeAll() {
                    guard let self, !Task.isCancelled else { return }
                    self.handle(note)
                }
            }
        }
    }

    func handle(_ note: G2Notification) {
        let slot = Int(note.slot)
        switch note.subCommand {
        case G2UsbProtocol.subResponseParamChange:
            guard let change = G2UsbProtocol.decodeParamChange(note.payload) else { return }
            queueParameter(slot: slot, location: change.location, moduleID: change.moduleID,
                           paramIndex: change.paramIndex, value: change.value,
                           variation: change.variation)

        // Obciążenie DSP. Urządzenie liczy je po każdej zmianie struktury i nadaje samo,
        // więc panel jest aktualny bez odpytywania (`0x71` zostaje na wymuszony odczyt).
        case G2UsbProtocol.subResponsePatchLoad:
            for reading in G2UsbProtocol.decodePatchLoad(note.payload) {
                patchLoad[slot, default: [:]][reading.area] = reading
            }
            // Nowa struktura = być może inny przydział głosów.
            scheduleVoiceRefresh()

        case G2UsbProtocol.subResponseSelectSlot:
            guard let newSlot = G2UsbProtocol.decodeSelectSlot(note.payload) else { return }
            activeSlot = Int(newSlot)
            releaseHeldEdits()
            // Focus przeniesiony na froncie Norda na slot, którego edytor w ogóle nie ma
            // (otwarty `.pch2` to jeden slot, a urządzenie ma cztery): użytkownik prosi
            // o coś, czego nie pokazujemy — czytamy synta w całości i dopiero wtedy
            // przełączamy widok (`scheduleReloadAll` na końcu powtarza to powiadomienie).
            if !isSending, !isEchoOfOwnUpload, let editorHas = patchForSlot, editorHas(Int(newSlot)) == nil {
                scheduleReloadAll()
            }
            onDeviceSlotChange?(Int(newSlot))

        // Nord **sam** wysyła cały nagłówek performance'u — nazwę i sekcję `0x11` — za
        // każdym razem, gdy zmieni się coś, co ta sekcja opisuje. Grających slotów nie
        // zgłasza żadną osobną komendą: w pomiarze `--listen` (2026-09-10, G2 37 firmware
        // 1.62) przez cały nasłuch z przełączaniem slotów na froncie nie przyszło ani jedno
        // `0x07` czy `0x0F` — za to `0x29` leciało po każdej zmianie, z pełną sekcją za
        // nazwą. Ten sam komunikat jest odpowiedzią na `0x10`, więc czyta go ten sam
        // parser → [[Docs/usb/slots]].
        case G2UsbProtocol.subPerformanceNameResponse:
            guard !isSending, !isEchoOfOwnUpload,
                  let header = PatchParser.parseUsbPerformanceHeader(payload: note.payload)
            else { return }
            let before = (playingSlots, keyboardSlots)
            devicePerformance = header.settings
            devicePerformanceName = header.name
            devicePerformanceSection = header.section
            reportSlotSelectionFromDevice(since: before)
            applyClock(from: header.settings)
            onDeviceGlobalPagesChange?(header.settings.globalPagesEnabled)
            scheduleVoiceRefresh()

        case G2UsbProtocol.subResponseSlotSelection:
            guard let enabled = G2UsbProtocol.decodeSlotSelection(note.payload) else { return }
            let before = (playingSlots, keyboardSlots)
            applyPlayingSlots(enabled)
            reportSlotSelectionFromDevice(since: before)
            scheduleVoiceRefresh()

        case G2UsbProtocol.subResponseKeyboardFocus:
            guard let keyboard = G2UsbProtocol.decodeSlotSelection(note.payload) else { return }
            let before = (playingSlots, keyboardSlots)
            applyKeyboardSlots(keyboard)
            reportSlotSelectionFromDevice(since: before)

        case G2UsbProtocol.subResponseSelectVariation:
            guard let variation = note.payload.first else { return }
            onDeviceVariationChange?(slot, Int(variation))

        case G2UsbProtocol.subResponseVolumeData:
            updateMeters(slot: slot, payload: note.payload)

        case G2UsbProtocol.subResponseLedData:
            updateLeds(slot: slot, payload: note.payload)

        // Strona parametrów wybrana przyciskiem na froncie Norda. Strona slotu dotyczy
        // slotu z nagłówka, globalna — całego performance'u.
        case G2UsbProtocol.subResponseParameterPageFocus:
            guard let page = G2UsbProtocol.decodeParameterPageFocus(note.payload) else { return }
            onDeviceParameterPageChange?(slot, page, false)

        case G2UsbProtocol.subResponseGlobalParameterPageFocus:
            guard let page = G2UsbProtocol.decodeParameterPageFocus(note.payload) else { return }
            onDeviceParameterPageChange?(nil, page, true)

        case G2UsbProtocol.subResponseMasterClock:
            // Ta sama podkomenda niesie trzy pola nagłówka performance'u; Global Pages
            // (indeks 2) nie jest zegarem, więc rozstrzygamy je przed odczytem tempa.
            if let globalPages = G2UsbProtocol.decodeGlobalPages(note.payload) {
                onDeviceGlobalPagesChange?(globalPages)
                return
            }
            switch G2UsbProtocol.decodeMasterClock(note.payload) {
            case let .bpm(bpm): applyClockBPM(bpm)
            case let .running(running): applyClockRunning(running)
            case nil: return
            }

        case G2UsbProtocol.subSysClockInfoResponse:
            guard let info = G2UsbProtocol.decodeSysClockInfo(note.payload) else { return }
            applyClockInfo(info)

        // Obie zapowiedzi zmiany ignorujemy w trakcie WŁASNEJ wysyłki i chwilę po niej
        // (`isEchoOfOwnUpload`): odczytywalibyśmy z powrotem dokładnie to, co przed chwilą
        // sami tam wpisaliśmy (18 kB na slot).
        case G2UsbProtocol.subResponsePatchVersionChange:
            guard !isSending, !isEchoOfOwnUpload,
                  let changed = G2UsbProtocol.decodePatchVersion(note.payload) else { return }
            scheduleReload(slot: Int(changed.slot))

        case G2UsbProtocol.subResponsePerformanceRelease:
            guard !isSending, !isEchoOfOwnUpload else { return }
            // Nord zwolnił cały performance, więc stare raporty `0x72` opisują patche,
            // których już nie ma (#167). Nowe raporty przychodzą po `0x1F` (sprawdzone
            // na G2 37, fw 1.62, 2026-10-28: grające sloty mają odczyt z urządzenia).
            patchLoad = [:]
            scheduleReloadAll()

        default:
            break
        }
    }

    /// Czy to, co właśnie przyszło, jest jeszcze echem naszej własnej wysyłki
    /// (patrz `ignoreDeviceReloadsUntil`).
    ///
    /// A structure change can wait in the queue longer than that time lasts (another question to the G2
    /// is still open). As long as one is on its way, a new slot version is its echo: read back as a patch
    /// loaded on the G2, it would clear the undo history and the file of the slot (#279).
    private var isEchoOfOwnUpload: Bool {
        structureSyncsInFlight > 0 || Date() < ignoreDeviceReloadsUntil
    }

    /// Wskaźniki rozkładamy tylko dla slotu, który jest na ekranie — dla pozostałych
    /// i tak nie ma czego rysować. Tempo (20×/s) ustawia `G2MidiManager`, jeszcze zanim
    /// pakiet dotrze na `@MainActor`.
    /// Gasi wszystko, co pokazuje strumień wizualny. Wołane wszędzie tam, gdzie stare
    /// odczyty przestają cokolwiek znaczyć: brak połączenia, inny slot, inny patch.
    /// Same wskaźniki nie wystarczą — zapalony krok sekwencera zostałby wtedy na ekranie.
    private func clearVisuals() {
        if !meters.isEmpty { meters = [] }
        if !ledGroups.isEmpty { ledGroups = [] }
        if !leds.isEmpty { leds = [] }
    }

    /// Rozkład strumienia wizualnego dla zawartości oglądanego slotu — patrz
    /// `G2VisualLayout`. Liczony przy zmianie struktury patcha, nie przy każdym pakiecie.
    private var visualLayouts: [Int: G2VisualLayout] = [:]

    private func layout(for patch: G2Patch, slot: Int) -> G2VisualLayout {
        let signature = G2VisualLayout.signature(of: patch)
        if let layout = visualLayouts[slot], layout.signature == signature { return layout }
        let fresh = G2VisualLayout(patch: patch)
        visualLayouts[slot] = fresh
        return fresh
    }

    private func updateMeters(slot: Int, payload: [UInt8]) {
        guard let patch = patchForSlot?(slot) else { return }
        let layout = layout(for: patch, slot: slot)
        let readings = G2VisualStream.decodeVolumeData(payload, layout: layout)
        levels.record(readings.meters, slot: slot, patch: patch, signature: layout.signature)
        if slotLevels.indices.contains(slot), let level = G2VisualStream.slotLevel(readings, patch: patch),
           slotLevels[slot] != level
        {
            slotLevels[slot] = level
        }
        // The meters and LEDs on the canvas belong to the slot on screen.
        guard slot == activeSlot else { return }
        // Bez tego porównania canvas przerysowywałby się 20×/s także wtedy, gdy nic nie
        // gra i wszystkie wskaźniki stoją na zerze.
        // Każde pole osobno: zapis tej samej wartości też budzi widoki, więc ruch samych
        // wskaźników odświeżał wszystkie wiersze Sequence Editora (czytają `ledGroups`).
        if slot != meterSlot { meterSlot = slot }
        if readings.meters != meters { meters = readings.meters }
        if readings.ledGroups != ledGroups { ledGroups = readings.ledGroups }
    }

    /// Pojedyncze diody (`0x39`) — obwiednie, LFO, „Link" sekwencera. Ten sam odsiew co
    /// przy wskaźnikach: bez zmiany nie budzimy widoku.
    private func updateLeds(slot: Int, payload: [UInt8]) {
        guard slot == activeSlot, let patch = patchForSlot?(slot) else { return }
        let readings = G2VisualStream.decodeLedData(payload, layout: layout(for: patch, slot: slot))
        guard readings != leds || slot != meterSlot else { return }
        if slot != meterSlot { meterSlot = slot }
        leds = readings
    }

    // MARK: - Przydział głosów

    /// The voice mode picked last, waiting until the picking stops (`sendPatchDescription`).
    @ObservationIgnored private var pendingDescription: (slot: Int, description: G2PatchDescription)?
    @ObservationIgnored private var descriptionTask: Task<Void, Never>?
    private static let descriptionDelay: Duration = .milliseconds(600)

    /// Pyta Norda, ile głosów dał slotom (`0x04` → `0x05`). Wołane przy łączeniu i po każdej
    /// zmianie, po której przydział może być inny (struktura `0x72`, nagłówek performance'u,
    /// grające sloty, tryb głosów). Zmiany przychodzą seriami, więc pytamy raz, pół sekundy
    /// po ostatniej — a w trakcie wysyłki dopiero po niej, żeby nie pytać o stan pośredni.
    private func scheduleVoiceRefresh() {
        guard status == .connected else { return }
        voiceRefreshTask?.cancel()
        voiceRefreshTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard !Task.isCancelled, let self, self.status == .connected else { return }
            guard !self.isSending else {
                self.scheduleVoiceRefresh()
                return
            }
            guard let voices = try? await self.manager.readAssignedVoices(), !Task.isCancelled else { return }
            if self.assignedVoices != voices { self.assignedVoices = voices }
        }
    }

    // MARK: - Zegar główny

    /// Pyta urządzenie o stan zegara (`0x3B` → `0x5D`). Cicho odpuszcza, gdy odpowiedzi
    /// nie ma: to informacja pomocnicza, a nie warunek pracy edytora.
    private func refreshClockInfo() async {
        guard let info = try? await manager.readClockInfo() else { return }
        applyClockInfo(info)
    }

    /// BPM i Run z nagłówka performance'u (sekcja 0x11) — stan po podłączeniu i po każdej
    /// przebudowie performance'u, zanim jeszcze przyjdzie jakiekolwiek powiadomienie.
    private func applyClock(from settings: G2PerformanceSettings?) {
        guard let settings else { return }
        applyClockBPM(settings.masterClock)
        applyClockRunning(settings.masterClockRunning)
    }

    /// Każde przypisanie budzi obserwatorów SwiftUI niezależnie od tego, czy wartość się
    /// zmieniła, a `0x5D` przy zewnętrznym zegarze potrafi sypać gęsto. Porównanie robi to
    /// samo, co oryginał w TB Window (SetupState) (pisze do widoku tylko przy zmianie).
    private func applyClockBPM(_ bpm: Int) {
        guard internalClockBPM != bpm else { return }
        internalClockBPM = bpm
    }

    private func applyClockRunning(_ running: Bool) {
        guard clockRunning != running else { return }
        clockRunning = running
    }

    /// Nord zniknął — pasek wraca do `---` zamiast pokazywać tempo urządzenia,
    /// którego już nie ma.
    private func resetClock() {
        internalClockBPM = nil
        externalClockBPM = nil
        clockRunning = false
        clockIsExternal = false
    }

    private func applyClockInfo(_ info: (external: Bool, bpm: Int)) {
        if clockIsExternal != info.external { clockIsExternal = info.external }
        if info.external, externalClockBPM != info.bpm { externalClockBPM = info.bpm }
    }

    /// Tempo z paska narzędzi. Zewnętrzny zegar blokuje zmianę — oryginał wychodzi
    /// z `ChangeClockRate` bez wysłania czegokolwiek, gdy `IsClockExternal()`.
    public func setMasterClock(_ bpm: Int) async {
        guard status == .connected, !clockIsExternal else { return }
        let clamped = G2UsbProtocol.clampedBPM(bpm)
        applyClockBPM(clamped)
        do {
            try await manager.setMasterClock(bpm: clamped)
        } catch {
            status = .error(error.localizedDescription)
        }
    }

    /// Run/Stop z paska narzędzi. Zegar zewnętrzny tego nie blokuje: blokada w oryginale
    /// dotyczy wyłącznie tempa.
    public func setClockRunning(_ running: Bool) async {
        guard status == .connected else { return }
        applyClockRunning(running)
        do {
            try await manager.setClockRunning(running)
        } catch {
            status = .error(error.localizedDescription)
        }
    }

    // MARK: - Ruch gałki z urządzenia

    private struct ParameterKey: Hashable {
        let slot: Int
        /// Surowy numer obszaru z powiadomienia: 0 fx, 1 voice, **2 ustawienia patcha**.
        let location: Int
        let moduleID: Int
        let paramIndex: Int
    }

    /// Gałka kręcona na froncie nadaje **~200 zdarzeń na sekundę** w szczycie ruchu
    /// (zmierzone `USBProbe --listen` 2026-09-05: 408 zdarzeń w 5,3 s, mediana odstępu
    /// 5 ms, najkrótszy 1 ms), a każde z nich przerysowuje kanwę. Transport dowozi je
    /// natychmiast — nie nadążało rysowanie, więc obrót trwający ułamek sekundy
    /// odtwarzał się na ekranie „w zwolnionym tempie".
    ///
    /// Robimy to jak oryginał: zdarzenie ląduje w tablicy stanu (**ostatnia wartość
    /// wygrywa**), a aplikacja dostaje ją raz na klatkę. Wartość końcowa dociera zawsze,
    /// giną tylko przebiegi pośrednie — których i tak nie da się zobaczyć
    /// → [[Docs/usb/notifications]] „Jak radzi sobie z tym oryginał".
    private func queueParameter(slot: Int, location: Int, moduleID: Int, paramIndex: Int,
                                value: Int, variation: Int)
    {
        let key = ParameterKey(slot: slot, location: location, moduleID: moduleID, paramIndex: paramIndex)
        pendingParameters[key] = (value, variation)
        guard parameterFlushTask == nil else { return }
        parameterFlushTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 16_000_000)
            guard let self else { return }
            self.parameterFlushTask = nil
            self.flushParameters()
        }
    }

    private func flushParameters() {
        let batch = pendingParameters
        pendingParameters.removeAll(keepingCapacity: true)

        // Policz parametry (nie-settings) żeby zdecydować o trybie batch.
        let paramCount = batch.filter { $0.key.location != G2UsbProtocol.settingsLocation }.count
        let useBatch = paramCount > 1
        if useBatch { onDeviceParameterBatchWillStart?() }

        var lastParamSlot = 0
        var lastParamArea = PatchArea.voice
        var lastParamModuleID = 0
        var lastParamIndex = 0

        for (key, change) in batch {
            if key.location == G2UsbProtocol.settingsLocation {
                onDeviceSettingChange?(key.slot, key.moduleID, key.paramIndex,
                                       change.value, change.variation)
            } else {
                let area: PatchArea = key.location == 1 ? .voice : .fx
                onDeviceParameterChange?(key.slot, area, key.moduleID, key.paramIndex,
                                         change.value, change.variation)
                lastParamSlot = key.slot
                lastParamArea = area
                lastParamModuleID = key.moduleID
                lastParamIndex = key.paramIndex
            }
        }

        if useBatch {
            onDeviceParameterBatchDidEnd?(lastParamSlot, lastParamArea,
                                          lastParamModuleID, lastParamIndex, paramCount)
        }
    }

    // MARK: - Przeładowanie slotu zmienionego na urządzeniu

    /// Pokazuje `message` na wskaźniku połączenia na czas odczytu i gasi go, gdy skończy
    /// się OSTATNI trwający odczyt.
    private func withLoadProgress(_ message: String, _ body: () async -> Void) async {
        loadCount += 1
        loadProgress = message
        defer {
            loadCount -= 1
            if loadCount == 0 {
                loadProgress = nil
                finishBankLoad()
            }
        }
        await body()
    }

    /// Ładowanie patcha na froncie Norda potrafi ogłosić zmianę wersji kilka razy pod rząd,
    /// a nasz własny `sendPatch` — raz na każdą z kilkuset komend. Bez odczekania na ciszę
    /// odczytalibyśmy ten slot kilkanaście razy, za każdym razem po ~18 kB.
    private func scheduleReload(slot: Int) {
        reloadTasks[slot]?.cancel()
        reloadTasks[slot] = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard !Task.isCancelled, let self else { return }
            self.reloadTasks[slot] = nil
            await self.reloadPatch(slot: slot)
        }
    }

    /// Nord po załadowaniu patcha z frontu ogłasza Performance Release (0x1F) — zwolnił
    /// CAŁY performance, nie pojedynczy slot, i komunikat nie niesie numeru slotu. Oryginał
    /// odpowiada na to zbudowaniem swojego modelu synta od zera
    /// (`CSynth::HandlePerformanceRelease` → `CreateInitialPerformanceForSynth`), więc
    /// czytamy wszystkie cztery sloty.
    private func scheduleReloadAll() {
        reloadAllTask?.cancel()
        // Odczyt całości zawiera w sobie odczyt pojedynczych slotów. Gdyby oba biegły
        // naraz, dwie komendy czekałyby na odpowiedź z tego samego endpointu i podkradały
        // ją sobie nawzajem.
        reloadTasks.values.forEach { $0.cancel() }
        reloadTasks.removeAll()
        reloadAllTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard !Task.isCancelled, let self else { return }
            self.reloadAllTask = nil
            guard self.status == .connected else { return }
            // Nagłówek performance'u to stan URZĄDZENIA (które sloty grają, który ma
            // klawiaturę), a nie zawartość edytora — czytamy go nawet wtedy, gdy patchy
            // podmienić nie wolno. Bez tego przyciski slotów pokazywały selekcję sprzed
            // załadowania performance'u na Nordzie: cztery niebieskie, gdy na froncie
            // świeciły dwie diody. Powiadomienie 0x07 tu nie wystarcza — burzę
            // komunikatów po `0x1F` odbieramy w trakcie własnych komend, a te potrafią
            // wyrzucić zaległy pakiet razem ze śmieciami (`resynchronizeExtended`).
            await self.withLoadProgress("Loading from the G2…") {
                await self.adoptDevicePerformanceHeader()
                if self.mayReplaceEditorContent?() ?? true {
                    await self.adoptDevicePatches()
                }
                // `0x1F` przychodzi też po przycisku PERF na Nordzie i nie mówi, jaki tryb
                // jest teraz. Pytanie idzie na końcu: gdyby zawiodło, patche już są.
                if let synth = try? await self.manager.readSynthSettings() {
                    self.synthSettings = synth.settings
                    self.synthSettingsRaw = synth.raw
                    self.performanceMode = synth.settings.performanceMode
                }
            }
        }
    }

    /// Nagłówek performance'u z Norda po zmianie całej zawartości: selekcja, zegar, focus.
    private func adoptDevicePerformanceHeader() async {
        guard let header = try? await readDevicePerformanceHeader() else { return }
        devicePerformance = header.settings
        devicePerformanceName = header.name
        devicePerformanceSection = header.section
        applyClock(from: header.settings)
        onDeviceGlobalPagesChange?(header.settings.globalPagesEnabled)
        // Nowy performance = nowy stan zegara. Oryginał pyta o niego dokładnie
        // w tym momencie: `CSynth` zapala flagę „informacja o zegarze
        // nieaktualna" przy odtwarzaniu modelu synta, a `CleanDirtyData`
        // wysyła wtedy `SendClockInfoRequests` → [[Docs/ui/master-clock]] §6.2.
        await refreshClockInfo()
        scheduleVoiceRefresh()
        // Focus też jest w nagłówku (bity 3–2 drugiego bajtu sekcji 0x11)
        // i oryginał bierze go WŁAŚNIE STĄD: `HandlePerformanceHeaderDump`
        // zgłasza `FocusedSlotChangedFromSynth` i robi `PatchViewSelect`
        // tym samym bajtem, którym robi to obsługa 0x09. Performance
        // załadowany na froncie przestawia focus BEZ osobnego 0x09, więc
        // bez tego ramka zostawała na slocie sprzed zmiany.
        activeSlot = header.settings.focusedSlot
    }

    /// Cztery sloty z Norda do edytora. `requested` — prosił o nie użytkownik (zmiana trybu):
    /// czytamy wszystkie bez względu na numery wersji, a podmiana jest krokiem Undo.
    private func adoptDevicePatches(requested: Bool = false) async {
        do {
            let patches = try await manager.reloadAllPatches(force: requested)
            clearVisuals()
            confirmSlots(0 ..< G2UsbProtocol.maxSlots)
            heldEdits = []
            onDevicePatchesReloaded?(patches, requested)
            // Widok idzie na slot, który ma focus NA URZĄDZENIU. Bez tego edytor po
            // przejęciu zawartości Norda zostawałby na slocie A, choć na froncie
            // świeci już inny — a to właśnie przełączenie focusu bywa powodem odczytu.
            onDeviceSlotChange?(activeSlot)
        } catch {
            status = .error(error.localizedDescription)
        }
    }

    private func reloadPatch(slot: Int) async {
        guard status == .connected, mayReplaceEditorContent?() ?? true else { return }
        await withLoadProgress("Loading slot \(Self.slotLabels[slot])…") {
            do {
                let patch = try await manager.reloadPatch(slot: UInt8(slot))
                // Nowy patch to inny zestaw modułów, więc dotychczasowe odczyty wskaźników
                // wskazują już na cudze moduły — do czasu następnego pakietu lepiej nic.
                if slot == meterSlot { clearVisuals() }
                confirmSlots([slot])
                dropHeldEdits(slots: slot ..< slot + 1)
                onDevicePatchReloaded?(slot, patch)
            } catch {
                status = .error(error.localizedDescription)
            }
        }
    }

    /// Synth ▸ Get Active Slot from G2 (instrukcja, rozdz. 9): patch ze slotu aktywnego NA NORDZIE
    /// wraca do edytora. „Upload" u Clavii liczy się od strony Norda — wysyłkę w drugą stronę
    /// robi Patch ▸ Send to G2 Slot. To świadoma prośba użytkownika, więc bez warunku
    /// `mayReplaceEditorContent`; o niezapisaną pracę pyta menu przed wywołaniem.
    public func uploadActiveSlot() async -> (slot: Int, patch: G2Patch)? {
        guard status == .connected, !isSending else { return nil }
        let slot = activeSlot
        var result: (slot: Int, patch: G2Patch)?
        await withLoadProgress("Loading slot \(Self.slotLabels[slot])…") {
            do {
                let patch = try await manager.reloadPatch(slot: UInt8(slot))
                if slot == meterSlot { clearVisuals() }
                confirmSlots([slot])
                result = (slot, patch)
            } catch {
                status = .error(error.localizedDescription)
            }
        }
        return result
    }

    /// Synth ▸ Send Controller Snapshot (instrukcja, str. 124): Nord wysyła przez MIDI OUT
    /// bieżące wartości gałek przypisanych do CC — do nagrania w sekwencerze przed partią.
    /// Slot ten, który edytor ma na wierzchu, jak u Clavii (polecenie okna patcha).
    public func sendControllerSnapshot(slot: Int) async {
        guard status == .connected, !isBusy, Self.slotLabels.indices.contains(slot) else { return }
        do {
            try await manager.sendControllerSnapshot(slot: UInt8(slot))
        } catch {
            status = .error(error.localizedDescription)
        }
    }

    /// Synth ▸ Dump One (instrukcja, rozdz. 9): Nord wysyła przez MIDI OUT zrzut SysEx
    /// patcha aktywnego slotu — kopia zapasowa w sekwencerze albo dla drugiego G2.
    public func dumpOne() async {
        guard status == .connected, !isBusy else { return }
        do {
            try await manager.requestMidiDump()
        } catch {
            status = .error(error.localizedDescription)
        }
    }

    /// Synth ▸ Save In Synth… — patch slotu z focusem (albo cały performance) do jednego
    /// miejsca w banku Norda (`0x0B`, to samo co STORE na froncie). `bank` i `location`
    /// od 0. `name` — nazwa z okna, wpisana w slot (performance) przed zapisem.
    ///
    /// Nord zapisuje to, co ma u siebie w slocie, **razem z nazwą** — a zmiana nazwy w edytorze
    /// do Norda sama nie leci (`PatchState.setPatchName`). Dlatego zawartość edytora idzie
    /// najpierw zawsze (patch ~0,6 s), inaczej w banku lądowała stara nazwa: 2026-11-04 okno
    /// pokazało „No name”, a do banku trafiło „dlg_osc_mov”.
    /// Zwraca opis błędu albo `nil`, gdy zapis się udał; po nim lista banków jest
    /// czytana na świeżo → [[Docs/usb/bank-dump]].
    public func saveInSynth(_ state: PatchState, kind: G2BankEntry.Kind, bank: Int, location: Int,
                            name: String? = nil) async -> String?
    {
        guard status == .connected, !isBusy else { return "The G2 is busy — try again in a moment." }
        let slot = min(max(state.selectedSlot, 0), max(state.slots.count - 1, 0))
        let performance = kind == .performance
        if let name {
            if performance { state.performanceName = name } else { state.setPatchName(name, slot: slot) }
        }
        let touched = performance ? Array(0 ..< min(state.slots.count, Self.slotLabels.count)) : [slot]
        await send(state, onlyFocusedSlot: !performance)
        guard status == .connected, touched.allSatisfy(isSlotConfirmed) else {
            return "The G2 did not accept the editor content, so nothing was saved."
        }
        let title = "\(performance ? "Performance" : "Patch") Bank \(bank + 1):\(location + 1)"
        var failure: String?
        await withLoadProgress("Saving to \(title)…") {
            do {
                await sendPendingDescription()
                let result = try await manager.storeToBank(slot: performance ? 4 : UInt8(slot), bank: bank,
                                                           patch: location, allowHardware: true)
                guard G2UsbProtocol.storeSucceeded(result) else {
                    failure = Self.storeFailureMessage(result)
                    return
                }
                bankEntries = try await manager.readBankList()
                bankLoads = [:]
            } catch {
                failure = "Saving to \(title) failed: \(error.localizedDescription)"
            }
        }
        return failure
    }

    /// Panel Banks ▸ Delete — jedno miejsce (`location`) albo cały bank (`nil`) z pamięci
    /// Norda. Pytanie „na pewno?” zadaje panel. Po kasowaniu lista banków jest czytana
    /// na świeżo. Zwraca opis błędu albo `nil` → [[Docs/usb/bank-dump]].
    public func deleteFromBank(kind: G2BankEntry.Kind, bank: Int, location: Int?) async -> String? {
        guard status == .connected, !isBusy else { return "The G2 is busy — try again in a moment." }
        let title = "\(kind == .patch ? "Patch" : "Performance") Bank \(bank + 1)"
            + (location.map { ":\($0 + 1)" } ?? "")
        var failure: String?
        await withLoadProgress("Deleting \(title)…") {
            do {
                let result = try await manager.deleteFromBank(
                    kind: kind, bank: bank, from: location ?? 0,
                    to: location == nil ? G2BankGroup.locationsPerBank - 1 : nil, allowHardware: true
                )
                guard G2UsbProtocol.storeSucceeded(result) else {
                    failure = Self.storeFailureMessage(result)
                    return
                }
                bankEntries = try await manager.readBankList()
                bankLoads = [:]
            } catch {
                failure = "Deleting \(title) failed: \(error.localizedDescription)"
            }
        }
        return failure
    }

    /// Kilka pozycji naraz (zaznaczenie ⌘/Shift w panelu Banks) — po kolei, każda osobną
    /// komendą `0x0C`; pierwszy błąd zatrzymuje resztę. Lista banków czytana raz, na końcu,
    /// także po błędzie — żeby panel pokazał, co już zniknęło.
    public func deleteFromBank(_ entries: [G2BankEntry]) async -> String? {
        guard status == .connected, !isBusy else { return "The G2 is busy — try again in a moment." }
        var failure: String?
        var deleted = 0
        await withLoadProgress("Deleting \(entries.count) items…") {
            for entry in entries {
                loadProgress = "Deleting \(deleted + 1) of \(entries.count): \(entry.name)…"
                do {
                    let result = try await manager.deleteFromBank(kind: entry.kind, bank: entry.bank,
                                                                  from: entry.patch, allowHardware: true)
                    guard G2UsbProtocol.storeSucceeded(result) else {
                        failure = Self.storeFailureMessage(result)
                        break
                    }
                    deleted += 1
                } catch {
                    failure = "Deleting “\(entry.name)” failed: \(error.localizedDescription)"
                    break
                }
            }
            if let entries = try? await manager.readBankList() {
                bankEntries = entries
                bankLoads = [:]
            }
        }
        guard let failure else { return nil }
        return deleted == 0 ? failure : "\(deleted) of \(entries.count) were deleted. \(failure)"
    }

    /// Znaczenie kodów wyniku za oryginalnym edytorem (Flash Data, HandleFlashCommandResult).
    static func storeFailureMessage(_ result: UInt8) -> String {
        switch result {
        case 1: "The G2 could not use its memory (code 1)."
        case 3: "The G2 memory is full (code 3)."
        case 4: "Memory Protect is on in the G2 — switch it off in the synth settings and try again (code 4)."
        default: "The G2 reported an unknown result (code \(result))."
        }
    }

    // MARK: - Wyjścia do urządzenia

    /// What an upload of a single patch does with the playing slots, keyboard and focus.
    public enum SlotLights: Equatable, Sendable {
        /// A load: the slot starts playing, the keyboard follows `LoadedPatchKeyboard`.
        case load
        /// A patch of a performance whose settings say which slots play: nothing changes.
        case keep
        /// ⌘Z of a load: the slots and focus from before come back.
        case restore(PatchState.SlotPlayState)
    }

    private static let slotLabels = ["A", "B", "C", "D"]

    /// Wgrywa zawartość edytora do Norda. Tak działa oryginał Clavii: slot urządzenia jest
    /// buforem roboczym edytora, więc otwarcie pliku od razu w nim ląduje (pamięć banków
    /// zostaje nietknięta — do niej trafia dopiero Store na froncie).
    ///
    /// Edytor ma zawsze cztery sloty i każdy idzie do swojego: cały most (gałki na żywo,
    /// wskaźniki, echo z frontu) zakłada, że numer slotu edytora i urządzenia to ta sama liczba.
    ///
    /// Cicho odmawia, gdy nie ma połączenia — otwieranie plików bez Norda to normalna praca.
    /// Otwarcie kolejnego pliku w trakcie wysyłki **nie może zginąć po cichu** — inaczej
    /// edytor pokazuje plik B, a w Nordzie ląduje A (zgłoszone 2026-09-04: „ładowałem jeden
    /// za drugim zanim się pierwszy załadował"). Nowe żądanie czeka w kolejce na jedno
    /// miejsce: liczy się najnowsze, bo to ono odpowiada temu, co widać na ekranie.
    /// `fileData` to bajty otwartego `.pch2`/`.prf2`. Gdy są, każdy slot idzie do Norda
    /// **jedną komendą** z całym patchem, tak jak robi to oryginał — patrz
    /// `G2UsbProtocol.setPatchPayload`. Bez nich (patch wczytany z urządzenia, nowy patch)
    /// zostaje wysyłka molekułami, wielokrotnie wolniejsza. `slotFiles` to bajty `.pch2`
    /// kolejnych patchy z tablicy — baza, gdy wspólnego pliku `.prf2` nie ma.
    ///
    /// `firstSlot` mówi, do którego slotu trafia pierwszy patch z tablicy. Domyślne zero
    /// obsługuje otwarcie pliku (cały dokument od slotu A); File → New Patch czyści tylko
    /// slot z focusem i wysyła jeden pusty patch pod jego numer.
    /// `lights` — what a single patch does with the playing slots and keyboard (`SlotLights`).
    /// `headerSent` mówi, że sekcja `0x11` z tymi samymi ustawieniami **już leży
    /// w urządzeniu** (wysłał ją `send(_:)` przed slotami). Wtedy sloty grające,
    /// klawiatura i zegar są nią opisane i nie powtarzamy ich osobnymi komendami.
    public func upload(patches: [G2Patch], activeSlot: Int, performance: G2PerformanceSettings? = nil,
                       fileData: Data? = nil, slotFiles: [Data?] = [], fileName: String = "",
                       firstSlot: Int = 0, headerSent: Bool = false,
                       lights: SlotLights = .load) async
    {
        guard status == .connected, !patches.isEmpty else { return }
        // Te patche niosą już wszystko, co widać — także zmiany, które na nie czekały.
        dropHeldEdits(slots: firstSlot ..< firstSlot + patches.count)
        if isSending {
            pendingUpload = (patches, activeSlot, performance, fileData, slotFiles, fileName, firstSlot,
                             headerSent, lights)
            return
        }
        deliveries += 1
        await performUpload(patches: patches, activeSlot: activeSlot, performance: performance,
                            fileData: fileData, slotFiles: slotFiles, fileName: fileName,
                            firstSlot: firstSlot, headerSent: headerSent, lights: lights)
        while let next = pendingUpload {
            pendingUpload = nil
            await performUpload(patches: next.patches, activeSlot: next.activeSlot,
                                performance: next.performance,
                                fileData: next.fileData, slotFiles: next.slotFiles, fileName: next.fileName,
                                firstSlot: next.firstSlot, headerSent: next.headerSent,
                                lights: next.lights)
        }
        settleDelivery()
        loadingSlots = []
        await finishDelivery()
    }

    // MARK: - Zmiany, na które Nord jeszcze nie słucha

    /// Odkłada zmianę, gdy Nord nie może jej teraz przyjąć. `false` = wysyłaj od razu.
    /// Bez Norda nic nie odkładamy: po podłączeniu i tak jedzie cała zawartość.
    /// A slot the G2 is not on yet waits as well (#266): `activeSlot` follows `selectedSlot` a moment later, so an edit
    /// made by the very click that chose the slot came too early and was lost.
    /// `anySlot` = a knob (`0x40`): the G2 takes it for a slot that is not selected too, silent or playing
    /// (measured 2026-12-30, `USBProbe --unfocusedtest-slot`), so a knob of a global page plays at once.
    private func hold(slot: Int, key: [Int]? = nil, anySlot: Bool = false,
                      _ send: @escaping @MainActor (DeviceConnection) -> Void) -> Bool
    {
        guard hasLiveDevice else { return false }
        var notListening = deliveries > 0 || (status == .connected && slot != activeSlot && !anySlot)
        if case .error = status { notListening = true }
        // Starsza zmiana tego slotu czeka, aż Nord do niego wróci — nowsza jej nie wyprzedza.
        guard notListening || heldEdits.contains(where: { $0.slot == slot }) else { return false }
        if let key, let last = heldEdits.last, last.slot == slot, last.key == key { heldEdits.removeLast() }
        heldEdits.append(HeldEdit(slot: slot, key: key, send: send))
        return true
    }

    /// Wysyła odłożone zmiany slotu aktywnego na Nordzie (komendy strukturalne działają tylko
    /// na nim). Zmiany innych slotów czekają, aż Nord tam przejdzie.
    private func releaseHeldEdits() {
        guard status == .connected, deliveries == 0, !heldEdits.isEmpty else { return }
        let ready = heldEdits.filter { $0.slot == activeSlot }
        heldEdits.removeAll { $0.slot == activeSlot }
        for edit in ready {
            edit.send(self)
        }
    }

    private func dropHeldEdits(slots: Range<Int>) {
        if let pending = pendingDescription, slots.contains(pending.slot) { pendingDescription = nil }
        heldEdits.removeAll { slots.contains($0.slot) }
    }

    /// Koniec `send` albo `upload`. Ostatnia trwająca wysyłka oddaje Nordowi slot, na który
    /// użytkownik przeszedł w jej trakcie, i wypuszcza odłożone zmiany.
    private func finishDelivery() async {
        if deliveries == 1, let slot = slotChosenDuringDelivery {
            slotChosenDuringDelivery = nil
            if slot != activeSlot { await returnFocus(to: slot) }
        }
        deliveries -= 1
        releaseHeldEdits()
    }

    /// Wszystkie sloty potwierdzone — ekran i Nord pokazują to samo. Odmowa Norda zostawia
    /// połączenie, więc sam `status` o tym nie świadczy.
    private func settleDelivery() {
        guard status == .connected, unconfirmedSlots.isEmpty else { return }
        awaitingDelivery?.markSentToDevice()
        awaitingDelivery = nil
    }

    /// Strumienie sekcji per slot — treść komendy 0x37. Budujemy je z tych samych bajtów,
    /// które trafiłyby do pliku przy `Save` (`saveAll` nanosi na oryginał bieżące zmiany
    /// z edytora), więc do Norda idzie dokładnie to, co użytkownik widzi na ekranie.
    ///
    /// **Bez wspólnego pliku** każdy slot budujemy osobno — na bajtach jego `.pch2`, a bez
    /// nich (nowy patch, zawartość odczytana z Norda) na szkielecie `PatchParser.emptyPatchFile`. Do 2026-09-05
    /// wracaliśmy w tym miejscu do molekuł, a te zaczynają od skasowania slotu **modułu po
    /// module** — log ze sprzętu: `DeleteModule` co ~290 ms, kilkadziesiąt sekund ruchu na
    /// magistrali i migotanie diody „Load Patch" po każdym New Patch. Oryginał tej drogi nie
    /// zna: `CPatch::GetCompletePatchDump` buduje plik i wysyła go jedną komendą.
    ///
    /// Pusta tablica = nierozpoznany format → dopiero wtedy molekuły.
    private func sectionStreams(fileData: Data?, slotFiles: [Data?], patches: [G2Patch],
                                performance: G2PerformanceSettings?) -> [[UInt8]]
    {
        // Bez parametrów spoza definicji modułu — patrz `trimmedToModuleDefinitions` (#157).
        let patches = patches.map { $0.trimmedToModuleDefinitions() }
        do {
            guard let fileData else {
                return try patches.indices.map { index in
                    let base = slotFiles.indices.contains(index) ? slotFiles[index] : nil
                    let file = try PatchParser.saveAll(originalData: base ?? PatchParser.emptyPatchFile,
                                                       patches: [patches[index]])
                    return try PatchParser.slotSectionStream(fileData: file, slot: 0)
                }
            }
            let current = try PatchParser.saveAll(originalData: fileData, patches: patches,
                                                  performance: performance)
            return try patches.indices.map {
                try PatchParser.slotSectionStream(fileData: current, slot: $0)
            }
        } catch {
            return []
        }
    }

    private func performUpload(patches: [G2Patch], activeSlot: Int, performance: G2PerformanceSettings?,
                               fileData: Data?, slotFiles: [Data?], fileName: String, firstSlot: Int,
                               headerSent: Bool, lights: SlotLights) async
    {
        guard status == .connected, !patches.isEmpty else { return }
        // Read before the patches go out: the G2 switches a written slot on by itself.
        let lightsBefore = (enabled: playingSlots, keyboard: keyboardSlots)
        let lightsKnown = lightsBefore.enabled.count == G2UsbProtocol.maxSlots
        // Każdy patch idzie do Norda z „Vol: Off" w grającej wariacji, a „On" wraca, gdy Nord ma
        // wszystkie na DSP-ach — inaczej zaczynał grać w trakcie ładowania i początek się przycinał
        // (prośba użytkownika 2026-11-03). Ekran cały czas pokazuje „On". Do 2026-12-31 dotyczyło to
        // tylko jednego patcha naraz, więc „Like the original editor" (patch do A, B–D puste) grało za wcześnie.
        let base = min(max(firstSlot, 0), G2UsbProtocol.maxSlots - 1)
        var patches = patches
        var muted: [(slot: Int, variation: Int)] = []
        for index in patches.indices.prefix(G2UsbProtocol.maxSlots - base) {
            guard let silenced = Self.silencedWhileLoading(patches[index]) else { continue }
            patches[index] = silenced
            muted.append((base + index, silenced.activeVariation))
        }
        let targets = Array(patches.prefix(G2UsbProtocol.maxSlots - base))
        let streams = sectionStreams(fileData: fileData, slotFiles: slotFiles, patches: patches,
                                     performance: performance)
        // `.pch2` nie ma w sobie nazwy patcha — oryginał nazywa slot tak, jak nazywa się
        // plik. Nazwy slotów `.prf2` niesie sekcja 0x11 i te są już w `patch.name`.
        let fallbackName = PluginBrowser.nameFromFile(URL(fileURLWithPath: fileName))
        clearVisuals()
        defer {
            sendProgress = nil
            transferFraction = nil
        }
        for (offset, patch) in targets.enumerated() {
            let slot = base + offset
            sendProgress = targets.count > 1
                ? "Sending slot \(Self.slotLabels[slot]) (\(offset + 1) of \(targets.count))…"
                : "Sending to the G2…"
            transferFraction = targets.count > 1 ? Double(offset) / Double(targets.count) : nil
            do {
                // `sendPatch` sam zaczyna od `SelectSlot`, więc urządzenie zostaje na
                // ostatnim zapisanym slocie — stąd korekta na końcu pętli.
                var named = patch.trimmedToModuleDefinitions()
                if named.name.isEmpty { named.name = fallbackName }
                // Pusty strumień znaczy „nie umiem zbudować tego slotu z pliku", nie
                // „wgraj pusty patch" — wtedy wracamy do wysyłki molekułami.
                let stream = streams.indices.contains(offset) ? streams[offset] : []
                try await confirmOversizedStream(stream.count, slot: slot)
                // Odczyt `0x72` należy do patcha, nie do slotu — tak trzyma go też
                // oryginał. Kasujemy go PRZED wysyłką, bo nowy raport przychodzi
                // w jej trakcie — a dla slotu, który nie gra, nie przychodzi wcale (#167).
                patchLoad[slot] = nil
                try await manager.sendPatch(named, toSlot: UInt8(slot),
                                            sectionStream: stream.isEmpty ? nil : stream)
                self.activeSlot = slot
                slotsDelivered([slot])
            } catch {
                // Zerwane łącze (#146) to nie odmowa Norda. `.error` zatrzymuje `send` przed
                // uznaniem patcha za wysłany — po ponownym połączeniu `tick` dośle go sam.
                if case .error = await manager.state {
                    status = .error(error.localizedDescription)
                    return
                }
                // Bez potwierdzenia nie ma też włączenia slotu niżej — i słusznie, bo nie
                // wiadomo, co w nim gra. Ale użytkownik musi to zobaczyć, a slot nie może
                // dostawać zmian na żywo, jakby wszystko było w porządku.
                unconfirmedSlots[slot] = slotFiles.indices.contains(offset) ? slotFiles[offset] : nil
                uploadFailure = Self.uploadFailureMessage(slot: slot, error: error)
                awaitingDelivery?.markNotOnDevice()
                // Dalsze sloty w ogóle nie poszły, więc przyjęcie samego poprawionego nie
                // wystarczy, by uznać dokument za wysłany.
                if offset + 1 < targets.count { awaitingDelivery = nil }
                // Bez `status = .error`, tak jak przy `bankLoadError`: odrzucony patch to nie
                // zerwane połączenie, a błąd blokował na 2 s (do `tick`) każdą wysyłkę —
                // także tę z poprawionym patchem. Zerwany kabel i tak wykryje `tick`.
                print("[G2] upload to slot \(slot) failed: \(error.localizedDescription)")
                // The slots before it are on the G2 already: they get their sound back.
                try? await unmuteAfterLoad(muted.filter { $0.slot < slot })
                return
            }
        }
        let target = min(max(activeSlot, base), base + targets.count - 1)
        self.activeSlot = target
        // **Performance opisuje się sam** — sekcja `0x11` niesie komplet: sloty grające,
        // klawiaturę, focus, Hold, zakresy klawiszy i zegar (zmierzone 2026-09-07,
        // `USBProbe --perfheaderrules`). Ale idzie PRZED slotami, a każdy wgrany slot Nord
        // zapala sam (`CSynth::DownloadPatch`: pobrany patch ma zagrać), więc po czterech
        // wgraniach grają wszystkie cztery — nagłówek mówił jedno, wysyłka slotów drugie.
        // Dlatego selekcję powtarzamy tu, ZA slotami, dokładnie w wersji z pliku.
        //
        // Czego tu nie ma i być nie może: `enabled[target] = true`. To ono sprawiało, że
        // performance z wyciszonym slotem A wchodził do Norda z A grającym, bo focus
        // edytora to nie to samo, co selekcja zapisana w pliku.
        if headerSent, let performance, targets.count > 1 {
            let enabled = performance.slots.map(\.enabled)
            var keyboard = zip(performance.slots.map(\.keyboard), enabled).map { $0 && $1 }
            if !keyboard.contains(true), let first = enabled.firstIndex(of: true) {
                keyboard[first] = true
            }
            applyPlayingSlots(enabled)
            applyKeyboardSlots(keyboard)
            do {
                // Performance bez jednego grającego slotu nie istnieje — takiego pliku nie ma
                // w kolekcji i urządzenie by go nie przyjęło, więc wtedy zostaje sam `0x09`.
                if enabled.contains(true) {
                    try await manager.setSlotSelection(enabled, keyboard: keyboard)
                }
                try await manager.selectSlot(UInt8(target))
                try await unmuteAfterLoad(muted)
            } catch {
                status = .error(error.localizedDescription)
            }
            ignoreDeviceReloadsUntil = Date().addingTimeInterval(1.0)
            return
        }
        // Pojedynczy patch: oryginał WŁĄCZA slot docelowy i daje mu focus — nie gasi
        // pozostałych i nie rusza klawiatury (`LoadedPatchKeyboard` pozwala to zmienić).
        var enabled: [Bool]
        var keyboard: [Bool]
        if let performance, targets.count > 1 {
            enabled = performance.slots.map(\.enabled)
            keyboard = performance.slots.map(\.keyboard)
            enabled[target] = true
            if !keyboard.contains(true) { keyboard[target] = true }
        } else if lights == .keep, lightsKnown, lightsBefore.enabled.contains(true) {
            (enabled, keyboard) = lightsBefore
        } else {
            let empty = targets.indices
                .filter { targets[$0].voiceModules.isEmpty && targets[$0].fxModules.isEmpty }
                .map { base + $0 }
            let single = targets.count == 1
            (enabled, keyboard) = Self.slotSelectionAfterPatchUpload(
                playing: single ? lightsBefore.enabled : playingSlots,
                keyboard: single ? lightsBefore.keyboard : keyboardSlots,
                target: target, emptySlots: empty, loadedKeyboard: single ? .stored : .unchanged
            )
        }
        // ⌘Z of a load: what played before it, and its focus.
        var giveBack: PatchState.SlotPlayState?
        if case let .restore(before) = lights { giveBack = before }
        if let giveBack {
            (enabled, keyboard) = (giveBack.playing, giveBack.keyboard)
        }
        let focus = giveBack?.focus ?? target
        do {
            try await manager.setSlotSelection(enabled, keyboard: keyboard)
            applyPlayingSlots(enabled)
            applyKeyboardSlots(keyboard)
            self.activeSlot = focus
            try await manager.selectSlot(UInt8(focus))
            // What a load switched on belongs to the performance, as in the original.
            let loaded = targets.count == 1 && lights != .keep && lightsKnown && (enabled, keyboard) != lightsBefore
            if giveBack != nil || loaded { onSlotSelectionEdited?(playingSlots, keyboardSlots) }
            try await unmuteAfterLoad(muted)
        } catch {
            status = .error(error.localizedDescription)
        }
        // Bez nagłówka tempo trzeba dołożyć osobno — inaczej po New Performance edytor
        // pokazywał 120 BPM, a Nord grał w swoim starym tempie. `setMasterClock` sam
        // odmawia, gdy zegar jest zewnętrzny.
        if let performance, targets.count > 1 {
            await setMasterClock(performance.masterClock)
            await setClockRunning(performance.masterClockRunning)
        }
        ignoreDeviceReloadsUntil = Date().addingTimeInterval(1.0)
    }

    /// Patch, który po wgraniu ma grać (moduły i „Vol: On" w grającej wariacji), z „Vol: Off"
    /// na czas ładowania; `nil`, gdy nie ma czego wyciszać.
    nonisolated static func silencedWhileLoading(_ patch: G2Patch) -> G2Patch? {
        let variation = patch.activeVariation
        let mute = G2PatchSetting.activeMuted.keyPath
        guard patch.variationSettings.indices.contains(variation),
              patch.variationSettings[variation][keyPath: mute] == 1,
              !(patch.voiceModules.isEmpty && patch.fxModules.isEmpty)
        else { return nil }
        var silenced = patch
        silenced.variationSettings[variation][keyPath: mute] = 0
        return silenced
    }

    /// Tests on a G2 that sends no load report shorten it.
    @ObservationIgnored var loadReportTimeout: TimeInterval = 1

    /// „Vol: On" po załadowaniu. Gotowość mówi raport obciążenia (`0x72`): Nord nadaje go sam
    /// ~150 ms po `0x37`, gdy patch stoi już na DSP-ach; duży patch przed trzema pustymi slotami dostał go
    /// po 0,57 s (zmierzone 2026-12-31), więc czekamy najwyżej 1 s. Slot, który nie gra, raportu nie
    /// dostaje, więc na niego nie czekamy. Sloty włączają się razem.
    private func unmuteAfterLoad(_ slots: [(slot: Int, variation: Int)]) async throws {
        guard !slots.isEmpty else { return }
        let deadline = Date().addingTimeInterval(loadReportTimeout)
        let playing = playingSlots
        func waiting(_ slot: Int) -> Bool {
            patchLoad[slot] == nil && (!playing.indices.contains(slot) || playing[slot])
        }
        while slots.contains(where: { waiting($0.slot) }), Date() < deadline {
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        let setting = G2PatchSetting.activeMuted
        for (slot, variation) in slots {
            try await manager.setPatchSettingLive(slot: UInt8(slot), moduleID: setting.module,
                                                  paramIndex: setting.param, value: 1, variation: variation)
        }
    }

    /// **Cały performance jednym komunikatem** (`0x1A` Complete Performance Dump) — dokładnie
    /// tak, jak robi to oryginał (`CSynth::CleanDirtyData`). Zrzut niesie nazwę, nagłówek
    /// `0x11`, cztery bloki patchy i mapę gałek globalnych, więc urządzenie nie widzi stanu
    /// pośredniego: to on kasuje usterkę **#79** u źródła, zamiast ją nadrabiać kolejnością.
    /// Zweryfikowane na żywym G2 37 (firmware 1.62) 2026-09-10 → [[Docs/usb/slots]].
    ///
    /// `false` = tego dokumentu nie da się tak wysłać (nie ma pliku `.prf2` albo sekcji `0x11`) **albo zrzut się nie powiódł**. W obu razach wraca
    /// droga slot po slocie: nowa jest ulepszeniem, stara — gwarancją.
    private func sendCompletePerformance(_ state: PatchState) async -> Bool {
        guard status == .connected,
              state.hasPerformanceSettings,
              state.slots.count == G2UsbProtocol.maxSlots,
              let original = state.performanceFileData
        else { return false }
        declinedLargePerformance = false
        // Jedna kopia na całą wysyłkę: pytanie o dużą performance może wisieć długo, a lustro
        // Norda ma dostać dokładnie to, co pojechało.
        let slots = state.slots
        dropHeldEdits(slots: slots.indices)
        do {
            // Te same bajty, które trafiłyby do pliku przy `Save` — czyli to, co widać
            // na ekranie, a nie to, co leżało w pliku przed edycją. Każdy slot z „Vol: Off"
            // na czas ładowania, jak pojedynczy patch w `performUpload`.
            let silenced = slots.map { Self.silencedWhileLoading($0.trimmedToModuleDefinitions()) }
            let current = try PatchParser.saveAll(originalData: original,
                                                  patches: zip(silenced, slots).map {
                                                      $0 ?? $1.trimmedToModuleDefinitions()
                                                  },
                                                  performance: state.performance)
            let header = try PatchParser.performanceSectionStream(fileData: current)
            let streams = try (0 ..< G2UsbProtocol.maxSlots).map {
                try PatchParser.slotSectionStream(fileData: current, slot: $0)
            }
            guard !header.isEmpty, !streams.contains(where: \.isEmpty) else { return false }
            let knobs = try PatchParser.performanceKnobMapStream(fileData: current)
            let total = header.count + streams.reduce(0) { $0 + $1.count } + knobs.count
            guard await confirmOversizedPerformance(total, state: state) else {
                declinedLargePerformance = true
                return true
            }

            clearVisuals()
            patchLoad = [:] // nowe patche we wszystkich slotach — patrz `performUpload` (#167)
            sendProgress = "Sending the performance…"
            defer { sendProgress = nil }
            try await manager.sendCompletePerformanceDump(
                name: state.performanceName, headerSection: header,
                slotStreams: streams, knobMapSection: knobs, patches: slots
            )

            devicePerformance = state.performance
            devicePerformanceSection = header
            devicePerformanceName = state.performanceName
            applyClock(from: state.performance)
            slotsDelivered(0 ..< G2UsbProtocol.maxSlots)
            let target = min(max(state.selectedSlot, 0), G2UsbProtocol.maxSlots - 1)
            activeSlot = target
            try await manager.selectSlot(UInt8(target))
            let muted = silenced.indices.compactMap { slot in silenced[slot].map { (slot, $0.activeVariation) } }
            try await unmuteAfterLoad(muted)
            ignoreDeviceReloadsUntil = Date().addingTimeInterval(1.0)
            return true
        } catch {
            // Świadomie bez `status = .error`: zrzut jest ulepszeniem, a nie jedyną drogą.
            // Gdy nie przejdzie, sprawdzona wysyłka slot po slocie ma prawo spróbować.
            print("CompletePerformanceDump: \(error) — wracam do wysyłki slot po slocie")
            return false
        }
    }

    /// Wołane, gdy użytkownik przełączy slot w edytorze — Nord ma wejść w tryb edycji
    /// tego samego slotu (`SUB_COMMAND_SELECT_SLOT`), tak jak robi to oryginalny edytor.
    /// `wakesSilentSlot: false` = the slot was not clicked, ⌘Z led there (`PatchState.undo`): a muted slot stays muted.
    public func selectTargetSlot(_ slot: Int, wakesSilentSlot: Bool = true) async {
        if let pending = pendingDescription, pending.slot != slot { await sendPendingDescription() }
        let slotChanged = activeSlot != slot
        activeSlot = slot
        if slotChanged { clearVisuals() }
        if deliveries > 0 { slotChosenDuringDelivery = slot }
        guard status == .connected else { return }
        do {
            // Jak Slot Selection Info (SelectSlot) w oryginale: slot, który JUŻ GRA, zostaje
            // tylko przejęty do edycji — selekcji nikt nie rusza. Co zrobić z MILCZĄCYM,
            // wybiera użytkownik (`SilentSlotClick`): oryginał czyni go jedynym grającym,
            // domyślnie dokładamy go do grających.
            let alreadyPlaying = playingSlots.indices.contains(slot) && playingSlots[slot]
            if wakesSilentSlot, !alreadyPlaying, !loadingSlots.contains(slot),
               let selection = SilentSlotClick.stored.selection(
                   clicking: slot, playing: playingSlots, keyboard: keyboardSlots,
                   slotCount: G2UsbProtocol.maxSlots
               )
            {
                try await manager.setSlotSelection(selection.enabled, keyboard: selection.keyboard)
                applyPlayingSlots(selection.enabled)
                applyKeyboardSlots(selection.keyboard)
                onSlotSelectionEdited?(playingSlots, keyboardSlots)
            }
            if slotChanged { try await manager.selectSlot(UInt8(slot)) }
            releaseHeldEdits()
        } catch {
            status = .error(error.localizedDescription)
        }
    }

    /// Klawiatura po zmianie zestawu grających slotów: slot, który przestał grać, nie może
    /// zostać z klawiaturą, a przynajmniej jeden grający musi ją mieć — tak samo pilnuje
    /// tego oryginał (`CPerformance::SetSlotSelection`).
    private func keyboardAfter(_ enabled: [Bool]) -> [Bool] {
        var keyboard = keyboardSlots.count == enabled.count
            ? zip(keyboardSlots, enabled).map { $0 && $1 }
            : enabled
        if !keyboard.contains(true), let first = enabled.firstIndex(of: true) {
            keyboard[first] = true
        }
        return keyboard
    }

    /// Sloty grające i klawiatura po wgraniu patchy bez ustawień performance'u: docelowy gra, a sloty,
    /// które właśnie dostały PUSTY patch, gasną — inaczej po opcji „jak oryginał” (patch
    /// w A, B–D puste) świeciły sloty grające w poprzednim performansie (2026-10-15).
    /// Pozostałe zostają jak były, tak jak w oryginale (`CSynth::DownloadPatch` nie gasi).
    nonisolated static func slotSelectionAfterPatchUpload(playing: [Bool], keyboard: [Bool], target: Int,
                                                          emptySlots: [Int],
                                                          loadedKeyboard: LoadedPatchKeyboard = .unchanged)
        -> (enabled: [Bool], keyboard: [Bool])
    {
        let count = G2UsbProtocol.maxSlots
        var enabled = playing.count == count ? playing : [Bool](repeating: false, count: count)
        var keys = keyboard.count == count ? keyboard : [Bool](repeating: false, count: count)
        for slot in emptySlots where slot != target && enabled.indices.contains(slot) {
            enabled[slot] = false
            keys[slot] = false
        }
        enabled[target] = true
        switch loadedKeyboard {
        case .unchanged: break
        case .add: keys[target] = true
        case .move: keys = keys.indices.map { $0 == target }
        }
        if !keys.contains(true) { keys[target] = true }
        return (enabled, keys)
    }

    /// Bez nagłówka z urządzenia zaczynamy od domyślnego — powiadomienie o selekcji jest
    /// pełnym stanem czterech slotów, więc nie ma czego z czym scalać, a wyrzucenie go
    /// (tak było do 2026-09-05) znaczyło, że przyciski slotów milczą do końca sesji.
    private func applyPlayingSlots(_ enabled: [Bool]) {
        var performance = devicePerformance ?? G2PerformanceSettings()
        for (index, value) in enabled.enumerated() where performance.slots.indices.contains(index) {
            performance.slots[index].enabled = value
        }
        devicePerformance = performance
    }

    /// CTRL+kliknięcie w oryginale: przypisanie klawiatury do slotu. Instrukcja, str. 59:
    /// „All slot buttons that have a red line on top of them will follow the keyboard,
    /// activated slot buttons that do not have a red line will only follow MIDI."
    /// Ostatniej klawiatury nie da się zabrać — tak samo pilnuje tego oryginał.
    public func toggleKeyboardSlot(_ slot: Int) async {
        guard status == .connected, playingSlots.indices.contains(slot) else { return }
        var keyboard = keyboardSlots
        guard keyboard.indices.contains(slot) else { return }
        keyboard[slot].toggle()
        guard keyboard.contains(true) else { return }
        let enabled = playingSlots
        do {
            try await manager.setSlotSelection(enabled, keyboard: keyboard)
            applyKeyboardSlots(keyboard)
            onSlotSelectionEdited?(playingSlots, keyboardSlots)
        } catch {
            status = .error(error.localizedDescription)
        }
    }

    /// Selekcja zmieniona NA PANELU Norda idzie też do dokumentu — inaczej pasek slotów
    /// szedł za Nordem, a zakładka Performance i zapis `.prf2` zostawały przy starej
    /// (zgłoszenie 2026-11-29). Tylko przy faktycznej zmianie: nagłówek z samą nową
    /// nazwą czy tempem nie rusza dokumentu.
    private func reportSlotSelectionFromDevice(since before: ([Bool], [Bool])) {
        guard playingSlots != before.0 || keyboardSlots != before.1 else { return }
        onSlotSelectionEdited?(playingSlots, keyboardSlots)
    }

    private func applyKeyboardSlots(_ keyboard: [Bool]) {
        var performance = devicePerformance ?? G2PerformanceSettings()
        for (index, value) in keyboard.enumerated() where performance.slots.indices.contains(index) {
            performance.slots[index].keyboard = value
        }
        devicePerformance = performance
    }

    /// Przestawia Norda w tryb Performance / Patch (`0x3E` Performance Mode Change)
    /// i pokazuje jego patche z tego trybu: Nord trzyma osobne cztery sloty dla każdego.
    /// O niezapisaną pracę pyta menu i pasek przed wywołaniem.
    ///
    /// W trybie Patch gra dokładnie jeden slot, więc selekcja slotów przestaje mieć
    /// znaczenie — dlatego przyciski slotów pytają o ten stan → [[Docs/usb/slots]].
    public func setPerformanceMode(_ performance: Bool) async {
        guard status == .connected, acceptsPatchChange, performanceMode != performance else { return }
        reloadAllTask?.cancel()
        reloadTasks.values.forEach { $0.cancel() }
        reloadTasks.removeAll()
        ignoreDeviceReloadsUntil = .distantFuture
        defer { ignoreDeviceReloadsUntil = Date().addingTimeInterval(1.0) }
        await withLoadProgress(Self.modeProgress(performance)) {
            do {
                try await manager.setPerformanceMode(performance)
            } catch {
                status = .error(error.localizedDescription)
                return
            }
            bankLoads = [:]
            patchLoad = [:]
            await adoptDevicePerformanceHeader()
            await adoptDevicePatches(requested: true)
            // Na końcu: krok Undo zapamiętuje tryb sprzed podmiany.
            performanceMode = performance
        }
    }

    private static func modeProgress(_ performance: Bool) -> String {
        performance ? "Switching the G2 to Performance mode…" : "Switching the G2 to Patch mode…"
    }

    /// Tryb Norda idzie za otwieranym dokumentem (decyzja użytkownika 2026-09-21,
    /// `PatchOpenMode`). Oryginał przełącza pełnym `0x03`, my `0x3E` — i **tylko przy
    /// faktycznej zmianie**: `0x3E` w trybie, który już jest, rozjeżdżał strumień (Nord
    /// zapowiadał dwie odpowiedzi i żadnej nie dostarczał, zmierzone 2026-10-15).
    /// Zapamiętany tryb pochodzi z podłączenia, z naszych zmian i z odczytu po `0x1F`
    /// (`scheduleReloadAll`).
    /// Brak potwierdzenia nie zatrzymuje wysyłki dokumentu — bez niej ekran i Nord
    /// rozjeżdżały się (pusty slot na ekranie, w Nordzie stary patch).
    private func followDocumentMode(_ performance: Bool) async {
        guard status == .connected, performanceMode != performance else { return }
        sendProgress = Self.modeProgress(performance)
        defer { sendProgress = nil }
        do {
            try await manager.setPerformanceMode(performance)
            performanceMode = performance
        } catch {
            // Tryb nieznany — następny dokument spróbuje znowu.
            performanceMode = nil
        }
    }

    /// Ustawienia performance'u zmienione W EDYTORZE (sheet Performance Settings):
    /// które sloty grają i który dostaje klawiaturę. Reszta pól sekcji `0x11`
    /// (Hold, zakres klawiatury) nie ma jeszcze własnej komendy — zostaje w pliku.
    public func sendSlotSelection(enabled: [Bool], keyboard: [Bool]) async {
        guard status == .connected,
              enabled.count == G2UsbProtocol.maxSlots,
              keyboard.count == G2UsbProtocol.maxSlots,
              enabled.contains(true)
        else { return }
        // Slot bez dźwięku nie może trzymać klawiatury, a ktoś ją trzymać musi —
        // ten sam warunek co przy klikaniu przycisków slotów.
        var fixed = zip(keyboard, enabled).map { $0 && $1 }
        if !fixed.contains(true), let first = enabled.firstIndex(of: true) { fixed[first] = true }
        do {
            try await manager.setSlotSelection(enabled, keyboard: fixed)
            applyPlayingSlots(enabled)
            applyKeyboardSlots(fixed)
        } catch {
            status = .error(error.localizedDescription)
        }
    }

    /// Nazwa performance'u DO urządzenia (`0x29`) — to ona stoi na wyświetlaczu Norda.
    /// Oryginał wysyła ją w dwóch sytuacjach i obie mamy: jako pierwszą molekułę pełnego
    /// zrzutu performance'u (Complete Performance Dump — u nas `send(_:)`) i samotnie,
    /// gdy użytkownik zmieni nazwę w oknie ustawień (`CPerformance::SetPerformanceName`).
    ///
    /// Pustej nazwy nie wysyłamy — Nord pokazałby wtedy puste pole, a żadna droga
    /// oryginału do tego nie prowadzi (nowa performance nazywa się „Empty perf",
    /// wczytana z pliku — jak plik). Nazwy, którą urządzenie już ma, też nie:
    /// oryginał porównuje ją przed wysłaniem (Performance dialog (TrySendData)).
    public func sendPerformanceName(_ name: String) async {
        let trimmed = String(name.prefix(G2UsbProtocol.performanceNameLength))
        guard status == .connected, !trimmed.isEmpty, trimmed != devicePerformanceName else { return }
        do {
            try await manager.setPerformanceName(trimmed)
            devicePerformanceName = trimmed
        } catch {
            status = .error(error.localizedDescription)
        }
    }

    /// Cała sekcja ustawień performance'u DO urządzenia (`0x11`) — **jedyna komenda
    /// potrzebna, żeby opisać Nordowi cały performance**: Hold i zakresy klawiszy (których
    /// nie umie wysłać nic innego), a do tego sloty grające, klawiatura, focus i zegar.
    /// Zmierzone 2026-09-07 (`USBProbe --perfheaderrules`): sam nagłówek przestawia
    /// wszystkie te pola, więc `0x07`/`0x0F`/`0x3F` po nim się nie powtarza — tak samo
    /// jak Complete Performance Dump w oryginale → [[Docs/usb/slots]].
    ///
    /// Szkielet sekcji bierzemy z pliku, a gdy dokument pliku nie ma — z tego, co
    /// przeczytaliśmy z urządzenia. Bez żadnego z nich nie wysyłamy nic: zgadywane bajty
    /// w polach, których nie rozumiemy, byłyby gorsze niż brak komendy.
    ///
    /// Zwraca, czy urządzenie **ma teraz ten nagłówek** — wysłany przed chwilą albo
    /// identyczny z tym, który już w nim leżał. Od tego zależy, czy sloty i zegar
    /// wymagają jeszcze osobnych komend (patrz `performUpload`).
    /// `resendsOverOtherLights` — send the same section again when the slots lit on the G2
    /// are no longer the ones it names (a song's settings arriving a second time).
    @discardableResult
    public func sendPerformanceHeader(_ performance: G2PerformanceSettings, fileData: Data?,
                                      resendsOverOtherLights: Bool = false) async -> Bool
    {
        guard status == .connected,
              let section = performanceHeaderSection(performance, fileData: fileData)
        else { return false }
        // Urządzenie ma już to samo — o ile zegar nie ruszył się od wysłania tej sekcji, bo zmiany
        // tempa z paska (`0x3F`) jej nie przepisują (#207).
        let otherLights = resendsOverOtherLights
            && (performance.slots.map(\.enabled) != playingSlots || performance.slots.map(\.keyboard) != keyboardSlots)
        if section == devicePerformanceSection, performance.masterClock == internalClockBPM,
           performance.masterClockRunning == clockRunning, !otherLights { return true }
        do {
            try await manager.setPerformanceHeader(section: section)
            devicePerformance = performance
            devicePerformanceSection = section
            applyClock(from: performance) // sekcja przestawia też zegar Norda (#207)
            // Sekcja niesie też fokus — z pliku, nie slot wybrany od jego otwarcia — a zmiany na żywo
            // idą tylko do `activeSlot` (#206).
            if performance.focusedSlot != activeSlot { await returnFocus(to: activeSlot) }
            return true
        } catch {
            status = .error(error.localizedDescription)
            return false
        }
    }

    private func performanceHeaderSection(_ performance: G2PerformanceSettings, fileData: Data?) -> [UInt8]? {
        let fromFile = fileData.flatMap { try? PatchParser.performanceSectionStream(fileData: $0) }
        guard let original = (fromFile?.isEmpty == false ? fromFile : nil) ?? devicePerformanceSection
        else { return nil }
        return PatchParser.performanceHeaderSection(originalSection: original, performance: performance)
    }

    /// Czy w zakładce Performance są zmiany, których Nord jeszcze nie ma — te same
    /// porównania, którymi `sendPerformanceName` i `sendPerformanceHeader` odsiewają
    /// zbędną wysyłkę. Od tego świeci przycisk „Send to G2” (prośba użytkownika 2026-10-15).
    public func performanceDiffersFromDevice(_ performance: G2PerformanceSettings, name: String,
                                             fileData: Data?) -> Bool
    {
        guard status == .connected else { return false }
        let trimmed = String(name.prefix(G2UsbProtocol.performanceNameLength))
        if !trimmed.isEmpty, trimmed != devicePerformanceName { return true }
        guard let section = performanceHeaderSection(performance, fileData: fileData) else { return false }
        return section != devicePerformanceSection
    }

    /// Ustawienia urządzenia z okna Synth Settings (`0x03`). Wysyłamy **tylko przy
    /// faktycznej zmianie** i zawsze w całości: oryginał robi to samo przy zamknięciu
    /// okna (Synth Settings dialog (TrySendData) porównuje kopię z tym, co Nord ma,
    /// i milczy, gdy są równe). Po wysłaniu zapamiętujemy nowy stan jako stan urządzenia
    /// — kolejne otwarcie okna ma pokazać to, co przed chwilą poszło w kabel.
    public func sendSynthSettings(_ settings: G2SynthSettings) async {
        guard status == .connected, let original = synthSettingsRaw else { return }
        var settings = settings
        // Okno trzyma kopię sprzed otwarcia, a trybu w nim nie ma.
        settings.performanceMode = performanceMode ?? settings.performanceMode
        guard settings != synthSettings else { return }
        do {
            try await manager.setSynthSettings(settings, original: original)
            synthSettingsRaw = G2UsbProtocol.synthSettingsPayload(applying: settings, to: original)
            synthSettings = settings
        } catch {
            status = .error(error.localizedDescription)
        }
    }

    /// Dokłada/zabiera slot do grających, nie ruszając tego, co jest edytowane —
    /// odpowiednik SHIFT+kliknięcia w oryginale (Slot Selection Info (ToggleSlot)).
    /// Ostatni grający slot zostaje włączony: urządzenie bez żadnego grającego slotu
    /// milczy, a oryginał na to nie pozwala.
    public func togglePlayingSlot(_ slot: Int) async {
        guard status == .connected else { return }
        var enabled = playingSlots.count == G2UsbProtocol.maxSlots
            ? playingSlots
            : (0 ..< G2UsbProtocol.maxSlots).map { $0 == activeSlot }
        enabled[slot].toggle()
        await setPlayingSlots(enabled)
    }

    /// Które sloty grają (niebieskie przyciski): od razu cztery wartości, np. Mute/Solo z wtyczki DAW.
    /// Co najmniej jeden slot musi grać — jak w oryginale; klawiatura idzie za nowym wyborem.
    public func setPlayingSlots(_ enabled: [Bool]) async {
        guard status == .connected, enabled.count == G2UsbProtocol.maxSlots, enabled.contains(true) else { return }
        do {
            let keyboard = keyboardAfter(enabled)
            try await manager.setSlotSelection(enabled, keyboard: keyboard)
            applyPlayingSlots(enabled)
            applyKeyboardSlots(keyboard)
            onSlotSelectionEdited?(playingSlots, keyboardSlots)
        } catch {
            status = .error(error.localizedDescription)
        }
    }

    /// Ponowny odczyt zawartości banków Norda — przycisk w panelu Banks. Trwa kilkanaście
    /// wymian z urządzeniem i zatrzymuje na ten czas strumień wskaźników. Pierwszy odczyt
    /// robi samo połączenie (`readBanksAfterConnect`).
    public func refreshBankList() async {
        guard status == .connected, !isReadingBanks, !isBusy else { return }
        isReadingBanks = true
        defer { isReadingBanks = false }
        do {
            bankEntries = try await manager.readBankList()
            bankLoads = [:]
        } catch {
            status = .error(error.localizedDescription)
        }
    }

    /// Nieudany odczyt banków przy podłączeniu nie jest awarią połączenia — panel pokaże
    /// wtedy przycisk „Read banks", a status zostaje „connected".
    private func readBanksAfterConnect() async {
        guard status == .connected, !isReadingBanks else { return }
        isReadingBanks = true
        defer { isReadingBanks = false }
        bankEntries = await (try? manager.readBankList()) ?? []
        bankLoads = [:]
    }

    /// Załadowanie patcha z banku Norda do slotu (`0x0A`). Urządzenie ogłosi zmianę samo,
    /// więc edytor podąży za nim zwykłą drogą powiadomień — tu nie przepisujemy niczego.
    public func loadFromBank(_ entry: G2BankEntry, intoSlot slot: Int) async {
        guard status == .connected, acceptsPatchChange else { return }
        let targetSlot: UInt8 = entry.kind == .performance ? 4 : UInt8(slot)
        bankLoadError = nil
        onBankLoadWillStart?()
        isLoadingFromBank = true
        bankLoadRelease?.cancel()
        bankLoadRelease = Task { [weak self] in
            try? await Task.sleep(nanoseconds: Self.bankLoadHold)
            guard !Task.isCancelled else { return }
            self?.finishBankLoad()
        }
        let lightsBefore = (enabled: playingSlots, keyboard: keyboardSlots)
        if entry.kind == .patch { loadingSlots.insert(slot) }
        defer { loadingSlots.remove(slot) }
        do {
            try await manager.loadFromBank(slot: targetSlot, bank: entry.bank, patch: entry.patch)
            // Performance zastępuje wszystkie cztery sloty, patch rozbija performance.
            if targetSlot == 4 { bankLoads = [4: entry.id] } else {
                bankLoads[4] = nil
                bankLoads[slot] = entry.id
            }
            if entry.kind == .patch { await lightLoadedSlot(slot, before: lightsBefore) }
        } catch {
            // Zerwany kabel i tak wykryje pętla `tick` — tu zostaje tylko powód dla panelu.
            bankLoadError = "Could not load “\(entry.name)”: \(error.localizedDescription)"
            finishBankLoad()
        }
    }

    /// A bank patch lands in a slot like a patch from a file: the slot plays, the keyboard
    /// goes where `LoadedPatchKeyboard` says.
    private func lightLoadedSlot(_ slot: Int, before: (enabled: [Bool], keyboard: [Bool])) async {
        guard before.enabled.count == G2UsbProtocol.maxSlots, before.enabled.indices.contains(slot) else { return }
        let lights = Self.slotSelectionAfterPatchUpload(playing: before.enabled, keyboard: before.keyboard,
                                                        target: slot, emptySlots: [], loadedKeyboard: .stored)
        guard lights != before else { return }
        do {
            try await manager.setSlotSelection(lights.enabled, keyboard: lights.keyboard)
            applyPlayingSlots(lights.enabled)
            applyKeyboardSlots(lights.keyboard)
            onSlotSelectionEdited?(playingSlots, keyboardSlots)
        } catch {
            status = .error(error.localizedDescription)
        }
    }

    /// Patch z banku przy opcji „jak oryginał” (#137): tryb Patch, cztery puste sloty do
    /// Norda (B–D milkną), potem `0x0A` z banku do slotu A. Do 2026-11-04 lista banków
    /// omijała opcję i ładowała do slotu z focusem — B–D zostawały w edytorze i w Nordzie.
    /// Ogłoszenie zmiany po `0x0A` przychodzi zaraz po naszej wysyłce, więc karencję echa
    /// zdejmujemy — inaczej edytor nie odczytałby patcha z banku.
    public func loadFromBankAsOnlyPatch(_ entry: G2BankEntry, state: PatchState) async {
        guard status == .connected, acceptsPatchChange, entry.kind == .patch else { return }
        state.clearSlotsForBankPatch()
        await send(state, followDocument: true)
        guard status == .connected else { return }
        ignoreDeviceReloadsUntil = .distantPast
        await loadFromBank(entry, intoSlot: 0)
    }

    private func finishBankLoad() {
        bankLoadRelease?.cancel()
        bankLoadRelease = nil
        isLoadingFromBank = false
        onBankLoadDidEnd?()
    }

    public func dismissBankLoadError() {
        bankLoadError = nil
    }

    public func dismissUploadFailure() {
        uploadFailure = nil
    }

    /// Czy strumień sekcji jednego patcha jest na tyle duży, że przed wysyłką pytamy.
    static func isLargeUpload(sectionBytes: Int) -> Bool {
        sectionBytes > largeUploadThreshold
    }

    /// Pyta użytkownika i czeka na odpowiedź. Odpowiada `answerLargeUpload`.
    func confirmLargeUpload(subject: String, noun: String, bytes: Int) async -> Bool {
        largeUploadPrompt = LargeUploadPrompt(subject: subject, noun: noun, bytes: bytes)
        return await withCheckedContinuation { largeUploadAnswer = $0 }
    }

    /// Odpowiedź z okna pytania. Bez pytania nic nie robi.
    public func answerLargeUpload(send: Bool) {
        largeUploadPrompt = nil
        largeUploadAnswer?.resume(returning: send)
        largeUploadAnswer = nil
    }

    /// Przed wysyłką dużego patcha pyta, czy go wysłać; odmowa rzuca `LargeUploadDeclined`.
    /// Pasek postępu mówi na ten czas, na co czekamy — `isSending` musi zostać prawdziwe.
    private func confirmOversizedStream(_ bytes: Int, slot: Int) async throws {
        guard Self.isLargeUpload(sectionBytes: bytes) else { return }
        let previous = sendProgress
        sendProgress = "Waiting for your answer…"
        let confirmed = await confirmLargeUpload(subject: "Slot \(Self.slotLabels[slot])", noun: "patch", bytes: bytes)
        sendProgress = previous
        if !confirmed { throw LargeUploadDeclined(bytes: bytes) }
    }

    /// Cały performance jednym komunikatem: pytanie przed wysyłką. `false` = użytkownik odmówił;
    /// wtedy cztery sloty zostają niepotwierdzone (Nord trzyma poprzednią zawartość), a pasek
    /// mówi dlaczego. Do wysyłki slot po slocie NIE wracamy po cichu — to inna droga niż ta,
    /// o którą użytkownik był pytany.
    private func confirmOversizedPerformance(_ bytes: Int, state: PatchState) async -> Bool {
        guard Self.isLargeUpload(sectionBytes: bytes) else { return true }
        let previous = sendProgress
        sendProgress = "Waiting for your answer…"
        let confirmed = await confirmLargeUpload(subject: "Performance", noun: "performance", bytes: bytes)
        sendProgress = previous
        if !confirmed {
            for slot in 0 ..< G2UsbProtocol.maxSlots {
                unconfirmedSlots[slot] = state.slotFileData.indices.contains(slot) ? state.slotFileData[slot] : nil
            }
            uploadFailure = Self.declinedPerformanceMessage(bytes: bytes)
        }
        return confirmed
    }

    static func declinedPerformanceMessage(bytes: Int) -> String {
        "Performance not sent — it is \(bytes / 1024) KB and the G2 may stop responding to messages that "
            + "large. The G2 still holds its previous performance. Open the file again to be asked once more."
    }

    /// Tekst paska po nieudanej wysyłce. Odmowa `0x7E` i milczenie to różne sytuacje: po
    /// odmowie Nord żyje i czeka na poprawiony patch, a milczący bywa zawieszony i pomaga
    /// dopiero wyłączenie i włączenie. Do 2026-10-25 oba dostawały radę o notatce (#157).
    static func uploadFailureMessage(slot: Int, error: Error) -> String {
        let label = slotLabels[slot]
        if let declined = error as? LargeUploadDeclined {
            return "Slot \(label): not sent — this patch is \(declined.bytes / 1024) KB and the G2 may stop "
                + "responding to messages that large. The slot still holds its previous patch. "
                + "Use Patch ▸ Send to G2 Slot to send it anyway."
        }
        if case .rejected? = error as? G2UsbError {
            return "Slot \(label): the G2 did not accept this patch, so the slot is silent. One known cause: "
                + "a patch note (Textpad) longer than about 1000 characters. After fixing it, use "
                + "Patch ▸ Send to G2 Slot — a change to modules or cables also sends the patch again."
        }
        return "Slot \(label): the G2 stopped responding while receiving this patch. If its display and "
            + "buttons no longer react, switch the G2 off and on — the editor reconnects by itself."
    }

    /// Czy slot ma w Nordzie potwierdzoną zawartość — tylko wtedy wolno wysyłać do niego
    /// zmiany na żywo (patrz `unconfirmedSlots`).
    public func isSlotConfirmed(_ slot: Int) -> Bool {
        unconfirmedSlots[slot] == nil
    }

    /// Urządzenie potwierdziło zawartość slotów (udana wysyłka) albo sami ją od niego
    /// odczytaliśmy — w obu razach lustro znów mówi prawdę. Pasek błędu znika, gdy nie
    /// zostaje już żaden niepotwierdzony slot.
    private func confirmSlots(_ slots: some Sequence<Int>) {
        for slot in slots {
            unconfirmedSlots[slot] = nil
        }
        if unconfirmedSlots.isEmpty { uploadFailure = nil }
    }

    /// A whole patch has just arrived in these slots. Knob turns still waiting belong to the one before (#264).
    private func slotsDelivered(_ slots: some Sequence<Int>) {
        let slots = Set(slots)
        pendingParameters = pendingParameters.filter { !slots.contains($0.key.slot) }
        confirmSlots(slots)
        onSlotsDelivered?(slots)
    }

    // MARK: - Bank Upload (kopia banków na dysk)

    /// Postęp kopii banków — z tego okno Bank Upload rysuje pasek. `nil`, gdy nic nie trwa.
    public struct BankUploadProgress: Equatable, Sendable {
        public var bankTitle: String
        /// Który bank (od 1) z ilu wybranych.
        public var bankNumber: Int
        public var bankCount: Int
        /// Pozycje gotowe / wszystkie — w całej kopii, nie w banku.
        public var done: Int
        public var total: Int
        public var current: String
    }

    public struct BankUploadResult: Sendable {
        public var saved = 0
        /// `bank:miejsce nazwa — powód` dla pozycji, których nie udało się zapisać.
        public var failures: [String] = []
        public var cancelled = false
        /// Nie udało się oddać Nordowi stanu sprzed kopii — opis dla użytkownika.
        public var restoreProblem: String?
    }

    public private(set) var bankUpload: BankUploadProgress?

    /// „Synth ▸ Bank Upload (From Modular)” Clavii: wybrane banki na dysk, każdy do
    /// własnego folderu (`PatchBank3/` z plikami i `PatchBank3.pchList`) → [[Docs/usb/bank-dump]].
    ///
    /// Nord nie wysyła pozycji z banku wprost, więc każda idzie przez slot: patche przez
    /// slot D, performance'y przez cały performance. Przed kopią zapamiętujemy, co tam było,
    /// a na końcu (także po Stop, czyli anulowaniu zadania) oddajemy — kopia ma niczego
    /// na Nordzie nie zmienić. Nord przez cały czas tylko czyta swoją pamięć.
    ///
    /// Echa `0x38`/`0x1F` po każdym załadowaniu są ignorowane (`ignoreDeviceReloadsUntil`),
    /// więc kanwa edytora stoi; ekran i Nord wracają razem do stanu sprzed kopii.
    public func uploadBanks(_ banks: [(kind: G2BankEntry.Kind, bank: Int)], to folder: URL) async -> BankUploadResult {
        var result = BankUploadResult()
        guard status == .connected, !isBusy, bankUpload == nil else { return result }
        let selected = banks.map { key in
            (key, bankEntries.filter { $0.kind == key.kind && $0.bank == key.bank }.sorted { $0.patch < $1.patch })
        }.filter { !$0.1.isEmpty }
        let total = selected.reduce(0) { $0 + $1.1.count }
        guard total > 0 else { return result }
        let hasPerformances = selected.contains { $0.0.kind == .performance }

        bankUpload = BankUploadProgress(bankTitle: "", bankNumber: 0, bankCount: selected.count,
                                        done: 0, total: total, current: "Reading the current state…")
        ignoreDeviceReloadsUntil = .distantFuture
        defer {
            bankUpload = nil
            ignoreDeviceReloadsUntil = Date().addingTimeInterval(1.5)
        }

        let snapshot: DeviceSnapshot
        do {
            snapshot = try await snapshotForRestore(performances: hasPerformances)
        } catch {
            result.restoreProblem = "Nothing was copied — the current state of the G2 could not be read "
                + "(\(error.localizedDescription))."
            return result
        }

        var done = 0
        banks: for (index, (key, entries)) in selected.enumerated() {
            let name = G2BankDump.bankName(kind: key.kind, bank: key.bank)
            let bankFolder = folder.appendingPathComponent(name, isDirectory: true)
            let fileNames = G2BankDump.fileNames(for: entries)
            var listed: [(G2BankEntry, String)] = []
            do {
                try FileManager.default.createDirectory(at: bankFolder, withIntermediateDirectories: true)
            } catch {
                result.failures.append("\(name): \(error.localizedDescription)")
                continue
            }
            for (entry, fileName) in zip(entries, fileNames) {
                if Task.isCancelled {
                    result.cancelled = true
                }
                if !result.cancelled {
                    bankUpload = BankUploadProgress(
                        bankTitle: (key.kind == .patch ? "Patch" : "Performance") + " Bank \(key.bank + 1)",
                        bankNumber: index + 1, bankCount: selected.count,
                        done: done, total: total, current: entry.name
                    )
                    do {
                        let read = try await manager.retrieveFromBank(
                            slot: entry.kind == .performance ? 4 : 3,
                            bank: entry.bank, patch: entry.patch, expectedName: entry.name
                        )
                        let data = try PatchParser.saveAll(
                            originalData: entry.kind == .performance
                                ? PatchParser.emptyPerformanceFile : PatchParser.emptyPatchFile,
                            patches: read.patches, performance: read.performance?.settings
                        )
                        try data.write(to: bankFolder.appendingPathComponent(fileName))
                        listed.append((entry, fileName))
                        result.saved += 1
                    } catch is CancellationError {
                        // Stop w trakcie pozycji — to przerwanie, nie błąd tej pozycji.
                        result.cancelled = true
                    } catch {
                        result.failures.append("\(entry.displayLocation) \(entry.name) — \(error.localizedDescription)")
                        // Nord zniknął — dalsze próby skończyłyby się tym samym.
                        if case .notConnected? = error as? G2UsbError { result.cancelled = true }
                    }
                    done += 1
                }
            }
            // Lista także po przerwaniu: to, co zdążyło się zapisać, da się wgrać z powrotem.
            if !listed.isEmpty {
                let list = G2BankDump.listFile(entries: listed.map(\.0), fileNames: listed.map(\.1))
                do {
                    try list.write(to: bankFolder.appendingPathComponent("\(name).pchList"))
                } catch {
                    result.failures.append("\(name).pchList — \(error.localizedDescription)")
                }
            }
            if result.cancelled { break banks }
        }

        bankUpload?.current = "Restoring the G2…"
        result.restoreProblem = await restore(snapshot)
        return result
    }

    // MARK: - Bank Download (folder z dysku do banku Norda)

    /// „Synth ▸ Bank Download (To Modular)” Clavii — u nas Synth ▸ Upload Banks to G2…:
    /// pliki z planu (`G2BankDump.uploadPlan`) na swoje miejsca w JEDNYM banku. Jak u Clavii
    /// bank jest najpierw czyszczony („All patches in the bank will be erased.”), żeby po
    /// wgraniu zawierał dokładnie zawartość folderu → [[Docs/usb/bank-dump]].
    ///
    /// Każdy plik idzie przez slot D (performance — przez cały performance) i dopiero stamtąd
    /// do banku, więc stan Norda sprzed wgrania jest zapamiętany i na końcu oddany, także
    /// po Stop. Kod wyniku inny niż „zapisane” (pamięć pełna, Memory Protect) zatrzymuje resztę.
    public func downloadBank(_ plan: G2BankDump.UploadPlan, kind: G2BankEntry.Kind,
                             bank: Int) async -> BankUploadResult
    {
        var result = BankUploadResult()
        guard status == .connected, !isBusy, bankUpload == nil, !plan.items.isEmpty else { return result }
        let performance = kind == .performance
        let bankTitle = (performance ? "Performance" : "Patch") + " Bank \(bank + 1)"
        let total = plan.items.count
        var progress = BankUploadProgress(bankTitle: bankTitle, bankNumber: 1, bankCount: 1,
                                          done: 0, total: total, current: "Reading the current state…")
        bankUpload = progress
        ignoreDeviceReloadsUntil = .distantFuture
        defer {
            bankUpload = nil
            ignoreDeviceReloadsUntil = Date().addingTimeInterval(1.5)
        }

        let snapshot: DeviceSnapshot
        do {
            snapshot = try await snapshotForRestore(performances: performance)
        } catch {
            result.restoreProblem = "Nothing was uploaded — the current state of the G2 could not be read "
                + "(\(error.localizedDescription))."
            return result
        }

        if bankEntries.contains(where: { $0.kind == kind && $0.bank == bank }) {
            progress.current = "Erasing \(bankTitle)…"
            bankUpload = progress
            do {
                let erased = try await manager.deleteFromBank(kind: kind, bank: bank, from: 0,
                                                              to: G2BankGroup.locationsPerBank - 1,
                                                              allowHardware: true)
                if !G2UsbProtocol.storeSucceeded(erased) {
                    result.failures.append("\(bankTitle) — \(Self.storeFailureMessage(erased))")
                    result.cancelled = true
                }
            } catch {
                result.failures.append("Erasing \(bankTitle) — \(error.localizedDescription)")
                result.cancelled = true
            }
        }

        for item in plan.items where !result.cancelled {
            if Task.isCancelled {
                result.cancelled = true
                break
            }
            progress.current = item.name
            bankUpload = progress
            let place = "\(bank + 1):\(item.location + 1) \(item.name)"
            do {
                let stored = try await manager.storeFileToBank(
                    fileData: Data(contentsOf: item.file), name: item.name, performance: performance,
                    slot: 3, bank: bank, location: item.location, allowHardware: true
                )
                if G2UsbProtocol.storeSucceeded(stored) {
                    result.saved += 1
                } else {
                    result.failures.append("\(place) — \(Self.storeFailureMessage(stored))")
                    result.cancelled = true
                }
            } catch is CancellationError {
                result.cancelled = true
            } catch {
                result.failures.append("\(place) — \(error.localizedDescription)")
                if case .notConnected? = error as? G2UsbError { result.cancelled = true }
            }
            progress.done += 1
        }

        progress.current = "Restoring the G2…"
        bankUpload = progress
        result.restoreProblem = await restore(snapshot)
        // Osobne zadanie z tego samego powodu co przywrócenie: po Stop lista też ma przyjść.
        let fresh = Task { @MainActor in try await self.manager.readBankList() }
        if let entries = try? await fresh.value {
            bankEntries = entries
            bankLoads = [:]
        }
        return result
    }

    /// Stan Norda sprzed pracy na bankach: patche zmieniają tylko slot D, performance'y —
    /// wszystkie cztery sloty, nagłówek i tryb Performance/Patch.
    private typealias DeviceSnapshot = (patches: [G2Patch],
                                        header: (name: String, settings: G2PerformanceSettings, section: [UInt8])?,
                                        mode: Bool?)

    private func snapshotForRestore(performances: Bool) async throws -> DeviceSnapshot {
        var original: [G2Patch] = []
        var originalHeader: (name: String, settings: G2PerformanceSettings, section: [UInt8])?
        var originalMode: Bool?
        for slot in UInt8(0) ..< UInt8(G2UsbProtocol.maxSlots) where performances || slot == 3 {
            try await original.append(manager.reloadPatch(slot: slot))
        }
        if performances {
            originalHeader = try await manager.readPerformanceHeader()
            originalMode = try await manager.readPerformanceMode()
            guard originalHeader != nil else {
                throw G2UsbError.badResponse("the performance header could not be read")
            }
            // Bez tego przywrócenie wysłałoby pustą mapę i skasowało gałki globalne.
            try await manager.readGlobalKnobMap(into: &originalHeader!.settings)
        }
        return (original, originalHeader, originalMode)
    }

    /// Oddaje Nordowi stan z `snapshot`. Osobne zadanie nie dziedziczy Stop: przywrócenie
    /// ma się wykonać zawsze — do 2026-10-14 Stop w trakcie pozycji przerywał także je
    /// i Nord zostawał z kopią. Zwraca opis problemu albo `nil`.
    private func restore(_ snapshot: DeviceSnapshot) async -> String? {
        let restore = Task { @MainActor in
            try await self.restoreAfterUpload(original: snapshot.patches, header: snapshot.header,
                                              mode: snapshot.mode)
        }
        do {
            try await restore.value
            return nil
        } catch {
            return "The G2 could not be put back as it was (\(error.localizedDescription)). "
                + "Reload the patch you were working on."
        }
    }

    private func restoreAfterUpload(original: [G2Patch],
                                    header originalHeader: (name: String, settings: G2PerformanceSettings,
                                                            section: [UInt8])?,
                                    mode originalMode: Bool?) async throws
    {
        if let header = originalHeader, original.count == G2UsbProtocol.maxSlots {
            let data = try PatchParser.saveAll(originalData: PatchParser.emptyPerformanceFile,
                                               patches: original, performance: header.settings)
            try await manager.sendCompletePerformanceDump(
                name: header.name,
                headerSection: PatchParser.performanceSectionStream(fileData: data),
                slotStreams: (0 ..< G2UsbProtocol.maxSlots).map {
                    try PatchParser.slotSectionStream(fileData: data, slot: $0)
                },
                knobMapSection: PatchParser.performanceKnobMapStream(fileData: data),
                patches: original
            )
            if let originalMode, try await manager.readPerformanceMode() != originalMode {
                try await manager.setPerformanceMode(originalMode)
            }
        } else if let slotD = original.last {
            let data = try PatchParser.saveAll(originalData: PatchParser.emptyPatchFile, patches: [slotD])
            try await manager.sendPatch(slotD, toSlot: 3,
                                        sectionStream: PatchParser.slotSectionStream(fileData: data, slot: 0))
        }
        // Powiadomienia o slotach grających i klawiaturze z czasu kopii przestawiły
        // przyciski slotów — nagłówek na świeżo stawia je tam, gdzie są naprawdę.
        if let header = try await readDevicePerformanceHeader() {
            devicePerformance = header.settings
            devicePerformanceName = header.name
            devicePerformanceSection = header.section
            applyClock(from: header.settings)
        }
    }

    /// Nagłówek performance'u (`0x10`) razem z gałkami globalnymi (`0x5E`) — nagłówek
    /// ich nie niesie, a bez nich Save Performance zawartości Norda zapisywał pustą mapę.
    /// `try?` przy gałkach: ich brak nie może przekreślić samego nagłówka.
    private func readDevicePerformanceHeader() async throws
        -> (name: String, settings: G2PerformanceSettings, section: [UInt8])?
    {
        guard var header = try await manager.readPerformanceHeader() else { return nil }
        try? await manager.readGlobalKnobMap(into: &header.settings)
        return header
    }

    /// Nuta z klawiatury w edytorze (Virtual Keyboard, litery z Caps Lockiem, polecenie z zewnątrz).
    ///
    /// `0x56` jest jednogłosowe w samym firmware: Nord pamięta JEDEN numer nuty i jeden
    /// znacznik „wciśnięta”, a „puszczona” gasi to, co pod tym numerem leży. Druga nuta
    /// wysłana przy trzymanej pierwszej tylko nadpisuje numer — nie zabrzmi, a puszczenie
    /// zgasi złą nutę i pierwsza zawiśnie. Stąd dwie drogi:
    /// - wirtualny G2 z kanałem globalnym: zwykłe MIDI na ten kanał. Instrukcja (MIDI Global
    ///   Channel): nuta na nim działa „jak klawisz klawiatury”, czyli gra te same sloty co
    ///   `0x56`, ale akordy brzmią;
    /// - inaczej `0x56` z pierwszeństwem pierwszej nuty: dopóki ona trzyma, kolejne milczą.
    public func playNote(_ note: UInt8, on: Bool) {
        guard status == .connected else {
            usbHeldNote = nil
            return
        }
        if isVirtualDevice, let channel = synthSettings?.globalChannel,
           noteOutput.send([MidiNoteOutput.Note(key: note, velocity: 127, on: on)],
                           channel: channel, to: MidiNoteOutput.virtualG2)
        {
            return
        }
        if on {
            guard usbHeldNote == nil else { return }
            usbHeldNote = note
        } else {
            guard usbHeldNote == note else { return }
            usbHeldNote = nil
        }
        // W kolejce za poprzednimi nutami — osobne `Task` mogłyby zamienić kolejność.
        noteTask = Task { [previous = noteTask, manager] in
            await previous?.value
            try? await manager.playNote(note, on: on)
        }
    }

    /// Nuta, którą Nord trzyma z `0x56` (patrz `playNote`).
    private var usbHeldNote: UInt8?

    /// Paczka nut z wtyczki DAW dla slotu `slot` (0 = A).
    ///
    /// Tylko MIDI (decyzja 2026-11-29): Nord — port wybrany w oknie wtyczki (kabel do MIDI IN),
    /// wirtualny G2 — jego wejście „Virtual G2". Kanał slotu z Synth Settings, z dynamiką,
    /// także akordy. Bez portu, bez wejścia albo gdy slot nie słucha MIDI — nuty nie grają
    /// (dawniej szły `0x56` przez USB: jedna nuta, bez dynamiki i bez czasu).
    ///
    /// `beat`/`bpm` — miejsce nuty w utworze według wtyczki. Gdy DAW wysyła zegar na
    /// „G2 Editor Clock”, nuta wychodzi o godzinie, o której DAW gra ten beat (`MidiClockFollower`),
    /// zamiast od razu — DAW liczy ścieżki z wyprzedzeniem, więc nuta przychodzi za wcześnie.
    public func playNotes(_ notes: [(key: UInt8, velocity: UInt8, on: Bool)], slot: Int, port: String? = nil,
                          beat: Double? = nil, bpm: Double? = nil, offset: Double = 0)
    {
        guard status == .connected, !notes.isEmpty else { return }
        if let beat, let bpm, midiClock.everSeen, !midiClock.isRunning {
            // DAW policzył początek, zanim ruszył zegar — nuta czeka chwilę na pierwszy takt.
            holdForClock((notes, slot, port, beat, bpm, offset))
            return
        }
        showDawNotes(notes, slot: slot)
        guard let slots = synthSettings?.slots, slots.indices.contains(slot), slots[slot].active else { return }
        let midi = notes.map { MidiNoteOutput.Note(key: $0.key, velocity: $0.velocity, on: $0.on) }
        let destinations = [port ?? "", isVirtualDevice ? MidiNoteOutput.virtualG2 : ""].filter { !$0.isEmpty }
        for destination in destinations {
            let time = noteTime(beat: beat, bpm: bpm, offset: offset, destination: destination)
            if noteOutput.send(midi, channel: slots[slot].channel, to: destination, at: time) { return }
        }
    }

    /// Wirtualne wejście zegara powstaje przy pierwszej wtyczce — edytor bez wtyczki go nie tworzy.
    public func startMidiClock() {
        guard midiClock.start() else { return }
        midiClock.onRun = { [weak self] running in
            guard running else { return }
            Task { @MainActor in
                // Przy przeskoku głowicy Logic potrafi wysłać Stop/Continue dwa razy — nuty czekają na ten,
                // po którym zegar naprawdę biegnie.
                guard self?.midiClock.isRunning == true else { return }
                self?.releaseNotesWaitingForClock()
            }
        }
    }

    /// Godzina wysłania nuty (0 = od razu). Nigdy wcześniej niż nuta już zaplanowana na to samo wejście —
    /// puszczenie bez beatu (Stop, Panic) nie może wyprzedzić zaplanowanego wciśnięcia.
    private func noteTime(beat: Double?, bpm: Double?, offset: Double, destination: String) -> UInt64 {
        var time: UInt64 = 0
        if let beat, let bpm, let planned = midiClock.hostTime(beat: beat, bpm: bpm, offsetMilliseconds: offset) {
            time = planned
        }
        let now = HostClock.now
        if let last = lastNoteTime[destination], last > max(time, now) { time = last }
        guard time > now else { return 0 }
        lastNoteTime[destination] = time
        return time
    }

    private typealias WaitingNotes = (notes: [(key: UInt8, velocity: UInt8, on: Bool)], slot: Int, port: String?,
                                      beat: Double, bpm: Double, offset: Double)

    private func holdForClock(_ item: WaitingNotes) {
        notesWaitingForClock.append(item)
        guard notesWaitingForClock.count == 1 else { return }
        // Zegar nie ruszył w porę (DAW przestał go wysyłać) — nuty grają od razu, żeby nie przepadły.
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            self?.releaseNotesWaitingForClock()
        }
    }

    private func releaseNotesWaitingForClock() {
        let waiting = notesWaitingForClock
        notesWaitingForClock = []
        let running = midiClock.isRunning
        for item in waiting {
            playNotes(item.notes, slot: item.slot, port: item.port, beat: running ? item.beat : nil, bpm: item.bpm,
                      offset: item.offset)
        }
    }

    @ObservationIgnored private let midiClock = MidiClockFollower()
    @ObservationIgnored private var lastNoteTime: [String: UInt64] = [:]
    @ObservationIgnored private var notesWaitingForClock: [WaitingNotes] = []

    /// Kółko modulacji i inne kontrolery z klawiatury w oknie wtyczki: tylko MIDI (kabel albo Virtual G2) —
    /// USB nie ma na to komendy. Kanał slotu z Synth Settings.
    public func sendController(_ cc: Int, value: Int, slot: Int, port: String?) {
        guard let route = controllerRoute(slot: slot, port: port) else { return }
        _ = noteOutput.send(words: [MidiNoteOutput.controllerWord(cc: cc, value: value, channel: route.channel)],
                            to: route.destination)
    }

    public func sendPitchBend(_ amount: Double, slot: Int, port: String?) {
        guard let route = controllerRoute(slot: slot, port: port) else { return }
        _ = noteOutput.send(words: [MidiNoteOutput.pitchBendWord(amount, channel: route.channel)],
                            to: route.destination)
    }

    private func controllerRoute(slot: Int, port: String?) -> (channel: Int, destination: String)? {
        guard status == .connected, let slots = synthSettings?.slots, slots.indices.contains(slot),
              slots[slot].active else { return nil }
        if let port, !port.isEmpty { return (slots[slot].channel, port) }
        return isVirtualDevice ? (slots[slot].channel, MidiNoteOutput.virtualG2) : nil
    }

    private var noteTask: Task<Void, Never>?
    private let noteOutput = MidiNoteOutput()

    /// Które sloty dostają właśnie nuty z wtyczki DAW — zielona kreska nad przyciskiem slotu.
    /// Świeci, dopóki trzymana jest nuta, i co najmniej chwilę po każdym wciśnięciu, żeby
    /// krótkie nuty też mignęły. Nut spoza edytora (klawiatura Norda, kabel MIDI wprost do
    /// Norda) tu nie ma — Nord nie zgłasza edytorowi, co gra.
    public private(set) var dawNoteSlots = Array(repeating: false, count: G2UsbProtocol.maxSlots)
    private var dawHeldNotes = Array(repeating: Set<UInt8>(), count: G2UsbProtocol.maxSlots)
    private var dawFlashes = Array(repeating: 0, count: G2UsbProtocol.maxSlots)

    private func showDawNotes(_ notes: [(key: UInt8, velocity: UInt8, on: Bool)], slot: Int) {
        guard dawHeldNotes.indices.contains(slot) else { return }
        for note in notes {
            if note.on { dawHeldNotes[slot].insert(note.key) } else { dawHeldNotes[slot].remove(note.key) }
        }
        if notes.contains(where: \.on) {
            dawFlashes[slot] += 1
            Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(120))
                self?.dawFlashes[slot] -= 1
                self?.updateDawNoteSlot(slot)
            }
        }
        updateDawNoteSlot(slot)
    }

    /// Panic z wtyczki DAW: „puść" dla wszystkich 128 klawiszy slotu — tą samą drogą co nuty
    /// z DAW-a (MIDI na kanale slotu). Zawieszona nuta,
    /// której puszczenie zgubił DAW, gaśnie; puszczenie nietrzymanego klawisza nic nie robi.
    public func panic(slot: Int, port: String? = nil) {
        playNotes((0 ... 127).map { (key: UInt8($0), velocity: UInt8(0), on: false) }, slot: slot, port: port)
    }

    /// Co wtyczka powinna wiedzieć o kablu MIDI do Norda: czy wejście istnieje, czy sloty słuchają
    /// MIDI i czy kanał globalny nie dubluje kanału slotu (nuta zagrałaby dwa razy).
    public func midiNotesWarnings(port: String, slots: [Int]) -> [String] {
        guard !port.isEmpty else { return [] }
        guard MidiNoteOutput.hasDestination(named: port) else {
            return ["MIDI output “\(port)” not found — the G2 gets no notes."]
        }
        guard let settings = synthSettings else {
            return ["The G2's Synth Settings are not read yet — the G2 gets no notes until they are."]
        }
        var warnings: [String] = []
        for slot in slots where settings.slots.indices.contains(slot) {
            let letter = ["A", "B", "C", "D"][slot]
            if !settings.slots[slot].active {
                warnings.append("Slot \(letter) does not listen to MIDI (Synth Settings) — it gets no notes.")
            } else if let global = settings.globalChannel, settings.slots[slot].channel == global {
                warnings.append("Global channel \(global) is also Slot \(letter)'s channel — notes may sound twice.")
            }
        }
        return warnings
    }

    /// Wtyczka oddała sloty albo zniknęła — jej trzymane nuty nie mogą zostawić zielonej kreski.
    /// Nuty wciąż trzymane przez wtyczkę zostają puszczone (tą samą drogą, którą poszły), żeby
    /// po oddaniu slotu innej wtyczce nic nie wisiało na Nordzie.
    public func clearDawNotes(slots: [Int], port: String? = nil) {
        for slot in slots where dawHeldNotes.indices.contains(slot) {
            let held = dawHeldNotes[slot]
            if !held.isEmpty {
                playNotes(held.sorted().map { (key: $0, velocity: UInt8(0), on: false) }, slot: slot, port: port)
            }
            dawHeldNotes[slot] = []
            updateDawNoteSlot(slot)
        }
    }

    private func updateDawNoteSlot(_ slot: Int) {
        let lit = !dawHeldNotes[slot].isEmpty || dawFlashes[slot] > 0
        if dawNoteSlots[slot] != lit { dawNoteSlots[slot] = lit }
    }

    /// Fire-and-forget: gest gałki emituje dziesiątki wywołań/s, `SET_PARAM` i tak nie ma
    /// potwierdzenia (patrz `G2MidiManager.setParameterLive`) — nie ma na co czekać ani czego
    /// pokazywać przy pojedynczej zgubionej ramce. Slot nie musi być wybrany na Nordzie (`hold`, `anySlot`).
    ///
    /// `variation` to wariacja AKTYWNA patcha, nie zero — bez tego komenda dociera do
    /// urządzenia (i zostaje zapisana), ale nie słychać jej, bo Nord gra inną wariację.
    public func sendParameterLive(slot: Int, area: PatchArea, moduleID: Int, paramIndex: Int, value: Int, variation: Int) {
        if hold(slot: slot, key: [0, Int(area.rawValue), moduleID, paramIndex, variation], anySlot: true, {
            $0.sendParameterLive(slot: slot, area: area, moduleID: moduleID, paramIndex: paramIndex,
                                 value: value, variation: variation)
        }) { return }
        // Niepotwierdzony slot: wartość zostaje w edytorze i pojedzie z całym patchem.
        guard status == .connected, isSlotConfirmed(slot) else { return }
        let change = G2ParameterChange(area: area, moduleID: moduleID, paramIndex: paramIndex, value: value)
        if waitForStructure([change], slot: slot, variation: variation) { return }
        let targetSlot = UInt8(slot)
        Task {
            do {
                try await manager.setParameterLive(
                    slot: targetSlot, area: area, moduleID: moduleID,
                    paramIndex: paramIndex, value: value, variation: variation
                )
            } catch {
                // Wcześniej `try?` cicho gubił każdy błąd — przy braku reakcji urządzenia
                // nie było jak odróżnić „komenda nie dotarła" od „dotarła, ale G2 ją zignorował".
                status = .error(error.localizedDescription)
            }
        }
    }

    /// Keeps values back while modules and cables are on their way. A module that is not there yet would lose them and
    /// play with its defaults, and the G2 ignores a value that carries the session number from before a structure
    /// change (#254). `false` = send them now.
    private func waitForStructure(_ changes: [G2ParameterChange], slot: Int, variation: Int) -> Bool {
        guard structureSyncsInFlight > 0 else { return false }
        for change in changes {
            let key = [slot, Int(change.area.rawValue), change.moduleID, change.paramIndex, variation]
            waitingParameters.removeAll { $0.key == key }
            waitingParameters.append((key, slot, change, variation))
        }
        return true
    }

    /// End of one structure change; the last one lets the waiting values go. New values keep waiting until the older
    /// ones are out, so none overtakes another.
    private func finishStructureSync() async {
        while structureSyncsInFlight == 1, !waitingParameters.isEmpty {
            let next = waitingParameters.removeFirst()
            guard status == .connected else {
                // After an error it waits like any other change (`hold`).
                sendParameterLive(slot: next.slot, area: next.change.area, moduleID: next.change.moduleID,
                                  paramIndex: next.change.paramIndex, value: next.change.value, variation: next.variation)
                continue
            }
            guard isSlotConfirmed(next.slot) else { continue }
            do {
                try await manager.setParameterLive(slot: UInt8(next.slot), area: next.change.area, moduleID: next.change.moduleID,
                                                   paramIndex: next.change.paramIndex, value: next.change.value,
                                                   variation: next.variation)
            } catch {
                status = .error(error.localizedDescription)
            }
        }
        structureSyncsInFlight -= 1
    }

    /// Switches a ClkGen off and on again on the device, after the structure changes queued before it, so that its
    /// Active output rises once more. A slot being uploaded needs no pulse: a freshly loaded patch starts by itself.
    public func restartClock(slot: Int, area: PatchArea, moduleID: Int, variation: Int) {
        if slot != activeSlot, hold(slot: slot, {
            $0.restartClock(slot: slot, area: area, moduleID: moduleID, variation: variation)
        }) { return }
        queueAfterStructureSync { device in
            guard slot == device.activeSlot, device.isSlotConfirmed(slot) else { return }
            do {
                for value in [0, 1] {
                    try await device.manager.setParameterLive(slot: UInt8(slot), area: area, moduleID: moduleID,
                                                              paramIndex: ClockGenSettings.active, value: value,
                                                              variation: variation)
                    if value == 0 { try? await Task.sleep(nanoseconds: Self.clockRestartPause) }
                }
            } catch {
                device.status = .error(error.localizedDescription)
            }
        }
    }

    /// Long enough for the G2 to see the clock stopped, too short to hear as a gap.
    private static let clockRestartPause: UInt64 = 50_000_000

    /// Wszystkie parametry jednej gałki Patch Adjustera i jednego kroku fadera wariacji.
    public func sendParametersLive(slot: Int, changes: [G2ParameterChange], variation: Int) {
        if hold(slot: slot, anySlot: true, {
            $0.sendParametersLive(slot: slot, changes: changes, variation: variation)
        }) { return }
        guard status == .connected, isSlotConfirmed(slot), !changes.isEmpty else { return }
        if waitForStructure(changes, slot: slot, variation: variation) { return }
        let targetSlot = UInt8(slot)
        Task {
            do {
                try await manager.setParametersLive(slot: targetSlot, changes: changes, variation: variation)
            } catch {
                status = .error(error.localizedDescription)
            }
        }
    }

    /// Gałka strony parametrów przypięta w edytorze (`0x25`) albo zwolniona (`0x26`).
    /// `assignment == nil` = zwolnienie. Komendy są potwierdzane, więc idą po kolei.
    public func sendKnobAssignment(slot: Int, knob: Int, assignment: G2KnobAssignment?) {
        if hold(slot: slot, { $0.sendKnobAssignment(slot: slot, knob: knob, assignment: assignment) }) { return }
        guard status == .connected, slot == activeSlot else { return }
        Task {
            do {
                if let assignment {
                    try await manager.assignKnob(slot: UInt8(slot), location: assignment.location,
                                                 moduleID: assignment.moduleID,
                                                 paramIndex: assignment.paramIndex,
                                                 knob: knob, isLed: assignment.isLed)
                } else {
                    try await manager.deassignKnob(slot: UInt8(slot), knob: knob)
                }
            } catch {
                status = .error(error.localizedDescription)
            }
        }
    }

    /// Sends one MIDI controller-map change to the active device slot.
    public func sendMidiControllerAssignment(slot: Int, cc: Int,
                                             assignment: G2MidiControllerAssignment?)
    {
        if hold(slot: slot, { $0.sendMidiControllerAssignment(slot: slot, cc: cc, assignment: assignment) }) { return }
        guard status == .connected, slot == activeSlot else { return }
        Task {
            do {
                if let assignment {
                    try await manager.assignMidiController(
                        slot: UInt8(slot),
                        cc: cc,
                        location: assignment.location,
                        moduleID: assignment.moduleID,
                        paramIndex: assignment.paramIndex
                    )
                } else {
                    try await manager.deassignMidiController(slot: UInt8(slot), cc: cc)
                }
            } catch {
                status = .error(error.localizedDescription)
            }
        }
    }

    /// Opis patcha zmieniony w edytorze: `Voices`, Poly/Mono/Legato, kategoria (`0x21`).
    /// Nord nie przyjmuje tych pól osobno — leci cała sekcja opisu.
    /// ✅ **Zweryfikowane na żywym sprzęcie 2026-09-18** (`USBProbe --descriptiontest-slot D`:
    /// wysłane 3/3 pola odczytane z powrotem ze slotu). Mierzone przy slocie wybranym
    /// na urządzeniu — stąd ten sam warunek `slot == activeSlot` co u sąsiadów.
    ///
    /// Each change of the voices makes the G2 share them out again and go silent for a moment, so
    /// a held arrow sends only where it stopped, as the original editor does (Kuba, 2027-01-02).
    public func sendPatchDescription(slot: Int, description: G2PatchDescription) {
        if hold(slot: slot, key: [1], { $0.sendPatchDescription(slot: slot, description: description) }) { return }
        guard status == .connected, slot == activeSlot else { return }
        pendingDescription = (slot, description)
        descriptionTask?.cancel()
        descriptionTask = Task { [weak self] in
            try? await Task.sleep(for: Self.descriptionDelay)
            guard !Task.isCancelled, let self else { return }
            self.descriptionTask = nil
            await self.sendPendingDescription()
        }
    }

    /// Sends the last voice mode picked, if one still waits.
    private func sendPendingDescription() async {
        descriptionTask?.cancel()
        descriptionTask = nil
        guard let (slot, picked) = pendingDescription else { return }
        pendingDescription = nil
        if hold(slot: slot, key: [1], { $0.sendPatchDescription(slot: slot, description: picked) }) { return }
        guard status == .connected, slot == activeSlot else { return }
        var description = picked
        // The section carries the variation too, and that may have changed since.
        if let variation = patchForSlot?(slot)?.description.variation { description.variation = variation }
        do {
            try await manager.setPatchDescription(slot: UInt8(slot), description: description)
            // The section has room for variations 1–8 only, so with the sound of the fader or the Mutator playing the
            // G2 went to variation 1 and its knobs no longer moved those on the screen (Kuba, 2027-01-02).
            if description.variation >= G2Patch.initVariation {
                try await manager.selectVariation(slot: UInt8(slot), variation: description.variation)
            }
            scheduleVoiceRefresh()
        } catch {
            status = .error(error.localizedDescription)
        }
    }

    /// Ustawienie patcha (obszar 2) zmienione w edytorze — dziś tą drogą idą gałki
    /// i źródła morfów (moduł 1). Fire-and-forget jak przy gałce modułu.
    public func sendPatchSetting(slot: Int, moduleID: Int, paramIndex: Int, value: Int, variation: Int) {
        if hold(slot: slot, key: [2, moduleID, paramIndex, variation], anySlot: true, {
            $0.sendPatchSetting(slot: slot, moduleID: moduleID, paramIndex: paramIndex, value: value,
                                variation: variation)
        }) { return }
        guard status == .connected else { return }
        Task {
            do {
                try await manager.setPatchSettingLive(
                    slot: UInt8(slot), moduleID: moduleID,
                    paramIndex: paramIndex, value: value, variation: variation
                )
            } catch {
                status = .error(error.localizedDescription)
            }
        }
    }

    /// Zakres morfu zmieniony w edytorze (`0x43`). Fire-and-forget tą samą drogą co gałka:
    /// komenda nie ma potwierdzenia, a przy przeciąganiu leci gęsto. Zakres 0 = kasowanie
    /// przypisania. `location` to surowy numer obszaru (2 = ustawienia patcha), bo morfować
    /// można także Glide czy Bend.
    public func sendMorphRange(slot: Int, location: UInt8, moduleID: Int, paramIndex: Int,
                               morph: Int, range: Int, variation: Int)
    {
        if hold(slot: slot, key: [3, Int(location), moduleID, paramIndex, morph, variation], {
            $0.sendMorphRange(slot: slot, location: location, moduleID: moduleID, paramIndex: paramIndex,
                              morph: morph, range: range, variation: variation)
        }) { return }
        guard status == .connected, slot == activeSlot else { return }
        Task {
            do {
                try await manager.setMorphRangeLive(
                    slot: UInt8(slot), location: location, moduleID: moduleID,
                    paramIndex: paramIndex, morph: morph, range: range, variation: variation
                )
            } catch {
                status = .error(error.localizedDescription)
            }
        }
    }

    /// Wariacja przełączona W EDYTORZE (okno Variations) — Nord ma zagrać tę samą, tak
    /// jakby ktoś nacisnął przycisk wariacji na jego froncie. Ten sam warunek co przy
    /// gałce: tylko slot aktywny na urządzeniu, bo komenda dotyczy slotu edytowanego.
    public func sendVariation(slot: Int, variation: Int) {
        if hold(slot: slot, key: [4], { $0.sendVariation(slot: slot, variation: variation) }) { return }
        guard status == .connected, slot == activeSlot else { return }
        Task {
            do {
                try await manager.selectVariation(slot: UInt8(slot), variation: variation)
            } catch {
                status = .error(error.localizedDescription)
            }
        }
    }

    /// **Przesłuchanie z Mutatora** — bufor odsłuchu (zestaw 9) jedną paczką, a zaraz po
    /// niej przełączenie patcha na ten zestaw (`0x6A`). Kolejność jest ta sama co
    /// w oryginale (`GetFocusIndividMolecules`: zrzut, potem Param Setting Focus)
    /// i dlatego obie komendy idą **jednym zadaniem** — dwa osobne `Task` mogłyby
    /// dobiec do aktora w dowolnej kolejności i patch zagrałby to, co w buforze
    /// zostało po poprzednim dźwięku.
    ///
    /// Zgłoszenie w trakcie wysyłki nie czeka w kolejce, tylko **zastępuje** poprzednie:
    /// pod faderem Amount liczy się wyłącznie ostatnie położenie, a zrzut niesie cały
    /// bufor, więc pominięty krok pośredni niczego nie gubi.
    public func sendMutatorAudition(slot: Int, patch: G2Patch, variation: Int) {
        if slot != activeSlot, hold(slot: slot, key: [5], {
            $0.sendMutatorAudition(slot: slot, patch: patch, variation: variation)
        }) { return }
        guard status == .connected, slot == activeSlot else { return }
        pendingAudition = (slot, patch, variation)
        guard auditionTask == nil else { return }
        auditionTask = Task { [weak self] in
            while let request = self?.pendingAudition {
                self?.pendingAudition = nil
                guard let self, self.status == .connected else { break }
                do {
                    try await self.manager.sendMutatorDump(request.patch, toSlot: UInt8(request.slot),
                                                           variation: request.variation)
                    try await self.manager.selectVariation(slot: UInt8(request.slot),
                                                           variation: request.variation)
                } catch {
                    self.status = .error(error.localizedDescription)
                }
            }
            self?.auditionTask = nil
        }
    }

    /// Dźwięk z Mutatora zapisany do wariacji (albo to cofnięte) — dla każdej z `variations`
    /// ten sam zrzut co przy odsłuchu, z numerem jej zestawu. Wariacji na urządzeniu nie
    /// przełączamy: oryginał też tego nie robi (`GetCopyIndividMolecules`).
    ///
    /// Zgłoszenia idą po kolei, jak `syncStructure` — dwa szybkie upuszczenia na tę samą
    /// wariację w dowolnej kolejności mogłyby zostawić w Nordzie starszy dźwięk.
    public func sendVariationDump(slot: Int, patch: G2Patch, variations: [Int]) {
        if hold(slot: slot, { $0.sendVariationDump(slot: slot, patch: patch, variations: variations) }) { return }
        guard status == .connected, slot == activeSlot else { return }
        let previous = variationDumpTask
        variationDumpTask = Task { [weak self] in
            await previous?.value
            guard let self, self.status == .connected else { return }
            do {
                for variation in variations {
                    try await self.manager.sendMutatorDump(patch, toSlot: UInt8(slot), variation: variation)
                }
            } catch {
                self.status = .error(error.localizedDescription)
            }
        }
    }

    /// Przepisanie wariacji na wariację (przycisk Init i „Copy to" w oknie Variations).
    /// Urządzenie kopiuje u siebie, edytor u siebie — patrz `G2MidiManager.copyVariation`.
    public func sendVariationCopy(slot: Int, from: Int, to: Int) {
        if hold(slot: slot, { $0.sendVariationCopy(slot: slot, from: from, to: to) }) { return }
        guard status == .connected, slot == activeSlot else { return }
        Task {
            do {
                try await manager.copyVariation(slot: UInt8(slot), from: from, to: to)
            } catch {
                status = .error(error.localizedDescription)
            }
        }
    }

    /// Strona parametrów wybrana W EDYTORZE (przyciski A…E / 1…3 okna Parameter Pages).
    /// Panel Norda ma pokazać to samo, co osiem gałek okna — tak działa oryginał, który
    /// przy każdym kliknięciu wysyła Parameter Page Focus albo, w trybie Global Pages,
    /// Global Parameter Page Focus (Knob Floater Container (HandleChangeRequests)).
    ///
    /// Strona globalna dotyczy całego performance'u, więc nie zależy od slotu; strona
    /// slotu — jak gałka — tylko od slotu aktywnego na urządzeniu.
    public func sendParameterPage(slot: Int, page: Int, global: Bool) {
        if !global, slot != activeSlot, hold(slot: slot, key: [6], {
            $0.sendParameterPage(slot: slot, page: page, global: global)
        }) { return }
        guard status == .connected, global || slot == activeSlot else { return }
        Task {
            do {
                if global {
                    try await manager.selectGlobalParameterPage(page)
                } else {
                    try await manager.selectParameterPage(slot: UInt8(slot), page: page)
                }
            } catch {
                status = .error(error.localizedDescription)
            }
        }
    }

    /// The module (and its parameter) clicked in the editor goes in focus on the G2 too, so in Patch mode
    /// its knobs turn that module — the original does it on every selection (Patch (AddToSelection)).
    ///
    /// One click may report the same module twice, hence only the last one goes out. A module that has just been
    /// added is sent first; one without parameters, or already deleted, is left out.
    public func sendParameterFocus(slot: Int, area: PatchArea, moduleID: Int, paramIndex: Int) {
        if hold(slot: slot, key: [7], {
            $0.sendParameterFocus(slot: slot, area: area, moduleID: moduleID, paramIndex: paramIndex)
        }) { return }
        guard status == .connected, slot == activeSlot else { return }
        parameterFocusTask?.cancel()
        parameterFocusTask = Task { [weak self] in
            await self?.structureSyncTask?.value
            guard let self, !Task.isCancelled, self.status == .connected, slot == self.activeSlot else { return }
            if let patch = self.patchForSlot?(slot) {
                guard let module = patch.modules(in: area).first(where: { $0.id == moduleID }),
                      !module.parameters.isEmpty else { return }
            }
            do {
                try await self.manager.focusParameter(slot: UInt8(slot), area: area,
                                                      moduleID: moduleID, paramIndex: paramIndex)
            } catch {
                self.status = .error(error.localizedDescription)
            }
        }
    }

    /// Przełącznik Global Pages w oknie Parameter Pages — pole 2 nagłówka performance'u.
    public func sendGlobalPages(_ enabled: Bool) {
        guard status == .connected else { return }
        Task {
            do {
                try await manager.setGlobalPages(enabled)
            } catch {
                status = .error(error.localizedDescription)
            }
        }
    }

    /// Zmiana STRUKTURY patcha w edytorze — dodany albo skasowany moduł/kabel, także
    /// przez undo/redo, wklejenie i podmianę modułu. Do 2026-09-05 taka zmiana nie
    /// docierała do urządzenia w ogóle: skasowanie wszystkich modułów zostawiało Norda
    /// grającego dalej, bo na żywo szły wyłącznie parametry (`sendParameterLive`).
    ///
    /// Wysyłką jest różnica, nie cały slot (patrz `G2MidiManager.syncPatch`) — dzięki temu
    /// reszta patcha gra nieprzerwanie, tak jak w oryginale. Ten sam warunek co przy
    /// gałce: tylko slot aktywny na urządzeniu, bo komendy strukturalne działają właśnie
    /// na nim. Zmiana w trakcie wysyłki całego slotu czeka na jej koniec (`hold`): wysyłka
    /// niesie kopię sprzed zmiany, a bez czekania moduł dochodził dopiero z następną (#233).
    ///
    /// Zmiany idą w kolejności zgłoszeń, jedna po drugiej: dwa zadania naraz liczyłyby
    /// różnicę wobec tego samego stanu urządzenia i drugie wysłałoby ją po raz drugi.
    ///
    /// Slot, którego ostatniej wysyłki Nord nie potwierdził, dostaje zamiast różnicy
    /// **cały patch od nowa** — różnica wobec nieznanej zawartości nie ma sensu, a poprawka
    /// patcha ma sama przywrócić dźwięk (#143).
    public func syncStructure(slot: Int, patch: G2Patch) {
        if hold(slot: slot, { $0.syncStructure(slot: slot, patch: patch) }) { return }
        guard status == .connected, slot == activeSlot else { return }
        if let file = unconfirmedSlots[slot] {
            let previous = structureSyncTask
            structureSyncTask = Task { [weak self] in
                await previous?.value
                await self?.upload(patches: [patch], activeSlot: slot, slotFiles: [file], firstSlot: slot)
            }
            return
        }
        // Po każdej komendzie strukturalnej Nord ogłasza nowy numer sesji slotu (0x38).
        // To echo NASZEJ zmiany — bez karencji edytor odczytałby z powrotem patch, który
        // sam przed chwilą zmienił, i skasował przy tym historię undo.
        ignoreDeviceReloadsUntil = Date().addingTimeInterval(1.0)
        let previous = structureSyncTask
        structureSyncsInFlight += 1
        structureSyncTask = Task { [weak self] in
            await previous?.value
            guard let self else { return }
            await self.sendStructure(patch, slot: slot)
            await self.finishStructureSync()
        }
    }

    private func sendStructure(_ patch: G2Patch, slot: Int) async {
        guard status == .connected else { return }
        do {
            // Ta sama przycięta postać, którą dostał Nord przy wysyłce — inaczej różnica
            // widziałaby nadmiarowy parametr jako zmianę (#157).
            try await manager.syncPatch(patch.trimmedToModuleDefinitions(), toSlot: UInt8(slot))
            ignoreDeviceReloadsUntil = Date().addingTimeInterval(1.0)
        } catch {
            status = .error(error.localizedDescription)
        }
    }

    /// Cały patch do jednego slotu jedną komendą — dla mostów z zewnątrz (wtyczka DAW), które podmieniają
    /// patch w całości. Kolejka ta sama co przy `syncStructure`, więc cztery sloty wysłane jeden za drugim
    /// idą po kolei i żaden nie ginie (`upload` pamięta tylko jeden oczekujący).
    public func sendWholeSlot(slot: Int, patch: G2Patch, fileData: Data?, lights: SlotLights = .load) {
        guard status == .connected else { return }
        ignoreDeviceReloadsUntil = Date().addingTimeInterval(1.0)
        queueAfterStructureSync { device in
            await device.upload(patches: [patch], activeSlot: slot, slotFiles: [fileData], firstSlot: slot,
                                lights: lights)
        }
    }

    /// Wysyłka slotu zostawia Norda na zapisanym slocie (także nieudana — zaczyna od `SelectSlot`), a zmiany
    /// na żywo idą tylko do `activeSlot`. Tu fokus wraca na `slot`, ten wybrany w edytorze. Grających slotów
    /// nie rusza: ten slot mógł zostać wyciszony, a `selectTargetSlot` zapaliłby go z powrotem (#204, #206).
    func returnFocus(to slot: Int) async {
        guard status == .connected else { return }
        if activeSlot != slot { clearVisuals() }
        activeSlot = slot
        do {
            try await manager.selectSlot(UInt8(slot))
            releaseHeldEdits()
        } catch {
            status = .error(error.localizedDescription)
        }
    }

    /// Dokłada pracę z urządzeniem na koniec kolejki `syncStructure`: rusza po wszystkim, co
    /// zgłoszono wcześniej, i tylko gdy urządzenie jest wtedy nadal podłączone.
    func queueAfterStructureSync(_ work: @escaping @MainActor (DeviceConnection) async -> Void) {
        guard status == .connected else { return }
        let previous = structureSyncTask
        structureSyncTask = Task { [weak self] in
            await previous?.value
            guard let self, self.status == .connected else { return }
            await work(self)
        }
    }

    /// Nazwa i ustawienia performance'u z wtyczki DAW (`put_performance`): wysyłane w tej samej kolejce
    /// co `sendWholeSlot`, więc idą dopiero po patchach slotów, które wtyczka wysłała tuż przed nimi.
    public func queuePerformanceSettings(name: String, performance: G2PerformanceSettings, fileData: Data?) {
        guard status == .connected else { return }
        let previous = structureSyncTask
        structureSyncTask = Task { [weak self] in
            await previous?.value
            guard let self, self.status == .connected else { return }
            await self.sendPerformanceName(name)
            await self.sendPerformanceHeader(performance, fileData: fileData, resendsOverOtherLights: true)
        }
    }

    /// Ustawienia patcha, gałki, CC i morfy wstawionego bloku (Building Blocks). Kolejka ta sama co przy
    /// `syncStructure`: przypisanie do modułu, którego Nord jeszcze nie dostał, nie ma sensu,
    /// więc czeka na wysyłkę modułów. Komendy te same co przy ręcznym przypisaniu.
    public func sendBlockAssignments(slot: Int, insertion: G2BlockInsertion) {
        if hold(slot: slot, { $0.sendBlockAssignments(slot: slot, insertion: insertion) }) { return }
        guard status == .connected, slot == activeSlot else { return }
        let previous = structureSyncTask
        structureSyncTask = Task { [weak self] in
            await previous?.value
            guard let self, self.status == .connected else { return }
            do {
                for setting in insertion.settings {
                    try await self.manager.setPatchSettingLive(
                        slot: UInt8(slot), moduleID: setting.module, paramIndex: setting.param,
                        value: setting.value, variation: setting.variation
                    )
                }
                for (knob, assignment) in insertion.knobs.sorted(by: { $0.key < $1.key }) {
                    try await self.manager.assignKnob(slot: UInt8(slot), location: assignment.location,
                                                      moduleID: assignment.moduleID,
                                                      paramIndex: assignment.paramIndex,
                                                      knob: knob, isLed: assignment.isLed)
                }
                for (cc, assignment) in insertion.midiControllers.sorted(by: { $0.key < $1.key }) {
                    try await self.manager.assignMidiController(slot: UInt8(slot), cc: cc,
                                                                location: assignment.location,
                                                                moduleID: assignment.moduleID,
                                                                paramIndex: assignment.paramIndex)
                }
                try await self.manager.setMorphRanges(slot: UInt8(slot), morphs: insertion.morphs)
                if let page = insertion.refreshPage {
                    try await self.manager.selectParameterPage(slot: UInt8(slot), page: page)
                }
            } catch {
                self.status = .error(error.localizedDescription)
            }
        }
    }

    /// Gałki, CC, morfy i ustawienia patcha po ⌘Z / ⇧⌘Z zmiany struktury i po skasowaniu
    /// modułów (`G2AssignmentChanges`). Ta sama kolejka co `syncStructure`: przypisanie do
    /// modułu, który dopiero wraca, czeka na jego wysyłkę. Komendy te same co przy ręcznej zmianie.
    public func sendAssignmentChanges(slot: Int, changes: G2AssignmentChanges) {
        if hold(slot: slot, { $0.sendAssignmentChanges(slot: slot, changes: changes) }) { return }
        guard status == .connected, slot == activeSlot else { return }
        let previous = structureSyncTask
        structureSyncTask = Task { [weak self] in
            await previous?.value
            guard let self, self.status == .connected else { return }
            do {
                for setting in changes.settings {
                    try await self.manager.setPatchSettingLive(
                        slot: UInt8(slot), moduleID: setting.module, paramIndex: setting.param,
                        value: setting.value, variation: setting.variation
                    )
                }
                for (knob, assignment) in changes.knobs.sorted(by: { $0.key < $1.key }) {
                    if let assignment {
                        try await self.manager.assignKnob(slot: UInt8(slot), location: assignment.location,
                                                          moduleID: assignment.moduleID,
                                                          paramIndex: assignment.paramIndex,
                                                          knob: knob, isLed: assignment.isLed)
                    } else {
                        try await self.manager.deassignKnob(slot: UInt8(slot), knob: knob)
                    }
                }
                for (cc, assignment) in changes.midiControllers.sorted(by: { $0.key < $1.key }) {
                    if let assignment {
                        try await self.manager.assignMidiController(slot: UInt8(slot), cc: cc,
                                                                    location: assignment.location,
                                                                    moduleID: assignment.moduleID,
                                                                    paramIndex: assignment.paramIndex)
                    } else {
                        try await self.manager.deassignMidiController(slot: UInt8(slot), cc: cc)
                    }
                }
                try await self.manager.setMorphRanges(slot: UInt8(slot), morphs: changes.morphs)
                // Nord odświeża ekran strony gałek dopiero po jej ponownym wybraniu.
                if let page = changes.refreshPage {
                    try await self.manager.selectParameterPage(slot: UInt8(slot), page: page)
                }
            } catch {
                self.status = .error(error.localizedDescription)
            }
        }
    }

    /// Diagnostyka: surowe bajty TX/RX. `notifications` włącza też strumień VU/LED —
    /// domyślnie wyłączony, bo to ~80 linii na sekundę.
    ///
    /// Zbieranie do pamięci chodzi ZAWSZE — przełącznik decyduje tylko o zapisie do pliku
    /// i echu na konsolę. Zawieszkę zgłasza się po fakcie, a log włączony po fakcie łapał
    /// dopiero to, co działo się PO awarii (2026-09-19). Teraz `start()` przepisuje do
    /// pliku także historię sprzed włączenia → [[Docs/usb/emulator]].
    public func setLogging(_ enabled: Bool, includeNotifications: Bool = false) async {
        let sink: @Sendable (String) -> Void = { [usbLogTag] line in
            USBLogFile.shared.append(usbLogTag + line)
        }
        await manager.setLog(sink)
        await manager.setLogNotifications(includeNotifications)
        if enabled {
            USBLogFile.shared.start()
            print("[G2] log USB zapisuje się do \(USBLogFile.url.path)")
        } else {
            USBLogFile.shared.stop()
        }
    }

    /// Ścieżka pliku z logiem — do pokazania w interfejsie, żeby dało się go komuś wysłać.
    public var usbLogPath: String {
        USBLogFile.url.path
    }

    /// Wgrywa do Norda to, co właśnie stanęło na ekranie: otwarty plik, nowy patch albo
    /// nową performance. Slot urządzenia jest buforem roboczym edytora, więc każda z tych
    /// akcji ma tam wylądować od razu — u BVerhue tak samo kończą się `Init patch`
    /// (`SendSetPatchMessage`) i `Init performance` (`USBStartInitPerf`).
    ///
    /// `onlyFocusedSlot` obsługuje New Patch: czyścimy jeden slot, więc tylko on jedzie do
    /// urządzenia — trzy pozostałe grają dalej i nie ma po co ich przepisywać.
    ///
    /// Po udanej wysyłce ekran i Nord pokazują to samo, więc patch załadowany na jego
    /// froncie znów ma prawo wejść na ekran (`markSentToDevice`).
    ///
    /// `followDocument` — otwarcie pliku albo New Patch/Performance: najpierw tryb Norda
    /// dobrany do dokumentu (`PatchOpenMode`). Open To, Init i ⌘Z trybu nie ruszają.
    /// „Load the G2's patch" przy podłączeniu (`ConnectContentMode`): edytor bierze sloty
    /// odczytane właśnie w tym połączeniu, tak jak przy starcie z pustym dokumentem.
    public func loadDeviceContentIntoEditor() async {
        guard status == .connected else { return }
        await onPatchesDownloaded?(manager.patches)
    }

    /// „Send the editor's patch" przy podłączeniu (`ConnectContentMode`): najpierw tryb Norda
    /// według rodzaju dokumentu (`PatchOpenMode.targetModeAtConnect`), potem cały dokument.
    public func sendAtConnect(_ state: PatchState) async {
        if let mode = PatchOpenMode.targetModeAtConnect(performanceFile: state.performanceFileURL != nil,
                                                        performanceSettings: state.hasPerformanceSettings)
        {
            await followDocumentMode(mode)
        }
        await send(state)
    }

    /// ⌘Z of a slot load: the slot goes back to the G2 whole. `giveBack` — the load had
    /// switched it on, so the playing slots, keyboard and focus from before come back too.
    public func resend(slot: Int, of state: PatchState, giveBack: PatchState.SlotPlayState?) async {
        guard status == .connected, state.slots.indices.contains(slot) else { return }
        bankLoads[slot] = nil
        bankLoads[4] = nil
        loadingSlots.insert(slot)
        awaitingDelivery = state
        await upload(patches: [state.slots[slot]], activeSlot: slot, slotFiles: [state.slotFileData[slot]],
                     firstSlot: slot, lights: giveBack.map(SlotLights.restore) ?? .load)
        if status != .connected { awaitingDelivery = nil }
        returnToBufferedSound(slot: slot, of: state)
    }

    /// A whole patch starts the G2 on one of variations 1–8. When the editor shows the sound of the fader or the
    /// Mutator (or Init), the G2 gets it back, or the two play different variations.
    private func returnToBufferedSound(slot: Int, of state: PatchState) {
        guard state.slots.indices.contains(slot) else { return }
        let patch = state.slots[slot]
        switch patch.activeVariation {
        case G2Patch.mutatorVariation: sendMutatorAudition(slot: slot, patch: patch, variation: patch.activeVariation)
        case G2Patch.initVariation: sendVariation(slot: slot, variation: patch.activeVariation)
        default: break
        }
    }

    /// `performanceMode` — the mode to end up in when it is known (⌘Z gives back the one from
    /// before); otherwise the document decides.
    public func send(_ state: PatchState, onlyFocusedSlot: Bool = false, followDocument: Bool = false,
                     performanceMode: Bool? = nil) async
    {
        guard status == .connected, !state.slots.isEmpty else { return }
        deliveries += 1
        await deliver(state, onlyFocusedSlot: onlyFocusedSlot, followDocument: followDocument,
                      performanceMode: performanceMode)
        await finishDelivery()
        returnToBufferedSound(slot: state.selectedSlot, of: state)
    }

    private func deliver(_ state: PatchState, onlyFocusedSlot: Bool, followDocument: Bool,
                         performanceMode: Bool?) async
    {
        let slot = min(max(state.selectedSlot, 0), state.slots.count - 1)
        // A performance says which slots play. Taken over before anything waits: the app
        // follows the new focus meanwhile (`selectTargetSlot`), and a slot that was silent in
        // the PREVIOUS document would be added to the playing ones — and written into this one.
        if !onlyFocusedSlot, state.hasPerformanceSettings {
            applyPlayingSlots(state.performance.slots.map(\.enabled))
            applyKeyboardSlots(state.performance.slots.map(\.keyboard))
        }
        if onlyFocusedSlot { loadingSlots.insert(slot) }
        if followDocument,
           let mode = performanceMode
           ?? PatchOpenMode.targetMode(performanceDocument: !onlyFocusedSlot && state.hasPerformanceSettings)
        {
            await followDocumentMode(mode)
        }
        if onlyFocusedSlot {
            bankLoads[slot] = nil
            bankLoads[4] = nil
        } else {
            bankLoads = [:]
        }
        awaitingDelivery = state
        if onlyFocusedSlot {
            await upload(patches: [state.slots[slot]], activeSlot: slot,
                         slotFiles: [state.slotFileData[slot]], firstSlot: slot)
        } else {
            // Nazwa performance'u idzie PRZED slotami: u Clavii jest pierwszą molekułą
            // pełnego zrzutu (Complete Performance Dump (WriteStream) — nazwa, nagłówek,
            // cztery patche), u BVerhue pierwszym krokiem `USBInitPerfSeq`. Wysyłamy ją
            // tylko wtedy, gdy edytor ma ustawienia performance'u (New Performance, otwarty
            // `.prf2`) — sloty z pojedynczych `.pch2` nie mają nazwy performance'u, a nadanie
            // jej w Nordzie byłoby podpisaniem cudzej zawartości → [[Docs/usb/slots]].
            // Cały performance JEDNĄ komendą, jak oryginał — gdy dokument da się tak wysłać.
            if await sendCompletePerformance(state) {
                // Odmowa wysyłki dużego performance'u to nie wysyłka — dokument nie jest w Nordzie.
                if declinedLargePerformance {
                    awaitingDelivery = nil
                } else {
                    settleDelivery()
                }
                return
            }
            var headerSent = false
            if state.hasPerformanceSettings {
                await sendPerformanceName(state.performanceName)
                // Druga molekuła zrzutu: cała sekcja 0x11. Po niej Nord ma komplet —
                // Hold i zakresy klawiszy, ale też sloty grające, klawiaturę i zegar,
                // więc `upload` nie powtarza ich osobnymi komendami.
                headerSent = await sendPerformanceHeader(state.performance,
                                                         fileData: state.performanceFileData)
            }
            // Bajty pliku włączają szybką drogę: jeden komunikat na slot zamiast setek
            // komend strukturalnych — patrz `performUpload`.
            await upload(patches: state.slots, activeSlot: slot,
                         performance: state.hasPerformanceSettings ? state.performance : nil,
                         fileData: state.performanceFileData, slotFiles: state.slotFileData,
                         fileName: state.fileName, headerSent: headerSent)
        }
        if status != .connected { awaitingDelivery = nil }
    }
}
