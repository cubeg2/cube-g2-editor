@testable import G2EditorCore
import XCTest

/// Zegar MIDI z DAW-a → godzina, o której DAW gra dany beat (nuty z wtyczki na czas, 2026-11-29).
final class MidiClockStateTests: XCTestCase {
    /// 120 BPM: takt zegara co 1/48 s.
    private let tickSeconds = 60.0 / (120 * 24)

    private func time(_ seconds: Double) -> UInt64 {
        1_000_000_000 + HostClock.ticks(seconds: seconds)
    }

    private func seconds(_ host: UInt64) -> Double {
        Double(host - 1_000_000_000) / Double(HostClock.ticks(seconds: 1))
    }

    func testStartCountsFromTheFirstTick() {
        var clock = MidiClockState()
        XCTAssertNil(clock.receive(status: 0xFA, time: time(0)))
        XCTAssertNil(clock.hostTime(beat: 0, bpm: 120), "przed pierwszym taktem zegar nie biegnie")
        XCTAssertEqual(clock.receive(status: 0xF8, time: time(1)), .started)
        for tick in 1 ... 24 {
            _ = clock.receive(status: 0xF8, time: time(1 + Double(tick) * tickSeconds))
        }
        // Takt 24 = beat 1, o godzinie 1,5 s; beat 1,5 to ćwierć sekundy później.
        let planned = try? XCTUnwrap(clock.hostTime(beat: 1.5, bpm: 120))
        XCTAssertEqual(seconds(planned ?? 0), 1.75, accuracy: 0.0005)
    }

    func testSongPositionAndContinueStartElsewhere() {
        var clock = MidiClockState()
        // SPP 16 szesnastek = beat 4.
        _ = clock.receive(status: 0xF2, data1: 16, data2: 0, time: time(0))
        _ = clock.receive(status: 0xFB, time: time(0))
        XCTAssertEqual(clock.receive(status: 0xF8, time: time(2)), .started)
        let planned = clock.hostTime(beat: 4.5, bpm: 120)
        XCTAssertEqual(seconds(planned ?? 0), 2.25, accuracy: 0.0005)
    }

    /// Timing offset z wtyczki przesuwa godzinę nuty (ujemny = wcześniej).
    func testTimingOffsetMovesThePlannedTime() {
        var clock = MidiClockState()
        _ = clock.receive(status: 0xFA, time: time(0))
        _ = clock.receive(status: 0xF8, time: time(1))
        let planned = clock.hostTime(beat: 0.5, bpm: 120, offsetMilliseconds: -8)
        XCTAssertEqual(seconds(planned ?? 0), 1.242, accuracy: 0.0005)
    }

    func testStopEndsThePlan() {
        var clock = MidiClockState()
        _ = clock.receive(status: 0xFA, time: time(0))
        _ = clock.receive(status: 0xF8, time: time(0))
        XCTAssertEqual(clock.receive(status: 0xFC, time: time(1)), .stopped)
        XCTAssertNil(clock.hostTime(beat: 0.5, bpm: 120))
        XCTAssertTrue(clock.everSeen)
    }

    /// Nuta daleko od zegara (skok pętli, inna pozycja) nie dostaje zgadywanej godziny.
    func testNoteFarFromTheClockIsNotPlanned() {
        var clock = MidiClockState()
        _ = clock.receive(status: 0xFA, time: time(0))
        _ = clock.receive(status: 0xF8, time: time(0))
        XCTAssertNil(clock.hostTime(beat: 16, bpm: 120))
    }

    /// Skok pętli w Logicu: Stop/SPP/Continue ~3 takty przed końcem pętli, takty płyną równo dalej.
    /// Zegar liczy dalej, a nuta z beatem liczonym ciągiem (4,25 = pętla 4 ćwierćnut, druga runda)
    /// dostaje godzinę według taktów od startu (pomiar 2026-11-30).
    func testCycleJumpKeepsCountingTicks() {
        var clock = MidiClockState()
        _ = clock.receive(status: 0xFA, time: time(0))
        for tick in 0 ... 92 {
            _ = clock.receive(status: 0xF8, time: time(Double(tick) * tickSeconds))
        }
        let jump = time(92.3 * tickSeconds)
        XCTAssertEqual(clock.receive(status: 0xFC, time: jump), .stopped)
        _ = clock.receive(status: 0xF2, data1: 0, data2: 0, time: jump)
        XCTAssertEqual(clock.receive(status: 0xFB, time: jump), .started)
        _ = clock.receive(status: 0xF8, time: time(93 * tickSeconds))
        XCTAssertEqual(clock.tick, 93)
        let planned = clock.hostTime(beat: 4.25, bpm: 120)
        XCTAssertEqual(seconds(planned ?? 0), 4.25 * 0.5, accuracy: 0.0005)
    }

