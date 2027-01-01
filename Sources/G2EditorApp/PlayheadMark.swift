// PlayheadMark.swift
// The mark that walks over the steps of the Sequence Editor. It moves a Core Animation layer and stays out of
// SwiftUI: there every step of every sequencer laid the whole window out again (→ [[Docs/ui/canvas-performance]]).

import AppKit
import G2Core
import G2EditorCore
import SwiftUI

/// Outline around the step a sequencer is playing now. The step comes from the same LED-group stream that lights the
/// sequencer on the canvas (value 0…15 = step; 16 or more = parked), so it shows only with a G2 (or the virtual one)
/// connected and this slot being the one streamed.
struct PlayheadMark: NSViewRepresentable {
    enum Look: Equatable {
        /// One column across the step grids; `grouped`: drum rows, the steps stand in groups of four.
        case grid(grouped: Bool)
        /// A thin mark over a miniature of the pattern.
        case miniature
    }

    let editor: SequenceEditing
    let look: Look

    func makeNSView(context _: Context) -> PlayheadMarkView { PlayheadMarkView() }

    func updateNSView(_ view: PlayheadMarkView, context _: Context) {
        view.follow(editor, look: look)
    }
}

final class PlayheadMarkView: NSView {
    private let mark = CALayer()
    private var editor: SequenceEditing?
    private var look = PlayheadMark.Look.miniature
    private var column: Int?
    /// Which `follow` a pending observation belongs to; an older one ends when it fires.
    private var turn = 0

    override var isFlipped: Bool { true }
    override func hitTest(_: NSPoint) -> NSView? { nil }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        mark.isHidden = true
        // It jumps from step to step, never glides.
        mark.actions = ["position": NSNull(), "bounds": NSNull(), "hidden": NSNull(), "backgroundColor": NSNull(),
                        "borderColor": NSNull(), "borderWidth": NSNull(), "cornerRadius": NSNull()]
        layer?.addSublayer(mark)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { nil }

    func follow(_ editor: SequenceEditing, look: PlayheadMark.Look) {
        self.editor = editor
        self.look = look
        turn += 1
        let turn = turn
        paint()
        place()
        // Not inside SwiftUI's own update: it would note the LED stream as something the window depends on.
        DispatchQueue.main.async { [weak self] in self?.watch(turn) }
    }

    private func watch(_ turn: Int) {
        guard turn == self.turn, let editor, window != nil else { return }
        let next = withObservationTracking { SequencePlayhead.column(of: editor) } onChange: { [weak self] in
            DispatchQueue.main.async { self?.watch(turn) }
        }
        guard next != column else { return }
        column = next
        place()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil else { return }
        turn += 1
        watch(turn)
    }

    override func layout() {
        super.layout()
        place()
    }

    /// No transaction of its own: all the marks of one step go to the screen together.
    private func place() {
        guard let editor, let column, bounds.width > 0 else {
            mark.isHidden = true
            return
        }
        let frame: CGRect
        switch look {
        case let .grid(grouped):
            let cell = StepCell.rect(column, in: bounds.size, columns: editor.gridSteps, grouped: grouped)
            frame = CGRect(x: cell.minX, y: 0, width: cell.width, height: bounds.height)
        case .miniature:
            let width = bounds.width / CGFloat(editor.steps)
            frame = CGRect(x: CGFloat(column) * width, y: 0, width: width, height: bounds.height)
        }
        mark.isHidden = false
        if mark.frame != frame { mark.frame = frame }
    }

    private func paint() {
        let ice = NSColor(SeqColor.ice), isGrid = look != .miniature
        mark.cornerRadius = isGrid ? 4 : 2
        mark.borderWidth = isGrid ? 2 : 0
        mark.borderColor = ice.cgColor
        mark.backgroundColor = ice.withAlphaComponent(isGrid ? 0.12 : 0.55).cgColor
    }
}
