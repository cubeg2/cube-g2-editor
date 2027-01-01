// SequenceEditorStyle.swift
// Colours, cells and number controls shared by the parts of the Sequence Editor window.
// → [[Docs/ui/sequence-editor-redesign]]

import G2Core
import G2EditorCore
import SwiftUI

/// The cable hues of the top bar (`CableColor` in TopBarControls): green = a step that plays,
/// blue = values and the selection, orange = locked or hand-edited, red = reserved for the
/// step playing now and for destructive actions. Cells have a strong outline and a weak fill,
/// like the lit buttons of the bar (user's choice 2026-11-15, variant A).
enum SeqColor {
    static let green = Color(red: 0.18, green: 0.78, blue: 0.28)
    static let blue = Color(red: 0.20, green: 0.50, blue: 1.00)
    static let orange = Color(red: 0.98, green: 0.55, blue: 0.08)
    static let on = green
    static let trigger = green
    static let value = blue
    static let lock = orange
    static let red = Color(red: 0.92, green: 0.22, blue: 0.20)
    /// Solo (the yellow cable of the top bar).
    static let yellow = Color(red: 0.95, green: 0.88, blue: 0.10)
    /// Playhead: a cool, soft hue that stays apart from the green steps, the orange locks and the
    /// red of destructive buttons (user's choice 2026-11-15, option A2).
    /// Light mode: a deeper teal (`#0A8CA6`, user's choice A, 2026-11-17), because the ice blue vanished
    /// on the light window.
    static let ice = pair(light: rgb(0.039, 0.549, 0.651), dark: rgb(0.525, 0.827, 0.902))
    /// Length handle: the blue of the top bar and of the bars (option B1).
    static let handle = blue
    /// A switch that is on, under white text, and its frame.
    static let solid = pair(light: rgb(0.184, 0.435, 0.878), dark: rgb(0.169, 0.388, 0.769))
    static let solidBorder = pair(light: rgb(0.122, 0.345, 0.741), dark: rgb(0.361, 0.604, 1.0))
    /// Light on dark, dark on light: white of the given opacity in dark mode, black in light mode.
    private static func adaptive(dark: Double, light: Double) -> Color {
        pair(light: NSColor.black.withAlphaComponent(light), dark: NSColor.white.withAlphaComponent(dark))
    }

    /// One colour for light mode, another for dark.
    private static func pair(light: NSColor, dark: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
        })
    }

    private static func rgb(_ red: Double, _ green: Double, _ blue: Double, _ alpha: Double = 1) -> NSColor {
        NSColor(srgbRed: red, green: green, blue: blue, alpha: alpha)
    }

    /// How a note sits on its chord (`SequenceTension`).
    static func tension(_ tension: SequenceTension) -> Color {
        switch tension {
        case .rest: pair(light: rgb(0.16, 0.65, 0.27), dark: rgb(0.49, 0.85, 0.53))
        case .leaning: pair(light: rgb(0.80, 0.62, 0.02), dark: rgb(1.0, 0.88, 0.40))
        case .tense: pair(light: rgb(0.86, 0.20, 0.30), dark: rgb(1.0, 0.36, 0.45))
        }
    }

    static let rim = adaptive(dark: 0.14, light: 0.22)
    static let empty = adaptive(dark: 0.05, light: 0.07)
    /// Lane cards and toolbar groups: a faint panel with a clear outline, so the sections read in both modes.
    static let card = adaptive(dark: 0.05, light: 0.05)
    static let cardBorder = adaptive(dark: 0.25, light: 0.32)
    /// Fader and piano-roll fields: near black in dark mode, light blue-grey in light mode (the dark
    /// fields stuck out of the light window — user's note 2026-11-17).
    static let field = pair(light: rgb(0.914, 0.922, 0.937), dark: NSColor(white: 0.09, alpha: 1))
    /// The side columns of the window.
    static let column = adaptive(dark: 0.035, light: 0.035)
    /// The two shades of the beats stand on both sides of the window behind them (about 0.18 dark, 0.93 light).
    /// A shade close to the window hides the gaps between the steps (user's note 2026-12-31).
    static let grid = pair(light: rgb(0.835, 0.847, 0.878), dark: NSColor(white: 0.12, alpha: 1))
    static let gridAlt = pair(light: rgb(0.985, 0.988, 0.995), dark: NSColor(white: 0.27, alpha: 1))
    static let offScale = pair(light: rgb(0.755, 0.773, 0.812), dark: NSColor(white: 0.06, alpha: 1))
    /// Steps after Length: darkened in dark mode, faded towards white in light mode.
    static let muted = pair(light: NSColor.white.withAlphaComponent(0.6), dark: NSColor.black.withAlphaComponent(0.45))
}

/// A lit cell: strong outline, weak fill. `strong: false` is the same cell with its gate off.
func drawCell(_ context: GraphicsContext, rect: CGRect, color: Color, strong: Bool, radius: CGFloat = 3) {
    let path = Path(roundedRect: rect.insetBy(dx: 0.75, dy: 0.75), cornerRadius: radius)
    context.fill(path, with: .color(color.opacity(strong ? 0.2 : 0.07)))
    context.stroke(path, with: .color(color.opacity(strong ? 1 : 0.4)), lineWidth: 1.5)
}

