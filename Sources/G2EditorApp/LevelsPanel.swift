// LevelsPanel.swift
// The Levels window: one row per module that has a meter, the worst first. It shows the level
// now, the last half minute and the clips, or the highest level of each variation. A row
// points at its module on the canvas → [[Docs/ui/levels]].
//
// What is remembered comes from `LevelRecorder`. The window reads it ten times a second on its
// own clock, so the reports of the G2 wake no view, and draws only the rows that changed.

import G2Core
import G2EditorCore
import SwiftUI

struct LevelsPanel: View {
    let state: PatchState
    let device: DeviceConnection
    let viewState: CanvasViewState
    /// Selects a module and scrolls the canvas to it.
    let onShowModule: (CanvasModule) -> Void

    @State private var byVariation = false
    @AppStorage("levelsHighlightInPatch") private var highlights = true
    /// The row under the mouse.
    @State private var hovered: CanvasModule?
    /// The clicked row: its module stays highlighted.
    @State private var pinned: CanvasModule?
    /// Rows stand still while the mouse is over them.
    @State private var isMouseInside = false
    @State private var order: [CanvasModule] = []
    /// What the clock read last while the G2 plays.
    @State private var sample: LevelsSample?

    private var slot: Int {
        state.selectedSlot
    }

    var body: some View {
        let isLive = device.status == .connected && !device.levels.isPaused
        VStack(spacing: 0) {
            header
            Divider()
            columnTitles
            Divider()
            let shown = (isLive ? sample : nil) ?? currentSample()
            let worst = G2LevelHistory.worstFirst(shown.rows, byVariations: byVariation)
            list(arranged(shown.rows, worst: worst), variation: shown.variation)
                .onChange(of: worst, initial: true) { if !isMouseInside { order = worst } }
                .onChange(of: isMouseInside) { if !isMouseInside { order = worst } }
        }
        .task(id: isLive) {
            sample = nil
            while isLive, !Task.isCancelled {
                let fresh = currentSample()
                if fresh != sample { sample = fresh }
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .onChange(of: highlights ? hovered ?? pinned : nil) { _, module in viewState.highlightedModule = module }
        .onChange(of: slot) { (hovered, pinned) = (nil, nil) }
        .onDisappear { viewState.highlightedModule = nil }
    }

    private func currentSample() -> LevelsSample {
        // Clear must show also when the clock stands.
        _ = device.levels.clears
        let patch = state.patch(inSlot: slot)
        return LevelsSample(rows: device.levels.rows(slot: slot, patch: patch), variation: patch.activeVariation)
    }

    /// The rows in the kept order; a module that is not in it yet stands at the end.
    private func arranged(_ rows: [G2LevelHistory.Row], worst: [CanvasModule]) -> [G2LevelHistory.Row] {
        let byID = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0) })
        let kept = Set(order)
        return (order + worst.filter { !kept.contains($0) }).compactMap { byID[$0] }
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 6) {
            TopBarButton(content: .text("Last 30 s"), isOn: !byVariation) { byVariation = false }
                .help("Level of each meter over the last half minute")
            TopBarButton(content: .text("By variation"), isOn: byVariation) { byVariation = true }
                .help("Highest level each variation has reached since Clear")
            Spacer(minLength: 8)
            TopBarButton(content: .text("Highlight in patch"), isOn: highlights) { highlights.toggle() }
                .help("Point at a row to see its module in the patch, with the cables that feed it")
            TopBarButton(content: .text("Pause"), isOn: device.levels.isPaused) {
                device.levels.setPaused(!device.levels.isPaused)
            }
            .help("Stop the picture and the memory")
            TopBarButton(content: .text("Clear")) { device.levels.clear(slot: slot) }
                .help("Forget the levels of this slot, also those of the variations")
        }
        .padding(.horizontal, 12)
        .frame(height: LevelsMetrics.headerHeight)
        .background(Rectangle().fill(.quaternary.opacity(0.25)))
    }

    private var columnTitles: some View {
        LevelsColumns {
            Text("Module")
        } level: {
            Text("Now")
        } rest: {
            if byVariation {
                HStack(spacing: LevelsMetrics.cellSpacing) {
                    ForEach(1 ... G2LevelHistory.variationCount, id: \.self) {
                        Text("\($0)").frame(maxWidth: .infinity)
                    }
                }
            } else {
                HStack(spacing: LevelsMetrics.spacing) {
                    HStack {
                        Text("30 s ago")
                        Spacer(minLength: 0)
                        Text("now")
                    }
                    Text("Peak").frame(width: LevelsMetrics.numberWidth, alignment: .trailing)
                        .help("Highest level in the last 30 seconds, 0 to 15. The meters turn red at 12.")
                    Text("Clips").frame(width: LevelsMetrics.numberWidth, alignment: .trailing)
                        .help("Overloads in the last 30 seconds. Several within one second count as one: the G2 keeps the red light on that long.")
                }
            }
        }
        .font(.system(size: TopBarMetrics.captionSize, weight: .medium))
        .foregroundStyle(.secondary)
        .frame(height: LevelsMetrics.titlesHeight)
    }

    // MARK: - Rows

    private func list(_ rows: [G2LevelHistory.Row], variation: Int) -> some View {
        ScrollViewReader { scroll in
            ScrollView(.vertical) {
                VStack(spacing: 0) {
                    VStack(spacing: 0) {
                        ForEach(rows) { row in
                            LevelsRow(row: row, activeVariation: byVariation ? variation : nil,
                                      isLit: row.id == (hovered ?? viewState.hoveredModule ?? pinned),
                                      isPinned: row.id == pinned,
                                      onSelectVariation: { state.selectVariation($0, slot: slot) })
                                .equatable()
                                .onHover { inside in
                                    if inside { hovered = row.id } else if hovered == row.id { hovered = nil }
                                }
                                .onTapGesture { click(row.id) }
                            Divider()
                        }
                    }
                    .onHover { isMouseInside = $0 }
                    if rows.isEmpty { emptyNote("No module in this patch has a meter.") }
                    if device.status != .connected { emptyNote("Connect a G2 to see the levels.") }
                }
                // The mark in the corner of the window must not cover the last number.
                .padding(.bottom, LevelsMetrics.bottomSpace)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                    PanelWindows.shared.fitHeight(.levels, to: LevelsMetrics.topHeight + height)
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .onChange(of: viewState.hoveredModule) { _, module in
                if let module { scroll.scrollTo(module) }
            }
        }
    }

    private func emptyNote(_ text: String) -> some View {
        TopBarCaption(text: text)
            .frame(maxWidth: .infinity)
            .padding(12)
    }

    private func click(_ module: CanvasModule) {
        guard pinned != module else { return pinned = nil }
        pinned = module
        onShowModule(module)
    }
}

