// EditsDuringTransferTests.swift
// Zmiany zrobione, gdy Nord chwilowo nie słucha — w trakcie wysyłki patcha i po błędzie
// komunikacji. Zostają na ekranie, więc mają też dojść do Norda, w tej samej kolejności.

import CLibUsb
@testable import G2Core
@testable import G2EditorCore
import XCTest

/// Nord, który przyjmuje wszystko: `OK` na komendy, numer sesji na wgrany patch, nic na
/// ruch gałki (`0x40`) i morfu (`0x43`) — tych urządzenie nie potwierdza.
private final class AcceptingTransport: G2Transport {
    var queue: [[UInt8]] = []
    var written: [[UInt8]] = []
    /// Ile następnych komend ma zostać odrzuconych.
    var refusals = 0
    /// How long the G2 takes over each command.
    var delay: TimeInterval = 0

    static func embedded(_ body: [UInt8]) -> [UInt8] {
        let crc = G2UsbProtocol.crc16(body)
        let data = body + [UInt8(crc >> 8), UInt8(crc & 0xFF)]
        let packet = [UInt8(data.count << 4) | 0x02] + data
        return packet + [UInt8](repeating: 0, count: 16 - packet.count)
    }

    func open() throws {}
    func close() {}

    func write(_ frame: inout [UInt8], endpoint _: UInt8, timeout _: UInt32) -> (code: Int32, length: Int32) {
        written.append(frame)
        if delay > 0 { Thread.sleep(forTimeInterval: delay) }
        let command = frame[5]
        if command == 0x40 || command == 0x43 { return (0, Int32(frame.count)) }
        if refusals > 0 {
            refusals -= 1
            queue.append(Self.embedded([0x01, 0x00, 0x01, 0x7E, 0x03]))
        } else if command == 0x37 {
            queue.append(Self.embedded([0x01, 0x08, 0x40, 0x36, frame[6] & 0x03, 0x03]))
        } else {
            queue.append(Self.embedded([0x01, 0x0C, 0x00, 0x7F]))
        }
        return (0, Int32(frame.count))
    }

    func read(_ buffer: inout [UInt8], endpoint: UInt8, timeout _: UInt32) -> (code: Int32, length: Int32) {
        guard endpoint == G2UsbProtocol.endpointInterrupt, !queue.isEmpty else {
            return (LIBUSB_ERROR_TIMEOUT.rawValue, 0)
        }
        let packet = queue.removeFirst()
        for (index, byte) in packet.enumerated() {
            buffer[index] = byte
        }
        return (0, Int32(packet.count))
    }

    func clearHalt(endpoint _: UInt8) -> Int32 {
        0
    }

    func describeEndpoints() -> String {
        "accepting"
    }

    /// Podkomendy wysłanych ramek, w kolejności.
    var commands: [UInt8] {
        written.map { $0[5] }
    }
}

@MainActor
final class EditsDuringTransferTests: XCTestCase {
    private let setPatch: UInt8 = 0x37
    private let addModule: UInt8 = 0x30
    private let setParam: UInt8 = 0x40

    private func connected() async -> (DeviceConnection, AcceptingTransport, G2MidiManager) {
        let transport = AcceptingTransport()
        let manager = G2MidiManager()
        await manager.attachTransportForTesting(transport, connected: true)
        return (DeviceConnection(connectedTo: manager), transport, manager)
    }

    private func patch(modules: Int) -> G2Patch {
        var patch = G2Patch()
        patch.voiceModules = (1 ... modules).map { G2Module(id: $0, typeID: 4, area: .voice) }
        return patch
    }

    private func waitUntilSending(_ device: DeviceConnection) async {
        while !device.isSending {
            await Task.yield()
        }
    }

    /// Zmiany po wysyłce idą osobnymi zadaniami — dajemy im chwilę.
    private func settle(_ device: DeviceConnection) async throws {
        await device.awaitStructureSyncForTesting()
        try await Task.sleep(nanoseconds: 300_000_000)
        await device.awaitStructureSyncForTesting()
    }

