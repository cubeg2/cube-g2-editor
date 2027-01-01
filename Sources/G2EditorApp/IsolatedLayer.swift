// IsolatedLayer.swift
// A layer that redraws many times a second (LEDs, signal animation) in a SwiftUI host of its own. Inside the
// window's own host every frame of it made SwiftUI walk the whole window again: top bar, file list, canvas.
// → [[Docs/ui/canvas-performance]]

import AppKit
import SwiftUI

/// The content gets no environment from the window: pass it everything it needs. The mouse goes through it.
struct IsolatedLayer<Content: View>: NSViewRepresentable {
    @ViewBuilder let content: () -> Content

    func makeNSView(context _: Context) -> IsolatedHostingView<Content> {
        let view = IsolatedHostingView(rootView: content())
        view.sizingOptions = []
        return view
    }

    func updateNSView(_ view: IsolatedHostingView<Content>, context _: Context) {
        view.rootView = content()
    }
}

final class IsolatedHostingView<Content: View>: NSHostingView<Content> {
    override func hitTest(_: NSPoint) -> NSView? { nil }
}
