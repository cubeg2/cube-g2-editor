// ModuleDescriptionTip.swift
// Dymek z krótkim opisem modułu w przeglądarce — włącza go ikonka „i" nad listą.
// Nie przyjmuje kliknięć: do instrukcji prowadzi prawy przycisk na module.

import AppKit
import G2Core
import G2EditorCore
import SwiftUI

struct ModuleDescriptionTip: View {
    let module: ModuleDef
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(module.shortName).font(.system(size: 13, weight: .semibold))
            Text(module.longName)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            Text(text)
                .font(.system(size: 12))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 6)
            if !G2ManualIndex.undescribedTypeIDs.contains(module.id) {
                Text("Right-click for the manual")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .padding(.top, 6)
            }
        }
        .frame(width: 256, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .windowBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.secondary.opacity(0.5)))
    }
}

/// Jeden dymek dla całej przeglądarki.
@MainActor
enum ModuleTipPanel {
    static let enabledKey = "g2_sidebar_descriptions"
    /// Tyle kursor musi postać na module — przy przejeżdżaniu listy nic nie mruga.
    private static let delay = 0.4

    private static var panel: NSPanel?
    private static var pending: DispatchWorkItem?
    /// Wiersz, do którego dymek należy (także zanim się pokaże).
    private weak static var owner: NSView?

    static var isEnabled: Bool {
        UserDefaults.standard.bool(forKey: enabledKey)
    }

    /// Kursor stanął na wierszu modułu. `preview` = okno podglądu w widoku listy.
    static func schedule(typeID: Int, from row: NSView, preview: @escaping () -> NSWindow?) {
        guard isEnabled, owner !== row else { return }
        hide()
        owner = row
        let work = DispatchWorkItem { [weak row] in
            MainActor.assumeIsolated {
                guard let row, owner === row else { return }
                show(typeID: typeID, beside: row, preview: preview())
            }
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    static func hide() {
        pending?.cancel()
        pending = nil
        owner = nil
        panel?.orderOut(nil)
        panel = nil
    }

    /// Wiersz znika z listy (zwinięta kategoria) — system nie zgłasza wtedy zjazdu kursora.
    static func hide(ifOwnedBy row: NSView) {
        if owner === row { hide() }
    }

    private static func show(typeID: Int, beside row: NSView, preview: NSWindow?) {
        guard let window = row.window, window.isVisible,
              let module = ModuleDatabase.module(id: typeID),
              let text = ModuleDescriptions.text(forTypeID: typeID) else { return }
        let content = NSHostingView(rootView: ModuleDescriptionTip(module: module, text: text))
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: content.fittingSize),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.ignoresMouseEvents = true
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
        panel.hasShadow = true
        panel.contentView = content
        self.panel = panel
        place(beside: screenFrame(of: row, in: window), preview: preview)
        panel.orderFront(nil)
    }

    /// W widoku listy podgląd modułu chodzi za kursorem, a dymek za podglądem.
    static func follow(_ preview: NSWindow, from row: NSView) {
        guard panel != nil, let window = row.window else { return }
        place(beside: screenFrame(of: row, in: window), preview: preview)
    }

    /// `bounds`, nie `visibleRect` — ten od macOS 14 wychodzi poza widok, który nie przycina treści.
    private static func screenFrame(of row: NSView, in window: NSWindow) -> NSRect {
        window.convertToScreen(row.convert(row.bounds, to: nil))
    }

    private static func place(beside row: NSRect, preview: NSWindow?) {
        guard let panel else { return }
        let size = panel.frame.size
        let screen = (NSScreen.screens.first { $0.frame.intersects(row) } ?? NSScreen.main)?.visibleFrame ?? row
        // Obok przeglądarki, na wysokości modułu; z podglądem — pod nim, a gdy brak miejsca, obok.
        var topLeft = NSPoint(x: row.maxX + 8, y: row.maxY)
        if let frame = preview?.frame {
            topLeft = frame.minY - 4 - size.height >= screen.minY
                ? NSPoint(x: frame.minX, y: frame.minY - 4)
                : NSPoint(x: frame.maxX + 6, y: frame.maxY)
        }
        panel.setFrameOrigin(NSPoint(
            x: max(screen.minX, min(topLeft.x, screen.maxX - size.width)),
            y: max(screen.minY, min(topLeft.y, screen.maxY) - size.height)
        ))
    }
}