    /// Moduł dodany, gdy patch jeszcze jedzie: wysyłka niesie kopię sprzed zmiany, więc moduł
    /// był w Nordzie dopiero po następnej zmianie.
    func testModuleAddedDuringAnUploadReachesTheG2() async throws {
        let (device, transport, _) = await connected()
        let upload = Task { await device.upload(patches: [self.patch(modules: 1)], activeSlot: 0) }
        await waitUntilSending(device)
        device.syncStructure(slot: 0, patch: patch(modules: 2))
        await upload.value
        try await settle(device)

        let sent = try XCTUnwrap(transport.commands.firstIndex(of: setPatch))
        let added = try XCTUnwrap(transport.commands.lastIndex(of: addModule), "moduł nie doszedł do Norda")
        XCTAssertGreaterThan(added, sent)
        XCTAssertEqual(transport.commands.count(where: { $0 == setPatch }), 1, "sama różnica, nie drugi raz cały patch")
    }

    /// Gałka puszczona w trakcie wysyłki: jej ostatnia wartość ma dojść po patchu, z jego
    /// numerem sesji — ramkę ze starym numerem Nord ignoruje (#191).
    func testKnobMovedDuringAnUploadIsSentAfterIt() async throws {
        let (device, transport, _) = await connected()
        let upload = Task { await device.upload(patches: [self.patch(modules: 1)], activeSlot: 0) }
        await waitUntilSending(device)
        for value in [10, 20, 30] {
            device.sendParameterLive(slot: 0, area: .voice, moduleID: 1, paramIndex: 0, value: value, variation: 0)
        }
        await upload.value
        try await settle(device)

        let last = try XCTUnwrap(transport.written.last { $0[5] == setParam && $0.contains(30) })
        XCTAssertEqual(last[4], 0x03, "numer sesji nowego patcha")
        XCTAssertGreaterThan(try XCTUnwrap(transport.written.lastIndex(of: last)),
                             try XCTUnwrap(transport.commands.firstIndex(of: setPatch)))
        XCTAssertFalse(transport.written.contains { $0[5] == setParam && $0.contains(20) },
                       "wartości pośrednie nie mają czego szukać w Nordzie")
    }

    /// A structure change that takes longer than the second its echo is ignored for (#279): the new slot version
    /// announced meanwhile is ours, so the slot is not read back — that would clear the undo history.
    func testSlotIsNotReadBackWhileItsOwnChangeIsOnItsWay() async throws {
        let (device, transport, _) = await connected()
        await device.upload(patches: [patch(modules: 1)], activeSlot: 0)
        transport.written = []
        transport.delay = 1.3
        device.syncStructure(slot: 0, patch: patch(modules: 2))
        try await Task.sleep(nanoseconds: 1_100_000_000)
        device.handle(G2Notification(slot: 0, subCommand: G2UsbProtocol.subResponsePatchVersionChange, payload: [0, 4]))
        transport.delay = 0
        try await settle(device)
        try await Task.sleep(nanoseconds: 600_000_000)

        XCTAssertTrue(transport.commands.contains(addModule))
        XCTAssertFalse(transport.commands.contains(0x35), "the editor asked for the slot to read it back")
    }

    /// Values of a module that is still on its way (#254): sent at once they were lost, and the new module played with
    /// its defaults. They wait for the last structure change; of one knob only the last value goes.
    func testValuesSetWhileModulesAreOnTheirWayFollowThem() async throws {
        let (device, transport, _) = await connected()
        await device.upload(patches: [patch(modules: 1)], activeSlot: 0)
        device.syncStructure(slot: 0, patch: patch(modules: 2))
        for value in [10, 20] {
            device.sendParameterLive(slot: 0, area: .voice, moduleID: 2, paramIndex: 0, value: value, variation: 0)
        }
        device.syncStructure(slot: 0, patch: patch(modules: 3))
        device.sendParametersLive(slot: 0, changes: [G2ParameterChange(area: .voice, moduleID: 3, paramIndex: 0, value: 30)], variation: 0)
        try await settle(device)

        let voice = PatchArea.voice.rawValue
        let values = transport.written.filter { $0[5] == setParam && $0[6] == voice }.map { [$0[7], $0[9]] }
        XCTAssertEqual(values, [[2, 20], [3, 30]])
        XCTAssertGreaterThan(try XCTUnwrap(transport.written.firstIndex { $0[5] == setParam && $0[6] == voice }),
                             try XCTUnwrap(transport.commands.lastIndex(of: addModule)))

        // With nothing on its way a knob goes out at once.
        device.sendParameterLive(slot: 0, area: .voice, moduleID: 2, paramIndex: 0, value: 40, variation: 0)
        try await settle(device)
        XCTAssertEqual(transport.written.last { $0[5] == setParam }?[9], 40)
    }

