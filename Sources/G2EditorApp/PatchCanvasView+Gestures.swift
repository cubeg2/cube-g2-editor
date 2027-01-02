import AppKit
import G2Core
import G2EditorCore
import SwiftUI

extension PatchCanvasView {
    // MARK: - Combined drag gesture

    var combinedDragGesture: some Gesture {
        DragGesture(minimumDistance: 2, coordinateSpace: .local)
            .onChanged { g in
                guard !exportingBlock, selection.pendingPaste == nil else { return }
                let startLP = CGPoint(x: g.startLocation.x / zoom, y: g.startLocation.y / zoom)
                let curLP = CGPoint(x: g.location.x / zoom, y: g.location.y / zoom)

                // ── Inicjalizacja celu na pierwszym evencie ──────────────────
                if connectorDrag == nil && repatchDrag == nil && dragTarget == nil && moduleDrag == nil
                    && rubberBandStart == nil && stepPaint == nil && controlPressStart == nil
                {
                    onCanvasPress?()
                    showsKeyFocus = false
                    let shiftHeld = NSEvent.modifierFlags.contains(.shift)
                    if let conn = findConnector(at: startLP) {
                        let optionHeld = NSEvent.modifierFlags.contains(.option)
                        let attached = cablesAt(connector: conn)

                        if optionHeld, !attached.isEmpty {
                            // Option + gniazdo z kablami → repatch (cycling)
                            let key = ConnectorCycleKey(moduleID: conn.moduleID,
                                                        connIndex: conn.connIndex,
                                                        isOutput: conn.isOutput)
                            let idx = cycleIndex[key, default: 0] % attached.count
                            let cable = attached[idx]
                            cycleIndex[key] = idx + 1

                            onStructureGestureBegan?("Repatch Cable")
                            onRemoveCable?(cable)

                            if let anchor = anchorEndpoint(cable: cable, grabbed: conn) {
                                repatchDrag = RepatchDragState(anchor: anchor,
                                                               originalCable: cable,
                                                               tipPt: curLP)
                            }
                        } else {
                            // Domyślnie → zawsze nowy kabel (też gdy Option ale brak kabli)
                            connectorDrag = ConnectorDragState(source: conn, tipPt: curLP)
                        }
                    } else if isArrow(at: startLP) {
                        // A hand that moves while holding an arrow does not turn the knob beside it.
                        controlPressStart = startLP
                    } else if let hit = findKnob(at: startLP) {
                        // Option na gałce = zmiana ZAKRESU MORFU z focusem, nie wartości
                        // parametru (oryginał: `gLockMode == 2`) → [[Docs/ui/morphs]].
                        let morphDrag = NSEvent.modifierFlags.contains(.option)
                        dragTarget = KnobDragTarget(moduleID: hit.moduleID,
                                                    paramIndex: hit.paramIndex,
                                                    startValue: hit.currentValue,
                                                    startY: g.startLocation.y,
                                                    fine: shiftHeld,
                                                    sensitivity: hit.dragSensitivity,
                                                    startPoint: startLP,
                                                    center: hit.center,
                                                    startRange: morphRange(moduleID: hit.moduleID,
                                                                           paramIndex: hit.paramIndex),
                                                    isMorph: morphDrag)
                        // Złapana gałka dostaje focus — po puszczeniu myszy strzałki
                        // dostrajają dokładnie ją.
                        focusedParam = ParameterFocus(moduleID: hit.moduleID,
                                                      paramIndex: hit.paramIndex)
                        activeModuleID = hit.moduleID
                        // Cały ruch gałki = jeden wpis undo (patrz PatchState.beginParameterGesture)
                        onParameterGestureBegan?()
                    } else if !shiftHeld, let step = findStepButton(at: startLP) {
                        stepPaintBegin(step, at: startLP)
                    } else if isModuleControl(at: startLP) {
                        // Przycisk modułu: przeciąganie z niego nie przesuwa modułu.
                        controlPressStart = startLP
                    } else if let hit = findModuleBody(at: startLP) {
                        let extras: [(id: Int, startColumn: Int, startRow: Int)]
                        if selectedModuleIDs.contains(hit.moduleID) {
                            extras = modules
                                .filter { selectedModuleIDs.contains($0.id) && $0.id != hit.moduleID }
                                .map { (id: $0.id, startColumn: $0.column, startRow: $0.row) }
                        } else {
                            selectedModuleIDs.removeAll()
                            selectedCables.removeAll()
                            extras = []
                        }
                        moduleDrag = ModuleDragState(moduleID: hit.moduleID,
                                                     startColumn: hit.column,
                                                     startRow: hit.row,
                                                     extraModules: extras,
                                                     dragOffset: .zero)
                    } else {
                        // Drag na pustym tle → rubber-band selection.
                        // Bez Shift zaczynamy od czystego zaznaczenia (ramka je zastępuje),
                        // z Shift dokładamy do bieżącego (onEnded robi wtedy toggle).
                        if !shiftHeld {
                            selectedModuleIDs.removeAll()
                            selectedCables.removeAll()
                        }
                        rubberBandStart = startLP
                        rubberBandCurrent = startLP
                    }
                }

                // ── Aktualizacja tip podczas draga ──────────────────────────
                if rubberBandStart != nil { rubberBandCurrent = curLP
                    return
                }
                if connectorDrag != nil { connectorDrag?.tipPt = curLP
                    return
                }
                if repatchDrag != nil { repatchDrag?.tipPt = curLP
                    return
                }
                if stepPaint != nil { stepPaintContinue(to: curLP)
                    return
                }
                if controlPressStart != nil { return }

                // ── Module drag ──────────────────────────────────────────────
                if let drag = moduleDrag {
                    if startBlockExportIfOutside(drag) { return }
                    moduleDrag?.dragOffset = CGSize(
                        width: (g.location.x - g.startLocation.x) / zoom,
                        height: (g.location.y - g.startLocation.y) / zoom
                    )
                    return
                }

                // ── Knob/Slider drag ─────────────────────────────────────────
                guard let target = dragTarget else { return }
                let maxValue = modules.first(where: { $0.id == target.moduleID })
                    .flatMap { ParameterRangeDatabase.range(moduleTypeID: $0.typeID, codeRef: target.paramIndex) }
                    .map(\.upperBound) ?? 127

                // Tryb „Circular" liczy wartość WPROST z kąta, nie z przyrostu — stąd
                // opisany w instrukcji przeskok z maksimum na minimum przy 6 godzinie.
                // Zmiany zakresu morfu to zawsze przyrost: kąt opisywałby wartość
                // parametru, a nie długość czerwonego wycinka.
                if knobControl == .circular, !target.isMorph,
                   let value = KnobControl.circularValue(at: curLP, center: target.center,
                                                         maxValue: maxValue)
                {
                    onParameterChange?(target.moduleID, target.paramIndex, value)
                    return
                }

                // W prawo = więcej, w górę = więcej. Slidery: droga myszy jest w
                // screen-space, a `sliderH` w canvas-space → koryguj zoom.
                let rawDistance = knobControl == .horizontal
                    ? g.location.x - g.startLocation.x
                    : target.startY - g.location.y
                let dy = target.sensitivity > 1.0 ? rawDistance / zoom : rawDistance
                let sens: CGFloat = target.fine ? target.sensitivity * 0.1 : target.sensitivity
                let delta = Int((dy * sens).rounded())
                if target.isMorph {
                    // Zakres morfu przycięty tak, żeby wartość docelowa (baza + zakres)
                    // została w granicach parametru — dokładnie ten warunek pilnuje
                    // oryginał (Control (ClickDragIdleHandler), gLockMode 2).
                    let base = target.startValue
                    let range = max(-base, min(maxValue - base, target.startRange + delta))
                    onMorphRangeChange?(target.moduleID, target.paramIndex, range)
                    return
                }
                let newValue = max(0, min(maxValue, target.startValue + delta))
                // Wartość pokazuje dymek pod elementem (hoverOverlayView) — drugi przy
                // kursorze byłby duplikatem.
                onParameterChange?(target.moduleID, target.paramIndex, newValue)
            }
            .onEnded { g in
                defer { if dragTarget != nil || stepPaint != nil { onParameterGestureEnded?() }
                    if repatchDrag != nil { onStructureGestureEnded?() }
                    stepPaint = nil
                    controlPressStart = nil
                    connectorDrag = nil
                    repatchDrag = nil
                    dragTarget = nil
                    moduleDrag = nil
                    rubberBandStart = nil
                    rubberBandCurrent = nil
                }
                guard !exportingBlock else { return }
                let endLP = CGPoint(x: g.location.x / zoom, y: g.location.y / zoom)
                if placePendingPaste(at: endLP) { return }

                // Klik w przycisk z drobnym drgnięciem myszy: gest przeciągania przejął
                // mysz, więc tap nie przyjdzie — obsłuż go tutaj jak zwykłe kliknięcie.
                if let start = controlPressStart {
                    let moved = hypot(g.location.x - g.startLocation.x, g.location.y - g.startLocation.y)
                    if moved <= Self.controlClickSlop {
                        handleButtonTap(at: start, screenPos: g.startLocation)
                    }
                    return
                }

                // Rubber-band → toggle zaznaczenia modułów w prostokącie
                if let rbStart = rubberBandStart, let rbEnd = rubberBandCurrent {
                    let rect = CGRect(x: min(rbStart.x, rbEnd.x), y: min(rbStart.y, rbEnd.y),
                                      width: abs(rbEnd.x - rbStart.x), height: abs(rbEnd.y - rbStart.y))
                    let inRect = modulesInRect(rect)
                    selectedModuleIDs.subtract(selectedModuleIDs.intersection(inRect))
                    selectedModuleIDs.formUnion(inRect.subtracting(selectedModuleIDs))
                    return
                }

                if let drag = repatchDrag {
                    // Upuszczenie na gniazdo → reconnect; na puste miejsce → kabel skasowany
                    if let target = findConnector(at: endLP) {
                        tryAddCable(from: drag.anchor, to: target)
                    }
                    return
                }

                if let drag = connectorDrag {
                    guard let target = findConnector(at: endLP) else { return }
                    tryAddCable(from: drag.source, to: target)
                }

                if let drag = moduleDrag {
                    let snapped = snapToGrid(dragState: drag, dropPt: endLP)
                    let dCol = snapped.column - drag.startColumn
                    let dRow = snapped.row - drag.startRow
                    if dCol != 0 || dRow != 0 {
                        // Cała grupa naraz i jak wstawiana (#177): róg w środku modułu dociąga
                        // do jego bliższej krawędzi, kolumna rozsuwa się tylko o tyle, ile trzeba.
                        let ids = Set([drag.moduleID] + drag.extraModules.map(\.id))
                        if isDuplicatingDrag {
                            duplicateModules(ids, offset: (dCol, dRow))
                        } else {
                            onMoveModules?(ids, dCol, dRow)
                        }
                    }
                }
            }
    }

