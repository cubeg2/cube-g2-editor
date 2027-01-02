// PatchBoundViews.swift
// Widoki, które czytają patch (`state.slots`) — wydzielone z `ContentView`, żeby ruch
// gałki budził tylko je, a nie całe okno.
//
// Pod `@Observable` każda zmiana parametru to zapis do `slots`, a SwiftUI unieważnia
// wtedy KAŻDY widok, którego `body` przeczytało `slots` — choćby tylko `slots.count`.
// Do 2026-09-21 robiły to `RootView` (synchronizacja okien slotów) i `ContentView`
// (liczniki w belce, obciążenie DSP, podtytuł okna, kanwa), więc jeden tick gałki
// przeliczał od nowa belkę, pasy slotów, szufladę modułów i panel Banks: zmierzone
// 9–10 ms na tick przy 125 modułach, czyli przy ruchu myszy 60–120 zdarzeń/s główny
// wątek nie nadążał i gałka „nie kręciła się płynnie". Oryginał ma to z natury: gałka
// odświeża tam jeden widżet, nie okno → [[Docs/ui/canvas-performance]].

import G2Core
import G2EditorCore
import SwiftUI

/// Patch slotu tego okna — jedyne miejsce, z którego kanwa, liczniki i „Zoom to Fit"
/// mają brać dane. Nigdy `state.patch`: ten jest slotem z focusem, a okno slotu B ma
/// pokazywać B także wtedy, gdy edytowany jest A.
extension PatchState {
    func patch(inSlot slot: Int) -> G2Patch {
        switch slot {
        case 0: slot0
        case 1: slot1
        case 2: slot2
        case 3: slot3
        default: G2Patch()
        }
    }
}

/// Kanwa jednego obszaru wraz z kompletem poleceń. To tu `slots` jest czytane, więc
/// tick gałki przerysowuje kanwę i nic ponad nią.
struct CanvasPane: View {
    let state: PatchState
    let viewState: CanvasViewState
    let selections: CanvasSelectionHub
    let device: DeviceConnection
    let panels: PanelController
    let slot: Int
    let area: PatchArea
    let zoom: CGFloat
    let minSize: CGSize
    let controller: CanvasZoomPanController
    let cableStyle: CableStyle
    let cableTone: CableTone
    let knobControl: KnobControl
    let knobStyle: KnobLook
    let panelShading: Bool
    let theme: CanvasTheme
    /// Pod kanwą leży warstwa ze spektrogramem — kanwa nie zamalowuje wtedy tła.
    var showsBackdrop = false
    /// Moduł dodany z kanwy (wklejenie, upuszczenie) — lista ostatnio używanych
    /// mieszka w `ContentView`.
    let onModuleAdded: (Int) -> Void

    var body: some View {
        canvas
            // One clicked module per patch, as on the G2: a click in FX takes the frame from Voice.
            .onChange(of: selections.selection(for: area).activeID) { _, id in
                if id != nil { selections.selection(for: area == .voice ? .fx : .voice).activeID = nil }
            }
    }