    /// The G2 refuses the modules: a value that waited for them is not lost, it goes once the error passes.
    func testAValueThatWaitedForRefusedModulesIsKept() async throws {
        let (device, transport, _) = await connected()
        await device.upload(patches: [patch(modules: 1)], activeSlot: 0)
        transport.refusals = 100
        device.syncStructure(slot: 0, patch: patch(modules: 2))
        device.sendParameterLive(slot: 0, area: .voice, moduleID: 1, paramIndex: 0, value: 55, variation: 0)
        try await settle(device)
        guard case .error = device.status else { return XCTFail("the refusal must show") }
        let voice = PatchArea.voice.rawValue
        XCTAssertFalse(transport.written.contains { $0[5] == setParam && $0[6] == voice })
        XCTAssertEqual(device.heldEditCountForTesting, 1)
    }

    /// Plik otwarty w trakcie wysyłki zawiera wszystko, co widać — zmiana poprzedniego patcha
    /// nie ma prawa trafić do nowego.
    func testNewDocumentDropsEditsOfThePreviousOne() async throws {
        let (device, transport, _) = await connected()
        let upload = Task { await device.upload(patches: [self.patch(modules: 1)], activeSlot: 0) }
        await waitUntilSending(device)
        device.syncStructure(slot: 0, patch: patch(modules: 2))
        device.sendParameterLive(slot: 0, area: .voice, moduleID: 2, paramIndex: 0, value: 99, variation: 0)
        await device.upload(patches: [patch(modules: 5)], activeSlot: 0)
        await upload.value
        try await settle(device)

        XCTAssertEqual(transport.commands.count(where: { $0 == setPatch }), 2)
        XCTAssertFalse(transport.commands.contains(addModule))
        XCTAssertFalse(transport.written.contains { $0[5] == setParam && $0.contains(99) })
    }

    /// Slot przełączony w trakcie wysyłki: koniec wysyłki nie może zabrać Norda z powrotem,
    /// bo zmiany idą tylko do slotu aktywnego na urządzeniu.
    func testSlotChosenDuringAnUploadStaysChosen() async throws {
        let (device, transport, _) = await connected()
        let upload = Task { await device.upload(patches: [self.patch(modules: 1)], activeSlot: 0) }
        await waitUntilSending(device)
        await device.selectTargetSlot(1)
        await upload.value
        try await settle(device)
        XCTAssertEqual(device.activeSlot, 1)

        let before = transport.written.count
        device.sendParameterLive(slot: 1, area: .voice, moduleID: 1, paramIndex: 0, value: 5, variation: 0)
        try await settle(device)
        XCTAssertEqual(transport.written.count, before + 1, "gałka slotu, na który patrzy użytkownik")
    }