    /// Kliknięcie głowicy w trakcie grania: Stop/SPP, Continue 35–55 ms później — liczenie od SPP
    /// (pomiar 2026-11-30, Logic).
    func testPlayheadJumpWhilePlayingStartsAtSongPosition() {
        var clock = MidiClockState()
        _ = clock.receive(status: 0xFA, time: time(0))
        for tick in 0 ... 186 {
            _ = clock.receive(status: 0xF8, time: time(Double(tick) * tickSeconds))
        }
        let stop = 186 * tickSeconds
        XCTAssertEqual(clock.receive(status: 0xFC, time: time(stop)), .stopped)
        _ = clock.receive(status: 0xF2, data1: 16, data2: 0, time: time(stop))
        XCTAssertNil(clock.receive(status: 0xFB, time: time(stop + 0.040)))
        XCTAssertEqual(clock.receive(status: 0xF8, time: time(stop + 0.043)), .started)
        XCTAssertEqual(clock.tick, 96)
    }

    /// Logic przy przeskoku: Stop/SPP/Continue jak przy pętli, od razu drugi Stop/SPP, Continue 36 ms
    /// później — liczy się ostatni.
    func testDoubledPlayheadJumpUsesTheLastContinue() {
        var clock = MidiClockState()
        _ = clock.receive(status: 0xFA, time: time(0))
        for tick in 0 ... 100 {
            _ = clock.receive(status: 0xF8, time: time(Double(tick) * tickSeconds))
        }
        let jump = time(100.5 * tickSeconds)
        _ = clock.receive(status: 0xFC, time: jump)
        _ = clock.receive(status: 0xF2, data1: 16, data2: 0, time: jump)
        _ = clock.receive(status: 0xFB, time: jump)
        XCTAssertEqual(clock.receive(status: 0xFC, time: jump), .stopped)
        _ = clock.receive(status: 0xF2, data1: 16, data2: 0, time: jump)
        XCTAssertNil(clock.receive(status: 0xFB, time: jump + HostClock.ticks(seconds: 0.036)))
        XCTAssertNil(clock.hostTime(beat: 4, bpm: 120), "do pierwszego taktu zegar stoi")
        XCTAssertEqual(clock.receive(status: 0xF8, time: jump + HostClock.ticks(seconds: 0.036)), .started)
        XCTAssertEqual(clock.tick, 96)
    }

    /// Prawdziwy Stop i późniejsze Continue — liczenie od nowej pozycji z SPP.
    func testContinueLongAfterStopStartsAtSongPosition() {
        var clock = MidiClockState()
        _ = clock.receive(status: 0xFA, time: time(0))
        _ = clock.receive(status: 0xF8, time: time(0))
        _ = clock.receive(status: 0xFC, time: time(1))
        _ = clock.receive(status: 0xF2, data1: 32, data2: 0, time: time(3))
        XCTAssertNil(clock.receive(status: 0xFB, time: time(3)))
        XCTAssertEqual(clock.receive(status: 0xF8, time: time(4)), .started)
        XCTAssertEqual(clock.tick, 192)
    }

    @MainActor func testNotesWithBeatsAreGroupedBySlotAndBeat() {
        let events = [[1, 60, 90, 0], [1, 64, 90, 0], [0, 60, 0, 0]]
        let client = PluginBridge.Client(name: "", format: "", host: "", slots: [1])
        let groups = PluginBridge.route(events, beats: [2.0, 2.0, 2.5], client: client)
        XCTAssertEqual(groups.map(\.beat), [2.0, 2.5])
        XCTAssertEqual(groups[0].notes.map(\.key), [60, 64])
        XCTAssertEqual(PluginBridge.route(events, beats: [-1, -1, -1], client: client).map(\.beat), [nil])
    }
}
