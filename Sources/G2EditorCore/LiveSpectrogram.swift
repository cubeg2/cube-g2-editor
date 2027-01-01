// LiveSpectrogram.swift
// Widmo tego, co emulowany G2 GRA W TEJ CHWILI.
//
// Dźwięk wychodzi z emulatora przez CoreAudio prosto na kartę — edytor nie ma go skąd
// wziąć, chyba że przez drugie urządzenie i trasę w systemie. Zamiast tego emulator
// wystawia ten sam pierścień jeszcze raz, w pliku odwzorowanym w pamięci
// (`firmware/work/g2live.cpp`, funkcje `tapOpen`/`tapPush`). My go tylko CZYTAMY:
// bierzemy najświeższe ramki, liczymy widmo i odkładamy jedną kolumnę obrazu.
//
// Dlaczego nie strumień przez gniazdo USB emulatora: tamtędy idzie protokół G2, a
// prawdziwy Nord dźwięku nie odsyła. Podsłuch jest więc świadomie JEDNOSTRONNY i
// istnieje tylko dla emulatora. Dla Norda jest drugie źródło — dwa wejścia interfejsu
// audio (`LiveAudioInput.swift`); które gra, wybiera `LiveAudioSource`.

import Accelerate
import Foundation
import Observation

/// Pierścień audio emulatora, odwzorowany w pamięci. Otwarty = emulator gra.
public final class LiveAudioTap {
    /// Plik uzgodniony z emulatorem. Powstaje przy starcie dźwięku i znika (traci
    /// znacznik) przy jego zatrzymaniu.
    public static let fileURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/G2Editor/live-audio.tap")

    /// „ATG2" — dopóki go nie ma, reszty pliku nie wolno czytać.
    private static let magic: UInt32 = 0x3247_5441
    /// Najstarsza czytana wersja: 2 — od 2026-09-23, razem z licznikami niedoborów. Wersji 1
    /// nie czytamy: nagłówek miał wtedy 24 bajty i pierścień zaczynał się gdzie indziej.
    /// Wersja 3 (2026-09-24) dokłada tylko pola wtyczki DAW w zapasie nagłówka.
    private static let minimumVersion: UInt32 = 2
    /// Stałe 64 bajty z zapasem — kolejne pole nie przesunie dźwięku.
    private static let headerBytes = 64

    private let base: UnsafeRawPointer
    private let mappedBytes: Int
    private let ring: UnsafePointer<Int16>
    private let capacity: Int
    public let sampleRate: Double

    /// `url` jest wymienne wyłącznie dla testów — emulator i edytor umawiają się
    /// na jedną ścieżkę i nikt jej nie wybiera.
    public init?(url: URL = LiveAudioTap.fileURL) {
        let descriptor = Darwin.open(url.path, O_RDONLY)
        guard descriptor >= 0 else { return nil }
        defer { Darwin.close(descriptor) }
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_size > Self.headerBytes else { return nil }
        let bytes = Int(info.st_size)
        guard let map = mmap(nil, bytes, PROT_READ, MAP_SHARED, descriptor, 0),
              map != MAP_FAILED else { return nil }
        let pointer = UnsafeRawPointer(map)
        let frames = Int(pointer.load(fromByteOffset: 12, as: UInt32.self))
        let rate = Double(pointer.load(fromByteOffset: 8, as: UInt32.self))
        // Pojemność musi być potęgą dwójki — na tym stoi zawijanie pierścienia.
        guard pointer.load(fromByteOffset: 4, as: UInt32.self) >= Self.minimumVersion,
              frames > 0, frames & (frames - 1) == 0, rate > 0,
              Self.headerBytes + frames * 4 <= bytes
        else {
            munmap(map, bytes)
            return nil
        }
        base = pointer
        mappedBytes = bytes
        capacity = frames
        sampleRate = rate
        ring = (pointer + Self.headerBytes).assumingMemoryBound(to: Int16.self)
    }

    deinit {
        munmap(UnsafeMutableRawPointer(mutating: base), mappedBytes)
    }

    /// Czy emulator wciąż gra. Znacznik zeruje się przy zatrzymaniu dźwięku.
    public var isPlaying: Bool {
        base.load(fromByteOffset: 0, as: UInt32.self) == Self.magic
    }

