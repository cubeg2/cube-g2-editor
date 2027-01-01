// MidiClockFollower.swift
// Zegar MIDI z DAW-a na wirtualnym wejściu „G2 Editor Clock”. Po co: nuty z wtyczki mają wyjść
// na kabel do Norda dokładnie wtedy, gdy DAW gra ich miejsce w utworze.
//
// DAW (najmocniej Logic) liczy ścieżki instrumentów z wyprzedzeniem, więc wtyczka dostaje nutę
// za wcześnie i nie wie, kiedy ma ona zabrzmieć. Pomiar 2026-11-29 (Logic, Nord, MOTU): ścieżka
// External MIDI ~13 ms za kratką, nuty z wtyczki ~50 ms przed nią. Ten sam DAW wysyła zegar
// (24 takty na ćwierćnutę) z właściwym czasem i z własną kompensacją (Delay, PDC), a SPP/Start
// mówi, od którego miejsca liczy. Takt zegara + tempo = godzina, o której DAW gra dany beat.
//
// Przyjęte za specyfikacją MIDI: pierwszy takt po Start/Continue to pozycja z SPP (po Start 0),
// każdy następny +1.
//
// Skok pętli (Cycle) zegar ignoruje i liczy takty dalej. Logic (Clock Mode „Stop/SPP/Continue at
// Cycle Jump”) wysyła Stop/SPP/Continue ~65 ms PRZED końcem pętli, a takty płyną równo dalej
// (pomiar 2026-11-30) — licząc od SPP, edytor był po pierwszym skoku ~3 takty za daleko i każda
// nuta szła od razu, ~43 ms za wcześnie. Dlatego wtyczka podaje beat liczony ciągiem od startu
// odtwarzania (bez zawijania pętli), a zegar liczy takty ciągiem od Start/Continue.
//
// Skok pętli od przeskoku głowicy odróżnia odstęp: przy pętli Stop/SPP/Continue przychodzą w tej samej
// chwili, przy kliknięciu głowicy w trakcie grania Continue przychodzi 35–55 ms po Stop i pierwszy takt
// po nim to pozycja z SPP, jak w specyfikacji (pomiar 2026-11-30). Wtyczka wtedy też liczy od nowa.
// Bywa, że Logic przy przeskoku wysyła najpierw parę jak przy pętli, a zaraz potem właściwy
// Stop/SPP/Continue — liczy się ten ostatni.

import CoreMIDI
import Foundation

/// Sam rachunek, bez CoreMIDI — do testów.
struct MidiClockState {
    private(set) var running = false
    /// Pozycja (w taktach zegara) dla pierwszego taktu po Start/Continue.
    private var armedTick: Int?
    /// Ostatnie SPP w taktach zegara (×6).
    private var songPosition = 0
    private(set) var tick = 0
    /// Czas hosta ostatniego taktu.
    private(set) var tickTime: UInt64 = 0
    /// Czy DAW przysłał kiedykolwiek zegar — wtedy nuta sprzed startu zegara może na niego chwilę poczekać.
    private(set) var everSeen = false
    /// Czas hosta ostatniego Stop w trakcie grania — Continue w tej samej chwili to skok pętli, nie wznowienie.
    private var stoppedAt: UInt64?

    enum Change { case started, stopped }

    /// Bajty statusu: F8 takt, FA Start, FB Continue, FC Stop, F2 SPP (data1 = LSB, data2 = MSB).
    mutating func receive(status: UInt8, data1: UInt8 = 0, data2: UInt8 = 0, time: UInt64) -> Change? {
        switch status {
        case 0xF2:
            songPosition = (Int(data2 & 0x7F) << 7 | Int(data1 & 0x7F)) * 6
            if !running { armedTick = nil }
            return nil
        case 0xFA:
            songPosition = 0
            armedTick = 0
            running = false
            stoppedAt = nil
            return nil
        case 0xFB:
            if let stop = stoppedAt, time >= stop, time - stop < HostClock.ticks(seconds: 0.005) {
                // Skok pętli: takty liczą się dalej od tego samego miejsca.
                stoppedAt = nil
                running = true
                return .started
            }
            stoppedAt = nil
            armedTick = songPosition
            running = false
            return nil
        case 0xFC:
            let was = running
            running = false
            armedTick = nil
            stoppedAt = was ? time : nil
            return was ? .stopped : nil
        case 0xF8:
            everSeen = true
            tickTime = time
            if let armed = armedTick {
                tick = armed
                armedTick = nil
                running = true
                return .started
            }
            if running { tick += 1 }
            return nil
        default:
            return nil
        }
    }

