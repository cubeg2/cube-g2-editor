// PatchCanvasView+Arrows.swift
// The ▲▼ drawn on modules: under a fader, the octave of SeqNote, the presets of DrumSynth.
//
// A click is one step, holding goes on until the mouse button is released, and ⌘Z takes the whole press back.
// The +/- buttons have their own gesture (`incDecPressGesture`), the strip under a knob its own view (`knobArrow`).

import G2Core
import SwiftUI

/// The arrow held down, kept as a place: each step finds it anew, so it reads the values of that moment.
struct ArrowHold: Equatable {
    let point: CGPoint
    let screenPos: CGPoint
    var step = 0
}

extension DragGesture.Value {
    /// The beginning of a press. Not "no movement at all": a hand that moves while pressing can make the first call
    /// come with a point of travel, and the button then did nothing.
    var isPressStart: Bool {
        hypot(translation.width, translation.height) < 3
    }
}

extension PatchCanvasView {
    struct ModuleArrow {
        let interval: TimeInterval
        let press: (_ screenPos: CGPoint) -> Void
    }

    /// Attached beside the tap, like `incDecPressGesture`: away from the arrows it does nothing.
    var arrowPressGesture: some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { g in
                guard g.isPressStart, arrowHold == nil, selection.pendingPaste == nil else { return }
                let point = CGPoint(x: g.startLocation.x / zoom, y: g.startLocation.y / zoom)
                guard let arrow = moduleArrow(at: point) else { return }
                arrowHold = ArrowHold(point: point, screenPos: g.startLocation)
                onParameterGestureBegan?()
                arrow.press(g.startLocation)
                arrowRepeatTask?.cancel()
                arrowRepeatTask = Task { @MainActor in
                    try? await Task.sleep(for: .seconds(PressRepeat.delay))
                    while !Task.isCancelled, PressRepeat.isMouseDown() {
                        // The step itself runs in `repeatHeldArrow`, in the view of that moment: this copy would
                        // see the values from the start of the press.
                        arrowHold?.step += 1
                        try? await Task.sleep(for: .seconds(arrow.interval))
                    }
                    if !Task.isCancelled { releaseArrow() }
                }
            }
            .onEnded { _ in releaseArrow() }
    }

    func repeatHeldArrow(_ hold: ArrowHold?) {
        guard let hold, hold.step > 0 else { return }
        moduleArrow(at: hold.point)?.press(hold.screenPos)
    }

    private func releaseArrow() {
        arrowRepeatTask?.cancel()
        arrowRepeatTask = nil
        guard arrowHold != nil else { return }
        arrowHold = nil
        onParameterGestureEnded?()
    }

    /// Whether an arrow of any kind is there, the strip under a knob included: a double click on it is two quick steps,
    /// not the value field.
    func isArrow(at point: CGPoint) -> Bool {
        if findHoverHit(at: point)?.btnsRect?.contains(point) == true { return true }
        return moduleArrow(at: point) != nil || findIncDecButton(at: point) != nil
    }

    func moduleArrow(at point: CGPoint) -> ModuleArrow? {
        let ro = rowOffset
        let mods = modules
        for module in mods {
            guard let ui = ModuleUIDatabase.shared.uiDef(forID: module.typeID) else { continue }
            let rect = PatchLayout.moduleRect(module, def: moduleDefinition(module.typeID),
                                              rowOffset: ro, allModules: mods)
            // The arrows stick out of a module by a point at most.
            guard rect.insetBy(dx: -2, dy: -2).contains(point) else { continue }
            if let arrow = faderArrow(at: point, module: module, ui: ui, rect: rect)
                ?? octaveArrow(at: point, module: module, ui: ui, rect: rect)
                ?? drumPresetArrow(at: point, module: module, ui: ui, rect: rect)
            {
                return arrow
            }
        }
        return nil
    }

    private func faderArrow(at point: CGPoint, module: G2Module, ui: ModuleUIDef, rect: CGRect) -> ModuleArrow? {
        for knob in ui.knobs where knob.type == .slider || knob.type == .seqSlider {
            let fader = faderLayout(module: module, knob: knob, ui: ui, rect: rect)
            let isUp = fader.up.insetBy(dx: -1, dy: -1).contains(point)
            guard isUp || fader.down.insetBy(dx: -1, dy: -1).contains(point) else { continue }
            return ModuleArrow(interval: PressRepeat.valueInterval) { screenPos in
                let range = knobRange(module, knob.codeRef)
                let current = module.parameters.indices.contains(knob.codeRef) ? module.parameters[knob.codeRef] : 0
                let next = min(range.upperBound, max(range.lowerBound, current + (isUp ? 1 : -1)))
                onParameterChange?(module.id, knob.codeRef, next)
                showSeqSliderTooltip(SliderReadout(moduleID: module.id, paramIndex: knob.codeRef, infoFunc: knob.infoFunc,
                                                   textField: linkedTextField(for: knob, in: ui)),
                                     screenPos: screenPos)
                faderButtonFlash = (moduleID: module.id, codeRef: knob.codeRef, isUp: isUp)
                faderButtonFlashTask?.cancel()
                faderButtonFlashTask = Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 150_000_000)
                    if !Task.isCancelled { faderButtonFlash = nil }
                }
            }
        }
        return nil
    }

    /// SeqNote: the octaves shown on the module.
    private func octaveArrow(at point: CGPoint, module: G2Module, ui: ModuleUIDef, rect: CGRect) -> ModuleArrow? {
        for graph in ui.graphs where graph.graphFunc == 26 && !ui.seqNoteKnobs.isEmpty {
            let screen = CGRect(x: rect.minX + graph.xPt, y: rect.minY + graph.yPt,
                                width: graph.widthPt, height: UIMetrics.textFieldHeight)
            let frames = octaveButtonFrames(under: screen)
            let isUp = frames.up.insetBy(dx: -1, dy: -1).contains(point)
            guard isUp || frames.down.insetBy(dx: -1, dy: -1).contains(point) else { continue }
            return ModuleArrow(interval: PressRepeat.listInterval) { _ in
                let zoomLevel = seqNoteZoomLevel[module.id] ?? 1
                let octaves = [3, 2, 1][max(0, min(2, zoomLevel))]
                let notes = ui.seqNoteKnobs.map { knob in
                    module.parameters.indices.contains(knob.codeRef) ? module.parameters[knob.codeRef] : 60
                }
                let low = seqNoteScrollOffset[module.id] ?? noteViewRange(params: notes, zoomLevel: zoomLevel).lo
                // Whole octaves from C, C0 (12) at the lowest.
                let octave = max(12, (low / 12) * 12)
                seqNoteScrollOffset[module.id] = max(12, min(127 - octaves * 12, octave + (isUp ? 12 : -12)))
                octaveButtonFlash = (moduleID: module.id, isUp: isUp)
                octaveButtonFlashTask?.cancel()
                octaveButtonFlashTask = Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 150_000_000)
                    if !Task.isCancelled { octaveButtonFlash = nil }
                }
            }
        }
        return nil
    }

    private func drumPresetArrow(at point: CGPoint, module: G2Module, ui: ModuleUIDef, rect: CGRect) -> ModuleArrow? {
        for graph in ui.graphs where graph.graphFunc == 46 {
            let selector = CGRect(x: rect.minX + graph.xPt, y: rect.minY + graph.yPt,
                                  width: graph.widthPt, height: graph.heightPt)
            let buttons = drumSynthPresetButtonRects(in: selector)
            let isUp = buttons.up.insetBy(dx: -1, dy: -1).contains(point)
            guard isUp || buttons.down.insetBy(dx: -1, dy: -1).contains(point) else { continue }
            return ModuleArrow(interval: PressRepeat.listInterval) { _ in
                let presets = DrumSynthPreset.data
                let current = drumSynthPresetIndex(for: module.parameters)
                // As in the original: after the knobs were changed by hand, the first ▲ goes back to Kick 1.
                let next = isUp ? min(presets.count - 1, (current ?? -1) + 1) : (current ?? 0) - 1
                guard presets.indices.contains(next), next != current else { return }
                for (index, value) in presets[next].values.enumerated() {
                    onParameterChange?(module.id, index, value)
                }
            }
        }
        return nil
    }
}
