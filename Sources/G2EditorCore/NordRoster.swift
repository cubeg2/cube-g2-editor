// NordRoster.swift
// Który Nord należy do której sesji edytora, gdy podłączony jest więcej niż jeden.
//
// Każda sesja (patch + połączenie + widok) zajmuje jedno „miejsce” i pamięta gniazdo USB
// swojego Norda. Bez wspólnego przydziału dwie pętle łączenia brałyby pierwszego Norda
// z brzegu — czyli tego samego — a otwarcie resetuje port, więc jedna zrywałaby drugą.
//
// Zasady → [[Docs/usb/kilka-nordow]]:
//   • Nord wraca do sesji, która miała go ostatnio (to samo gniazdo),
//   • Nord w nieznanym gnieździe trafia najpierw do sesji, która swojego straciła
//     (przełożony kabel), a nową sesję dostaje dopiero, gdy wszystkie mają swoje,
//   • nowa sesja powstaje po DWÓCH kolejnych skanach z tym samym Nordem: po włączeniu
//     i po resecie portu urządzenie na chwilę znika z listy i wraca.

import Foundation
import G2Core

public struct NordRoster: Sendable {
    /// Sesja oczami przydziału.
    public struct Seat: Equatable, Sendable {
        /// Gniazdo ostatniego Norda tej sesji.
        public var address: G2DeviceAddress?
        /// Połączona albo w trakcie łączenia.
        public var isLinked: Bool
        public var isConnecting: Bool
        /// Wirtualny G2 ze wspólnego gniazda, czyli zastępstwo za brak sprzętu.
        public var isStandIn: Bool

        public init(address: G2DeviceAddress? = nil, isLinked: Bool = false,
                    isConnecting: Bool = false, isStandIn: Bool = false)
        {
            self.address = address
            self.isLinked = isLinked
            self.isConnecting = isConnecting
            self.isStandIn = isStandIn
        }
    }

    /// Wolne Nordy z poprzedniego skanu.
    private var seen: Set<G2DeviceAddress> = []

    public init() {}

    /// Z czym ma się połączyć niepołączona sesja `index`. `nil` = na razie z niczym.
    public static func target(for index: Int, seats: [Seat], plugged: [G2DeviceAddress]) -> G2ConnectionTarget? {
        // Bez Norda pierwsza sesja szuka dalej sama, także wirtualnego G2.
        if plugged.isEmpty { return index == 0 ? .automatic : nil }
        if let own = seats[index].address, plugged.contains(own) { return .device(own) }
        let free = unclaimed(seats: seats, plugged: plugged)
        guard let turn = homeless(seats: seats, plugged: plugged).firstIndex(of: index),
              free.indices.contains(turn) else { return nil }
        return .device(free[turn])
    }

    /// Nordy, dla których trzeba założyć nowe sesje. Wołane raz na skan.
    public mutating func newcomers(seats: [Seat], plugged: [G2DeviceAddress]) -> [G2DeviceAddress] {
        // Sesja „połączona” z Nordem, którego nie ma na liście, zaraz zauważy zerwanie
        // i upomni się o wolnego — do tego czasu nie wiadomo, czy wolny jest nowy.
        let settled = !seats.contains { seat in
            seat.isConnecting || seat.isStandIn
                || (seat.isLinked && !(seat.address.map(plugged.contains) ?? false))
        }
        guard settled else {
            seen = []
            return []
        }
        let free = Self.unclaimed(seats: seats, plugged: plugged)
            .dropFirst(Self.homeless(seats: seats, plugged: plugged).count)
        let confirmed = free.filter(seen.contains)
        seen = Set(free)
        return confirmed
    }

    /// Nazwy do menu: nazwa z Synth Settings, a powtórzone dostają numer.
    public static func labels(names: [String?]) -> [String] {
        let base = names.map { name -> String in
            let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return trimmed.isEmpty ? "Nord G2" : trimmed
        }
        var used: Set<String> = []
        return base.map { name in
            var label = name
            var number = 2
            while used.contains(label) {
                label = "\(name) (\(number))"
                number += 1
            }
            used.insert(label)
            return label
        }
    }

    private static func unclaimed(seats: [Seat], plugged: [G2DeviceAddress]) -> [G2DeviceAddress] {
        let claimed = Set(seats.compactMap(\.address))
        return plugged.filter { !claimed.contains($0) }
    }

    /// Niepołączone sesje, których Norda nie ma w żadnym gnieździe.
    private static func homeless(seats: [Seat], plugged: [G2DeviceAddress]) -> [Int] {
        seats.indices.filter { index in
            !seats[index].isLinked && !(seats[index].address.map(plugged.contains) ?? false)
        }
    }
}

/// Co robi edytor, gdy zobaczy kolejnego Norda — Settings ▸ Connection.
public enum ExtraNordMode: String, CaseIterable, Sendable {
    /// Jedno okno; Norda wybiera się w menu na początku górnego paska (domyślne).
    case sameWindow
    /// Każdy kolejny Nord dostaje od razu własne okno.
    case ownWindow

    public static let storageKey = "g2_extra_nord_mode"

    public var title: String {
        switch self {
        case .sameWindow: "Show all G2s in one window"
        case .ownWindow: "Open a window for each G2"
        }
    }

    public static var stored: ExtraNordMode {
        UserDefaults.standard.string(forKey: storageKey).flatMap(ExtraNordMode.init) ?? .sameWindow
    }
}
