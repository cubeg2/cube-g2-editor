// CreateSection.swift
// A frame with a title around the controls of Create that belong together.
// → [[Docs/ui/sequence-editor-redesign]]

import SwiftUI

struct CreateSection<Content: View, Trailing: View>: View {
    let title: String
    /// A few words after the title.
    let text: String?
    private let content: Content
    private let trailing: Trailing

    init(_ title: String, text: String? = nil, @ViewBuilder content: () -> Content, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.text = text
        self.content = content()
        self.trailing = trailing()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                (Text(title).font(.system(size: 12, weight: .semibold))
                    + Text(text.map { "  " + $0 } ?? "").font(.system(size: 11)).foregroundStyle(.secondary))
                    .lineLimit(1)
                Spacer(minLength: 0)
                trailing
            }
            content
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(SeqColor.card))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(SeqColor.cardBorder, lineWidth: 1))
    }
}

extension CreateSection where Trailing == EmptyView {
    init(_ title: String, text: String? = nil, @ViewBuilder content: () -> Content) {
        self.init(title, text: text, content: content) { EmptyView() }
    }
}

/// A title beside buttons that may need more than one line.
struct CreateButtons<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Text(title).font(.system(size: 12)).lineLimit(1).frame(width: 74, height: TopBarMetrics.controlSide, alignment: .leading)
            SeqWrapLayout(hSpacing: 5, vSpacing: 5) { content }
        }
    }
}
