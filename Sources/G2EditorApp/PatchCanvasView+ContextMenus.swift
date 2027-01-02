import G2Core
import G2EditorCore
import SwiftUI

// Menu kontekstowe parametru, kabla i tła patcha — trzy z czterech menu, które
// instrukcja Clavii opisuje na stronach 68–71. Czwarte (menu modułu) siedzi
// w `PatchCanvasView+Commands.swift`, bo istniało tam wcześniej.

extension PatchCanvasView {
    // MARK: - Parameter popup (instrukcja, str. 70)

    func parameterMenuItems(for hit: ParamHoverHit) -> some View {
        Group {
            Text(parameterMenuTitle(hit))

            Divider()

            switchValueItems(for: hit)

            // To samo pole co dwuklik na gałce — tu, żeby dało się je znaleźć bez zgadywania.
            if hit.isKnob {
                Button("Enter Value…") {
                    beginValueEntry(moduleID: hit.moduleID, paramIndex: hit.paramIndex)
                }
            }

            editNameItem(for: hit)

            Button("Default Value") {
                guard let value = defaultValue(for: hit) else { return }
                onParameterChange?(hit.moduleID, hit.paramIndex, value)
            }
            .disabled(defaultValue(for: hit) == nil)

            sameValueButton(for: hit)

            if canAssignMorph(hit) {
                morphAssignButton(for: hit)
            }
            if !hit.usesModes {
                copyToVariationMenu([(hit.moduleID, hit.paramIndex)])
            }
            variationLockButton(for: hit)

            Divider()

            parameterAssignMenu(for: hit, global: false)
            parameterAssignMenu(for: hit, global: true)
            midiControllerMenu(for: hit)

            Divider()

            manualMenuItem(for: hit.moduleID)
        }
    }

    /// Także w menu kontrolek — na gęstym panelu trudno trafić obok nich w sam moduł.
    @ViewBuilder
    func manualMenuItem(for moduleID: Int) -> some View {
        if let module = modules.first(where: { $0.id == moduleID }) {
            ManualMenuButton(typeID: module.typeID)
        }
    }

    /// Wartości przełącznika wielostanowego na górze menu — ptaszek przy bieżącej.
    @ViewBuilder
    private func switchValueItems(for hit: ParamHoverHit) -> some View {
        let point = CGPoint(x: hoverScreenPt.x / zoom, y: hoverScreenPt.y / zoom)
        if !hit.isKnob, let sw = switchValueChoices(at: point),
           sw.moduleID == hit.moduleID, sw.codeRef == hit.paramIndex
        {
            ForEach(Array(sw.labels.enumerated()), id: \.offset) { value, label in
                Button(value == sw.current ? "✓ \(label)" : label) {
                    if sw.usesParameter {
                        onParameterChange?(sw.moduleID, sw.codeRef, value)
                    } else {
                        onModeChange?(sw.moduleID, sw.codeRef, value)
                    }
                }
            }
            Divider()
        }
    }

    /// The value of this control in all selected modules of its type — what ⌘ + drag does,
    /// where it can be found.
    private func sameValueButton(for hit: ParamHoverHit) -> some View {
        Button("Same Value in Selected Modules") {
            commands.copyValueToSelected?(hit.moduleID, hit.paramIndex, hit.usesModes)
        }
        .disabled(patch.linkedModules(to: hit.moduleID, selected: selectedModuleIDs, in: area).count < 2)
    }

    /// Ekran trybu (np. GateMode, FlipFlop D/S): G2 trybów nie morfuje i nie przypina
    /// do gałek ani kontrolerów MIDI — menu ma tylko nagłówek i listę wartości.
    func modeMenuItems(for hit: ParamHoverHit) -> some View {
        Group {
            Text(modeMenuTitle(hit))
            Divider()
            switchValueItems(for: hit)
            sameValueButton(for: hit)
            manualMenuItem(for: hit.moduleID)
        }
    }

    /// Nagłówek menu trybu: nazwa trybu z definicji modułu („Waveform", „GateMode1"),
    /// nie z listy parametrów — tam pod tym samym numerem stoi coś innego.
    private func modeMenuTitle(_ hit: ParamHoverHit) -> String {
        guard let module = modules.first(where: { $0.id == hit.moduleID }) else { return "" }
        let modeNames = moduleDefinition(module.typeID)?.modeNames ?? []
        let modeName = modeNames.indices.contains(hit.paramIndex) ? modeNames[hit.paramIndex] : ""
        let moduleName = module.label.isEmpty
            ? (ModuleDatabase.module(id: module.typeID)?.shortName ?? "Module")
            : module.label
        return modeName.isEmpty ? moduleName : "\(moduleName) · \(modeName)"
    }