    /// Chwytane ZAZNACZONE moduły wyjechały poza widoczną kanwę: przesuwanie się kończy (moduły
    /// wracają na miejsce), a zaczyna zwykłe przeciąganie bloku — na listę Patches ▸ Blocks albo
    /// na jej folder, gdzie zapisuje się pod nazwą z okienka (`BlockExportDragData`). Moduł
    /// niezaznaczony zostaje przy przesuwaniu (decyzja użytkownika 2026-10-23).
    func startBlockExportIfOutside(_ drag: ModuleDragState) -> Bool {
        guard selectedModuleIDs.contains(drag.moduleID) else { return false }
        guard let view = dragSource.view, view.pointerLeftVisibleCanvas else { return false }
        let ids = Set([drag.moduleID] + drag.extraModules.map(\.id))
        guard let block = commands.blockFromModules?(ids) else { return false }
        let preview = BlockDragPreview(name: ids.count == 1 ? "1 module" : "\(ids.count) modules", load: nil)
        guard let image = ImageRenderer(content: preview).nsImage,
              view.beginBlockExport(BlockExportDragData.begin(block), image: image,
                                    ended: { exportingBlock = false })
        else { return false }
        moduleDrag = nil
        exportingBlock = true
        return true
    }

    /// Zakres morfu z focusem dla parametru w bieżącej wariacji — 0, gdy nie przypisany.
    func morphRange(moduleID: Int, paramIndex: Int) -> Int {
        patch.morphRange(variation: patch.activeVariation,
                         location: area == .voice ? 1 : 0,
                         moduleID: moduleID, paramIndex: paramIndex, morph: focusedMorph)
    }

