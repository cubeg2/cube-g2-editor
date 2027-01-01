// SlotSelectionFromDeviceTests.swift
// Slot selection changed on the G2's front panel reaches the document,
// so the Performance settings tab follows the Nord like the slot buttons do.

@testable import G2Core
@testable import G2EditorCore
import XCTest

@MainActor
final class SlotSelectionFromDeviceTests: XCTestCase {
    /// Performance header as the Nord sends it after a front-panel change:
    /// name with terminator, then section 0x11 (same layout as in `.prf2`).
    private func headerPayload(enabled: [Bool], keyboard: [Bool]) -> [UInt8] {
        var body: [UInt8] = [0x5A, 0xA0, 0x00, 120, 0x00, 0x00, 0x00, 0x00]
        for index in 0 ..< 4 {
            body += Array("Slot\(index)".utf8) + [0]
            body += [enabled[index] ? 1 : 0, keyboard[index] ? 1 : 0, 0, 0, 0, 0, 127, 0, 0, 0]
        }
        let section = [0x11, UInt8((body.count >> 8) & 0xFF), UInt8(body.count & 0xFF)] + body
        return Array("Perf".utf8) + [0] + section
    }

    private func header(enabled: [Bool], keyboard: [Bool]) -> G2Notification {
        G2Notification(slot: 0, subCommand: G2UsbProtocol.subPerformanceNameResponse,
                       payload: headerPayload(enabled: enabled, keyboard: keyboard))
    }

    /// Keyboard moved to slot D on the Nord: the document hears about it (reported 2026-11-29 —
    /// the top bar followed, the Performance tab kept the old keyboard slot).
    func testFrontPanelKeyboardChangeReachesTheDocument() {
        let device = DeviceConnection()
        var reported: [([Bool], [Bool])] = []
        device.onSlotSelectionEdited = { reported.append(($0, $1)) }
        let all = [true, true, true, true]

        device.handle(header(enabled: all, keyboard: [false, false, true, false]))
        device.handle(header(enabled: all, keyboard: [false, false, false, true]))

        XCTAssertEqual(reported.last?.0, all)
        XCTAssertEqual(reported.last?.1, [false, false, false, true])
    }

    /// A header that only changes something else (name, tempo) leaves the document alone.
    func testHeaderWithTheSameSelectionReportsNothingNew() {
        let device = DeviceConnection()
        var count = 0
        device.onSlotSelectionEdited = { _, _ in count += 1 }
        let selection = header(enabled: [true, false, false, false], keyboard: [true, false, false, false])

        device.handle(selection)
        let afterFirst = count
        device.handle(selection)

        XCTAssertEqual(count, afterFirst)
    }
}