    /// Nagłówek menu: nazwa modułu i parametru, żeby było widać, czego dotyczy —
    /// kontrolki są małe, a menu potrafi zasłonić tę, z której wyszło.
    private func parameterMenuTitle(_ hit: ParamHoverHit) -> String {
        guard let module = modules.first(where: { $0.id == hit.moduleID }) else { return hit.paramName }
        let moduleName = module.label.isEmpty
            ? (ModuleDatabase.module(id: module.typeID)?.shortName ?? "Module")
            : module.label
        return hit.paramName.isEmpty ? moduleName : "\(moduleName) · \(hit.paramName)"
    }

    private func defaultValue(for hit: ParamHoverHit) -> Int? {
        guard let module = modules.first(where: { $0.id == hit.moduleID }) else { return nil }
        let defaults = ModuleDefaultsDatabase.defaults(forTypeID: module.typeID)
        return defaults.indices.contains(hit.paramIndex) ? defaults[hit.paramIndex] : nil
    }

    /// „Morph assign" działa na morfie Z FOCUSEM — tym samym, który wybiera pasek
    /// morfów i Option-przeciąganie gałki. Zaznaczenie zdejmuje przypisanie.
    ///
    /// Zakres przy zakładaniu: **do maksimum parametru**. Instrukcja mówi wprost
    /// tylko o przyciskach („the Morph range will always be fixed at the maximum
    /// range"), ale zakres 0 nie istnieje — plik i urządzenie kasują nim wpis —
    /// więc przypisanie bez zakresu nie miałoby czego zapisać. Gdy gałka stoi już
    /// na maksimum, zakres idzie w dół, do minimum.
    @ViewBuilder
    private func morphAssignButton(for hit: ParamHoverHit) -> some View {
        let assigned = morphRange(moduleID: hit.moduleID, paramIndex: hit.paramIndex) != 0
        let count = patch.morphedParameterCount(in: patch.activeVariation)
        Button {
            onMorphRangeChange?(hit.moduleID, hit.paramIndex,
                                assigned ? 0 : defaultMorphRange(moduleID: hit.moduleID,
                                                                 paramIndex: hit.paramIndex))
        } label: {
            Text(assigned
                ? "✓ Morph Assign (\(morphName(focusedMorph))) · \(count)/25"
                : "Morph Assign (\(morphName(focusedMorph))) · \(count)/25")
        }
        .disabled(onMorphRangeChange == nil || (!assigned && count >= 25))
    }

    /// Pozycji „Morph Assign" nie ma w menu parametrów, których oryginał nie morfuje
    /// (bajt +0x0D opisu), chyba że parametr już idzie za morfem — wtedy da się go zdjąć.
    private func canAssignMorph(_ hit: ParamHoverHit) -> Bool {
        guard let module = modules.first(where: { $0.id == hit.moduleID }) else { return true }
        return G2ParamClass.isMorphable(moduleTypeID: module.typeID, paramIndex: hit.paramIndex)
            || morphRange(moduleID: hit.moduleID, paramIndex: hit.paramIndex) != 0
    }

    /// „Copy to Variation ▸" — these values as heard now, in one chosen variation or in all of them.
    /// Used by the menu of a control and of a module.
    func copyToVariationMenu(_ parameters: [(moduleID: Int, paramIndex: Int)]) -> some View {
        Menu("Copy to Variation") {
            ForEach(0 ..< G2Patch.initVariation, id: \.self) { variation in
                Button("Variation \(variation + 1)") { commands.copyToVariations?(parameters, [variation]) }
                    .disabled(variation == patch.activeVariation)
            }
            Divider()
            Button("All Variations") {
                commands.copyToVariations?(parameters, Set(0 ..< G2Patch.initVariation))
            }
        }
        .disabled(parameters.isEmpty || commands.copyToVariations == nil)
    }

    /// „Lock Across Variations" — jedna wartość we wszystkich ośmiu wariacjach.
    /// Tryby (selektory bez parametru) i tak są wspólne dla wariacji, więc ich nie ma.
    @ViewBuilder
    private func variationLockButton(for hit: ParamHoverHit) -> some View {
        if !hit.usesModes {
            let locked = modules.first { $0.id == hit.moduleID }?
                .variationLockedParameters.contains(hit.paramIndex) ?? false
            Button {
                onVariationLock?([(hit.moduleID, hit.paramIndex)], !locked)
            } label: {
                Text(locked ? "✓ Lock Across Variations" : "Lock Across Variations")
            }
            .disabled(onVariationLock == nil)
        }
    }

