// NotificationOverflowTests.swift
// Główny wątek zajęty, a Nord nadaje dalej (#237): zmiana slotu albo wariacji nie może zginąć
// w tłumie gałek i wskaźników, a gałka musi stanąć na ostatniej wartości.

@testable import G2Core
@testable import G2EditorCore
import XCTest

@MainActor
final class NotificationOverflowTests: XCTestCase {
    private func response(_ bytes: [UInt8]) throws -> G2UsbProtocol.DecodedResponse {
        try XCTUnwrap(G2UsbProtocol.decodeResponseBody(bytes + [0, 0]))
    }

    func testSlotAndVariationChangeSurviveABurstWhileTheMainThreadIsBusy() async throws {
        let manager = G2MidiManager()
        let device = DeviceConnection(connectedTo: manager)
        var slots: [Int] = []
        var variations: [Int] = []
        var values: [Int: Int] = [:]
        device.onDeviceSlotChange = { slots.append($0) }
        device.onDeviceVariationChange = { _, variation in variations.append(variation) }
        device.onDeviceParameterChange = { _, _, module, _, value, _ in values[module] = value }
        try await device.startNotificationsForTesting()

        // Przełączenie slotu i wariacji na panelu, a zaraz po nim ruch 100 gałek.
        var burst = try [response([0x01, 0x04, 0x00, 0x09, 2]), response([0x01, 0x02, 0x00, 0x6A, 5])]
        for module in UInt8(1) ... 100 {
            try burst.append(response([0x01, 0x00, 0x00, 0x40, 1, module, 0, module, 0]))
        }
        let sent = DispatchSemaphore(value: 0)
        Task.detached { [burst] in
            for note in burst {
                await manager.dispatchForTesting(note)
            }
            sent.signal()
        }
        blockMainThread(until: sent)
        try await Task.sleep(nanoseconds: 200_000_000)

        XCTAssertEqual(slots, [2], "slot przełączony na panelu Norda")
        XCTAssertEqual(variations, [5], "wariacja przełączona na panelu Norda")
        XCTAssertEqual(values.count, 100, "każda gałka na ostatniej wartości")
        XCTAssertTrue(values.allSatisfy { $0.key == $0.value })
    }

    /// Zajęty główny wątek (otwierane okno, duży patch).
    private func blockMainThread(until semaphore: DispatchSemaphore) {
        semaphore.wait()
    }
}
