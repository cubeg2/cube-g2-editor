// EditsInAnotherSlotTests.swift
// Edits of a slot the G2 is not on (#266): they used to be dropped without a word, so the editor showed one patch
// and the G2 played another.

import CLibUsb
@testable import G2Core
@testable import G2EditorCore
import XCTest

/// Accepts everything and remembers it.
private final class RecordingTransport: G2Transport {
    var queue: [[UInt8]] = []
    var written: [[UInt8]] = []

    func open() throws {}
    func close() {}

    func write(_ frame: inout [UInt8], endpoint _: UInt8, timeout _: UInt32) -> (code: Int32, length: Int32) {
        written.append(frame)
        guard frame[5] != 0x40, frame[5] != 0x43, frame[5] != 0x2F else { return (0, Int32(frame.count)) }
        let body: [UInt8] = frame[5] == 0x37
            ? [0x01, 0x08, 0x40, 0x36, frame[6] & 0x03, 0x03]
            : [0x01, 0x0C, 0x00, 0x7F]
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
        for (index, byte) in packet.enumerated() {
            buffer[index] = byte
        }
        return (0, Int32(packet.count))
    }

    func clearHalt(endpoint _: UInt8) -> Int32 {
        0
    }

    func describeEndpoints() -> String {
        "recording"
    }

    var commands: [UInt8] {
        written.map { $0[5] }
    }
}

@MainActor
final class EditsInAnotherSlotTests: XCTestCase {
    private let selectSlot: UInt8 = 0x09
    private let slotSelection: UInt8 = 0x07
    private let addModule: UInt8 = 0x30
    private let deleteModule: UInt8 = 0x32
    private let setParam: UInt8 = 0x40
    private let parameterFocus: UInt8 = 0x2F
    private let patchDescription: UInt8 = 0x21
    private let selectVariation: UInt8 = 0x6A

    private func connected() async -> (DeviceConnection, RecordingTransport) {
        let transport = RecordingTransport()
        let manager = G2MidiManager()
        await manager.attachTransportForTesting(transport, connected: true)
        return (DeviceConnection(connectedTo: manager), transport)
    }

    private func patch(modules: Int) -> G2Patch {
        var patch = G2Patch()
        patch.voiceModules = (1 ... modules).map { G2Module(id: $0, typeID: 4, area: .voice) }
        return patch
    }

    private func settle(_ device: DeviceConnection) async throws {
        await device.awaitStructureSyncForTesting()
        try await Task.sleep(nanoseconds: 300_000_000)
        await device.awaitStructureSyncForTesting()
    }

    /// A held arrow next to Voices: the G2 used to get every number on the way and went silent at each one.
    func testAHeldVoicesArrowSendsOnlyWhereItStopped() async throws {
        let (device, transport) = await connected()
        for voices in 2 ... 9 {
            var description = G2PatchDescription()
            description.voices = voices
            device.sendPatchDescription(slot: 0, description: description)
        }
        XCTAssertFalse(transport.commands.contains(patchDescription), "the picking may still go on")
        try await Task.sleep(for: .seconds(1))

        let sent = transport.written.filter { $0[5] == patchDescription }
        XCTAssertEqual(sent.count, 1)
        var last = G2PatchDescription()
        last.voices = 9
        let body = try PatchParser.descriptionSectionBody(last)
        XCTAssertEqual(sent.first.map { Array($0.dropFirst(8).prefix(body.count)) }, body)
    }

    /// The fader and the Mutator play a tenth sound, which the description cannot name: the G2 went to variation 1
    /// and its knobs no longer moved those on the screen.
    func testVoicesKeepTheSoundOfTheFader() async throws {
        let (device, transport) = await connected()
        var description = G2PatchDescription()
        description.variation = G2Patch.mutatorVariation
        device.sendPatchDescription(slot: 0, description: description)
        try await Task.sleep(for: .seconds(1))
        let sent = transport.written.filter { [patchDescription, selectVariation].contains($0[5]) }
        XCTAssertEqual(sent.map { $0[5] }, [patchDescription, selectVariation])
        XCTAssertEqual(sent.last?[6], UInt8(G2Patch.mutatorVariation))
    }