    /// Nazwa morfu z focusem — ta sama, którą pokazuje pasek morfów.
    func morphName(_ morph: Int) -> String {
        patch.morphName(morph)
    }

    /// Zakres, który dostaje świeżo przypisany parametr — patrz komentarz nad
    /// `morphAssignButton`. Używa go i menu, i Ctrl-klik na gałce.
    func defaultMorphRange(moduleID: Int, paramIndex: Int) -> Int {
        guard let module = modules.first(where: { $0.id == moduleID }) else { return 1 }
        let range = ParameterRangeDatabase.range(moduleTypeID: module.typeID,
                                                 codeRef: paramIndex) ?? 0 ... 127
        let current = paramIndex < module.parameters.count ? module.parameters[paramIndex] : 0
        let up = range.upperBound - current
        return up > 0 ? up : range.lowerBound - current
    }

    /// „Assign ▸ Page X ▸ Knob" / „Global Assign" — parametr ląduje na pierwszej
    /// wolnej gałce wskazanej strony. „Disable" go stamtąd zdejmuje (instrukcja, str. 90).
    @ViewBuilder
    private func parameterAssignMenu(for hit: ParamHoverHit, global: Bool) -> some View {
        let current = global
            ? commands.globalKnobIndexFor?(hit.moduleID, hit.paramIndex)
            : patch.knobIndex(location: area.rawValue, moduleID: hit.moduleID, paramIndex: hit.paramIndex)
        let used = knobPagesUsed(global: global)
        Menu(global ? "Global Assign" : "Assign") {
            ForEach(0 ..< G2KnobPages.pageCount, id: \.self) { page in
                let title = Self.pageMenuTitle(page, used: used[page])
                let onThisPage = current.map { $0 / G2KnobPages.knobsPerPage == page } ?? false
                Button(onThisPage ? "✓ \(title)" : title) {
                    if global {
                        commands.assignGlobalKnobToPage?(hit.moduleID, hit.paramIndex, page)
                    } else {
                        commands.assignKnobToPage?(hit.moduleID, hit.paramIndex, page)
                    }
                }
            }
            Divider()
            Button("Disable") {
                if global {
                    commands.clearGlobalKnob?(hit.moduleID, hit.paramIndex)
                } else {
                    commands.clearKnob?(hit.moduleID, hit.paramIndex)
                }
            }
            .disabled(current == nil)
        }
    }

    /// „MIDI Controller ▸ Assign / Remove" (instrukcja, str. 70 i 91). Numery
    /// zarezerwowane (Modwheel, Bank Select, Sustain…) nie pojawiają się na liście —
    /// pilnuje tego `G2MidiControllers.isValid`.
    @ViewBuilder
    private func midiControllerMenu(for hit: ParamHoverHit) -> some View {
        let current = patch.midiController(for: area.rawValue, moduleID: hit.moduleID, paramIndex: hit.paramIndex)
        Menu(current.map { "MIDI Controller (CC \($0))" } ?? "MIDI Controller") {
            ForEach(Self.midiControllerBanks, id: \.first) { bank in
                Menu("CC \(bank.first)–\(bank.last)") {
                    ForEach(bank.numbers, id: \.self) { cc in
                        Button(cc == current ? "✓ CC \(cc)" : "CC \(cc)") {
                            commands.assignMidiController?(hit.moduleID, hit.paramIndex, cc)
                        }
                    }
                }
            }
            Divider()
            Button("Remove") { commands.clearMidiController?(hit.moduleID, hit.paramIndex) }
                .disabled(current == nil)
        }
        .disabled(commands.assignMidiController == nil)
    }

    /// Sto dwadzieścia numerów CC w dziesiątkach — płaska lista byłaby nie do przejścia.
    static let midiControllerBanks: [(first: Int, last: Int, numbers: [Int])] = stride(from: 0, to: G2MidiControllers.count, by: 10).compactMap { start in
        let end = min(start + 9, G2MidiControllers.count - 1)
        let numbers = (start ... end).filter { G2MidiControllers.isValid($0) }
        return numbers.isEmpty ? nil : (first: start, last: end, numbers: numbers)
    }

