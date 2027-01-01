// LoadingSilenceTests.swift
// A patch goes to the G2 with its volume off and gets it back when every slot of the document is there. Until
// 2026-12-31 only a single patch did: „Like the original editor" sends A with the patch and B–D empty, and played while
// it was loading. → [[Docs/usb/protocol-map]]

import CLibUsb
@testable import G2Core
@testable import G2EditorCore
import XCTest

/// Accepts every command; a patch for `refusedSlot` gets no answer it could be confirmed with.
private final class LoadingTransport: G2Transport {
    var queue: [[UInt8]] = []
    var written: [[UInt8]] = []
    var refusedSlot: UInt8?

    func open() throws {}
    func close() {}

    func write(_ frame: inout [UInt8], endpoint _: UInt8, timeout _: UInt32) -> (code: Int32, length: Int32) {
        written.append(frame)
        guard frame[5] != 0x40 else { return (0, Int32(frame.count)) }
        let slot = frame[3] & 0x03
        let body: [UInt8] = frame[5] == 0x37 && slot != refusedSlot
            ? [0x01, 0x08, 0x40, 0x36, slot, 0x03]
            : frame[5] == 0x37 ? [0x01, 0x08, 0x40, 0x7E, 0x01] : [0x01, 0x0C, 0x00, 0x7F]
        let crc = G2UsbProtocol.crc16(body)
        let data = body + [UInt8(crc >> 8), UInt8(crc & 0xFF)]
        let packet = [UInt8(data.count << 4) | 0x02] + data
        queue.append(packet + [UInt8](repeating: 0, count: 16 - packet.count))
        return (0, Int32(frame.count))
    }

    func read(_ buffer: inout [UInt8], endpoint: UInt8, timeout _: UInt32) -> (code: Int32, length: Int32) {
        guard endpoint == G2UsbProtocol.endpointInterrupt, !queue.isEmpty else {
            return (LIBUSB_ERROR_TIMEOUT.rawValue, 0)
        }
        let packet = queue.removeFirst()
        for (index, byte) in packet.enumerated() { buffer[index] = byte }
        return (0, Int32(packet.count))
    }

    func clearHalt(endpoint _: UInt8) -> Int32 { 0 }
    func describeEndpoints() -> String { "loading" }
}

@MainActor
final class LoadingSilenceTests: XCTestCase {
    private let manager = G2MidiManager()
    private let transport = LoadingTransport()

    private func connected() async -> DeviceConnection {
        await manager.attachTransportForTesting(transport, connected: true)
        let device = DeviceConnection(connectedTo: manager)
        device.loadReportTimeout = 0.05
        return device
    }

    private var sounding: G2Patch {
        var patch = G2Patch()
        patch.name = "Lead"
        patch.voiceModules = [G2Module(id: 1, typeID: 4, area: .voice)]
        return patch
    }

    /// Slots whose volume the editor switched on, with the place of that command among all commands.
    private var switchedOn: [(slot: UInt8, place: Int)] {
        let volume = G2PatchSetting.activeMuted
        return transport.written.enumerated().compactMap { place, frame in
            let isOn = frame[5] == 0x40 && Int(frame[6]) == 2 && Int(frame[7]) == volume.module
                && Int(frame[8]) == volume.param && frame[9] == 1
            return isOn ? (frame[3] & 0x03, place) : nil
        }
    }

    private func lastPlace(of command: UInt8) -> Int {
        transport.written.lastIndex { $0[5] == command } ?? .max
    }

    func testAPatchBeforeEmptySlotsPlaysAfterTheLastOne() async {
        let device = await connected()

        await device.upload(patches: [sounding, G2Patch(), G2Patch(), G2Patch()], activeSlot: 0)

        let sent = await manager.patches[0]
        XCTAssertEqual(sent.variationSettings[sent.activeVariation].activeMuted, 0, "goes out silent")
        XCTAssertEqual(switchedOn.map(\.slot), [0], "empty slots have nothing to switch on")
        XCTAssertGreaterThan(switchedOn.first?.place ?? 0, lastPlace(of: 0x37))
        XCTAssertGreaterThan(switchedOn.first?.place ?? 0, lastPlace(of: 0x07))
    }

    func testAPerformanceSentSlotBySlotStartsTogether() async {
        let device = await connected()

        await device.upload(patches: [sounding, sounding, G2Patch(), sounding], activeSlot: 1,
                            performance: G2PerformanceSettings(), headerSent: true)

        XCTAssertEqual(switchedOn.map(\.slot), [0, 1, 3])
        XCTAssertGreaterThan(switchedOn.first?.place ?? 0, lastPlace(of: 0x37))
    }

    func testARefusedPatchDoesNotLeaveTheSlotsBeforeItSilent() async {
        let device = await connected()
        transport.refusedSlot = 1

        await device.upload(patches: [sounding, sounding, G2Patch(), G2Patch()], activeSlot: 0)

        XCTAssertNotNil(device.uploadFailure)
        XCTAssertEqual(switchedOn.map(\.slot), [0])
    }
}
