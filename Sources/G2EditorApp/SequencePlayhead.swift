// SequencePlayhead.swift
// The step playing now and the line at the end of the pattern, drawn over the step grids of the Sequence Editor.
// → [[Docs/ui/sequence-editor-redesign]]

import G2Core
import G2EditorCore
import SwiftUI

/// The step a sequencer is playing now, from the LED-group stream; nil when nothing streams.
@MainActor
enum SequencePlayhead {
    private static func step(of target: SequenceTarget, length: Int) -> Int? {
        guard let device = SequenceEditorMemory.shared.device, device.status == .connected,
              device.meterSlot == target.slot,
              let reading = device.ledGroups.first(where: { $0.area == target.area && $0.moduleID == target.moduleID }),
              (0 ..< min(length, SequencerLayout.steps)).contains(reading.value) else { return nil }
        return reading.value
    }

    /// The module of the pattern that plays now, and its step. The other modules of a chain are parked.
    static func playing(_ editor: SequenceEditing) -> SequencePatternMap.Column? {
        for part in editor.parts.indices {
            if let step = step(of: editor.partTarget(part), length: editor.map.lengths[part]) { return .init(part: part, step: step) }
        }
        return nil
    }

    /// The column that plays now; nil when it is not among those shown. Of a pattern repeated beside a longer one,
    /// the pass that stands where the longer one plays.
    static func column(of editor: SequenceEditing) -> Int? {
        guard let playing = playing(editor) else { return nil }
        guard editor.repeats, let other = editor.beside.first, let theirs = Self.playing(other) else {
            return editor.columns.firstIndex(of: playing)
        }
        let place = other.map.start(of: theirs.part) + theirs.step - other.firstStep
        guard (0 ..< other.length).contains(place) else { return nil }
        return editor.columns.indices.filter { editor.columns[$0] == playing }.min { abs($0 - place) < abs($1 - place) }
    }
}

/// Where a step is drawn: equal columns (16 for one module) with a small gap, or groups of four on the drum rows.
enum StepCell {
    static let gap: CGFloat = 3
    private static let beatGap: CGFloat = 10

    static func rect(_ step: Int, in size: CGSize, columns: Int, grouped: Bool = false) -> CGRect {
        let column = size.width / CGFloat(columns)
        // Narrow columns of a long pattern: the gaps shrink with them.
        let gap = min(gap, column * 0.2), beatGap = min(beatGap, column * 0.6)
        guard grouped else {
            return CGRect(x: CGFloat(step) * column + gap / 2, y: 0, width: column - gap, height: size.height)
        }
        let width = (4 * column - beatGap - 3 * gap) / 4
        let start = CGFloat(step / 4) * 4 * column + beatGap / 2
        return CGRect(x: start + CGFloat(step % 4) * (width + gap), y: 0, width: width, height: size.height)
    }

    /// `steps`: how many of the columns hold a step.
    static func step(at x: CGFloat, width: CGFloat, columns: Int, steps: Int) -> Int? {
        let step = Int((x / (width / CGFloat(columns))).rounded(.down))
        return (0 ..< steps).contains(step) ? step : nil
    }
}

/// Everything drawn over a sequencer's step grids on top of the steps: the playhead and, on modules that have
/// a Length, a vertical line at the end of the played steps that can be dragged left or right
/// to change it (user's idea 2026-11-15). One drag = one ⌘Z.
extension View {
    /// One playhead and one length line across all the grids of a sequencer (not one per row);
    /// `leading` is the width of the labels to the left of every grid.
    func stepOverlay(_ editor: SequenceEditing, leading: CGFloat = labelWidth, grouped: Bool = false) -> some View {
        overlay(alignment: .topLeading) { StepOverlay(editor: editor, grouped: grouped).padding(.leading, leading) }
    }

    /// Tells the line under the grids which step the pointer is over.
    func stepHover(columns: Int, leading: CGFloat = labelWidth) -> some View {
        modifier(StepHover(columns: columns, leading: leading))
    }
}

struct StepHover: ViewModifier {
    let columns: Int
    let leading: CGFloat
    @State private var width: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .background(GeometryReader { geometry in
                Color.clear
                    .onAppear { width = geometry.size.width }
                    .onChange(of: geometry.size.width) { _, new in width = new }
            })
            .onContinuousHover { phase in
                let memory = SequenceEditorMemory.shared
                switch phase {
                case let .active(point):
                    let column = (width - leading) / CGFloat(columns)
                    let step = column > 0 ? Int(((point.x - leading) / column).rounded(.down)) : -1
                    let next = (0 ..< columns).contains(step) ? step : nil
                    if memory.hoverStep != next { memory.hoverStep = next }
                case .ended:
                    memory.hoverStep = nil
                }
            }
    }
}

struct StepOverlay: RestingPatchView {
    let editor: SequenceEditing
    var grouped = false
    @State private var dragging = false
    @State private var hovering = false
    private static let space = "seqLengthSpace"

    var content: some View {
        ZStack(alignment: .topLeading) {
            PlayheadMark(editor: editor, look: .grid(grouped: grouped))
            if editor.canDragLength { lengthHandle }
        }
    }

    /// An invisible area that grabs the length line. `position`, not `offset`: an offset view keeps
    /// its hit area where it was laid out (the left edge, next to step 1), so a click there
    /// shortened the sequence to one step (user's note 2026-11-17). The gesture sits on the view
    /// before it is moved.
    private func grabZone(width: CGFloat, height: CGFloat, x: CGFloat, y: CGFloat, column: CGFloat) -> some View {
        Color.clear
            .frame(width: width, height: height)
            .contentShape(Rectangle())
            .onHover { inside in
                hovering = inside
                // An open hand over the handle, a closed one while it is dragged.
                if inside { (dragging ? NSCursor.closedHand : NSCursor.openHand).set() } else { NSCursor.arrow.set() }
            }
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named(Self.space))
                .onChanged { drag in
                    if !dragging {
                        dragging = true
                        editor.beginStroke()
                    }
                    NSCursor.closedHand.set()
                    let range = editor.totalRange, steps = editor.firstStep + Int((drag.location.x / column).rounded())
                    let total = max(range.lowerBound, min(range.upperBound, steps))
                    if total != editor.total { editor.setTotal(total) }
                }
                .onEnded { _ in
                    dragging = false
                    (hovering ? NSCursor.openHand : NSCursor.arrow).set()
                    editor.endStroke()
                })
            .help("Drag to change the length")
            .position(x: x, y: y)
    }

    private var lengthHandle: some View {
        GeometryReader { geometry in
            let column = geometry.size.width / CGFloat(editor.gridSteps)
            let edge = CGFloat(editor.length) * column
            // A narrow strip along the line — at length 16 the line is the right edge, and a wide strip covered
            // the last fader (user's screenshot 2026-11-17).
            let strip: CGFloat = 10
            let stripX = min(max(edge, strip / 2), geometry.size.width - strip / 2)
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 3)
                    .fill(SeqColor.handle.opacity(hovering || dragging ? 0.38 : 0))
                    .frame(width: strip, height: geometry.size.height)
                    .offset(x: stripX - strip / 2)
                    .allowsHitTesting(false)
                Rectangle()
                    .fill(SeqColor.handle)
                    .frame(width: 4, height: geometry.size.height)
                    .offset(x: edge - 2)
                    .allowsHitTesting(false)
                grabZone(width: strip, height: geometry.size.height, x: stripX, y: geometry.size.height / 2,
                         column: column)
            }
        }
        .coordinateSpace(name: Self.space)
    }
}