    // MARK: - ButtonIncDec (+/-): przytrzymanie = auto-powtarzanie kroku

    struct IncDecHoldState: Equatable {
        let moduleID: Int
        let codeRef: Int
        let isUp: Bool
        let range: ClosedRange<Int>
    }

    /// Osobna gestura (minimumDistance:0 — łapie samo mouseDown, bez wymogu ruchu) dołączana
    /// przez `.simultaneousGesture` PO zwykłym tapie. Poza przyciskami +/- nic nie robi
    /// (`findIncDecButton` zwraca nil), a równoległe rozpoznawanie nie blokuje kliknięć ani
    /// `combinedDragGesture`, który pozostaje źródłem prawdy dla pozostałych interakcji.
    /// Klik = jeden krok (onChanged przy mouseDown), przytrzymanie = auto-powtarzanie
    /// (startIncDecRepeat), puszczenie = stop (onEnded).
    var incDecPressGesture: some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { g in
                // Trafienie liczy się z punktu wciśnięcia, więc sprawdzamy je raz — przy
                // samym mouseDown. Wcześniej przy KAŻDYM ruchu myszy (np. kręcąc gałką)
                // przeszukiwaliśmy od nowa wszystkie moduły, choć wynik nie mógł się zmienić.
                guard g.isPressStart, incDecHold == nil,
                      selection.pendingPaste == nil else { return }
                let lp = CGPoint(x: g.startLocation.x / zoom, y: g.startLocation.y / zoom)
                guard let hit = findIncDecButton(at: lp) else { return }
                incDecHold = hit
                // Klik i całe auto-powtarzanie = jeden wpis undo (do puszczenia przycisku)
                onParameterGestureBegan?()
                let cur = currentValue(for: hit)
                let newVal = hit.isUp ? min(hit.range.upperBound, cur + 1) : max(hit.range.lowerBound, cur - 1)
                onParameterChange?(hit.moduleID, hit.codeRef, newVal)
                startIncDecRepeat(hit, from: newVal)
            }
            .onEnded { _ in
                stopIncDecRepeat()
            }
    }

    func findIncDecButton(at point: CGPoint) -> IncDecHoldState? {
        let ro = rowOffset
        let mods = modules
        for module in mods {
            guard let ui = ModuleUIDatabase.shared.uiDef(forID: module.typeID) else { continue }
            let rect = PatchLayout.moduleRect(module, def: moduleDefinition(module.typeID),
                                              rowOffset: ro, allModules: mods)
            for btn in ui.incDecButtons {
                let origin = operatorIncDecOrigin(module: module, button: btn)
                let x = rect.minX + origin.x
                let sq: CGFloat = UIMetrics.incDecHeight
                let gap: CGFloat = UIMetrics.incDecGap
                // Musi się zgadzać z dociśnięciem w drawBVButtons (PatchCanvasView+Rendering.swift) —
                // inaczej trafienie w klik nie pokrywa się z tym, co narysowane.
                let totalH = btn.isVertical ? sq * 2 + gap : sq
                let bottomMargin: CGFloat = 1.0
                let y = min(rect.minY + origin.y, rect.maxY - bottomMargin - totalH)
                // Ta sama zamiana lewej/prawej co w drawBVButtons: poziomo „−" jest z
                // LEWEJ, „+" z PRAWEJ — musi się zgadzać z tym, co narysowane.
                let leftRect = CGRect(x: x, y: y, width: sq, height: sq)
                let secondRect = btn.isVertical
                    ? CGRect(x: x, y: y + sq + gap, width: sq, height: sq)
                    : CGRect(x: x + sq + gap, y: y, width: sq, height: sq)
                let upRect = btn.isVertical ? leftRect : secondRect
                let dnRect = btn.isVertical ? secondRect : leftRect
                let range = ParameterRangeDatabase.range(moduleTypeID: module.typeID, codeRef: btn.codeRef)
                    ?? (0 ... (btn.infoFunc == 2 ? 15 : 127))
                if upRect.insetBy(dx: -1, dy: -1).contains(point) {
                    return IncDecHoldState(moduleID: module.id, codeRef: btn.codeRef, isUp: true, range: range)
                }
                if dnRect.insetBy(dx: -1, dy: -1).contains(point) {
                    return IncDecHoldState(moduleID: module.id, codeRef: btn.codeRef, isUp: false, range: range)
                }
            }
        }
        return nil
    }

    private func currentValue(for hit: IncDecHoldState) -> Int {
        guard let module = modules.first(where: { $0.id == hit.moduleID }) else { return 0 }
        return hit.codeRef < module.parameters.count ? module.parameters[hit.codeRef] : 0
    }

    /// Opóźnienie startowe (żeby zwykły klik nie dorzucił drugiego kroku), potem powtarzanie aż do
    /// puszczenia (stopIncDecRepeat z onEnded gestury albo sama mysz, `PressRepeat`).
    ///
    /// `PatchCanvasView` to `struct` — `self` złapane przez `Task` jest ZAMROŻONĄ kopią
    /// z momentu wciśnięcia (wartość `patch` się nie zmienia wraz z odświeżeniami widoku).
    /// Odczyt `currentValue(for:)` na każdym powtórzeniu zwracałby więc zawsze tę samą,
    /// nieaktualną wartość — krok liczony na jej podstawie nigdy by nie postępował.
    /// Dlatego licznik trzymamy LOKALNIE w pętli (`value`), niezależnie od `self`.
    private func startIncDecRepeat(_ hit: IncDecHoldState, from startValue: Int) {
        incDecRepeatTask?.cancel()
        incDecRepeatTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(PressRepeat.delay))
            var value = startValue
            while !Task.isCancelled, PressRepeat.isMouseDown() {
                value = hit.isUp
                    ? min(hit.range.upperBound, value + 1)
                    : max(hit.range.lowerBound, value - 1)
                onParameterChange?(hit.moduleID, hit.codeRef, value)
                try? await Task.sleep(for: .seconds(PressRepeat.valueInterval))
            }
            if !Task.isCancelled { stopIncDecRepeat() }
        }
    }

    private func stopIncDecRepeat() {
        incDecRepeatTask?.cancel()
        incDecRepeatTask = nil
        if incDecHold != nil { onParameterGestureEnded?() }
        incDecHold = nil
    }

    /// Przycisk `Push` (SwOnOffM "On"): mouseDown przejmuje mysz i ustawia 1,
    /// puszczenie (`Release`) wysyła 0 — przełącznik jest zamknięty tak długo, jak
    /// trzymasz przycisk. Ten sam wzorzec co `incDecPressGesture`.
    var pushPressGesture: some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { g in
                // Jak w `incDecPressGesture`: szukamy przycisku tylko przy mouseDown.
                guard g.isPressStart, pushHold == nil,
                      selection.pendingPaste == nil else { return }
                let lp = CGPoint(x: g.startLocation.x / zoom, y: g.startLocation.y / zoom)
                guard let hit = findPushButton(at: lp) else { return }
                pushHold = hit
                momentaryFlashTask?.cancel()
                momentaryFlash = hit
                onMomentaryParameterChange?(hit.moduleID, hit.codeRef, 1)
            }
            .onEnded { _ in
                guard let hit = pushHold else { return }
                pushHold = nil
                momentaryFlash = nil
                onMomentaryParameterChange?(hit.moduleID, hit.codeRef, 0)
            }
    }

    /// Musi się zgadzać z prostokątem `ButtonText` w `handleButtonTap`. `Clr`/`Rnd`
    /// sekwencerów też mają typ Push, ale obsługuje je tap (zmieniają fadery).
    private func findPushButton(at point: CGPoint) -> (moduleID: Int, codeRef: Int)? {
        let ro = rowOffset
        let mods = modules
        for module in mods {
            guard let ui = ModuleUIDatabase.shared.uiDef(forID: module.typeID) else { continue }
            let rect = PatchLayout.moduleRect(module, def: moduleDefinition(module.typeID),
                                              rowOffset: ro, allModules: mods)
            for btn in ui.buttonsText where btn.type == "Push" && btn.text != "Clr" && btn.text != "Rnd" {
                if buttonTextRect(btn, module: module, ui: ui, in: rect).contains(point) {
                    return (module.id, btn.codeRef)
                }
            }
        }
        return nil
    }

    // MARK: - Przyciski modułu nie przesuwają modułu

    /// Ruch myszy (w punktach ekranu), poniżej którego przeciąganie z przycisku liczy się
    /// jeszcze jako kliknięcie.
    static let controlClickSlop: CGFloat = 6

    /// Czy pod punktem jest cokolwiek klikalnego w module: przyciski, ▲/▼, +/-, Push,
    /// reset gałki albo ikona zamiany modułu. Przeciąganie zaczęte na nich nie przesuwa
    /// modułu (decyzja użytkownika 2026-12-21).
    func isModuleControl(at point: CGPoint) -> Bool {
        if handleButtonTap(at: point, apply: false) { return true }
        if findIncDecButton(at: point) != nil || findPushButton(at: point) != nil { return true }
        if findKnobResetButton(at: point) != nil { return true }
        return modules.contains { module in
            guard module.typeID != 126,
                  ModuleReplacementDatabase.candidates(for: module.typeID).count > 1
            else { return false }
            let rect = PatchLayout.moduleRect(module, def: moduleDefinition(module.typeID),
                                              rowOffset: rowOffset, allModules: modules)
            return PatchLayout.replacementIconRect(in: rect).contains(point)
        }
    }

    // MARK: - Przeciąganie po krokach sekwencera

    /// Przeciąganie po rzędzie kroków (przyciski bez napisu, np. Gate w SeqLev, T/G
    /// w SeqEvent): pierwszy krok przełącza się, a każdy kolejny, nad którym przejedzie
    /// mysz, dostaje tę samą wartość. Cały ruch to jeden wpis undo.
    struct StepPaintState {
        let moduleID: Int
        /// `yPt` rzędu w module — maluje się tylko w tym rzędzie.
        let rowY: CGFloat
        let value: Int
        var lastPoint: CGPoint
        var painted: Set<Int>
    }

    struct StepButtonHit {
        let module: G2Module
        let button: BVButtonText
    }

    /// Krok sekwencera: przycisk tekstowy bez napisu, który się przełącza (nie Push).
    private static func isStepButton(_ btn: BVButtonText) -> Bool {
        btn.text.isEmpty && btn.type != "Push"
    }

    func findStepButton(at point: CGPoint) -> StepButtonHit? {
        let ro = rowOffset
        let mods = modules
        for module in mods {
            guard let ui = ModuleUIDatabase.shared.uiDef(forID: module.typeID) else { continue }
            let rect = PatchLayout.moduleRect(module, def: moduleDefinition(module.typeID),
                                              rowOffset: ro, allModules: mods)
            guard rect.contains(point) else { continue }
            for btn in ui.buttonsText where Self.isStepButton(btn) {
                if buttonTextRect(btn, module: module, ui: ui, in: rect).contains(point) {
                    return StepButtonHit(module: module, button: btn)
                }
            }
        }
        return nil
    }

    func stepPaintBegin(_ hit: StepButtonHit, at point: CGPoint) {
        let codeRef = hit.button.codeRef
        let current = codeRef < hit.module.parameters.count ? hit.module.parameters[codeRef] : 0
        let value = current == 0 ? 1 : 0
        onParameterGestureBegan?()
        onParameterChange?(hit.module.id, codeRef, value)
        activeModuleID = hit.module.id
        stepPaint = StepPaintState(moduleID: hit.module.id, rowY: hit.button.yPt, value: value,
                                   lastPoint: point, painted: [codeRef])
    }

    /// Maluje każdy krok rzędu, który przeciął odcinek od poprzedniej pozycji myszy —
    /// szybki ruch nie przeskakuje kroków.
    func stepPaintContinue(to point: CGPoint) {
        guard var paint = stepPaint,
              let module = modules.first(where: { $0.id == paint.moduleID }),
              let ui = ModuleUIDatabase.shared.uiDef(forID: module.typeID)
        else { return }
        let rect = PatchLayout.moduleRect(module, def: moduleDefinition(module.typeID),
                                          rowOffset: rowOffset, allModules: modules)
        let from = paint.lastPoint
        let sweep = CGRect(x: min(from.x, point.x), y: min(from.y, point.y),
                           width: abs(point.x - from.x), height: abs(point.y - from.y))
            // Ruch czysto poziomy dałby prostokąt zerowej wysokości, a pusty
            // prostokąt niczego nie przecina.
            .insetBy(dx: -0.5, dy: -0.5)
        for btn in ui.buttonsText where Self.isStepButton(btn) && abs(btn.yPt - paint.rowY) < 1 {
            guard !paint.painted.contains(btn.codeRef) else { continue }
            // Pionowo z zapasem wysokości przycisku — ręka nie prowadzi myszy idealnie po rzędzie.
            let target = buttonTextRect(btn, module: module, ui: ui, in: rect)
            let zone = target.insetBy(dx: 0, dy: -target.height)
            guard zone.intersects(sweep) || zone.contains(point) else { continue }
            paint.painted.insert(btn.codeRef)
            let current = btn.codeRef < module.parameters.count ? module.parameters[btn.codeRef] : 0
            if current != paint.value {
                onParameterChange?(module.id, btn.codeRef, paint.value)
            }
        }
        paint.lastPoint = point
        stepPaint = paint
    }
}
