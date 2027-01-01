// PluginBridgeServerTests.swift
// Gniazdo mostu wtyczki DAW: klient, który zniknął, nie może zabrać ze sobą edytora (#236).

@testable import G2EditorCore
import XCTest

final class PluginBridgeServerTests: XCTestCase {
    /// Klient rozłącza się, zanim serwer go przyjmie. System odmawia wtedy `SO_NOSIGPIPE`,
    /// więc odpowiedź do niego kończyła cały proces sygnałem (test też by nie dobiegł końca).
    func testClientGoneBeforeItIsAcceptedDoesNotEndTheProcess() throws {
        let path = "/tmp/g2pb-\(getpid()).sock"
        let server = PluginBridgeServer(path: path)
        server.onLine = { [weak server] id, _ in server?.send(String(repeating: "x", count: 100_000), to: id) }
        try server.start()
        defer { server.stop() }

        for _ in 0 ..< 50 {
            let gone = try XCTUnwrap(PluginBridgeServer.connectSocket(path))
            _ = Foundation.write(gone, "{}\n", 3)
            close(gone)
        }

        let client = try XCTUnwrap(PluginBridgeServer.connectSocket(path))
        defer { close(client) }
        _ = Foundation.write(client, "{}\n", 3)
        var buffer = [UInt8](repeating: 0, count: 200_000)
        var received = 0
        while received < 100_001 {
            let got = Foundation.read(client, &buffer, buffer.count)
            guard got > 0 else { break }
            received += got
        }
        XCTAssertEqual(received, 100_001, "następny klient dostaje pełną odpowiedź")
    }
}