    func testTheVoicesOfASlotGoOutBeforeTheG2LeavesIt() async {
        let (device, transport) = await connected()
        device.sendPatchDescription(slot: 0, description: G2PatchDescription())
        await device.selectTargetSlot(3)
        let order = transport.commands.filter { [patchDescription, selectSlot].contains($0) }
        XCTAssertEqual(order, [patchDescription, selectSlot])
    }

    /// The click that puts modules into slot D also moves the focus there; the G2 hears of the focus a moment later.
    func testAnEditMadeBeforeTheG2ChangedSlotsFollowsTheChange() async throws {
        let (device, transport) = await connected()
        device.syncStructure(slot: 3, patch: patch(modules: 1))
        device.sendParameterLive(slot: 3, area: .voice, moduleID: 1, paramIndex: 0, value: 42, variation: 0)
        XCTAssertTrue(transport.written.isEmpty, "not before the G2 is on that slot")

        await device.selectTargetSlot(3)
        try await settle(device)
        let selected = try XCTUnwrap(transport.commands.firstIndex(of: selectSlot))
        let added = try XCTUnwrap(transport.commands.firstIndex(of: addModule), "the module never reached the G2")
        let value = try XCTUnwrap(transport.written.lastIndex { $0[5] == setParam && $0.contains(42) })
        XCTAssertLessThan(selected, added)
        XCTAssertLessThan(added, value)
        XCTAssertEqual(device.heldEditCountForTesting, 0)
    }

    /// A knob of a global page may belong to a slot that is not selected: the G2 takes it all the same.
    func testAKnobOfAnotherSlotGoesOutAtOnce() async throws {
        let (device, transport) = await connected()
        device.sendParameterLive(slot: 1, area: .voice, moduleID: 1, paramIndex: 0, value: 42, variation: 0)
        device.sendPatchSetting(slot: 2, moduleID: 1, paramIndex: 7, value: 43, variation: 0)
        try await settle(device)
        XCTAssertEqual(transport.written.map { $0[3] & 0x03 }, [1, 2])
        XCTAssertEqual(transport.commands, [setParam, setParam], "no change of slots on the way")
        XCTAssertEqual(device.activeSlot, 0)
    }

    /// One click reports the module twice (the knob, then the module): the G2 hears of it once.
    func testAClickPutsTheModuleInFocusOnce() async throws {
        let (device, transport) = await connected()
        device.sendParameterFocus(slot: 0, area: .voice, moduleID: 4, paramIndex: 0)
        device.sendParameterFocus(slot: 0, area: .voice, moduleID: 4, paramIndex: 2)
        try await settle(device)
        XCTAssertEqual(transport.commands, [parameterFocus])
        XCTAssertEqual(transport.written.first.map { Array($0[6 ... 9]) }, [0, 1, 4, 2])
    }

    /// A new module is in focus at once, but the G2 has to get the module first.
    func testTheFocusFollowsANewModule() async throws {
        let (device, transport) = await connected()
        device.syncStructure(slot: 0, patch: patch(modules: 1))
        device.sendParameterFocus(slot: 0, area: .voice, moduleID: 1, paramIndex: 0)
        try await settle(device)
        let added = try XCTUnwrap(transport.commands.firstIndex(of: addModule))
        let focused = try XCTUnwrap(transport.commands.firstIndex(of: parameterFocus))
        XCTAssertLessThan(added, focused)
    }

