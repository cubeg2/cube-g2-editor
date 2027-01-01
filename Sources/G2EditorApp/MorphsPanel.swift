// MorphsPanel.swift
// The Morphs window: every parameter that follows a morph in the current variation, grouped
// under the eight morphs. The tiles on the left are the ones of the slot bar (`MorphTile`);
// a row shows the range of one parameter as a bar that can be dragged. What the rows say
// comes from `G2MorphOverview` → [[Docs/ui/morphs]].

import G2Core
import G2EditorCore
import SwiftUI

struct MorphsPanel: View {
    let state: PatchState
    /// Shows a module on the canvas.
    let onShowModule: (PatchArea, Int) -> Void

    /// The parameter marked in all its morphs (the "3 morphs" button).
    @State private var marked: G2MorphOverview.ParameterKey?
    @State private var headerHeight: CGFloat = 0
    @State private var rowsHeight: CGFloat = 0

    private var slot: Int {
        state.selectedSlot
    }

    var body: some View {
        let overview = G2MorphOverview(patch: state.patch(inSlot: slot))
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                header(count: overview.parameterCount)
                Divider()
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { headerHeight = $0 }
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(0 ..< G2Morph.count, id: \.self) { morph in
                        if !overview.rows[morph].isEmpty {
                            group(morph, rows: overview.rows[morph])
                            Divider()
                        }
                    }
                    emptyMorphs((0 ..< G2Morph.count).filter { overview.rows[$0].isEmpty })
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { rowsHeight = $0 }
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        // The window is as tall as its rows; on a small screen they scroll.
        .onChange(of: headerHeight + rowsHeight) { _, height in
            PanelWindows.shared.fitHeight(.morphs, to: height)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .onChange(of: slot) { marked = nil }
    }

    private func header(count: Int) -> some View {
        let header = state.header(slot: slot)
        let limit = G2Morph.maxAssignmentsPerVariation
        return HStack(spacing: 8) {
            TopBarCaption(text: "Morph", secondLine: "Groups")
            TopBarValueField(text: header.name, width: 130)
            TopBarCaption(text: "Variation:")
            TopBarValueField(text: "\(header.activeVariation + 1)", width: TopBarMetrics.controlSide)
            Spacer(minLength: 8)
            TopBarCaption(text: "Knobs:")
            TopBarValueField(text: "\(count) / \(limit)", width: 58, warning: count >= limit ? .orange : nil)
                .help("Knobs that follow a morph in this variation. A knob under several morphs counts once.")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Rectangle().fill(.quaternary.opacity(0.25)))
    }

    private func group(_ morph: Int, rows: [G2MorphOverview.Row]) -> some View {
        HStack(alignment: .top, spacing: 12) {
            MorphTile(state: state, slot: slot, morph: morph)
            VStack(spacing: 2) {
                ForEach(rows) { row in
                    MorphRangeRow(state: state, slot: slot, row: row,
                                  isMarked: marked == row.key,
                                  onMark: { marked = marked == row.key ? nil : row.key },
                                  onShowModule: onShowModule)
                }
            }
            // One or two rows stand level with the tile, more of them start at its top.
            .frame(minHeight: MorphTile.height)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }

    @ViewBuilder
    private func emptyMorphs(_ morphs: [Int]) -> some View {
        if !morphs.isEmpty {
            HStack(spacing: MorphBarView.tileSpacing) {
                ForEach(morphs, id: \.self) { MorphTile(state: state, slot: slot, morph: $0) }
                TopBarCaption(text: "No knobs assigned")
                    .padding(.leading, 8)
                    .help("Option-drag a knob in the patch to make it follow the red morph")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
        }
    }
}

/// One parameter under one morph: name, range, value now, remove.
private struct MorphRangeRow: View {
    let state: PatchState
    let slot: Int
    let row: G2MorphOverview.Row
    let isMarked: Bool
    let onMark: () -> Void
    let onShowModule: (PatchArea, Int) -> Void

    var body: some View {
        HStack(spacing: 12) {
            name.frame(width: 172, alignment: .leading)
            MorphRangeBar(row: row, tint: MorphIndicator.color(focused: state.focusedMorph == row.id.morph),
                          onBegin: { state.beginParameterGesture() },
                          onChange: { setRange($0) },
                          onEnd: { state.endParameterGesture() })
            Text("\(row.baseText) → \(row.endText)")
                .foregroundStyle(.secondary)
                .frame(width: 128, alignment: .leading)
            Text(row.currentText)
                .fontWeight(.medium)
                .frame(width: 58, alignment: .trailing)
                .help("Value now, with all its morphs")
            Button { setRange(0) } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 20, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Remove from this morph")
            .accessibilityLabel("Remove from this morph")
        }
        .font(.system(size: TopBarMetrics.labelSize))
        .monospacedDigit()
        .lineLimit(1)
        .frame(height: 24)
        .padding(.horizontal, 4)
        .background(RoundedRectangle(cornerRadius: TopBarMetrics.smallCornerRadius)
            .fill(Color.primary.opacity(isMarked ? 0.12 : 0)))
    }

    private var name: some View {
        HStack(spacing: 6) {
            Button {
                if let area = row.area { onShowModule(area, row.key.moduleID) }
            } label: {
                Text("\(row.moduleName) · \(row.parameterName)")
                    .fontWeight(.medium)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(row.area.map { "Show in the \($0 == .voice ? "Voice" : "FX") area" } ?? "Patch Settings")
            if row.area == .fx {
                Text("FX").foregroundStyle(.secondary)
            }
            if row.morphCount > 1 {
                Button(action: onMark) {
                    Text("\(row.morphCount) morphs")
                        .font(.system(size: TopBarMetrics.captionSize))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 5)
                        .frame(height: TopBarMetrics.smallControlHeight)
                        .background(RoundedRectangle(cornerRadius: TopBarMetrics.smallCornerRadius)
                            .fill(Color.primary.opacity(0.06)))
                        .overlay(RoundedRectangle(cornerRadius: TopBarMetrics.smallCornerRadius)
                            .strokeBorder(Color.primary.opacity(0.25), lineWidth: 1))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .fixedSize()
                .help("Mark this knob in all its morphs")
            }
        }
    }

    private func setRange(_ range: Int) {
        state.setMorphRange(location: row.key.location, moduleID: row.key.moduleID,
                            paramIndex: row.key.paramIndex, morph: row.id.morph, range: range, slot: slot)
    }
}

/// The range on the scale of the parameter: a line at the knob's own value, a coloured bar to
/// where the morph takes it, a dotted line where the parameter is now. Dragging anywhere on
/// the bar moves its end; with Shift ten times slower.
private struct MorphRangeBar: View {
    let row: G2MorphOverview.Row
    let tint: Color
    let onBegin: () -> Void
    let onChange: (Int) -> Void
    let onEnd: () -> Void

    @State private var dragStart: Int?
    @State private var fine = false

    private static let handle: CGFloat = 14
    private static let track: CGFloat = 6

    var body: some View {
        GeometryReader { geometry in
            // The handle stays inside the bar also at both ends of the scale.
            let width = max(1, geometry.size.width - Self.handle)
            Canvas { context, size in draw(context, size, width: width) }
                .contentShape(Rectangle())
                .gesture(drag(width: width))
        }
        .frame(height: 18)
        .help("Drag to change the range")
        .accessibilityElement()
        .accessibilityLabel("\(row.moduleName) \(row.parameterName) range")
        .accessibilityValue(row.endText)
        .accessibilityAdjustableAction { direction in
            let step = direction == .increment ? 1 : -1
            // Two steps when one lands on the knob's own value.
            if let range = row.range(endingAt: row.end + step) ?? row.range(endingAt: row.end + 2 * step) {
                onChange(range)
            }
        }
    }

    private func drag(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 1)
            .onChanged { drag in
                if dragStart == nil {
                    dragStart = row.end
                    fine = FineAdjust.isHeld
                    onBegin()
                }
                let points = drag.translation.width * (fine ? FineAdjust.slowdown : 1)
                let value = (dragStart ?? row.end) + Int((points / width * CGFloat(row.maxValue)).rounded())
                if let range = row.range(endingAt: value) { onChange(range) }
            }
            .onEnded { _ in
                guard dragStart != nil else { return }
                dragStart = nil
                onEnd()
            }
    }

    private func draw(_ context: GraphicsContext, _ size: CGSize, width: CGFloat) {
        let middle = size.height / 2
        let x = { (value: Int) in Self.handle / 2 + CGFloat(value) / CGFloat(row.maxValue) * width }
        let track = Path(roundedRect: CGRect(x: Self.handle / 2, y: middle - Self.track / 2,
                                             width: width, height: Self.track), cornerRadius: Self.track / 2)
        context.fill(track, with: .color(.primary.opacity(0.1)))
        context.stroke(track, with: .color(.primary.opacity(0.22)), lineWidth: 0.5)

        let (from, to) = (x(row.base), x(row.end))
        context.fill(Path(CGRect(x: min(from, to), y: middle - Self.track / 2,
                                 width: abs(to - from), height: Self.track)), with: .color(tint))
        context.fill(Path(CGRect(x: from - 1, y: middle - 7, width: 2, height: 14)),
                     with: .color(.primary.opacity(0.85)))
        if row.current != row.base {
            var line = Path()
            line.move(to: CGPoint(x: x(row.current), y: middle - 8))
            line.addLine(to: CGPoint(x: x(row.current), y: middle + 8))
            context.stroke(line, with: .color(.primary.opacity(0.85)),
                           style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [0.1, 3.4]))
        }
        let ring = CGRect(x: to - Self.handle / 2 + 1.5, y: middle - Self.handle / 2 + 1.5,
                          width: Self.handle - 3, height: Self.handle - 3)
        context.fill(Path(ellipseIn: ring), with: .color(Color(white: 0.89)))
        context.stroke(Path(ellipseIn: ring), with: .color(tint), lineWidth: 3)
    }
}