    /// Czas hosta, o którym DAW gra `beat` przy tempie `bpm`. `beat` — ćwierćnuty liczone ciągiem
    /// od startu odtwarzania (pozycja startu + czas grania, bez skoków pętli), jak liczy wtyczka.
    /// Nil, gdy zegar stoi albo nuta jest daleko od zegara.
    /// `offsetMilliseconds` — Timing offset z wtyczki (ujemne = wcześniej).
    func hostTime(beat: Double, bpm: Double, offsetMilliseconds: Double = 0) -> UInt64? {
        guard running, bpm > 0 else { return nil }
        let fromClock = (beat * 24 - Double(tick)) * 60 / (bpm * 24)
        guard fromClock > -0.5, fromClock < 2 else { return nil }
        let seconds = fromClock + offsetMilliseconds / 1000
        let delta = HostClock.ticks(seconds: abs(seconds))
        return seconds >= 0 ? tickTime &+ delta : (tickTime > delta ? tickTime - delta : 0)
    }
}

enum HostClock {
    private static let timebase: mach_timebase_info_data_t = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return info
    }()

    static func ticks(seconds: Double) -> UInt64 {
        UInt64(seconds * 1e9 * Double(timebase.denom) / Double(timebase.numer))
    }

    static var now: UInt64 { mach_absolute_time() }
}

public final class MidiClockFollower: @unchecked Sendable {
    public static let destinationName = "G2 Editor Clock"

    private let lock = NSLock()
    private var client = MIDIClientRef()
    private var endpoint = MIDIEndpointRef()
    private var state = MidiClockState()

    /// Wołane z wątku CoreMIDI, gdy zegar ruszy (true) albo stanie (false).
    public var onRun: (@Sendable (Bool) -> Void)?

    public init() {}

    /// Tworzy wirtualne wejście (raz). Fałsz, gdy CoreMIDI odmówi.
    @discardableResult
    public func start() -> Bool {
        if lock.withLock({ endpoint != 0 }) { return true }
        var newClient = MIDIClientRef()
        guard MIDIClientCreateWithBlock("G2 Editor Clock" as CFString, &newClient, nil) == noErr else { return false }
        var newEndpoint = MIDIEndpointRef()
        let status = MIDIDestinationCreateWithProtocol(newClient, Self.destinationName as CFString, ._1_0,
                                                       &newEndpoint)
        { [weak self] list, _ in
            self?.receive(list)
        }
        guard status == noErr else { return false }
        lock.withLock {
            client = newClient
            endpoint = newEndpoint
        }
        return true
    }

    public var isRunning: Bool { lock.withLock { state.running } }
    public var everSeen: Bool { lock.withLock { state.everSeen } }

    func hostTime(beat: Double, bpm: Double, offsetMilliseconds: Double = 0) -> UInt64? {
        lock.withLock { state.hostTime(beat: beat, bpm: bpm, offsetMilliseconds: offsetMilliseconds) }
    }

    private func receive(_ list: UnsafePointer<MIDIEventList>) {
        var changes: [MidiClockState.Change] = []
        for packet in list.unsafeSequence() {
            let count = Int(packet.pointee.wordCount)
            let time = packet.pointee.timeStamp != 0 ? packet.pointee.timeStamp : HostClock.now
            withUnsafeBytes(of: packet.pointee.words) { raw in
                let words = raw.bindMemory(to: UInt32.self)
                for index in 0 ..< min(count, words.count) {
                    let word = words[index]
                    // UMP typ 1 = komunikaty systemowe MIDI 1.0 (zegar, SPP).
                    guard word >> 28 == 0x1 else { continue }
                    let status = UInt8(word >> 16 & 0xFF)
                    let change = lock.withLock {
                        state.receive(status: status, data1: UInt8(word >> 8 & 0x7F), data2: UInt8(word & 0x7F),
                                      time: time)
                    }
                    if let change { changes.append(change) }
                }
            }
        }
        for change in changes { onRun?(change == .started) }
    }
}