    /// Po błędzie komunikacji edytor wracał do pracy przy następnym obiegu pętli (do 2 s),
    /// a zmiany z tej przerwy ginęły.
    func testEditsMadeAfterACommunicationErrorArriveOnceItPasses() async throws {
        let (device, transport, _) = await connected()
        transport.refusals = 1
        device.sendVariation(slot: 0, variation: 2)
        let deadline = Date().addingTimeInterval(5)
        while device.status == .connected, Date() < deadline {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        guard case .error = device.status else { return XCTFail("odmowa ma dać błąd: \(device.status)") }

        device.syncStructure(slot: 0, patch: patch(modules: 1))
        device.sendParameterLive(slot: 0, area: .voice, moduleID: 1, paramIndex: 0, value: 42, variation: 0)
        await device.tickForTesting()
        try await settle(device)

        XCTAssertEqual(device.status, .connected)
        XCTAssertTrue(transport.commands.contains(addModule), "moduł dodany w przerwie")
        XCTAssertTrue(transport.written.contains { $0[5] == setParam && $0.contains(42) }, "gałka z przerwy")
    }

    // MARK: - The old patch still talking (#264)

    /// `0x40` from the G2: Voice, module 1, parameter 0, variation 0.
    private func knob(_ value: UInt8, slot: UInt8 = 0) -> G2Notification {
        G2Notification(slot: slot, subCommand: setParam, payload: [1, 1, 0, value, 0, 0])
    }

    /// A module with one knob in every variation.
    private func knobPatch() -> G2Patch {
        var patch = patch(modules: 1)
        patch.voiceModules[0].parameters = [10]
        patch.voiceModules[0].parameterVariations = Array(repeating: [10], count: 10)
        return patch
    }

    private func knobValue(_ state: PatchState, slot: Int = 0) -> Int? {
        state.slots[slot].voiceModules.first?.parameters.first
    }

    /// Editor and G2 connected as in the app.
    private func wired() async -> (PatchState, DeviceConnection) {
        let (device, _, _) = await connected()
        let state = PatchState()
        state.loadFromDevice(patches: Array(repeating: knobPatch(), count: 4))
        device.onSlotsDelivered = { state.slotsReachedDevice($0) }
        device.onDeviceParameterChange = { slot, area, moduleID, paramIndex, value, variation in
            state.applyDeviceParameter(slot: slot, area: area, moduleID: moduleID,
                                       paramIndex: paramIndex, value: value, variation: variation)
        }
        return (state, device)
    }

    /// A knob of the patch still in the G2 must not end up in the one just opened; once the G2 has the new patch,
    /// its knobs count again.
    func testKnobsOfTheOldPatchStayOutOfTheNewOne() async throws {
        let (state, device) = await wired()
        state.replaceSlotWholeFromFile(slot: 0, patch: knobPatch(), fileData: nil, actionName: "Load")

        device.handle(knob(77))
        device.handle(knob(78, slot: 1))
        try await Task.sleep(nanoseconds: 60_000_000)
        XCTAssertEqual(knobValue(state), 10, "the knob belongs to the patch before")
        XCTAssertEqual(knobValue(state, slot: 1), 78, "slot B still follows the G2")

        await device.upload(patches: [state.slots[0]], activeSlot: 0)
        XCTAssertEqual(knobValue(state), 10)
        device.handle(knob(79))
        try await Task.sleep(nanoseconds: 60_000_000)
        XCTAssertEqual(knobValue(state), 79, "after the upload the knobs follow the G2 again")
    }

    /// New Performance replaces all four slots, and so does undoing it.
    func testAllSlotsWaitForAWholePerformance() async {
        let (state, _) = await wired()
        state.newPerformance()
        let empty = state.slots
        for slot in 0 ..< 4 {
            state.applyDeviceVariation(slot: slot, variation: 5)
            state.applyDeviceSetting(slot: slot, moduleID: 1, paramIndex: 0, value: 99, variation: 0)
        }
        XCTAssertTrue(state.slots == empty)
        state.slotsReachedDevice(0 ..< 4)
        state.applyDeviceVariation(slot: 2, variation: 5)
        XCTAssertEqual(state.slots[2].activeVariation, 5)
    }

    /// Patches read from the G2 never wait: they are already there.
    func testSlotsReadFromTheG2FollowItAtOnce() async {
        let (state, _) = await wired()
        state.newPerformance()
        state.loadFromDevice(patches: Array(repeating: knobPatch(), count: 4))
        state.applyDeviceVariation(slot: 3, variation: 2)
        XCTAssertEqual(state.slots[3].activeVariation, 2)
    }
}
