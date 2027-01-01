// InterruptedConnectTests.swift
// Łączenie przerwane w połowie: urządzenie otwarte, ale odczyt jego ustawień zawiódł (#235).

import CLibUsb
@testable import G2Core
@testable import G2EditorCore
import XCTest

/// Nord, który przyjmuje ramki i na nic nie odpowiada.
private final class SilentTransport: G2Transport {
    func open() throws {}
    func close() {}

    func write(_ frame: inout [UInt8], endpoint _: UInt8, timeout _: UInt32) -> (code: Int32, length: Int32) {
        (0, Int32(frame.count))
    }

    func read(_: inout [UInt8], endpoint _: UInt8, timeout _: UInt32) -> (code: Int32, length: Int32) {
        (LIBUSB_ERROR_TIMEOUT.rawValue, 0)
    }

    func clearHalt(endpoint _: UInt8) -> Int32 {
        0
    }

    func describeEndpoints() -> String {
        "silent"
    }
}

@MainActor
final class InterruptedConnectTests: XCTestCase {
    /// Pasek pokazywał „G2 Live", choć edytor nie znał ani ustawień synta, ani banków, a patch
    /// z Norda nie trafił na ekran. Teraz następny obieg łączy od początku.
    func testConnectThatFailsHalfwayStartsOver() async {
        let manager = G2MidiManager()
        await manager.attachTransportForTesting(SilentTransport(), connected: true)
        let device = DeviceConnection(connectingWith: manager)
        await device.attemptConnectForTesting()
        guard case .error = device.status else { return XCTFail("milczący Nord ma dać błąd: \(device.status)") }

        var asked = 0
        device.connectionTarget = {
            asked += 1
            return nil
        }
        await device.tickForTesting()

        XCTAssertNotEqual(device.status, .connected, "połowa połączenia to nie „G2 Live”")
        XCTAssertEqual(asked, 1, "następny obieg łączy od początku")
    }

    /// Nord, który zawodzi za każdym razem, nie może zostawić edytora w kółku ponownych połączeń.
    func testConnectThatKeepsFailingEndsWithWhatThereIs() async {
        let manager = G2MidiManager()
        await manager.attachTransportForTesting(SilentTransport(), connected: true)
        let device = DeviceConnection(connectingWith: manager)
        device.interruptedConnects = DeviceConnection.maxInterruptedConnects - 1
        await device.attemptConnectForTesting()
        await device.tickForTesting()
        XCTAssertEqual(device.status, .connected)
    }
}