    /// Nothing to turn in a module without parameters, and nothing at all in a deleted one.
    func testModulesWithoutParametersAreNotPutInFocus() async throws {
        let (device, transport) = await connected()
        let shown = patch(modules: 1)
        device.patchForSlot = { _ in shown }
        device.sendParameterFocus(slot: 0, area: .voice, moduleID: 1, paramIndex: 0)
        try await settle(device)
        device.sendParameterFocus(slot: 0, area: .voice, moduleID: 9, paramIndex: 0)
        try await settle(device)
        XCTAssertFalse(transport.commands.contains(parameterFocus))
    }

    /// From a pack of `0x40` behind one header the G2 takes the first change only (#267).
    func testManyKnobsAtOnceGoOneByOne() async throws {
        let (device, transport) = await connected()
        let changes = (1 ... 5).map { G2ParameterChange(area: .voice, moduleID: $0, paramIndex: 0, value: 60 + $0) }
        device.sendParametersLive(slot: 0, changes: changes, variation: 0)
        try await settle(device)
        XCTAssertEqual(transport.commands, Array(repeating: setParam, count: 5))
        XCTAssertEqual(transport.written.map { $0[9] }, [61, 62, 63, 64, 65])
        XCTAssertEqual(Set(transport.written.map(\.count)).count, 1, "one change in each frame")
    }

    /// The shown slot is edited as before: nothing waits, nothing goes twice.
    func testTheFocusedSlotDoesNotWait() async throws {
        let (device, transport) = await connected()
        device.syncStructure(slot: 0, patch: patch(modules: 1))
        XCTAssertEqual(device.heldEditCountForTesting, 0)
        try await settle(device)
        XCTAssertEqual(transport.commands.count(where: { $0 == addModule }), 1)
    }

    /// A whole patch sent to the slot carries everything: what waited for it must not follow.
    func testAWholePatchReplacesWhatWaited() async throws {
        let (device, transport) = await connected()
        device.syncStructure(slot: 1, patch: patch(modules: 2))
        await device.upload(patches: [patch(modules: 5)], activeSlot: 1, firstSlot: 1)
        try await settle(device)
        XCTAssertFalse(transport.commands.contains(addModule))
        XCTAssertFalse(transport.commands.contains(deleteModule))
    }

    /// ⌘Z of a change in B while A is shown: B comes to the front and the G2 takes the change back as well.
    func testUndoInAnotherSlotShowsItAndReachesTheG2() async throws {
        let (device, transport) = await connected()
        let state = PatchState()
        state.newPerformance()
        state.onLiveStructureChange = { device.syncStructure(slot: $0, patch: $1) }
        state.selectedSlot = 1
        await device.selectTargetSlot(1)
        state.addModule(typeID: 4, area: .voice)
        try await settle(device)
        XCTAssertTrue(transport.commands.contains(addModule))
        state.selectedSlot = 0
        await device.selectTargetSlot(0)

        state.undo()
        XCTAssertEqual(state.selectedSlot, 1)
        XCTAssertTrue(state.slots[1].voiceModules.isEmpty)
        XCTAssertTrue(state.takeFocusMovedByHistory())
        XCTAssertFalse(state.takeFocusMovedByHistory(), "asked once")
        await device.selectTargetSlot(1, wakesSilentSlot: false)
        try await settle(device)
        XCTAssertTrue(transport.commands.contains(deleteModule), "the G2 kept the undone module")

        state.redo()
        XCTAssertEqual(state.selectedSlot, 1)
        XCTAssertFalse(state.takeFocusMovedByHistory(), "the slot was already shown")
    }

    /// Undo leads to a muted slot: it stays muted. A click on it switches it on, as before.
    func testUndoDoesNotWakeAMutedSlot() async {
        let (device, transport) = await connected()
        await device.setPlayingSlots([true, false, false, false])
        transport.written = []
        await device.selectTargetSlot(1, wakesSilentSlot: false)
        XCTAssertFalse(transport.commands.contains(slotSelection))
        XCTAssertTrue(transport.commands.contains(selectSlot))
    }
}