private struct LevelsSample: Equatable {
    let rows: [G2LevelHistory.Row]
    let variation: Int
}

private enum LevelsMetrics {
    static let spacing: CGFloat = 12
    static let nameWidth: CGFloat = 150
    static let levelWidth: CGFloat = 90
    static let numberWidth: CGFloat = 38
    static let rowHeight: CGFloat = 30
    static let cellSpacing: CGFloat = 4
    static let bottomSpace: CGFloat = 10
    static let headerHeight: CGFloat = 36
    static let titlesHeight: CGFloat = 22
    /// Everything above the rows, with the two lines.
    static let topHeight = headerHeight + titlesHeight + 2
}

/// The columns of the titles and of every row.
private struct LevelsColumns<Name: View, Level: View, Rest: View>: View {
    @ViewBuilder let name: Name
    @ViewBuilder let level: Level
    @ViewBuilder let rest: Rest

    var body: some View {
        HStack(spacing: LevelsMetrics.spacing) {
            name.frame(width: LevelsMetrics.nameWidth, alignment: .leading)
            level.frame(width: LevelsMetrics.levelWidth, alignment: .leading)
            rest.frame(maxWidth: .infinity)
        }
        .padding(.horizontal, 12)
    }
}

/// Green, orange and red of a level — readable on the light and on the dark window, unlike
/// the bright green of the meters on the canvas.
private func levelColor(_ level: Int) -> Color {
    if level >= G2LevelHistory.clipLevel { return Color(red: 0.87, green: 0.22, blue: 0.18) }
    if level >= G2LevelHistory.loudLevel { return Color(red: 0.87, green: 0.59, blue: 0.10) }
    return Color(red: 0.25, green: 0.64, blue: 0.28)
}

private struct LevelsRow: View, Equatable {
    let row: G2LevelHistory.Row
    /// The variation that plays; `nil` = the half minute is shown.
    let activeVariation: Int?
    let isLit: Bool
    let isPinned: Bool
    let onSelectVariation: (Int) -> Void

    nonisolated static func == (one: Self, other: Self) -> Bool {
        one.row == other.row && one.activeVariation == other.activeVariation
            && one.isLit == other.isLit && one.isPinned == other.isPinned
    }

