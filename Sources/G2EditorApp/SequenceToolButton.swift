// SequenceToolButton.swift
// Toolbar button of the Sequence Editor and the Add sequencer sheet: a symbol with its name beside it.
// → [[Docs/ui/sequence-editor-add-sequencer]]

import SwiftUI

struct SeqToolButton: View {
    let icon: String
    let title: String
    var tint: Color?
    var isOn = false
    var onTint: Color = SeqColor.blue
    var isEnabled = true
    var outline: Color?
    let action: () -> Void

    var body: some View {
        TopBarButton(content: .iconText(icon, title), isOn: isOn, tint: onTint,
                     isEnabled: isEnabled, outline: outline, iconTint: tint, action: action)
            .accessibilityLabel(title)
    }
}

/// A button that may be refused: then it is grey, and a click says why. A tooltip alone was not found (user's note,
/// 2027-01-01).
struct ExplainedButton: View {
    let title: String
    /// Why it cannot be used now; `nil` = it can.
    let refusal: String?
    let help: String
    var fillsWidth = false
    let action: () -> Void
    @State private var explains = false

    var body: some View {
        TopBarButton(content: .text(title), isDimmed: refusal != nil, fillsWidth: fillsWidth) {
            if refusal == nil { action() } else { explains = true }
        }
        .help(refusal ?? help)
        .explanation(refusal, isPresented: $explains)
    }
}

extension View {
    /// The reason a control is refused, beside it.
    func explanation(_ text: String?, isPresented: Binding<Bool>) -> some View {
        popover(isPresented: isPresented, arrowEdge: .bottom) {
            Text(text ?? "").font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
                .frame(width: 300, alignment: .leading)
                .padding(14)
        }
    }
}

/// The families of the toolbar, for `SeqToolButton.tint`.
extension SeqColor {
    /// Random, Mutate, Humanize, generators.
    static let generate = orange
    /// Clear and other destructive buttons.
    static let destructive = red
}
