// NotificationMailbox.swift
// Skrzynka na powiadomienia Norda między aktorem USB a głównym wątkiem.
//
// Do 2026-12-23 była tu kolejka na 32 pozycje, która przy zajętym głównym wątku wyrzucała
// najstarsze — razem z gałkami i wskaźnikami ginęła też zmiana slotu, wariacji albo patcha (#237).

import Foundation
import G2Core

/// Gałki i wskaźniki zajmują po jednym miejscu — nowa wartość zastępuje poprzednią, więc zaległość
/// nie rośnie i ekran nie odtwarza ruchu sprzed sekund. Pozostałe powiadomienia czekają wszystkie.
/// Kolejność zostaje.
final class NotificationMailbox: @unchecked Sendable {
    private struct Key: Hashable {
        let slot: UInt8
        let subCommand: UInt8
        /// Parametr i wariacja; puste dla wskaźników.
        let address: [UInt8]
    }

    private let lock = NSLock()
    private var order = 0
    private var latest: [Key: (order: Int, note: G2Notification)] = [:]
    private var events: [(order: Int, note: G2Notification)] = []

    func add(_ note: G2Notification) {
        lock.withLock {
            order += 1
            if let key = Self.key(of: note) {
                latest[key] = (order, note)
            } else {
                events.append((order, note))
            }
        }
    }

    /// Wszystko, co czeka, w kolejności nadania.
    func takeAll() -> [G2Notification] {
        lock.withLock {
            let waiting = (events + latest.values).sorted { $0.order < $1.order }
            events.removeAll(keepingCapacity: true)
            latest.removeAll(keepingCapacity: true)
            return waiting.map(\.note)
        }
    }

    private static func key(of note: G2Notification) -> Key? {
        switch note.subCommand {
        case G2UsbProtocol.subResponseVolumeData, G2UsbProtocol.subResponseLedData:
            return Key(slot: note.slot, subCommand: note.subCommand, address: [])
        case G2UsbProtocol.subResponseParamChange:
            // Obszar, moduł, parametr, [wartość], wariacja — patrz `decodeParamChange`.
            guard note.payload.count >= 5 else { return nil }
            return Key(slot: note.slot, subCommand: note.subCommand,
                       address: Array(note.payload[0 ..< 3]) + [note.payload[4]])
        default:
            return nil
        }
    }
}
