// ParameterNotificationTests.swift
// Gałki kręcone na Nordzie (`0x40`) w drodze na ekran.

@testable import G2Core
import XCTest

private final class NotificationBox: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [UInt8] = []

    func add(_ note: G2Notification) {
        lock.lock()
        defer { lock.unlock() }
        values.append(note.payload[3])
    }

    var received: [UInt8] {
        lock.lock()
        defer { lock.unlock() }
        return values
    }
}

final class ParameterNotificationTests: XCTestCase {
    /// `0x40`: moduł 1 (Voice), parametr 0, podana wartość, wariacja 0.
    private func change(_ value: UInt8) throws -> G2UsbProtocol.DecodedResponse {
        try XCTUnwrap(G2UsbProtocol.decodeResponseBody([0x01, 0x00, 0x00, 0x40, 1, 1, 0, value, 0, 0]))
    }

    /// #230: On na Nordzie, Off w edytorze, znów On na Nordzie — drugi pakiet jest co do bajtu
    /// równy pierwszemu, a odsiew nie wiedział o zmianie z edytora i go wyrzucał.
    func testTheSameValueFromTheG2IsShownAgain() async throws {
        let manager = G2MidiManager()
        let box = NotificationBox()
        await manager.setNotificationHandler { box.add($0) }

        try await manager.dispatchForTesting(change(1))
        try await Task.sleep(nanoseconds: 60_000_000) // poza oknem 50 Hz, które skleja serie
        try await manager.dispatchForTesting(change(1))

        XCTAssertEqual(box.received, [1, 1], "drugie On z Norda ma dotrzeć na ekran")
    }

    /// Seria w jednym oknie nadal jest sklejana, a ostatnia wartość dociera (#183).
    func testABurstStillCollapsesToTheNewestValue() async throws {
        let manager = G2MidiManager()
        let box = NotificationBox()
        await manager.setNotificationHandler { box.add($0) }

        let burst = try (1 ... 20).map { try change(UInt8($0)) }
        for response in burst {
            await manager.dispatchForTesting(response)
        }
        try await Task.sleep(nanoseconds: 200_000_000)

        XCTAssertLessThan(box.received.count, 10)
        XCTAssertEqual(box.received.last, 20)
    }
}
