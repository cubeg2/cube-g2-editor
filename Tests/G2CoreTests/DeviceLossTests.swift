// DeviceLossTests.swift
// Kabel wypadł w trakcie pracy (#227): praca zrobiona bez Norda nie może zostać po cichu
// zastąpiona jego zawartością po ponownym podłączeniu.

import CLibUsb
@testable import G2Core
@testable import G2EditorCore
import XCTest

/// Nord, którego można „odłączyć": od `unplugged = true` każda wymiana kończy się brakiem urządzenia.
private final class UnpluggableTransport: G2Transport {
    var unplugged = false

    func open() throws {}
    func close() {}

    func write(_ frame: inout [UInt8], endpoint _: UInt8, timeout _: UInt32) -> (code: Int32, length: Int32) {
        unplugged ? (LIBUSB_ERROR_NO_DEVICE.rawValue, 0) : (0, Int32(frame.count))
    }

    func read(_: inout [UInt8], endpoint _: UInt8, timeout _: UInt32) -> (code: Int32, length: Int32) {
        (unplugged ? LIBUSB_ERROR_NO_DEVICE.rawValue : LIBUSB_ERROR_TIMEOUT.rawValue, 0)
    }

    func clearHalt(endpoint _: UInt8) -> Int32 {
        0
    }

    func describeEndpoints() -> String {
        "unpluggable"
    }
}

@MainActor
final class DeviceLossTests: XCTestCase {
    /// Nieudana gałka przestawiała `status` na `.error`, a obieg pętli sprzątał po Nordzie
    /// tylko przy `.connected` — `onDeviceLost` nie dochodziło do edytora wcale.
    func testCableLossDuringAKnobMoveProtectsLaterEdits() async throws {
        let transport = UnpluggableTransport()
        let manager = G2MidiManager()
        await manager.attachTransportForTesting(transport)
        let device = DeviceConnection(connectedTo: manager)
        let state = PatchState()
        state.startEmpty()
        let id = try XCTUnwrap(state.addModule(typeID: 7, area: .voice, column: 0, row: 0))
        state.markSentToDevice()
        var losses = 0
        device.onDeviceLost = {
            losses += 1
            state.deviceLost()
        }

        transport.unplugged = true
        device.sendParameterLive(slot: 0, area: .voice, moduleID: id, paramIndex: 0, value: 5, variation: 0)
        let deadline = Date().addingTimeInterval(3)
        while device.status == .connected, Date() < deadline {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        guard case .error = device.status else { return XCTFail("gałka bez Norda ma dać błąd: \(device.status)") }

        device.connectionTarget = { nil } // Nord jeszcze nie wrócił
        await device.tickForTesting()
        await device.tickForTesting()

        XCTAssertEqual(losses, 1, "utrata Norda zgłoszona dokładnie raz")
        XCTAssertEqual(device.status, .searching)
        XCTAssertTrue(state.mayBeReplacedByDevice, "bez zmian ekran nadal pokazuje to, co było w Nordzie")
        state.addModule(typeID: 4, area: .voice, column: 1, row: 0)
        XCTAssertFalse(state.mayBeReplacedByDevice, "praca zrobiona bez Norda zostaje w edytorze")
    }
}
