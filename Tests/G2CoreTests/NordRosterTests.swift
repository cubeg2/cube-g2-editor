// Przydział kilku Nordów do sesji edytora (`NordRoster`).

@testable import G2Core
@testable import G2EditorCore
import XCTest

final class NordRosterTests: XCTestCase {
    private typealias Seat = NordRoster.Seat
    private let left = G2DeviceAddress.usb(bus: 1, ports: [1])
    private let right = G2DeviceAddress.usb(bus: 1, ports: [2])
    private let hub = G2DeviceAddress.usb(bus: 1, ports: [3, 4])

    private func connected(_ address: G2DeviceAddress) -> Seat {
        Seat(address: address, isLinked: true)
    }

    // MARK: - Z kim łączy się sesja

    func testWithoutNordsOnlyTheFirstSessionKeepsLooking() {
        let seats = [Seat(address: left), Seat(address: right)]
        XCTAssertEqual(NordRoster.target(for: 0, seats: seats, plugged: []), .automatic)
        XCTAssertNil(NordRoster.target(for: 1, seats: seats, plugged: []))
    }

    func testNordReturnsToItsOwnSession() {
        let seats = [Seat(address: left), Seat(address: right)]
        XCTAssertEqual(NordRoster.target(for: 0, seats: seats, plugged: [right, left]), .device(left))
        XCTAssertEqual(NordRoster.target(for: 1, seats: seats, plugged: [right, left]), .device(right))
    }

    /// Po wyłączeniu obu pierwszy wraca drugi Nord: pierwsza sesja nie może go zabrać.
    func testSessionNeverTakesANordThatBelongsToAnother() {
        let seats = [Seat(address: left), Seat(address: right)]
        XCTAssertNil(NordRoster.target(for: 0, seats: seats, plugged: [right]))
        XCTAssertEqual(NordRoster.target(for: 1, seats: seats, plugged: [right]), .device(right))
    }

    func testReplugIntoAnotherSocketGoesToTheSessionThatLostItsNord() {
        let seats = [connected(left), Seat(address: right)]
        XCTAssertEqual(NordRoster.target(for: 1, seats: seats, plugged: [left, hub]), .device(hub))
        var roster = NordRoster()
        for _ in 0 ..< 3 {
            XCTAssertEqual(roster.newcomers(seats: seats, plugged: [left, hub]), [])
        }
    }

    func testTwoSessionsWithoutNordsNeverGetTheSameOne() {
        let seats = [Seat(), Seat()]
        XCTAssertEqual(NordRoster.target(for: 0, seats: seats, plugged: [left, right]), .device(left))
        XCTAssertEqual(NordRoster.target(for: 1, seats: seats, plugged: [left, right]), .device(right))
        XCTAssertNil(NordRoster.target(for: 1, seats: seats, plugged: [left]))
    }

    // MARK: - Nowe sesje

    func testNewSessionNeedsTwoScansInARow() {
        var roster = NordRoster()
        let seats = [connected(left)]
        XCTAssertEqual(roster.newcomers(seats: seats, plugged: [left, right]), [])
        XCTAssertEqual(roster.newcomers(seats: seats, plugged: [left]), [])
        XCTAssertEqual(roster.newcomers(seats: seats, plugged: [left, right]), [])
        XCTAssertEqual(roster.newcomers(seats: seats, plugged: [left, right]), [right])
    }

    func testEveryExtraNordGetsItsOwnSession() {
        var roster = NordRoster()
        let seats = [connected(left)]
        _ = roster.newcomers(seats: seats, plugged: [left, right, hub])
        XCTAssertEqual(roster.newcomers(seats: seats, plugged: [left, right, hub]), [right, hub])
    }

    /// Jedyny Nord przełożony do innego gniazda: połączenie jeszcze nie wie, że kabel wypadł.
    func testMovedCableOfTheOnlyNordIsNotASecondNord() {
        var roster = NordRoster()
        for _ in 0 ..< 3 {
            XCTAssertEqual(roster.newcomers(seats: [connected(left)], plugged: [right]), [])
        }
        XCTAssertEqual(NordRoster.target(for: 0, seats: [Seat(address: left)], plugged: [right]), .device(right))
    }

    func testNoNewSessionsWhileConnectingOrOnTheVirtualG2() {
        var roster = NordRoster()
        let connecting = [Seat(address: left, isLinked: true, isConnecting: true)]
        let virtual = [Seat(isLinked: true, isStandIn: true)]
        for _ in 0 ..< 3 {
            XCTAssertEqual(roster.newcomers(seats: connecting, plugged: [left, right]), [])
            XCTAssertEqual(roster.newcomers(seats: virtual, plugged: [right]), [])
        }
    }

    // MARK: - Nazwy

    func testRepeatedNamesGetNumbers() {
        XCTAssertEqual(NordRoster.labels(names: ["Studio", "Live"]), ["Studio", "Live"])
        XCTAssertEqual(NordRoster.labels(names: ["Modular G2", "Modular G2 ", "Modular G2"]),
                       ["Modular G2", "Modular G2 (2)", "Modular G2 (3)"])
        XCTAssertEqual(NordRoster.labels(names: [nil, "", "G2X"]), ["Nord G2", "Nord G2 (2)", "G2X"])
        // Ktoś nazwał Norda dokładnie tak, jak my numerujemy.
        XCTAssertEqual(Set(NordRoster.labels(names: ["A", "A (2)", "A"])).count, 3)
    }

    // MARK: - Transport

    func testEmulatorTransportOpensItsOwnSocket() {
        XCTAssertEqual(EmulatorTransport(path: "/tmp/second.sock").path, "/tmp/second.sock")
        XCTAssertThrowsError(try EmulatorTransport(path: "/tmp/there-is-no-such.sock").open())
    }

    func testManagerDoesNotFallBackWhenAskedForOneNord() async {
        let manager = G2MidiManager()
        await manager.setTarget(.device(.usb(bus: 250, ports: [9, 9])))
        do {
            try await manager.connect(readPatches: false)
            XCTFail("there is no such device")
        } catch {
            guard case G2UsbError.deviceNotFound = error else { return XCTFail("\(error)") }
        }
        let address = await manager.deviceAddress
        XCTAssertNil(address)
    }
}