    private var canvas: some View {
        PatchCanvasView(
            patch: state.patch(inSlot: slot),
            area: area,
            zoom: zoom,
            hiddenColors: viewState.effectiveHiddenCableColors,
            cableShakeSeed: viewState.cableShakeSeed,
            signalFlowStart: viewState.signalFlowStart,
            overlayMode: viewState.overlayMode,
            cableStyle: cableStyle,
            cableTone: cableTone,
            knobControl: knobControl,
            knobStyle: knobStyle,
            panelShading: panelShading,
            theme: theme,
            showsBackdrop: showsBackdrop,
            device: device,
            slot: slot,
            comparedVariation: state.canvasComparedVariation(slot: slot),
            bufferName: state.activeVariationFader(slot: slot) != nil ? "Fader" : "Mutator",
            onCanvasPress: {
                state.hideVariationFaderChanges(slot: slot)
                selections.selection(for: area == .voice ? .fx : .voice).clear()
            },
            selection: selections.selection(for: area),
            deviceTouch: (slot == 0 ? state.deviceParameterTouch0 :
                slot == 1 ? state.deviceParameterTouch1 :
                slot == 2 ? state.deviceParameterTouch2 :
                state.deviceParameterTouch3)
                .flatMap { $0.area == area ? $0 : nil },
            minSize: minSize,
            onParameterChange: { moduleID, paramIndex, value in
                let moduleIDs = changedModules(with: moduleID)
                state.turningKnob(of: moduleIDs, slot: slot, area: area) {
                    state.setParameter(moduleIDs: moduleIDs, paramIndex: paramIndex, value: value, area: area)
                }
            },
            onMomentaryParameterChange: { moduleID, paramIndex, value in
                state.setMomentaryParameter(moduleID: moduleID,
                                            paramIndex: paramIndex,
                                            value: value,
                                            area: area)
            },
            focusedMorph: state.focusedMorph,
            onMorphRangeChange: { moduleID, paramIndex, range in
                state.setMorphRange(location: area == .voice ? 1 : 0,
                                    moduleID: moduleID,
                                    paramIndex: paramIndex,
                                    morph: state.focusedMorph,
                                    range: range)
            },
            onKnobAssign: { moduleID, paramIndex in
                state.assignKnobToFocusedPage(
                    location: area == .voice ? 1 : 0,
                    moduleID: moduleID,
                    paramIndex: paramIndex
                )
            },
            onParameterPageKnobDrop: { knob, moduleID, paramIndex in
                state.assignParameterPageKnob(
                    index: knob,
                    location: area == .voice ? 1 : 0,
                    moduleID: moduleID,
                    paramIndex: paramIndex
                )
            },
            onParameterGestureBegan: { state.beginParameterGesture() },
            onParameterGestureEnded: { state.endParameterGesture() },
            onModeChange: { moduleID, modeIndex, value in
                state.setMode(moduleIDs: changedModules(with: moduleID),
                              modeIndex: modeIndex,
                              value: value,
                              area: area)
            },
            onAddCable: { cable in
                state.addCable(cable)
            },
            onRemoveCable: { cable in
                state.removeCable(cable)
            },
            onStructureGestureBegan: { name in
                state.beginStructureGesture(name)
            },
            onStructureGestureEnded: {
                state.endStructureGesture()
            },
            onMoveModules: { moduleIDs, columns, rows in
                state.moveModules(moduleIDs, columns: columns, rows: rows, area: area)
            },
            onDuplicateModules: { moduleIDs, offset in
                let types = state.patch.modules(in: area).filter { moduleIDs.contains($0.id) }.map(\.typeID)
                if ModuleRefusalAlert.shown(for: types, area: area, state: state) { return [] }
                return state.duplicateModules(moduleIDs, area: area, offset: offset)
            },
            onRenameModule: { moduleID, label in
                state.renameModule(moduleID: moduleID, label: label, area: area)
            },
            onDeleteModules: { moduleIDs in
                state.deleteModules(moduleIDs: moduleIDs, area: area)
            },
            onColorModule: { moduleID, color in
                state.setModuleColor(moduleID: moduleID, color: color, area: area)
            },
            onExcludeFromMutation: { moduleIDs, excluded in
                state.setModulesExcludedFromMutation(moduleIDs, excluded: excluded)
            },
            onVariationLock: { parameters, locked in
                state.setVariationLock(parameters, area: area, locked: locked)
            },
            mutatorVisible: panels.windows.contains(.mutator),
            audibilityVisible: panels.windows.contains(.mutator) && panels.effectiveMutatorSettings.onlyAudible,
            found: highlighted ?? found,
            onHoverPoint: { hovered(at: $0) },
            onReplaceModule: { moduleID, targetTypeID in
                state.replaceModule(
                    moduleID: moduleID,
                    targetTypeID: targetTypeID,
                    area: area
                )
            },
            onAddModuleAt: { typeID, col, row in
                if ModuleRefusalAlert.shown(for: [typeID], area: area, state: state) { return nil }
                let id = state.addModule(typeID: typeID, area: area, column: col, row: row)
                onModuleAdded(typeID)
                return id
            },
            onPasteModules: { content, column, row in
                if ModuleRefusalAlert.shown(for: content.modules.map(\.typeID), area: area, state: state) { return [] }
                return state.pasteModules(content, area: area, column: column, row: row)
            },
            onInsertBlock: { url, column, row in
                BuildingBlockInsert.insert(url, into: state, area: area, column: column, row: row)
            },
            onDropPatch: { drag in
                SlotPatchDrop.load(drag, slot: slot, state: state, device: device)
            },
            commands: commands,
            zoomPanController: controller,
            onZoomChange: { viewState.zoom = $0 }
        )
        // Kanwa rysuje się od nowa tylko wtedy, gdy zmieni się coś, co widać —
        // patrz `PatchCanvasView: Equatable`.
        .equatable()
        .onChange(of: viewState.find?.jumps) { revealFound() }
        // `initial`: the area may have come on screen only because of this request.
        .onChange(of: viewState.scrollRequest, initial: true) { revealRequested() }
    }

