import Foundation
import G2Core

/// Serializowalna reprezentacja modułów i kabli kopiowanych między patchami.
public struct G2ClipboardContent: Codable {
    public struct ClipModule: Codable {
        public var typeID: Int
        public var column: Int
        public var row: Int
        public var parameters: [Int]
        public var parameterVariations: [[Int]]
        public var modes: [Int]
        public var label: String
        public var color: UInt8
        /// Oryginalne ID jest potrzebne do remapowania końców kabli przy wklejaniu.
        public var originalID: Int
        /// Treść wpisu modułu z sekcji 0x5B (własne podpisy parametrów, widok SeqNote);
        /// `nil`, gdy moduł go nie ma. Schowek sprzed 2026-10-23 tego pola nie zna — opcjonalne.
        public var labelData: [UInt8]?

        public init(typeID: Int, column: Int, row: Int, parameters: [Int],
                    parameterVariations: [[Int]], modes: [Int], label: String,
                    color: UInt8, originalID: Int, labelData: [UInt8]? = nil)
        {
            self.typeID = typeID
            self.column = column
            self.row = row
            self.parameters = parameters
            self.parameterVariations = parameterVariations
            self.modes = modes
            self.label = label
            self.color = color
            self.originalID = originalID
            self.labelData = labelData
        }
    }

    public struct ClipCable: Codable {
        /// ID modułu źródłowego przed remapowaniem.
        public var fromModule: Int
        public var fromConnector: Int
        /// ID modułu docelowego przed remapowaniem.
        public var toModule: Int
        public var toConnector: Int
        /// Surowa wartość `CableColor` zapisywana w JSON.
        public var cableColor: Int
        /// Kierunek połączenia (`linkType` w formacie G2) — patrz `G2Cable.sourceIsOutput`.
        public var sourceIsOutput: Bool

        public init(fromModule: Int, fromConnector: Int, toModule: Int,
                    toConnector: Int, cableColor: Int, sourceIsOutput: Bool = true)
        {
            self.fromModule = fromModule
            self.fromConnector = fromConnector
            self.toModule = toModule
            self.toConnector = toConnector
            self.cableColor = cableColor
            self.sourceIsOutput = sourceIsOutput
        }

        /// Własny dekoder wyłącznie po to, by schowek zapisany przed dodaniem
        /// `sourceIsOutput` (2026-09-03) nadal dawał się wkleić — syntezowany
        /// `Codable` wymaga obecności klucza i zignorowałby wartość domyślną.
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            fromModule = try c.decode(Int.self, forKey: .fromModule)
            fromConnector = try c.decode(Int.self, forKey: .fromConnector)
            toModule = try c.decode(Int.self, forKey: .toModule)
            toConnector = try c.decode(Int.self, forKey: .toConnector)
            cableColor = try c.decode(Int.self, forKey: .cableColor)
            sourceIsOutput = try c.decodeIfPresent(Bool.self, forKey: .sourceIsOutput) ?? true
        }
    }

    public var modules: [ClipModule]
    public var cables: [ClipCable]

    public init(modules: [ClipModule], cables: [ClipCable]) {
        self.modules = modules
        self.cables = cables
    }
}

// MARK: - Budowa zawartości schowka

public extension G2ClipboardContent {
    /// Moduły o podanych numerach wraz z kablami, które biegną WYŁĄCZNIE między nimi —
    /// kabel wychodzący poza kopiowaną grupę nie miałby po wklejeniu drugiego końca.
    ///
    /// Jedno miejsce dla kopiowania (menu pod prawym przyciskiem, Edit ▸ Copy) i duplikowania
    /// (`PatchState.duplicateModules`).
    /// `labels` — sekcja 0x5B obszaru: podpisy kopiowanych modułów jadą z nimi.
    static func make(modules: [G2Module], cables: [G2Cable], ids: Set<Int>,
                     labels: G2ModuleLabelSection? = nil) -> G2ClipboardContent?
    {
        let picked = modules.filter { ids.contains($0.id) }
        guard !picked.isEmpty else { return nil }

        let inner = cables.filter { ids.contains($0.fromModule) && ids.contains($0.toModule) }
        let labelData = Dictionary((labels?.entries ?? []).map { ($0.moduleID, $0.content) },
                                   uniquingKeysWith: { first, _ in first })
        return G2ClipboardContent(
            modules: picked.map { module in
                ClipModule(typeID: module.typeID,
                           column: module.column,
                           row: module.row,
                           parameters: module.parameters,
                           parameterVariations: module.parameterVariations,
                           modes: module.modes,
                           label: module.label,
                           color: module.color,
                           originalID: module.id,
                           labelData: labelData[module.id])
            },
            cables: inner.map { cable in
                ClipCable(fromModule: cable.fromModule,
                          fromConnector: cable.fromConnector,
                          toModule: cable.toModule,
                          toConnector: cable.toConnector,
                          cableColor: Int(cable.color.rawValue),
                          sourceIsOutput: cable.sourceIsOutput)
            }
        )
    }
}