    /// Stan stanowiska audio — to, czego po samym dźwięku nie widać.
    ///
    /// ⚠️ Oba pierwsze pola liczą **RAMKI, nie zdarzenia** — emulator dolicza tyle ramek,
    /// ile ich zabrakło albo ile wyrzucił, więc jedyny sensowny odczyt to czas.
    ///
    /// `silentFrames` to ramki ciszy wpisane karcie, bo dźwięku nie było na czas —
    /// **to jest trzeszczenie**, którego w widmie nie widać, bo cisza idzie na kartę
    /// obok podsłuchu. `skippedFrames` to przypadek odwrotny: pierścień urósł ponad
    /// limit i nadmiar przepadł, czyli w dźwięku jest sklejka.
    ///
    /// Te dwa chodzą PARAMI (zmierzone 2026-09-23: 116 224 wobec 115 360 przez cały
    /// przebieg). Zegar `g_played` w emulatorze idzie o pełny bufor także przy
    /// niedoborze, więc każda brakująca ramka na stałe podnosi zaległość, a limit
    /// zaraz potem wyrzuca dokładnie tyle samo. Jedno potknięcie = dwa szwy: dziura
    /// i sklejka.
    ///
    /// `backlog` mówi, ile dźwięku czeka w pierścieniu: im bliżej zera, tym bliżej
    /// niedoboru.
    public struct Health {
        public var silentFrames: UInt64
        public var skippedFrames: UInt64
        public var backlogFrames: UInt32
        public var backlogMaxFrames: UInt32
    }

    public var health: Health {
        Health(silentFrames: base.load(fromByteOffset: 24, as: UInt64.self),
               skippedFrames: base.load(fromByteOffset: 32, as: UInt64.self),
               backlogFrames: base.load(fromByteOffset: 40, as: UInt32.self),
               backlogMaxFrames: base.load(fromByteOffset: 44, as: UInt32.self))
    }

    /// Najświeższe `wanted` ramek zmiksowanych do mona, w skali −1…1.
    ///
    /// Piszący nas nie czeka, więc przy bardzo dużym zaległym buforze ostatnia ramka
    /// może się rozjechać w pół próbki. Pierścień ma ~0,7 s, a my bierzemy z niego
    /// ostatnie 43 ms, więc to jedna próbka na tysiące — w widmie niewidoczna.
    public func latest(frames wanted: Int) -> [Float]? {
        guard isPlaying, wanted > 0, wanted <= capacity else { return nil }
        let written = base.load(fromByteOffset: 16, as: UInt64.self)
        guard written >= UInt64(wanted) else { return nil }
        let start = Int(written) - wanted
        var out = [Float](repeating: 0, count: wanted)
        let mask = capacity - 1
        for index in 0 ..< wanted {
            let slot = (start + index) & mask
            let left = Float(ring[2 * slot])
            let right = Float(ring[2 * slot + 1])
            out[index] = (left + right) / 65536
        }
        return out
    }

    /// Najświeższe `wanted` ramek osobno dla lewego i prawego kanału, w skali −1…1 —
    /// dla wykresu X-Y, który żyje z RÓŻNICY między kanałami.
    public func latestStereo(frames wanted: Int) -> (left: [Float], right: [Float])? {
        guard isPlaying, wanted > 0, wanted <= capacity else { return nil }
        let written = base.load(fromByteOffset: 16, as: UInt64.self)
        guard written >= UInt64(wanted) else { return nil }
        let start = Int(written) - wanted
        var left = [Float](repeating: 0, count: wanted)
        var right = [Float](repeating: 0, count: wanted)
        let mask = capacity - 1
        for index in 0 ..< wanted {
            let slot = (start + index) & mask
            left[index] = Float(ring[2 * slot]) / 32768
            right[index] = Float(ring[2 * slot + 1]) / 32768
        }
        return (left, right)
    }
}

/// Spektrogram na żywo w układzie poziomym, jak analizator w MOTU CueMix: **częstotliwość
/// biegnie w prawo**, a **czas płynie w górę** — najnowszy plasterek jest na dole, starsze
/// wysuwają się ku górze. Jedno tyknięcie zegara = jeden plasterek widma = jeden wiersz.
///
/// Widoki czytają `slices` — bajty 0…255, indeks 0 to 10 Hz, ostatni 22 kHz. Który
/// wycinek z tego pokazać, wybiera okno (zakres Min/Max) — analiza jest zawsze pełna,
/// więc zmiana zakresu przestawia także historię, która już jest na ekranie.
@MainActor
@Observable
public final class LiveSpectrogram {
    public static let shared = LiveSpectrogram()