    /// The modules a control changes: its own, and with ⌘ held all selected ones of its type.
    /// Every control of the canvas comes through here, so ⌘ works for all of them.
    private func changedModules(with moduleID: Int) -> Set<Int> {
        // ⌘ as it was when the mouse moved or the key went down, not a moment later.
        let flags = NSApp.currentEvent?.modifierFlags ?? NSEvent.modifierFlags
        guard flags.contains(.command) else { return [moduleID] }
        return selectedOfTheSameType(as: moduleID)
    }

    private func selectedOfTheSameType(as moduleID: Int) -> Set<Int> {
        state.patch.linkedModules(to: moduleID, selected: selections.selection(for: area).moduleIDs, in: area)
    }

    // MARK: - Find in Patch

    /// `nil` = nothing to dim: no Find bar on this slot, or nothing found in the whole patch.
    private var found: FoundModules? {
        guard slot == state.selectedSlot, let find = viewState.find else { return nil }
        let matches = PatchFind.matches(of: find.text, in: state.patch(inSlot: slot))
        guard !matches.isEmpty else { return nil }
        let ids = Set(matches.filter { $0.area == area }.map(\.moduleID))
        let current = find.current.flatMap { $0.area == area && ids.contains($0.moduleID) ? $0.moduleID : nil }
        return FoundModules(ids: ids, currentID: current)
    }

    /// The module of a row in the Levels window, with everything it gets its signals from.
    private var highlighted: FoundModules? {
        guard panels.windows.contains(.levels), slot == state.selectedSlot,
              let module = viewState.highlightedModule else { return nil }
        // The other area dims as a whole.
        guard module.area == area else { return FoundModules(ids: [], currentID: nil, feeding: []) }
        let patch = state.patch(inSlot: slot)
        guard patch.modules(in: area).contains(where: { $0.id == module.moduleID }) else { return nil }
        let (cables, sources) = patch.cablesFeeding(moduleID: module.moduleID, in: area)
        return FoundModules(ids: sources.union([module.moduleID]), currentID: module.moduleID, feeding: cables)
    }

    /// The mouse on the canvas, for the Levels window; `nil` = it left.
    private func hovered(at point: CGPoint?) {
        var module: CanvasModule?
        if panels.windows.contains(.levels), slot == state.selectedSlot, let point {
            let modules = state.patch(inSlot: slot).modules(in: area)
            let rowOffset = PatchLayout.minRow(modules: modules)
            module = modules.last {
                PatchLayout.isNear($0, def: ModuleDatabase.module(id: $0.typeID), point: point, margin: 0, rowOffset: rowOffset)
                    && PatchLayout.moduleRect($0, def: ModuleDatabase.module(id: $0.typeID),
                                              rowOffset: rowOffset, allModules: modules).contains(point)
            }.map { CanvasModule(area: area, moduleID: $0.id) }
        }
        if viewState.hoveredModule != module { viewState.hoveredModule = module }
    }

    private func revealFound() {
        guard let id = found?.currentID else { return }
        reveal(moduleID: id)
    }

    /// A module picked in the Morphs or the Levels window.
    private func revealRequested() {
        guard slot == state.selectedSlot, let request = viewState.scrollRequest, request.area == area else { return }
        viewState.scrollRequestDone()
        reveal(moduleID: request.moduleID)
    }

    private func reveal(moduleID id: Int) {
        let modules = state.patch(inSlot: slot).modules(in: area)
        guard let module = modules.first(where: { $0.id == id }) else { return }
        let rect = PatchLayout.moduleRect(module, def: ModuleDatabase.module(id: module.typeID),
                                          rowOffset: PatchLayout.minRow(modules: modules), allModules: modules)
        // After the layout: the area may have only just come on screen.
        DispatchQueue.main.async { controller.reveal(rect) }
    }

