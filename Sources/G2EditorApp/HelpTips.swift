// HelpTips.swift
// The tips that appear when the pointer rests on a button (`.help` in SwiftUI): how fast they come
// and the switch in Settings ▸ Display. macOS waits 1.5 s, so long that they went unnoticed
// (user's request 2026-12-24: 0.6 s, and a way to turn them off).
// → [[Docs/ui/top-bar]] "Podpowiedzi"

import AppKit

@MainActor
enum HelpTips {
    static let storageKey = "g2_help_tips"

    private static let delay: TimeInterval = 0.6
    /// Switched off = a wait nobody sits through; macOS has no switch of its own.
    private static let never: TimeInterval = 1_000_000

    /// Before SwiftUI starts: macOS reads the delay once, when the first tip is set up.
    static func prepare() {
        UserDefaults.standard.register(defaults: [storageKey: true])
        registerDelay(shown: UserDefaults.standard.bool(forKey: storageKey))
    }

    /// The switch in Settings, without restarting the editor. If a future macOS drops the
    /// method, the change simply waits for the next start.
    static func apply(shown: Bool) {
        registerDelay(shown: shown)
        let shared = NSSelectorFromString("sharedToolTipManager")
        let setDelay = NSSelectorFromString("setInitialToolTipDelay:")
        guard let type = NSClassFromString("NSToolTipManager") as? NSObject.Type, type.responds(to: shared),
              let manager = type.perform(shared)?.takeUnretainedValue() as? NSObject,
              manager.responds(to: setDelay) else { return }
        typealias Setter = @convention(c) (NSObject, Selector, Double) -> Void
        unsafeBitCast(manager.method(for: setDelay), to: Setter.self)(manager, setDelay, shown ? delay : never)
    }

    private static func registerDelay(shown: Bool) {
        UserDefaults.standard.register(defaults: ["NSInitialToolTipDelay": Int((shown ? delay : never) * 1000)])
    }
}

/// A tip of the top bar: what the control is, then one line for each thing it can do that
/// cannot be seen on it (Shift, right-click, dragging…).
func helpTip(_ title: String, _ gestures: String...) -> String {
    ([title] + gestures.map { "• " + $0 }).joined(separator: "\n")
}
