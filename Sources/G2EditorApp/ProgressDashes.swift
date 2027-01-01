// ProgressDashes.swift
// The bar of a transfer with no percentage: a row of dashes with a wave of green light running to the right, like LEDs
// (user's choice from the mock-ups of 2026-10-15; the system `ProgressView` went back and forth). Core Animation runs
// the wave: a `TimelineView` here made SwiftUI lay out the whole window for every frame, over half a core with four
// windows (measured 2026-12-31). → [[Docs/ui/canvas-performance]]

import AppKit
import SwiftUI

struct ProgressDashes: NSViewRepresentable {
    static let height: CGFloat = 6

    func makeNSView(context: Context) -> ProgressDashesView {
        // The same green as „On" in the top bar.
        ProgressDashesView(color: Color.green.resolve(in: context.environment).cgColor)
    }

    func updateNSView(_: ProgressDashesView, context _: Context) {}
}

final class ProgressDashesView: NSView {
    private static let count = 13
    private static let gap: CGFloat = 4
    private static let cornerRadius: CGFloat = 2
    /// One pass of the wave, and how much later each dash lights than the one before it.
    private static let cycle: TimeInterval = 1.3
    private static let step: TimeInterval = 0.1
    /// A dash at rest: dim green, like an LED that is off.
    private static let unlit: Float = 0.25

    private let dashes: [CALayer]

    override func hitTest(_: NSPoint) -> NSView? { nil }

    init(color: CGColor) {
        dashes = (0 ..< Self.count).map { _ in
            let dash = CALayer()
            dash.backgroundColor = color
            dash.cornerRadius = Self.cornerRadius
            dash.opacity = Self.unlit
            return dash
        }
        super.init(frame: .zero)
        wantsLayer = true
        dashes.forEach { layer?.addSublayer($0) }
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { nil }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let width = max(0, (bounds.width - CGFloat(Self.count - 1) * Self.gap) / CGFloat(Self.count))
        for (index, dash) in dashes.enumerated() {
            dash.frame = CGRect(x: CGFloat(index) * (width + Self.gap), y: 0, width: width, height: bounds.height)
        }
    }

    /// A layer loses its animations when its view leaves the window.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil else { return }
        for (index, dash) in dashes.enumerated() { dash.add(Self.glow(of: index), forKey: "glow") }
    }

    /// Lights up for a fifth of the pass, goes out for the next fifth.
    private static func glow(of index: Int) -> CAKeyframeAnimation {
        let glow = CAKeyframeAnimation(keyPath: "opacity")
        glow.values = [unlit, 1, unlit, unlit]
        glow.keyTimes = [0, 0.2, 0.4, 1]
        glow.duration = cycle
        glow.timeOffset = (cycle - Double(index) * step).truncatingRemainder(dividingBy: cycle)
        glow.repeatCount = .infinity
        glow.isRemovedOnCompletion = false
        glow.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 30)
        return glow
    }
}
