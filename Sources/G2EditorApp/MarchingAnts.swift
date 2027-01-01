// MarchingAnts.swift
// Dashed frames whose dashes run along the outline: the selected modules and the control with the
// keyboard focus. Core Animation moves the dashes, so nothing in the app redraws while they run.
// → [[Docs/ui/canvas-performance]]

import AppKit
import SwiftUI

struct MarchingAnts: NSViewRepresentable {
    /// Everything in canvas points, before zoom.
    let rects: [CGRect]
    var cornerRadius: CGFloat = 0
    let color: Color
    let lineWidth: CGFloat
    let dash: [CGFloat]
    /// Points per second along the outline.
    let speed: CGFloat
    let zoom: CGFloat

    func makeNSView(context _: Context) -> MarchingAntsView { MarchingAntsView() }

    func updateNSView(_ view: MarchingAntsView, context: Context) {
        view.show(self, color: NSColor(color).usingColorSpace(.sRGB)?.cgColor ?? NSColor.controlAccentColor.cgColor,
                  scale: context.environment.displayScale)
    }
}

final class MarchingAntsView: NSView {
    /// One small layer per frame: Core Animation redraws only the pixels around it, not the whole canvas.
    private var frames: [CAShapeLayer] = []

    override var isFlipped: Bool { true }
    override func hitTest(_: NSPoint) -> NSView? { nil }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { nil }

    func show(_ ants: MarchingAnts, color: CGColor, scale: CGFloat) {
        guard let layer else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        while frames.count > ants.rects.count { frames.removeLast().removeFromSuperlayer() }
        while frames.count < ants.rects.count {
            let frame = CAShapeLayer()
            frame.fillColor = nil
            layer.addSublayer(frame)
            frames.append(frame)
        }
        let zoom = ants.zoom
        let pattern = ants.dash.map { NSNumber(value: Double($0 * zoom)) }
        let period = ants.dash.reduce(0, +)
        for (frame, rect) in zip(frames, ants.rects) {
            let scaled = CGRect(x: rect.minX * zoom, y: rect.minY * zoom,
                                width: rect.width * zoom, height: rect.height * zoom)
            let bounds = CGRect(origin: .zero, size: scaled.size)
            if frame.frame != scaled || frame.path == nil {
                frame.frame = scaled
                let radius = min(ants.cornerRadius * zoom, scaled.width / 2, scaled.height / 2)
                frame.path = CGPath(roundedRect: bounds, cornerWidth: radius, cornerHeight: radius, transform: nil)
            }
            frame.contentsScale = scale
            frame.strokeColor = color
            frame.lineWidth = ants.lineWidth * zoom
            if frame.lineDashPattern != pattern || frame.animation(forKey: Self.key) == nil {
                frame.lineDashPattern = pattern
                frame.add(Self.march(period: period, speed: ants.speed, zoom: zoom), forKey: Self.key)
            }
        }
    }

    private static let key = "march"

    /// One pattern length per turn, so the loop has no seam. A negative phase runs with the outline, clockwise.
    private static func march(period: CGFloat, speed: CGFloat, zoom: CGFloat) -> CABasicAnimation {
        let march = CABasicAnimation(keyPath: "lineDashPhase")
        march.fromValue = 0
        march.toValue = -period * zoom
        march.duration = Double(period / speed)
        march.repeatCount = .infinity
        march.isRemovedOnCompletion = false
        march.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 30)
        return march
    }
}
