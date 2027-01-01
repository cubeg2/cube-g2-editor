// SequenceWindowFloor.swift
// Keeps the Sequence Editor window from being made lower than its content.

import G2Core
import G2EditorCore
import SwiftUI

/// Keeps the Sequence Editor window at least `height` tall, whatever resizes it, and leaves its height alone
/// otherwise. The top edge stays put when the window has to grow.
struct WindowFloor: NSViewRepresentable {
    let height: CGFloat

    final class Coordinator {
        var observer: NSObjectProtocol?

        deinit {
            if let observer { NotificationCenter.default.removeObserver(observer) }
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    /// Tells when the view reaches its window — the first `updateNSView` can come earlier, and a window
    /// reopened at a remembered, too low height was never raised.
    final class FloorView: NSView {
        var onWindow: ((NSWindow) -> Void)?
        var floor: CGFloat = 0
        private var pending: Task<Void, Never>?

        /// Sets the floor once the layout has settled: a window being opened is laid out narrow first, and the
        /// toolbar rows of that moment would leave a wide window too tall.
        func applyFloor() {
            pending?.cancel()
            pending = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(100))
                guard !Task.isCancelled, let self, let window else { return }
                WindowFloor.apply(floor, to: window)
            }
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window { onWindow?(window) }
        }
    }

    func makeNSView(context: Context) -> FloorView {
        let view = FloorView()
        view.floor = height
        let coordinator = context.coordinator
        view.onWindow = { [weak view] window in
            // Backstop: SwiftUI's hosting controller keeps resetting `contentMinSize`, and the delegate
            // alone did not hold when the corner was dragged.
            if coordinator.observer == nil {
                coordinator.observer = NotificationCenter.default.addObserver(
                    forName: NSWindow.didResizeNotification, object: window, queue: .main
                ) { [weak window] _ in
                    MainActor.assumeIsolated {
                        if let window { Self.raise(window) }
                    }
                }
            }
            view?.applyFloor()
        }
        return view
    }

    func updateNSView(_ view: FloorView, context _: Context) {
        guard view.floor != height else { return }
        view.floor = height
        view.applyFloor()
    }

    fileprivate static func apply(_ height: CGFloat, to window: NSWindow) {
        // Read by `WindowDelegate.windowWillResize` while the window is dragged.
        (window as? FloatingPanel)?.minimumContentHeight = height
        window.contentMinSize.height = height
        raise(window)
    }

    private static func raise(_ window: NSWindow) {
        guard let floor = (window as? FloatingPanel)?.minimumContentHeight else { return }
        let content = window.contentRect(forFrameRect: window.frame)
        guard content.height < floor - 0.5 else { return }
        var frame = window.frameRect(forContentRect: NSRect(
            origin: content.origin, size: NSSize(width: content.width, height: floor)
        ))
        frame.origin.y = window.frame.maxY - frame.height
        window.setFrame(frame, display: true)
    }
}
