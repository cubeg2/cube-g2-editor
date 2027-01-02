// CanvasFrames.swift
// The frames of the clicked module, the selected modules, the turned knob and the module dragged from
// the library, as the user set them (Settings ▸ Display ▸ Frames). A view of its own: a changed setting
// redraws the frames, not the canvas. → [[Docs/ui/gestures]]

import G2EditorCore
import SwiftUI

struct CanvasFrames: View {
    private let kind: CanvasFrame
    private let rects: [CGRect]
    private let cornerRadius: CGFloat
    private let isInside: Bool
    private let zoom: CGFloat

    @AppStorage private var color: String
    @AppStorage private var width: Double
    @AppStorage private var isDashed: Bool
    @AppStorage private var pulses: Bool
    @StoredCanvasTheme private var theme

    /// - Parameters:
    ///   - rects: What to frame, in canvas points, before zoom.
    ///   - isInside: The frame lies inside the rect instead of around it.
    init(_ kind: CanvasFrame, around rects: [CGRect], cornerRadius: CGFloat = 1, isInside: Bool = false, zoom: CGFloat) {
        self.kind = kind
        self.rects = rects
        self.cornerRadius = cornerRadius
        self.isInside = isInside
        self.zoom = zoom
        _color = AppStorage(wrappedValue: "", kind.colorKey)
        _width = AppStorage(wrappedValue: kind.defaultWidth, kind.widthKey)
        _isDashed = AppStorage(wrappedValue: kind.isDashedByDefault, kind.dashedKey)
        _pulses = AppStorage(wrappedValue: kind.pulsesByDefault, kind.pulsesKey)
    }

    var body: some View {
        if width > 0 {
            let inset = isInside ? width / 2 : -width / 2
            MarchingAnts(rects: rects.map { $0.insetBy(dx: inset, dy: inset) }, cornerRadius: cornerRadius,
                         color: theme.frameColor(kind, stored: color), lineWidth: width,
                         dash: isDashed ? CanvasFrame.dash(width: width).map { CGFloat($0) } : [], speed: 8,
                         pulses: pulses, zoom: zoom)
                .allowsHitTesting(false)
        }
    }
}

extension CanvasTheme {
    /// The dark looks have Selection in their own color set, so there the stored color does not count.
    func frameColor(_ kind: CanvasFrame, stored: String) -> Color {
        if kind == .selected, !identity.look.isLight { return selectionFrame }
        return kind.color(stored: stored)?.solid ?? selectionFrame
    }

    /// The color of the rubber band: the same as of the modules it selects.
    var selectionColor: Color {
        frameColor(.selected, stored: UserDefaults.standard.string(forKey: CanvasFrame.selected.colorKey) ?? "")
    }
}
