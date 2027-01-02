// G2ButtonNames.swift
// Names on the buttons of mixers, switches and constants ("Kick" instead of "Ch 1").
//
// They sit in section 0x5B of an area, in the entry of the module (`G2ModuleLabelSection`): for every
// parameter with a name `[1][1 + 7 · n][parameter]` and n names of 7 characters, filled up with zeros.
// n is 1 for a button and the number of positions for a switch. All 19 module types found in some
// 5000 patches are like this.

import Foundation

public struct G2ButtonNames: Equatable, Sendable {
    public static let nameLength = 7

    /// Parameters with names of their own, by module type: channel buttons, switches and "M" buttons.
    private static let parameters: [Int: [Int]] = [
        15: [0], 36: [0], 50: [1], 76: [0], 78: [0], 79: [0], 88: [0], 90: [0], 100: [0],
        123: [4, 5, 6, 7], 140: [4, 5, 6, 7], 161: Array(8 ... 15), 184: [1], 185: [1],
        186: [0], 187: [0], 188: [1], 194: [1, 3], 195: [1], 204: [2],
    ]

    public static func hasNames(typeID: Int) -> Bool {
        parameters[typeID] != nil
    }

    public let typeID: Int
    private var names: [Int: [String]]

    /// Names of a module; what the entry does not hold (or holds in another layout) is as printed on the panel.
    /// `nil` when modules of this type have no names to change.
    public init?(typeID: Int, content: [UInt8]? = nil) {
        guard let parameters = Self.parameters[typeID], let ui = ModuleUIDatabase.shared.uiDef(forID: typeID)
        else { return nil }
        self.typeID = typeID
        names = [:]
        for parameter in parameters {
            if let button = ui.buttonsText.first(where: { $0.codeRef == parameter }) {
                names[parameter] = [button.text]
            } else if let radio = ui.buttonsRadio.first(where: { $0.codeRef == parameter }) {
                names[parameter] = Array(radio.buttonLabels.prefix(radio.buttonCount))
            }
        }
        guard !names.isEmpty else { return nil }
        read(content ?? [])
    }

    private mutating func read(_ content: [UInt8]) {
        var start = 0
        while start + 2 < content.count {
            let end = start + 2 + Int(content[start + 1])
            guard content[start] == 1, end > start + 2, end <= content.count else { return }
            let parameter = Int(content[start + 2])
            let bytes = Array(content[(start + 3) ..< end])
            if let count = names[parameter]?.count, bytes.count == count * Self.nameLength {
                names[parameter] = (0 ..< count).map { position in
                    Self.text(bytes[(position * Self.nameLength) ..< ((position + 1) * Self.nameLength)])
                }
            }
            start = end
        }
    }

    /// The names of a parameter, in the order of its values; `nil` when it has none.
    public func names(of parameter: Int) -> [String]? {
        names[parameter]
    }

    /// An empty name brings back the one printed on the panel.
    public mutating func setName(_ name: String, parameter: Int, position: Int) {
        guard let count = names[parameter]?.count, (0 ..< count).contains(position) else { return }
        let clean = Self.clean(name)
        names[parameter]?[position] = clean.isEmpty
            ? G2ButtonNames(typeID: typeID)?.names[parameter]?[position] ?? ""
            : clean
    }

    /// What fits in a patch: 7 characters of ISO Latin 1 ("Łąka" → "Laka").
    public static func clean(_ name: String) -> String {
        String(G2ModuleName.sanitized(name).trimmingCharacters(in: .whitespaces).prefix(nameLength))
    }

    /// The entry of section 0x5B.
    public var content: [UInt8] {
        names.sorted { $0.key < $1.key }.flatMap { parameter, names in
            [1, UInt8(1 + names.count * Self.nameLength), UInt8(parameter)] + names.flatMap { name in
                let bytes = G2ModuleName.latin1Bytes(name).prefix(Self.nameLength)
                return bytes + Array(repeating: 0, count: Self.nameLength - bytes.count)
            }
        }
    }

    private static func text(_ bytes: ArraySlice<UInt8>) -> String {
        let printable = bytes.prefix { $0 != 0 }.filter { $0 >= 0x20 && !(0x7F ... 0x9F).contains($0) }
        return String(String.UnicodeScalarView(printable.map { Unicode.Scalar($0) }))
    }
}

public extension G2Patch {
    /// Names on the buttons of a module; `nil` when its type has none.
    func buttonNames(of module: G2Module, in area: PatchArea) -> G2ButtonNames? {
        guard G2ButtonNames.hasNames(typeID: module.typeID) else { return nil }
        return G2ButtonNames(typeID: module.typeID, content: labelContent(moduleID: module.id, in: area))
    }

    /// The entry of a module in section 0x5B.
    func labelContent(moduleID: Int, in area: PatchArea) -> [UInt8]? {
        moduleLabels(in: area)?.entries.first { $0.moduleID == moduleID }?.content
    }

    /// Puts the entry of a module in its place; `nil` takes it out. A section that cannot be read stays as it is.
    mutating func setLabelContent(_ content: [UInt8]?, moduleID: Int, in area: PatchArea) {
        guard let content else {
            guard var section = moduleLabels(in: area) else { return }
            section.entries.removeAll { $0.moduleID == moduleID }
            moduleCustomData[area.rawValue] = section.raw
            return
        }
        addModuleLabels([.init(moduleID: moduleID, content: content)], idMap: [moduleID: moduleID], in: area)
    }

    /// After a module was replaced by another type: names go along in their order, other entries are of no use.
    mutating func carryButtonNames(moduleID: Int, from oldTypeID: Int, in area: PatchArea) {
        guard let old = labelContent(moduleID: moduleID, in: area),
              let module = modules(in: area).first(where: { $0.id == moduleID }), module.typeID != oldTypeID
        else { return }
        guard var new = G2ButtonNames(typeID: module.typeID),
              let before = G2ButtonNames(typeID: oldTypeID, content: old), let printed = G2ButtonNames(typeID: oldTypeID)
        else {
            setLabelContent(nil, moduleID: moduleID, in: area)
            return
        }
        new.takeNames(from: before, notIn: printed)
        setLabelContent(new.content, moduleID: moduleID, in: area)
    }
}

private extension G2ButtonNames {
    /// Every button or position in order, as one list.
    var places: [(parameter: Int, position: Int)] {
        names.keys.sorted().flatMap { parameter in
            names[parameter, default: []].indices.map { (parameter, $0) }
        }
    }

    mutating func takeNames(from old: G2ButtonNames, notIn printed: G2ButtonNames) {
        for (place, source) in zip(places, old.places) {
            let name = old.names[source.parameter]?[source.position] ?? ""
            if name != printed.names[source.parameter]?[source.position] {
                setName(name, parameter: place.parameter, position: place.position)
            }
        }
    }
}
