// SequencePartStrip.swift
// A pattern of 32 steps or more in the Sequence Editor: which 16 steps are shown, the whole of it, and Follow. The
// buttons for 16 steps more or less, and the notice over sequencers whose cables do not make one pattern.
// → [[Docs/ui/sequencer-chains]]

import G2Core
import G2EditorCore
import SwiftUI

struct SequencePartStrip: RestingPatchView {
    let context: SequenceSlotContext
    /// The pattern the parts belong to, in the view shown.
    let editor: SequenceEditing
    let color: Color
    /// What +16 makes longer, as beside Length.
    let resized: [SequenceEditing]
    /// Over the rows of all sequencers: the chosen one, whose notes the pictures show also when another one is the longest.
    let chosen: SequenceLane?
    @Bindable private var memory = SequenceEditorMemory.shared

    init(context: SequenceSlotContext, editor: SequenceEditing, color: Color, resized: [SequenceEditing], chosen: SequenceLane?) {
        self.context = context
        self.editor = editor
        self.color = color
        self.resized = resized
        self.chosen = chosen
    }

    private var isForAll: Bool {
        chosen != nil
    }

    var content: some View {
        // From five parts on there is no room for the picture beside the name; the caption takes the place of one.
        let compact = editor.parts.count > (isForAll ? 3 : 4)
        HStack(spacing: 5) {
            if isForAll { caption }
            ForEach(editor.parts.indices, id: \.self) { part($0, compact: compact) }
            if editor.parts.count < PatchState.maxSequencerParts { SequenceLengthenButton(context: context, editors: resized, isTile: true) }
            button(isOn: editor.scope == .whole, title: "1–\(editor.total)", subtitle: "whole") { show(.whole) }
                .fixedSize(horizontal: true, vertical: false)
                .help("Shows every step at once; the tools then change all of them")
            TopBarButton(content: .text("Follow"), isOn: memory.follows && editor.scope != .whole, tint: SeqColor.blue,
                         isEnabled: editor.scope != .whole) { memory.follows.toggle() }
                .fixedSize()
                .help("Shows the part that plays now. Editing a step switches it off.")
                .background(PartFollower(editor: editor))
        }
        .frame(height: 38)
    }

    private var caption: some View {
        let same = context.sequencers.filter { $0.parts.count == editor.parts.count }.count
        return VStack(alignment: .leading, spacing: 1) {
            Text("Steps in view").font(.system(size: 12, weight: .semibold))
            Text("\(same > 1 ? "\(same) rows" : context.name(editor)): \(editor.total) steps")
                .font(.system(size: 10)).foregroundStyle(.secondary)
        }
        .lineLimit(1)
        .frame(width: 106, alignment: .leading)
        .help("Which steps the rows below show. As many as the longest sequencer has; a shorter one starts again.")
    }

    private func part(_ index: Int, compact: Bool) -> some View {
        let view = editor.showing(.part(index)), drawn = chosen?.editor.aligned(to: view) ?? view
        // A shorter pattern goes round again under the later steps of the longest one.
        let isAgain = chosen.map { index >= $0.editor.parts.count } ?? false
        let name = isAgain ? "repeats" : chosen?.name ?? context.partName(index, of: editor)
        return button(isOn: editor.scope == .part(index), title: view.stepsText, short: "\(view.firstStep + 1)", subtitle: compact ? nil : name) {
            show(.part(index))
        } picture: {
            PatternMiniature(editor: drawn, color: chosen?.color ?? color, secondColor: color.opacity(0.6))
                .overlay { PlayheadMark(editor: drawn, look: .miniature) }
                .frame(height: compact ? 13 : 24)
                .opacity(isAgain ? 0.4 : 1)
        }
        .help(isForAll ? "Shows steps \(view.stepsText) of every row. The picture is of the chosen one. The tools then change only these steps of the ticked rows."
            : "Steps \(view.stepsText): \(context.partName(index, of: editor)). The tools then change only this part. Right-click for more.")
        // Among all rows it would not say which sequencer it means.
        .contextMenu { if !isForAll { PartMenu(context: context, editor: editor, index: index) } }
    }

    private func show(_ scope: SequenceEditing.Scope) {
        if memory.follows { memory.follows = false }
        memory.scope = scope
    }

