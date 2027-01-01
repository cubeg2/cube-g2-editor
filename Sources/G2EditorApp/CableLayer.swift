// CableLayer.swift
// The cables of a canvas, drawn again only when something about the cables changed. As a part of the canvas body
// they were drawn anew for every value of a turning knob. → [[Docs/ui/canvas-performance]]

import G2Core
import SwiftUI

struct CableLayer: View, Equatable {
    struct Key {
        let content: PatchCanvasView.CableRasterKey
        let zoom: CGFloat
        let size: CGSize
        let theme: CanvasTheme
        let highlighted: [G2Cable]
        let rasterZoom: CGFloat
        let imageZoom: CGFloat
        /// A cable, modules or the selection frame follow the mouse: every move is a new picture.
        let isDragging: Bool
    }

    let key: Key
    let draw: (inout GraphicsContext) -> Void

    var body: some View {
        Canvas { context, _ in draw(&context) }
    }

    nonisolated static func == (lhs: CableLayer, rhs: CableLayer) -> Bool {
        MainActor.assumeIsolated {
            let old = lhs.key, new = rhs.key
            return !old.isDragging && !new.isDragging && old.zoom == new.zoom && old.size == new.size
                && old.rasterZoom == new.rasterZoom && old.imageZoom == new.imageZoom
                && old.content == new.content && old.highlighted == new.highlighted && old.theme.looksLike(new.theme)
        }
    }
}
