// SequenceTopBar.swift
// Top of the Sequence Editor: Run, the clock of the sequencer being edited, and the patterns 1–8 — the eight
// variations of the patch, so they can be switched on the G2 too.
// → [[Docs/ui/sequence-editor-redesign]]

import G2Core
import G2EditorCore
import SwiftUI

struct SequenceTopBar: RestingPatchView {
    let context: SequenceSlotContext
    let lane: SequenceLane
    let device: DeviceConnection
    @Bindable var panels: PanelController

    private var state: PatchState {
        context.state
    }

    private var target: SequenceTarget {
        lane.editor.target
    }

    /// The clock settings write into the Voice area only.
    private var clock: SequencerClockInfo? {
        target.area == .voice
            ? state.sequencerClock(slot: target.slot, area: target.area, sequencerID: target.moduleID) : nil
    }

    private var clockModule: G2Module? {
        guard let id = clock?.clockID else { return nil }
        return state.slots[target.slot].modules(in: .voice)
            .first { $0.id == id && $0.parameters.count > ClockGenSettings.swing }
    }

    var content: some View {
        let clock = clock, module = clockModule
        HStack(spacing: 7) {
            runButton(module, ownTempo: clock?.followsTopBar == false && module != nil)
            if let clock { clockControls(clock, module: module) }
            Spacer(minLength: 4)
            patterns
            TopBarButton(content: .icon(panels.sequencePinned ? "pin.fill" : "pin"),
                         isOn: panels.sequencePinned, tint: SeqColor.blue) { panels.sequencePinned.toggle() }
                .help("Pin: clicking modules on the patch does not change the sequencer shown here")
        }
        .controlSize(.small)
    }

    // MARK: Run

    /// Run starts the master clock. A clock with its own tempo does not listen to it, so there it switches the clock itself.
    private func runButton(_ module: G2Module?, ownTempo: Bool) -> some View {
        let isActive = module.map { $0.parameters[ClockGenSettings.active] != 0 } ?? true
        let master = device.status == .connected ? device.clockRunning : state.performance.masterClockRunning
        let canRun = ownTempo || device.status == .connected || state.hasPerformanceSettings
        let running = isActive && (ownTempo || master)
        return TopBarButton(content: .iconText(running ? "stop.fill" : "play.fill", running ? "Stop" : "Run"),
                            isOn: running, tint: SeqColor.green, isEnabled: canRun, fixedWidth: 66)
        {
            if ownTempo, let module {
                write(module, ClockGenSettings.active, isActive ? 0 : 1)
                return
            }
            // A clock switched off on the module would stay silent after Run.
            if !running, !isActive, let module { write(module, ClockGenSettings.active, 1) }
            if running || !master { MasterClockView.toggleRun(state: state, device: device) }
        }
        .help(ownTempo ? "This clock has its own tempo: Run switches the clock module on and off"
            : canRun ? "Master clock: start and stop all sequencers that follow the top bar"
            : "A patch file has no master clock — open a performance or connect the G2.")
    }

    // MARK: Clock