    /// Punkty widma w poziomie — tyle, żeby także wycinek pasma (np. 100 Hz – 5 kHz) był gładki.
    public nonisolated static let bins = 1024
    /// Slices per second.
    nonisolated static let slicesPerSecond = 30
    /// Wysokość historii: 12 s przeszłości.
    public nonisolated static let historyRows = 360
    /// Length of the analysed piece of sound, in seconds. As long as in MOTU CueMix (16384 samples at 44.1 kHz):
    /// a point every 3 Hz, so bass notes are thin lines. 4096 samples, until 2026-12-31, blurred everything below 200 Hz.
    private nonisolated static let windowSeconds = 0.34
    /// Pasmo analizy. Okno domyślnie pokazuje z niego 10 Hz – 16 kHz: wyżej emulator ma
    /// obrazy próbkowania rdzeni DSP, a nie barwę, którą ktoś usłyszy (ten sam sufit,
    /// na którym stanęły miary w narzędziach pomiarowych). Do 22 kHz, jak w MOTU — dla Norda przez interfejs.
    public nonisolated static let topHz = 22000.0
    public nonisolated static let bottomHz = 10.0
    /// Dół skali głośności. Niżej niż krzywa w oknie (−84 dB), bo obraz liczy czerń od najgłośniejszego
    /// dźwięku (`references`), a Nord przez interfejs potrafi grać o 50 dB poniżej pełnej skali.
    public nonisolated static let floorDB = 120.0

    /// Plasterki od najstarszego do najświeższego. Pusta tablica = nic jeszcze nie zagrało.
    public private(set) var slices: [[UInt8]] = []

    /// How many slices were ever taken: the image adds only the rows that came since it was last drawn.
    @ObservationIgnored public private(set) var slicesTaken = 0

    /// Szczyty z ostatnich sekund, opadające — druga, cieńsza krzywa. Na niej widać
    /// rezonans filtra i formanty, których chwilowe widmo nie zdąży pokazać.
    public private(set) var peakDecibels: [Double] = []

    /// The brightest colour of every slice, in decibels: it follows how loud the sound is, so quiet playing is as readable
    /// as loud. A slice keeps its own, as in MOTU CueMix; one value for the whole image made it blink with every beat.
    @ObservationIgnored public private(set) var references: [Double] = []
    /// Lowest reference: below it the noise of silence would light up.
    nonisolated static let quietestReference = -60.0
    /// Slow both ways, so the beat does not show as stripes; a hit above the reference is just the brightest colour.
    private nonisolated static let referenceRisePerSecond = 24.0
    private nonisolated static let referenceFallPerSecond = 1.0

    /// Najświeższe widmo w decybelach (0 … −120) — to rysuje biała krzywa. Not read back from `slices`: their 256 levels
    /// gave the curve steps of half a decibel.
    public private(set) var latestDecibels: [Double] = []

    /// Jasność 0…255 z powrotem na decybele — ta sama skala w obie strony.
    public nonisolated static func decibels(_ levels: [UInt8]) -> [Double] {
        levels.map { Double($0) / 255 * floorDB - floorDB }
    }

    /// Obraz stoi — nowe plasterki nie dochodzą. Analiza też nie chodzi, więc zamrożenie
    /// jest darmowe; służy do przyjrzenia się temu, co właśnie przeleciało.
    public var isFrozen = false
    /// Czy źródło jest otwarte i dźwięk płynie.
    public private(set) var isPlaying = false

    /// Stan stanowiska audio z ostatniego tyknięcia — dziury, sklejki, zaległość. Tylko
    /// dla emulatora; wejścia interfejsu takich liczników nie mają.
    ///
    /// Dwa pierwsze pola są liczone **od chwili otwarcia podglądu**, nie od startu
    /// emulatora. Sam rozruch kosztuje ponad sekundę ciszy (kolejka gra, zanim DSP
    /// cokolwiek policzą), więc liczniki od startu świeciłyby na pomarańczowo zawsze
    /// i nie odpowiadałyby na jedyne ważne pytanie: „czy trzeszczy TERAZ".
    public private(set) var health: LiveAudioTap.Health?

    /// Odczyt z pierwszego tyknięcia — od niego odejmujemy, żeby nie liczyć rozruchu.
    private var healthBase: LiveAudioTap.Health?

    private var tap: LiveAudioReader?
    /// Źródło, z którego otwarto `tap` — gdy użytkownik wybierze inne, otwieramy na nowo.
    private var source = LiveAudioSource.virtualG2
    private var timer: Timer?
    private var viewers = 0
    private var analyzer: SpectrumAnalyzer?

    private init() {}

    /// Widok zaczyna patrzeć. Zegar chodzi tylko wtedy, gdy ktoś patrzy — zamknięte okno
    /// i wyłączone tło nie kosztują nic.
    public func addViewer() {
        viewers += 1
        guard viewers == 1 else { return }
        let ticker = Timer(timeInterval: 1 / Double(Self.slicesPerSecond), repeats: true) { _ in
            MainActor.assumeIsolated { LiveSpectrogram.shared.tick() }
        }
        RunLoop.main.add(ticker, forMode: .common)
        timer = ticker
    }