/// An empty cell: faint fill and rim.
func drawEmptyCell(_ context: GraphicsContext, rect: CGRect, radius: CGFloat = 3) {
    let path = Path(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), cornerRadius: radius)
    context.fill(path, with: .color(SeqColor.empty))
    context.stroke(path, with: .color(SeqColor.rim), lineWidth: 1)
}

/// Thin divider between groups of buttons, as on the top bar.
struct SeqDivider: View {
    var body: some View {
        Rectangle().fill(Color.primary.opacity(0.25)).frame(width: 1.5, height: 18)
    }
}

enum NoteName {
    static let names = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]

    static func pitchClass(_ index: Int) -> String {
        names[((index % 12) + 12) % 12]
    }

    /// Same octave numbering as the module's note display (64 = E4).
    static func name(_ note: Int) -> String {
        pitchClass(note) + "\(note / 12 - 1)"
    }

    static func isBlack(_ note: Int) -> Bool {
        pitchClass(note).count > 1
    }
}

/// Label column width shared by every row, so step columns line up.
let labelWidth: CGFloat = 58

/// Caption, value box and ▲▼ arrows — the same controls as Master Clock on the top bar,
/// so the window looks like the rest of the editor. Drag the value up/down or hold an
/// arrow; a whole drag is one ⌘Z.
struct SeqNumberControl: RestingPatchView {
    let title: String
    let value: Int
    let range: ClosedRange<Int>
    let state: PatchState
    var isEnabled = true
    /// False for window-only settings (Density, Mutate %): they never touch the patch, so a
    /// drag is not an undo step.
    var patchGesture = true
    /// How the value is written (Tempo in BPM…); `nil` = the number itself.
    var display: ((Int) -> String)?
    var valueWidth: CGFloat = 30
    /// Called before a drag that changes the patch.
    var onBegin: () -> Void = {}
    let set: (Int) -> Void
    @State private var dragging = false

    var content: some View {
        HStack(spacing: 5) {
            Text(title)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .fixedSize()
            TopBarValueField(text: display?(value) ?? "\(value)", width: valueWidth, isEnabled: isEnabled)
                .topBarDragAdjust(value: value, range: range, pointsPerStep: 6, isEnabled: isEnabled,
                                  onChange: { next in
                                      if !dragging {
                                          dragging = true
                                          if patchGesture {
                                              onBegin()
                                              state.beginParameterGesture()
                                          }
                                      }
                                      set(next)
                                  },
                                  onEnd: {
                                      dragging = false
                                      if patchGesture { state.endParameterGesture() }
                                  })
            TopBarStepper(canIncrement: isEnabled && value < range.upperBound,
                          canDecrement: isEnabled && value > range.lowerBound,
                          onIncrement: { set(value + 1) },
                          onDecrement: { set(value - 1) })
        }
    }
}

/// Steps after Length are not played — darken them; so is the rest of a grid that is longer than the pattern.
func shadeBeyondLength(context: GraphicsContext, size: CGSize, columns: Int, length: Int) {
    guard length < columns else { return }
    let x = CGFloat(length) * size.width / CGFloat(columns)
    context.fill(Path(CGRect(x: x, y: 0, width: size.width - x, height: size.height)), with: .color(SeqColor.muted))
}

/// Lays children out left to right and starts a new row when the next one does not fit.
struct SeqWrapLayout: Layout {
    var hSpacing: CGFloat
    var vSpacing: CGFloat

    private func arrange(_ subviews: Subviews, maxWidth: CGFloat) -> (positions: [CGPoint], size: CGSize) {
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, width: CGFloat = 0
        var positions: [CGPoint] = []
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > maxWidth {
                x = 0
                y += rowHeight + vSpacing
                rowHeight = 0
            }
            positions.append(CGPoint(x: x, y: y))
            x += size.width + hSpacing
            rowHeight = max(rowHeight, size.height)
            width = max(width, x - hSpacing)
        }
        return (positions, CGSize(width: width, height: y + rowHeight))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) -> CGSize {
        arrange(subviews, maxWidth: proposal.width ?? .infinity).size
    }

    func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
        let layout = arrange(subviews, maxWidth: bounds.width)
        for (index, point) in layout.positions.enumerated() {
            subviews[index].place(at: CGPoint(x: bounds.minX + point.x, y: bounds.minY + point.y),
                                  proposal: .unspecified)
        }
    }
}

/// A row of controls in the first of its widths that fits. The column is told only the height of the row: asked
/// itself, the row was laid out in every width again and again whenever anything in the window changed, and the moving
/// step stood still meanwhile (#256).
struct SeqToolRow<Widths: View>: View {
    @ViewBuilder let widths: Widths

    var body: some View {
        Color.clear
            .frame(maxWidth: .infinity)
            .frame(height: TopBarMetrics.controlSide)
            .overlay(alignment: .leading) { ViewThatFits(in: .horizontal) { widths } }
    }
}