    @ViewBuilder
    private func clockControls(_ clock: SequencerClockInfo, module: G2Module?) -> some View {
        let editable = target.slot == state.selectedSlot
        caption("Clock")
        Menu(clock.clockName) {
            ForEach(state.slots[target.slot].modules(in: .voice).filter { $0.typeID == PatchState.clockGeneratorTypeID }, id: \.id) { item in
                Toggle(item.label.isEmpty ? "ClkGen" : item.label, isOn: .init(get: { item.id == clock.clockID }, set: { _ in
                    change { state.setSequencerClock(.existing(item.id), slot: target.slot, sequencerID: target.moduleID) }
                }))
            }
            Divider()
            Button("New clock that follows the top bar") {
                change { state.setSequencerClock(.newFollowingTopBar, slot: target.slot, sequencerID: target.moduleID) }
            }
            Button("New clock with its own tempo") {
                change { state.setSequencerClock(.newOwnTempo, slot: target.slot, sequencerID: target.moduleID) }
            }
        }
        .menuStyle(.button)
        .fixedSize()
        .disabled(clock.clockID == nil || !editable)
        .help(clock.clockID == nil ? "Clocked by \(clock.clockName), not by a clock generator"
            : "The clock generator that drives \(lane.name)")
        if let module {
            TopBarButton(content: .text("Top bar"), isOn: clock.followsTopBar, tint: SeqColor.blue) {
                write(module, ClockGenSettings.source, 1)
            }
            .help("Tempo and Run come from the master clock in the top bar")
            TopBarButton(content: .text("Own tempo"), isOn: !clock.followsTopBar, tint: SeqColor.blue) {
                write(module, ClockGenSettings.source, 0)
            }
            .help("The clock runs at its own tempo")
            tempo(clock, module: module)
            Menu(clock.step?.title ?? "Step") {
                ForEach(SequencerStep.allCases) { step in
                    Toggle(step.title, isOn: .init(get: { step == clock.step }, set: { _ in
                        change { state.setSequencerStep(step, slot: target.slot, sequencerID: target.moduleID) }
                    }))
                }
            }
            .menuStyle(.button)
            .fixedSize()
            .disabled(!editable)
            .help("Step length of \(lane.name). 1/16 comes straight from the clock; the others add a clock divider.")
            SeqNumberControl(title: "Swing", value: module.parameters[ClockGenSettings.swing], range: 0 ... 127, state: state,
                             display: ClockGenSettings.swingText, valueWidth: 46) { write(module, ClockGenSettings.swing, $0) }
            restart(clock, isEnabled: editable)
        }
    }

    private func restart(_ clock: SequencerClockInfo, isEnabled: Bool) -> some View {
        let fits = state.sequencerRestartFits(slot: target.slot, area: target.area, sequencerID: target.moduleID)
        // A chain is restarted after its whole pattern; anything shorter than a bar still says "every bar".
        let bars = lane.editor.isChain ? clock.step.map { Double(lane.editor.total) * $0.beats / 4 } ?? 1 : 1
        let length = bars == bars.rounded() ? "\(Int(bars)) bars" : "this length"
        return TopBarButton(content: .text(!fits ? "No restart at \(length)" : bars > 1 ? "Restart every \(length)" : "Restart every bar"),
                            isOn: clock.restartsEveryBar, tint: SeqColor.blue, isEnabled: isEnabled && (fits || clock.restartsEveryBar))
        {
            change { state.setSequencerRestart(!clock.restartsEveryBar, slot: target.slot, sequencerID: target.moduleID) }
        }
        .help(fits ? "The clock's Sync pulse sends the pattern back to step 1"
            : "The clock's Sync pulse comes every 1, 2, 4, 8, 16 or 32 beats, so it would cut a pattern of \(lane.editor.total) steps short. "
            + "The pattern starts again by itself.")
    }

    @ViewBuilder
    private func tempo(_ clock: SequencerClockInfo, module: G2Module) -> some View {
        if clock.followsTopBar {
            let bpm = device.status == .connected ? device.clockBPM
                : state.hasPerformanceSettings ? state.performance.masterClock : nil
            SeqNumberControl(title: "Tempo", value: bpm ?? 120, range: G2UsbProtocol.masterClockRange, state: state,
                             isEnabled: bpm != nil && !device.clockIsExternal, patchGesture: false,
                             display: { bpm == nil ? "—" : "\($0)" },
                             set: { MasterClockView.setBPM($0, state: state, device: device) })
                .help(device.clockIsExternal ? "The G2 follows an external MIDI clock" : "Tempo of the master clock")
        } else {
            SeqNumberControl(title: "Tempo", value: module.parameters[ClockGenSettings.rate], range: 0 ... 127, state: state,
                             display: { "\(ClockGenSettings.bpm(forRate: $0))" },
                             set: { write(module, ClockGenSettings.rate, $0) })
        }
    }