    var body: some View {
        LevelsColumns {
            name
        } level: {
            levels
        } rest: {
            if let activeVariation {
                variations(active: activeVariation)
            } else {
                halfMinute
            }
        }
        .frame(height: LevelsMetrics.rowHeight)
        .opacity(row.isReported ? 1 : 0.45)
        .background(Color.accentColor.opacity(isLit ? 0.18 : 0))
        .overlay(alignment: .leading) {
            if isPinned { Rectangle().fill(Color.accentColor).frame(width: 3) }
        }
        .contentShape(Rectangle())
        .help(row.isReported ? "Click to show it in the patch"
            : "The G2 sends only the first \(G2VisualStream.entriesPerMessage) meters and lights of a slot; this one is past them")
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(row.name), peak \(row.peak), \(row.clips) clips")
    }

    private var name: some View {
        HStack(spacing: 5) {
            Text(row.name)
                .fontWeight(.medium)
                .layoutPriority(1)
            if row.typeName != row.name { Text(row.typeName).foregroundStyle(.secondary) }
            if row.id.area == .fx { Text("FX").foregroundStyle(.secondary) }
        }
        .font(.system(size: TopBarMetrics.labelSize))
        .lineLimit(1)
    }

    private var levels: some View {
        VStack(spacing: 2) {
            ForEach(Array(row.levels.enumerated()), id: \.offset) { _, level in
                Canvas { ctx, size in
                    let track = Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 1.5)
                    ctx.fill(track, with: .color(.primary.opacity(0.13)))
                    ctx.clip(to: track)
                    let width = size.width * CGFloat(level) / CGFloat(G2LevelHistory.maxLevel)
                    ctx.fill(Path(CGRect(x: 0, y: 0, width: width, height: size.height)),
                             with: .color(levelColor(level)))
                }
                .frame(height: row.levels.count > 2 ? 4 : 6)
            }
        }
    }

    private var halfMinute: some View {
        HStack(spacing: LevelsMetrics.spacing) {
            Canvas { ctx, size in
                let step = size.width / CGFloat(row.history.count)
                for (index, level) in row.history.enumerated() where level > 0 {
                    let height = size.height * CGFloat(level) / CGFloat(G2LevelHistory.maxLevel)
                    ctx.fill(Path(CGRect(x: CGFloat(index) * step, y: size.height - height,
                                         width: max(step - 1, 1), height: height)),
                             with: .color(levelColor(level)))
                }
            }
            .frame(height: 22)
            .background(Color.primary.opacity(0.06))
            .clipShape(RoundedRectangle(cornerRadius: 3))
            number(row.peak, warns: row.peak >= G2LevelHistory.clipLevel)
            number(row.clips, warns: row.clips > 0)
        }
    }

    private func number(_ value: Int, warns: Bool) -> some View {
        Text("\(value)")
            .font(.system(size: TopBarMetrics.labelSize, weight: warns ? .bold : .regular))
            .monospacedDigit()
            .foregroundStyle(warns ? Color.red : Color.primary)
            .frame(width: LevelsMetrics.numberWidth, alignment: .trailing)
    }

    private func variations(active: Int) -> some View {
        HStack(spacing: LevelsMetrics.cellSpacing) {
            ForEach(Array(row.variationPeaks.enumerated()), id: \.offset) { index, peak in
                Button { onSelectVariation(index) } label: {
                    Text(peak > 0 ? "\(peak)" : " ")
                        .font(.system(size: TopBarMetrics.labelSize, weight: .medium))
                        .monospacedDigit()
                        .frame(maxWidth: .infinity)
                        .frame(height: 21)
                        .background(RoundedRectangle(cornerRadius: TopBarMetrics.smallCornerRadius)
                            .fill(peak > 0 ? levelColor(peak).opacity(0.32) : Color.primary.opacity(0.06)))
                        .overlay(RoundedRectangle(cornerRadius: TopBarMetrics.smallCornerRadius)
                            .strokeBorder(index == active ? Color.accentColor : Color.primary.opacity(0.2),
                                          lineWidth: index == active ? 2 : 1))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(peak > 0 ? "Variation \(index + 1): highest level \(peak) of \(G2LevelHistory.maxLevel)"
                    : "Variation \(index + 1) has not been played yet")
                .accessibilityLabel("Variation \(index + 1), \(peak > 0 ? "highest level \(peak)" : "not played yet")")
            }
        }
    }
}