    public func removeViewer() {
        viewers = max(0, viewers - 1)
        guard viewers == 0 else { return }
        timer?.invalidate()
        timer = nil
        tap = nil
        isPlaying = false
        health = nil
        healthBase = nil
        slices = []
        (latestDecibels, peakDecibels) = ([], [])
        references = []
    }

    private func tick() {
        let wanted = LiveAudioSource.stored
        if tap == nil || wanted != source {
            if wanted != source {
                // Inne źródło — stara historia i liczniki emulatora nie mają z nim związku.
                slices = []
                (latestDecibels, peakDecibels) = ([], [])
                references = []
                healthBase = nil
                health = nil
            }
            source = wanted
            tap = wanted.open()
        }
        guard let current = tap else {
            if isPlaying { isPlaying = false }
            return
        }
        guard current.isPlaying, let samples = current.latest(frames: Self.windowSize(rate: current.sampleRate)) else {
            // Emulator stanął albo jeszcze nie zagrał (interfejs zniknął). Obraz zostaje
            // na ekranie, ale zamknięte źródło odkładamy — następne tyknięcie otworzy je
            // na nowo, gdy wróci.
            if isPlaying { isPlaying = false }
            if !current.isPlaying { tap = nil
                healthBase = nil
            }
            return
        }
        if !isPlaying { isPlaying = true }
        // A few times a second is enough to read, and every change lays out the line of numbers again.
        if let emulator = current as? LiveAudioTap, health == nil || slicesTaken % 8 == 0 {
            updateHealth(emulator.health)
        }
        guard !isFrozen else { return }
        let decibels = decibels(from: samples, rate: current.sampleRate)
        let fresh = Self.levels(decibels)
        slicesTaken += 1
        // Before `slices`, which wakes the views.
        references.append(Self.reference(after: references.last, loudest: decibels.max() ?? -Self.floorDB))
        slices.append(fresh)
        if slices.count > Self.historyRows {
            slices.removeFirst(slices.count - Self.historyRows)
            references.removeFirst(references.count - Self.historyRows)
        }
        latestDecibels = decibels
        updatePeaks(with: decibels)
    }

    nonisolated static func reference(after previous: Double?, loudest: Double) -> Double {
        let wanted = max(loudest, quietestReference)
        guard let previous else { return wanted }
        return min(max(wanted, previous - referenceFallPerSecond / Double(slicesPerSecond)),
                   previous + referenceRisePerSecond / Double(slicesPerSecond))
    }

    /// Samples of one slice: the power of two nearest to `windowSeconds`, which an input of the interface can give.
    nonisolated static func windowSize(rate: Double) -> Int {
        1 << min(15, max(10, Int(log2(max(rate, 1) * windowSeconds).rounded())))
    }

    private func updateHealth(_ now: LiveAudioTap.Health) {
        // Emulator ubity bez wyzerowania znacznika zostawia plik z wysokimi licznikami;
        // po ponownym starcie spadają do zera, a odejmowanie bez tego zabezpieczenia
        // byłoby ujemne — na `UInt64` to pułapka, czyli wywrotka edytora.
        var start = healthBase ?? now
        if now.silentFrames < start.silentFrames || now.skippedFrames < start.skippedFrames {
            start = now
        }
        healthBase = start
        health = LiveAudioTap.Health(silentFrames: now.silentFrames - start.silentFrames,
                                     skippedFrames: now.skippedFrames - start.skippedFrames,
                                     backlogFrames: now.backlogFrames,
                                     backlogMaxFrames: now.backlogMaxFrames)
    }

    /// Szczyt idzie w górę natychmiast, a opada o `peakFallPerSecond` decybeli — jak wskaźnik
    /// wychyłowy z przytrzymaniem.
    private static let peakFallPerSecond = 14.0

    private func updatePeaks(with fresh: [Double]) {
        guard peakDecibels.count == fresh.count else { return peakDecibels = fresh }
        // Written once: every write tells the views, and telling them 1024 times took longer than the analysis.
        let fall = Self.peakFallPerSecond / Double(Self.slicesPerSecond)
        peakDecibels = zip(peakDecibels, fresh).map { max($0 - fall, $1) }
    }

    /// Jeden plasterek widma w decybelach → `SpectrumAnalyzer`.
    func decibels(from samples: [Float], rate: Double) -> [Double] {
        if analyzer?.size != samples.count || analyzer?.rate != rate {
            analyzer = SpectrumAnalyzer(size: samples.count, rate: rate)
        }
        return analyzer?.decibels(from: samples) ?? [Double](repeating: -Self.floorDB, count: Self.bins)
    }

    /// Decibels as the bytes 0…255 kept for the image.
    nonisolated static func levels(_ decibels: [Double]) -> [UInt8] {
        decibels.map { UInt8(max(0, min(1, ($0 + floorDB) / floorDB)) * 255) }
    }
}