    // MARK: Patterns

    private var patterns: some View {
        let active = state.slots[target.slot].activeVariation
        return HStack(spacing: 3) {
            caption("Patterns")
            ForEach(0 ..< G2Patch.initVariation, id: \.self) { index in
                Button {
                    SequenceEditorMemory.shared.dropIdea(in: state)
                    state.selectVariation(index, slot: target.slot)
                } label: {
                    HStack(spacing: 3) {
                        Text("\(index + 1)").font(.system(size: 11, weight: .semibold))
                        PatternMiniature(editor: editor(variation: index), color: lane.color).frame(width: 22, height: 14)
                    }
                    .padding(.horizontal, 4)
                    .frame(height: TopBarMetrics.controlSide)
                    .background(RoundedRectangle(cornerRadius: TopBarMetrics.cornerRadius)
                        .fill(index == active ? SeqColor.green.opacity(0.22) : Color.primary.opacity(0.06)))
                    .overlay(RoundedRectangle(cornerRadius: TopBarMetrics.cornerRadius)
                        .strokeBorder(index == active ? SeqColor.green : Color.primary.opacity(0.25), lineWidth: 1))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Pattern \(index + 1)")
            }
        }
        .fixedSize()
        .help("Patterns 1–8 are the eight variations of the patch. The other knobs change with them, "
            + "unless they are locked with Lock Across Variations.")
    }

    private func editor(variation: Int) -> SequenceEditing {
        let whole = lane.editor.whole
        return variation == state.slots[target.slot].activeVariation ? whole : whole.variation(variation)
    }

    private func caption(_ text: String) -> some View {
        Text(text).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize()
    }

    /// Cables change: the idea being heard is kept first, so its Back does not mix with them.
    private func change(_ action: () -> Void) {
        lane.editor.settle()
        action()
    }

    private func write(_ module: G2Module, _ index: Int, _ value: Int) {
        lane.editor.settle()
        state.setParameter(slot: target.slot, moduleID: module.id, paramIndex: index, value: value, area: .voice)
    }
}

/// A pattern as a small picture: notes at their height, hits, or bars. Both rows of a SeqEvent when `editor` has no
/// chosen row.
struct PatternMiniature: RestingPatchView {
    let editor: SequenceEditing
    let color: Color
    var secondColor: Color?

    var content: some View {
        Canvas { context, size in
            let steps = editor.steps
            let width = size.width / CGFloat(steps)
            let values = editor.values
            func bar(_ step: Int, _ y: CGFloat, _ height: CGFloat, _ color: Color) {
                context.fill(Path(CGRect(x: CGFloat(step) * width + width * 0.1, y: y, width: width * 0.8, height: height)), with: .color(color))
            }
            switch editor.layout.kind {
            case .note:
                let played = values.prefix(editor.length)
                let low = (played.min() ?? 60) - 1, high = max((played.max() ?? 72) + 1, low + 12)
                let height = max(2, size.height / 9)
                for step in 0 ..< editor.length where editor.gates[step] != 0 {
                    let level = CGFloat(values[step] - low) / CGFloat(high - low)
                    bar(step, (size.height - height) * (1 - level), height, color)
                }
            case .event:
                let rows = editor.eventRow.map { [$0] } ?? [0, 1]
                let height = size.height / CGFloat(rows.count)
                for (position, row) in rows.enumerated() {
                    let gates = editor.row(row)
                    for step in 0 ..< editor.length where gates[step] != 0 {
                        bar(step, CGFloat(position) * height + height * 0.12, height * 0.76, position == 0 ? color : secondColor ?? color)
                    }
                }
            case .value, .controlled:
                for step in 0 ..< editor.length {
                    let height = max(1, size.height * CGFloat(values[step]) / 127)
                    bar(step, size.height - height, height, color)
                }
            }
        }
    }
}