    private func button(isOn: Bool, title: String, short: String? = nil, subtitle: String?, action: @escaping () -> Void,
                        @ViewBuilder picture: () -> some View = { EmptyView() }) -> some View
    {
        let layout = subtitle == nil ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(spacing: 8))
        return Button(action: action) {
            layout {
                VStack(alignment: .leading, spacing: 1) {
                    if let subtitle {
                        Text(title).fixedSize()
                        Text(subtitle).font(.system(size: 10)).foregroundStyle(.secondary)
                            .fixedSize(horizontal: !isForAll, vertical: true)
                            .frame(width: isForAll ? 52 : nil, alignment: .leading)
                    } else {
                        // Many parts in a small window: only where each one starts.
                        ViewThatFits(in: .horizontal) {
                            Text(title).fixedSize()
                            Text(short ?? title).fixedSize()
                        }
                    }
                }
                .font(.system(size: 12, weight: .semibold).monospacedDigit())
                .lineLimit(1)
                picture()
            }
            .padding(.horizontal, subtitle == nil ? 5 : 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 5).fill(isOn ? SeqColor.blue.opacity(0.3) : SeqColor.card))
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(isOn ? SeqColor.blue : SeqColor.cardBorder, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Steps \(title)")
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// Right-click on 16 steps of a longer pattern.
private struct PartMenu: View {
    let context: SequenceSlotContext
    let editor: SequenceEditing
    let index: Int

    var body: some View {
        let part = editor.showing(.part(index)), memory = editor.memory, steps = part.stepsText
        Button("Copy Steps \(steps)") {
            editor.settle()
            part.copy()
        }
        Button("Paste into Steps \(steps)") { part.paste() }
            .disabled(memory.clipboard == nil)
        Button("Clear Steps \(steps)") { part.clear() }
        Divider()
        Button("Delete Steps \(steps)", role: .destructive) { editor.removePart(at: index, with: context.withTheirVoices([editor])) }
            .disabled(context.slot != context.state.selectedSlot)
    }
}

/// Switches to the part that plays. Its own view: it reads the playing step, which changes many times a second.
private struct PartFollower: RestingPatchView {
    let editor: SequenceEditing

    var content: some View {
        let playing = SequencePlayhead.playing(editor)?.part
        Color.clear
            .onChange(of: playing, initial: true) { follow(playing) }
            .onChange(of: editor.memory.follows) { follow(playing) }
    }

    /// An idea being tried stays in view.
    private func follow(_ part: Int?) {
        let memory = editor.memory
        guard let part, memory.follows, editor.scope != .whole, !memory.audition.isActive, memory.scope != .part(part) else { return }
        memory.scope = .part(part)
    }
}

/// −16: the last module goes, in all of `editors` that have more than one.
struct SequenceShortenButton: RestingPatchView {
    let context: SequenceSlotContext
    let editors: [SequenceEditing]

    var content: some View {
        let chains = editors.filter(\.isChain)
        TopBarButton(content: .text("−16"), isEnabled: !chains.isEmpty && context.slot == context.state.selectedSlot) {
            SequenceEditing.removeParts(of: ResizedTogether.chosen(of: chains), in: context.state)
        }
        .help(chains.isEmpty ? "This pattern has one module already; set Length for fewer than 16 steps"
            : "Takes the last 16 steps of \(chains.map { context.name($0) }.joined(separator: ", ")) away, with their module. One ⌘Z brings them back."
            + ResizedTogether.hint(chains, in: context))
    }
}

/// +16 and −16 change several sequencers at once: the ticked rows, or the voices of the chords. With ⌥ only the first one
/// gets another length, for patterns that are meant to drift apart.
@MainActor
private enum ResizedTogether {
    static func chosen(of editors: [SequenceEditing]) -> [SequenceEditing] {
        NSEvent.modifierFlags.contains(.option) ? Array(editors.prefix(1)) : editors
    }

    static func hint(_ editors: [SequenceEditing], in context: SequenceSlotContext) -> String {
        editors.count > 1 ? " Hold ⌥ to change only \(context.name(editors[0]))." : ""
    }
}

/// +16: one more module with all its cables. The new steps start as a copy of the last 16.
struct SequenceLengthenButton: RestingPatchView {
    let context: SequenceSlotContext
    /// The first one is the one shown; the other ticked ones of the All view grow together with it, as one ⌘Z.
    let editors: [SequenceEditing]
    /// The place after the last 16 steps, as high as they are.
    var isTile = false
    @State private var explains = false

    var content: some View {
        let refused = editors.first { $0.partRefusal != nil }
        let refusal = refused.flatMap { editor in editor.partRefusal?.text(for: editor) } ?? together
        if isTile {
            let isFull = refused.map { $0.partRefusal.map { [.tooHeavy, .areaFull].contains($0) } == true } ?? (refusal != nil)
            Button { press(refusal) } label: {
                VStack(spacing: 1) {
                    Text("+16").font(.system(size: 12, weight: .semibold))
                    Text(refusal == nil ? "steps" : isFull ? "no room" : "why not?").font(.system(size: 10)).foregroundStyle(.secondary)
                }
                .foregroundStyle(refusal == nil ? .primary : .secondary)
                .fixedSize()
                .padding(.horizontal, 8)
                .frame(maxHeight: .infinity)
                .background(RoundedRectangle(cornerRadius: 5).fill(refusal == nil ? SeqColor.card : .clear))
                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(SeqColor.cardBorder, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Add 16 steps")
            .help(refusal ?? help)
            .explanation(refusal, isPresented: $explains)
        } else {
            ExplainedButton(title: "+16", refusal: refusal, help: help) { press(nil) }
        }
    }

    /// Why all of them together do not fit, where each one alone would: some would stay short.
    private var together: String? {
        guard editors.count > 1 else { return nil }
        let isRefused = [PatchArea.voice, .fx].contains { area in
            let ids = editors.filter { $0.target.area == area }.map(\.target.moduleID)
            return ids.count > 1 && context.state.loopStepsRefusal(slot: context.slot, area: area, sequencerIDs: ids) != nil
        }
        return isRefused ? "The patch is full: 16 more steps for \(names) do not fit together." : nil
    }

    private var names: String {
        editors.map { context.name($0) }.joined(separator: ", ")
    }

    private var help: String {
        "Makes \(names) 16 steps longer: one more module, cabled in a row with this one. "
            + "It starts as a copy of the last 16 steps. One ⌘Z removes it." + ResizedTogether.hint(editors, in: context)
    }

    private func press(_ refusal: String?) {
        guard refusal == nil else {
            explains = true
            return
        }
        let editor = editors[0]
        guard editor.addPart(with: Array(ResizedTogether.chosen(of: editors).dropFirst())) else { return }
        let memory = editor.memory
        memory.follows = false
        if memory.scope != .whole || !editor.isChain { memory.scope = .part(editor.parts.count) }
    }
}

extension PatchState.SequencerPartRefusal {
    var text: String {
        switch self {
        case .noChain: "Not possible here: a sequencer without a Link output, cables that need fixing, or a slot that is not selected."
        case .longest: "\(PatchState.maxSequencerParts * SequencerLayout.steps) steps are the most this window builds."
        case .areaFull: "No room for another module in this area."
        case .tooHeavy: "Not enough DSP or memory left for one more sequencer."
        case .loopInputTaken: "Something else is cabled to the Loop input, which a longer pattern needs for itself."
        }
    }

    /// With the numbers of the patch when it is full.
    @MainActor
    func text(for editor: SequenceEditing) -> String {
        guard self == .tooHeavy, editor.state.slots.indices.contains(editor.target.slot) else { return text }
        let load = G2PatchLoad.estimate(area: editor.target.area, patch: editor.state.slots[editor.target.slot])
        let after = load.adding(typeID: editor.module.typeID)
        let uses = [(after.cyclesPercent, load.cyclesPercent, "DSP cycles"), (after.memoryPercent, load.memoryPercent, "DSP memory")]
            .filter { $0.0 > 100 }.map { String(format: "%.1f %% of the %@ (now %.1f %%)", $0.0, $0.2, $0.1) }
        return "The patch is full: with 16 more steps it would need \(uses.joined(separator: " and ")). "
            + "Delete modules or a sequencer you do not need to make room."
    }
}

/// Over a sequencer that is cabled in a row with others, but not so that they play one after another.
struct SequenceCableNotice: RestingPatchView {
    let context: SequenceSlotContext
    let editor: SequenceEditing
    let chain: SequencerChain

    var content: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(SeqColor.orange)
            Text("\(names) are cabled in a row, but \(reason).")
                .font(.system(size: 12)).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            TopBarButton(content: .text("Fix cables"), isOn: true, tint: SeqColor.orange, isEnabled: context.slot == context.state.selectedSlot) {
                editor.settle()
                context.state.fixSequencerChain(chain, slot: context.slot, area: editor.target.area)
            }
            .help("Cables them as one pattern of \(chain.modules.count * SequencerLayout.steps) steps at most: one clock, Link to the next Rst, "
                + "rows through all of them. The notes stay. One ⌘Z takes it back.")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 7).fill(SeqColor.orange.opacity(0.14)))
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(SeqColor.orange.opacity(0.7), lineWidth: 1))
    }

    private var names: String {
        let names = chain.modules.map { id in
            context.editor(for: .init(slot: context.slot, area: editor.target.area, moduleID: id)).map(context.name) ?? "?"
        }
        return names.count > 4 ? "\(names[0]) … \(names[names.count - 1]) (\(names.count) modules)" : names.dropLast().joined(separator: ", ") + " and " + names[names.count - 1]
    }

    private var reason: String {
        let order: [(SequencerChain.Fault, String)] = [
            (.moduleLoops, "one of them stands in Loop, so it never hands over to the next"),
            (.differentClocks, "they do not share one clock"),
            (.brokenRow, "a row does not run through all of them"),
            (.strayStart, "one of the later ones is started from the outside"),
            (.notParked, "the restart does not stop the later ones, so two would play at once"),
        ]
        return order.first { chain.faults.contains($0.0) }?.1 ?? "not as one pattern"
    }
}
