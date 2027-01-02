// G2ValueEntry.swift
// Wartość wpisana z klawiatury („0.5 s", „1.2k", „Off") → pozycja gałki.
//
// Nie odwracamy funkcji tekstu parametru — przechodzimy po wszystkich pozycjach gałki,
// formatujemy każdą tak samo jak kanwa i bierzemy tę, której tekst leży najbliżej
// wpisanego. Wynik zawsze zgadza się więc z tym, co widać na module. Życzenie z forum
// electro-music, wątek 6195.

import Foundation

public enum G2ValueEntry {
    /// Pozycja gałki z `range`, która najlepiej odpowiada wpisanemu tekstowi.
    ///
    /// - `(64)` — surowa pozycja, tak jak pokazuje ją dymek gałki.
    /// - Tekst identyczny z napisem którejś pozycji (bez spacji i wielkości liter) — ta pozycja.
    /// - Liczba z jednostką — najbliższa pozycja w tej samej jednostce („500ms" trafi w „0.5s").
    /// - Sama liczba — w jednostce, którą gałka pokazuje teraz (`current`).
    ///
    /// Przecinek liczy się jak kropka („0,5"). `nil`, gdy tekst nie pasuje
    /// do niczego: także z dopiskami („abc12", „1.2.3") i z liczbą poza skalą gałki.
    public static func value(for input: String, current: Int, in range: ClosedRange<Int>,
                             text: (Int) -> String) -> Int?
    {
        let typed = input.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        if typed.hasPrefix("("), typed.hasSuffix(")"),
           let raw = Int(typed.dropFirst().dropLast().trimmingCharacters(in: .whitespaces))
        {
            return range.contains(raw) ? raw : nil
        }

        let texts = range.map { (value: $0, text: text($0)) }
        let key = compact(typed)
        if let exact = texts.first(where: { compact($0.text) == key }) {
            return exact.value
        }

        guard var wanted = Reading(typed),
              wanted.before.isEmpty || texts.contains(where: { Reading($0.text)?.before == wanted.before }),
              wanted.after.isEmpty || texts.contains(where: { Reading($0.text)?.after.isEmpty == false })
        else { return nil }
        if wanted.unit == .none, let shown = Reading(text(current)) {
            wanted.number *= shown.scale
            wanted.unit = shown.unit
        }
        let candidates = texts.compactMap { item -> (value: Int, number: Double)? in
            guard let reading = Reading(item.text), reading.unit == wanted.unit else { return nil }
            return (item.value, reading.number)
        }
        guard let nearest = candidates.min(by: { abs($0.number - wanted.number) < abs($1.number - wanted.number) })
        else { return nil }
        // Past the end of the scale by more than its last step: not a value of this knob.
        let numbers = Set(candidates.map(\.number)).sorted()
        if let low = numbers.first, let high = numbers.last {
            let lastStep = numbers.count > 1 ? high - numbers[numbers.count - 2] : 0
            let firstStep = numbers.count > 1 ? numbers[1] - low : 0
            guard wanted.number <= high + lastStep, wanted.number >= low - firstStep else { return nil }
        }
        return nearest.value
    }

    /// What a knob lets you type: the characters of its own readings, digits, and the units it shows.
    public struct Filter: Equatable {
        private let characters: Set<Character>
        private let maxLength: Int

        /// The typed text without the characters this knob never uses.
        public func cleaned(_ typed: String) -> String {
            String(typed.filter { characters.contains(Character($0.lowercased())) }.prefix(maxLength))
        }

        fileprivate init(texts: [String]) {
            // The minus is always taken: without it "-5" would quietly become 5.
            var characters = Set("0123456789()-., ")
            for text in texts { characters.formUnion(text.lowercased()) }
            let units = texts.compactMap { Reading($0)?.unit }
            if units.contains(.time) { characters.formUnion("ms") }
            if units.contains(.frequency) { characters.formUnion("khz") }
            self.characters = characters
            let hasUnits = units.contains(.time) || units.contains(.frequency)
            maxLength = max(texts.map(\.count).max() ?? 0, hasUnits ? 9 : 5)
        }
    }

    public static func filter(in range: ClosedRange<Int>, text: (Int) -> String) -> Filter {
        Filter(texts: range.map(text))
    }

    private static func compact(_ text: String) -> String {
        text.filter { !$0.isWhitespace }.lowercased()
    }

    /// Rodzaj jednostki — porównujemy tylko pozycje tego samego rodzaju.
    private enum Unit: Equatable {
        case none, time, frequency, other(String)
    }

    /// Liczba z tekstu w jednostce podstawowej (sekundy, herce) i rodzaj tej jednostki.
    /// Liczy się pierwsza liczba: oscylator pisze „-12  +0" (półtony i odstrojenie).
    private struct Reading {
        var number: Double
        var unit: Unit
        /// Mnożnik, którym napis przeszedł na jednostkę podstawową („m" = 0.001).
        let scale: Double
        /// What stands around the number, without spaces.
        let before: String
        let after: String

        init?(_ text: String) {
            // Bez `\d*\.?\d+`: na macOS 27 `range(of:options: .regularExpression)` z tym
            // wzorcem nie znajdował liczb bez kropki („500ms", „880", „1Hz") — bug-history #214.
            let pattern = #"[-+]?(?:\d+\.?\d*|\.\d+)\s*[A-Za-z%]*"#
            guard let match = text.range(of: pattern, options: .regularExpression) else { return nil }
            let found = String(text[match])
            let digits = found.prefix { "+-.0123456789".contains($0) }
            // SeqVal w Uni pisze połówkę samą kropką („16.” = 16,5).
            guard var number = Double(digits) else { return nil }
            if found.hasSuffix(".") { number += 0.5 }
            let suffix = found.dropFirst(digits.count).trimmingCharacters(in: .whitespaces).lowercased()
            // Wyświetlacze modułów piszą milisekundy jako „m", a kiloherce jako „k" albo „kHz".
            let (unit, scale): (Unit, Double) = switch suffix {
            case "": (.none, 1)
            case "m", "ms": (.time, 0.001)
            case "s": (.time, 1)
            case "hz": (.frequency, 1)
            case "k", "khz": (.frequency, 1000)
            default: (.other(suffix), 1)
            }
            self.number = number * scale
            self.unit = unit
            self.scale = scale
            before = compact(String(text[..<match.lowerBound]))
            let rest = text[match.upperBound...]
            // "1.2.3": the rest belongs to the same broken number.
            if rest.hasPrefix(".") { return nil }
            after = compact(String(rest))
        }
    }
}