    /// Polecenia menu kontekstowego kanwy — patrz `PatchCanvasCommands`.
    /// `location` w protokole to numer obszaru: 1 = Voice, 0 = FX. Obszar jest
    /// argumentem, bo przy podzielonym oknie każda połowa dostaje własny komplet.
    private var commands: PatchCanvasCommands {
        let location = area.rawValue
        return PatchCanvasCommands(
            assignKnobToPage: { moduleID, paramIndex, page in
                state.assignKnob(toPage: page, location: location,
                                 moduleID: moduleID, paramIndex: paramIndex)
            },
            clearKnob: { moduleID, paramIndex in
                state.clearKnob(location: location, moduleID: moduleID, paramIndex: paramIndex)
            },
            assignGlobalKnobToPage: { moduleID, paramIndex, page in
                state.assignGlobalKnob(toPage: page, location: location,
                                       moduleID: moduleID, paramIndex: paramIndex)
            },
            clearGlobalKnob: { moduleID, paramIndex in
                state.clearGlobalKnob(location: location, moduleID: moduleID, paramIndex: paramIndex)
            },
            globalKnobIndexFor: { moduleID, paramIndex in
                state.performance.globalKnobIndex(slot: slot, location: location, moduleID: moduleID, paramIndex: paramIndex)
            },
            globalKnobPagesUsed: { state.globalKnobPagesUsed },
            assignAllModuleParameters: { moduleID, page, global in
                state.assignAllParameters(ofModule: moduleID, area: area,
                                          toPage: page, global: global)
            },
            renameButton: { moduleID, paramIndex, position, name in
                state.setButtonName(name, moduleID: moduleID, paramIndex: paramIndex, position: position, area: area)
            },
            assignMidiController: { moduleID, paramIndex, cc in
                state.assignMidiController(cc: cc, location: location,
                                           moduleID: moduleID, paramIndex: paramIndex)
            },
            clearMidiController: { moduleID, paramIndex in
                state.clearMidiController(location: location, moduleID: moduleID,
                                          paramIndex: paramIndex)
            },
            assignMidiToModules: { state.assignMidiControllers(toModules: $0, area: area) },
            clearMidiFromModules: { state.clearMidiControllers(forModules: $0, area: area) },
            disconnectCable: { state.disconnectCable($0, area: area) },
            disconnectCables: { state.disconnectCables($0, area: area) },
            breakCable: { state.breakCable($0, area: area) },
            deleteCableChain: { state.deleteCableChain($0, area: area) },
            setCableColor: { cable, color in
                state.setCableColor(color, forChainContaining: cable, area: area)
            },
            deleteUnusedCables: { state.deleteUnusedCables(area: area) },
            disconnectModuleCables: { moduleIDs, scope in
                state.disconnectCables(ofModules: moduleIDs, scope: scope, area: area)
            },
            disconnectAllCables: { state.disconnectAllCables() },
            pasteParams: { moduleIDs in
                guard let content = G2ClipboardContent.readFromPasteboard() else { return }
                state.pasteParameters(content, into: moduleIDs, area: area)
            },
            copyValueToSelected: { moduleID, index, isMode in
                guard let module = state.patch.modules(in: area).first(where: { $0.id == moduleID }) else { return }
                let ids = selectedOfTheSameType(as: moduleID)
                if isMode, module.modes.indices.contains(index) {
                    state.setMode(moduleIDs: ids, modeIndex: index, value: module.modes[index], area: area)
                } else if !isMode, module.parameters.indices.contains(index) {
                    state.setParameter(moduleIDs: ids, paramIndex: index, value: module.parameters[index], area: area)
                }
            },
            copyToVariations: { parameters, variations in
                state.copyParameters(parameters, area: area, toVariations: variations)
            },
            moduleLabels: { state.patch.moduleLabels(in: area) },
            saveModulesAsBlock: { BuildingBlockSave.save(from: state, area: area, moduleIDs: $0) },
            blockFromModules: { state.patch.block(from: area, moduleIDs: $0) },
            deleteUnusedModules: { state.deleteUnusedModules(area: area) },
            openSequenceEditor: { moduleID in
                panels.showSequenceEditor(.init(slot: slot, area: area, moduleID: moduleID))
            },
            moduleClicked: { moduleID in
                guard let module = state.patch(inSlot: slot).modules(in: area).first(where: { $0.id == moduleID }),
                      SequencerLayout.isSequencer(typeID: module.typeID) else { return }
                panels.sequencerClicked(.init(slot: slot, area: area, moduleID: moduleID))
            },
            parameterFocused: { moduleID, paramIndex in
                state.onParameterFocusChange?(slot, area, moduleID, paramIndex)
            }
        )
    }
}