    // MARK: - Cable popup (instrukcja, str. 70–71)

    func cableMenuItems(for cable: G2Cable) -> some View {
        Group {
            Text(cableMenuTitle(cable))

            Divider()

            Button("Disconnect") { commands.disconnectCable?(cable) }
            Button("Break") { commands.breakCable?(cable) }

            Divider()

            Menu("Color") {
                ForEach(CableColor.allCases, id: \.self) { color in
                    Button {
                        commands.setCableColor?(cable, color)
                    } label: {
                        Image(nsImage: color.menuDot)
                        Text(color == cable.color ? "✓ \(color.displayName)" : color.displayName)
                    }
                }
            }

            Divider()

            Button("Delete", role: .destructive) { commands.deleteCableChain?(cable) }

            Button("Delete Unused Cables") { commands.deleteUnusedCables?() }
                .disabled(patch.unusedCables(in: area).isEmpty)
        }
    }

    private func cableMenuTitle(_ cable: G2Cable) -> String {
        let source = moduleDisplayName(cable.fromModule)
        let destination = moduleDisplayName(cable.toModule)
        return "\(source) → \(destination)"
    }

    private func moduleDisplayName(_ moduleID: Int) -> String {
        guard let module = modules.first(where: { $0.id == moduleID }) else { return "?" }
        return module.label.isEmpty
            ? (ModuleDatabase.module(id: module.typeID)?.shortName ?? "?")
            : module.label
    }

    // MARK: - Patch window popup (instrukcja, str. 68–69)

    func patchBackgroundMenuItems() -> some View {
        Group {
            Button("Cut") {
                copySelectedModules()
                deleteSelectedModules()
            }
            .disabled(selectedModuleIDs.isEmpty && activeModuleID == nil)

            Button("Copy") { copySelectedModules() }
                .disabled(selectedModuleIDs.isEmpty && activeModuleID == nil)

            Button("Paste") {
                beginPendingPaste()
            }
            .disabled(!G2ClipboardContent.hasModulesOnPasteboard)

            Button("Duplicate") { duplicateModules(selection.targets) }
                .disabled(selectedModuleIDs.isEmpty && activeModuleID == nil)

            Button("Save Selection as Block…") {
                var ids = selectedModuleIDs
                if ids.isEmpty, let id = activeModuleID { ids = [id] }
                commands.saveModulesAsBlock?(ids)
            }
            .disabled(selectedModuleIDs.isEmpty && activeModuleID == nil)

            Divider()

            Button("Add Module…\(ShortcutStore.shared.hint(.addModule))") { beginQuickAdd() }
                .disabled(onAddModuleAt == nil)

            insertModuleMenu()

            Divider()

            Button("Select All") { selectedModuleIDs = Set(modules.map(\.id)) }

            Divider()

            Button("Disconnect All Cables") { commands.disconnectAllCables?() }
                .disabled(patch.voiceCables.isEmpty && patch.fxCables.isEmpty)

            Button("Delete Unused Cables") { commands.deleteUnusedCables?() }
                .disabled(patch.unusedCables(in: area).isEmpty)

            Button("Delete Unused Modules") { commands.deleteUnusedModules?() }
                .disabled(PatchState.unusedModuleIDs(of: patch, area: area).isEmpty)
        }
    }

    /// „Insert ▸" — grupy modułów i ich zawartość. Moduł ląduje pod kursorem, czyli
    /// tam, gdzie otwarto menu (instrukcja: „Place the cursor where you want the
    /// module to be placed and click to drop the module").
    @ViewBuilder
    private func insertModuleMenu() -> some View {
        let drop = insertGridPosition()
        Menu("Insert") {
            ForEach(ModuleCatalogOrder.categories, id: \.self) { category in
                let entries = ModuleCatalogOrder.orderedModules(in: category,
                                                                from: ModuleDatabase.all)
                if !entries.isEmpty {
                    Menu(category) {
                        ForEach(entries, id: \.id) { def in
                            Button(def.shortName) {
                                _ = onAddModuleAt?(def.id, drop.column, drop.row)
                            }
                        }
                    }
                }
            }
        }
        .disabled(onAddModuleAt == nil)
    }

    private func insertGridPosition() -> (column: Int, row: Int) {
        let point = CGPoint(x: hoverScreenPt.x / zoom, y: hoverScreenPt.y / zoom)
        let grid = PatchLayout.gridPosition(at: point, rowOffset: rowOffset)
        return (grid.column, grid.row)
    }
}