/// Obciążenie slotu, który jest na ekranie — cztery liczby w układzie oryginału
/// Clavii (Voice i FX × moc i pamięć), z paskiem pod każdą. Rozkład na siedem
/// pamięci i pozostałe sloty są w oknie „DSP Load".
///
/// Bez podłączonego Norda liczy to samo `G2PatchLoad.estimate` co panel — inaczej
/// belka milczałaby dokładnie wtedy, gdy okno obok podaje liczby.
struct ToolbarPatchLoad: RestingPatchView {
    let state: PatchState
    let device: DeviceConnection
    let slot: Int

    var content: some View {
        let voice = load(area: .voice)
        let fx = load(area: .fx)
        if voice != nil || fx != nil {
            PatchLoadReadout(voice: voice, fx: fx, layout: .toolbar,
                             scale: TopBarMetrics.readoutScale,
                             labelColor: .secondary)
                .help("Patch load — Voice and FX areas, cycles and memory" + PatchLoadReadout.dspHint)
        }
    }

    private func load(area: PatchArea) -> G2PatchLoad? {
        if let reported = device.patchLoad(slot: slot, area: area) { return reported }
        // `slots`, a nie `patch(inSlot:)`: tylko ono czeka na koniec ruchu gałki (`RestingPatchView`).
        guard slot < state.slotCount, state.slots.indices.contains(slot) else { return nil }
        let patch = state.slots[slot]
        return .estimate(area: area, modules: patch.modules(in: area), cables: patch.cables(in: area))
    }
}

/// Ile modułów i kabli w oglądanym obszarze — dwa wiersze, żeby nie rozpychać
/// belki w bok.
struct ToolbarPatchStats: View {
    let state: PatchState
    let slot: Int
    let area: PatchArea

    var body: some View {
        // Nagłówek, nie patch — liczby nie zmieniają się od ruchu gałki.
        let header = state.header(slot: slot)
        TopBarCaption(
            text: "\(header.moduleCount(in: area)) modules",
            secondLine: "\(header.cableCount(in: area)) cables"
        )
    }
}

/// Cztery rzędy pasów slotów (View ▸ Slot Layout ▸ Four Rows) — po jednym na slot.
/// Zwykły patch ma jeden slot, więc cztery rzędy sprowadzają się do jednego.
struct SlotBarRows: View {
    let state: PatchState
    let device: DeviceConnection

    var body: some View {
        VStack(spacing: 0) {
            ForEach(0 ..< state.slotCount, id: \.self) { row in
                if row > 0 { Divider() }
                SlotBarView(state: state, device: device, slot: row, layout: .fourRows)
            }
        }
    }
}

/// Tytuł i podtytuł okna. Siedzą w osobnym, pustym widoku, bo podtytuł liczy moduły
/// patcha — gdyby liczył je `ContentView`, każdy tick gałki budziłby całe okno. Liczby
/// biorą z nagłówka slotu, więc gałka nie budzi nawet tego widoku.
/// Tytuł przy slotach w oknach to zakładka: litera slotu i nazwa patcha, jak w oknach
/// slotów B–D (`SlotWindows.title`); poza tym nazwa pliku.
struct DocumentTitles: View {
    let state: PatchState
    let slot: Int
    let layout: SlotLayout

    private static let slotLabels = ["A", "B", "C", "D"]

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .navigationTitle(title)
            .navigationSubtitle(subtitle)
    }

    private var title: String {
        Self.title(state: state, slot: slot, layout: layout)
    }

    static func title(state: PatchState, slot: Int, layout: SlotLayout) -> String {
        layout == .windows
            ? SlotWindows.title(slot: slot, state: state)
            : NordSessions.shared.titlePrefix(for: state) + state.title
    }

    private var subtitle: String {
        let header = state.header(slot: slot)
        let slotPart = Self.slotLabels.indices.contains(slot)
            ? " · Slot \(Self.slotLabels[slot])" : ""
        return "\(header.voiceModuleCount) voice · \(header.fxModuleCount) FX modules\(slotPart)"
    }
}
