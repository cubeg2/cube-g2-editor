// FramesCard.swift
// Settings ▸ Display ▸ Frames: the four frames of the canvas in one card, because the page has no room
// for four. Every frame has the same choices; the dragged module also has its picture.

import G2EditorCore
import SwiftUI

struct FramesCard: View {
    let look: CanvasLook
    let width: CGFloat

    @AppStorage("g2_frames_tab") private var kind = CanvasFrame.clicked

    var body: some View {
        SettingsCard(title: "Frames", width: width) {
            BarChoice(selection: $kind, options: CanvasFrame.allCases.map { ($0, $0.title) })
            FrameChoices(kind: kind, look: look)
                .id(kind)
                // The height of the tallest choice, so the page does not move between them.
                .frame(minHeight: 98, alignment: .topLeading)
        }
        .onChange(of: kind) { ColorPanel.shared.close() }
        .onDisappear { ColorPanel.shared.close() }
    }
}

private struct FrameChoices: View {
    private let kind: CanvasFrame
    private let look: CanvasLook

    @AppStorage private var color: String
    @AppStorage private var width: Double
    @AppStorage private var isDashed: Bool
    @AppStorage private var pulses: Bool
    @StoredCanvasTheme private var theme

    @AppStorage(DragGhostStyle.storageKey) private var ghostStyle = DragGhostStyle.picture.rawValue
    @AppStorage(DragGhostLook.opacityKey) private var ghostOpacity = DragGhostLook.defaultOpacity
    @AppStorage(DragGhostLook.darkenKey) private var ghostDarken = DragGhostLook.defaultDarken

    init(kind: CanvasFrame, look: CanvasLook) {
        self.kind = kind
        self.look = look
        _color = AppStorage(wrappedValue: "", kind.colorKey)
        _width = AppStorage(wrappedValue: kind.defaultWidth, kind.widthKey)
        _isDashed = AppStorage(wrappedValue: kind.isDashedByDefault, kind.dashedKey)
        _pulses = AppStorage(wrappedValue: kind.pulsesByDefault, kind.pulsesKey)
    }

    private var showsPicture: Bool {
        ghostStyle != DragGhostStyle.darkBox.rawValue
    }

    /// In the dark looks the color of the selection is set among their own colors.
    private var hasColor: Bool {
        kind != .selected || look.isLight
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if kind == .dragged {
                Group {
                    frameRow
                    HStack(alignment: .top, spacing: 10) {
                        VStack(spacing: 5) {
                            widthRow
                            row("Opacity") {
                                slider($ghostOpacity, in: DragGhostLook.opacityRange, standard: DragGhostLook.defaultOpacity)
                            }
                            .help("Lower: more of the patch shows through the module.")
                            row("Darken") {
                                slider($ghostDarken, in: DragGhostLook.darkenRange, standard: DragGhostLook.defaultDarken)
                            }
                            .help("Higher: a darker module.")
                        }
                        .disabled(!showsPicture)
                        VStack(alignment: .leading, spacing: 4) {
                            DragGhostSwatch()
                            Toggle("Picture", isOn: Binding(get: { showsPicture }, set: {
                                ghostStyle = ($0 ? DragGhostStyle.picture : .darkBox).rawValue
                            }))
                            .help("The module dragged from the library is a picture of itself. Off: a dark box with its name.")
                        }
                    }
                }
            } else {
                frameRow
                widthRow
                Text(note).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var note: String {
        switch kind {
        case .clicked: "The module you clicked last. Press Patch on the G2 and its knobs edit this module."
        case .selected: "Modules you copy, move or delete together."
            + (look.isLight ? "" : " The color is Selection, in Modules.")
        case .knob: "The knob you turn, with the mouse or on the G2."
        case .dragged: ""
        }
    }

    // MARK: Rows

    private var frameRow: some View {
        HStack(spacing: 14) {
            if hasColor {
                HStack(spacing: 8) {
                    ColorSwatch(name: "\(kind.title) frame", color: theme.frameColor(kind, stored: color)) { picked in
                        var paint = CanvasPaint(red: 0xFF, green: 0xFF, blue: 0xFF)
                        paint.setColor(picked)
                        color = paint.text
                    }
                    Text("Color")
                }
            }
            Toggle("Dashed", isOn: $isDashed)
            Toggle("Pulse", isOn: $pulses)
        }
        .frame(height: 20)
        .disabled(kind == .dragged && !showsPicture)
    }

    private var widthRow: some View {
        row("Width") {
            slider($width, in: kind.widthRange, step: kind.widthStep, standard: kind.defaultWidth)
            SettingReadout(text: width == 0 ? "Off" : String(format: "%.1f pt", width))
        }
        .help(kind.widthRange.lowerBound == 0 ? "All the way left: no frame." : "How thick the frame is.")
    }

    private func row(_ title: String, @ViewBuilder _ control: () -> some View) -> some View {
        HStack(spacing: 8) {
            Text(title).frame(width: 50, alignment: .leading)
            control()
        }
        .frame(height: 20)
    }

    /// Without `step` on the slider itself: macOS would draw tick marks.
    private func slider(_ value: Binding<Double>, in range: ClosedRange<Double>, step: Double? = nil,
                        standard: Double) -> some View
    {
        Slider(value: Binding(get: { value.wrappedValue }, set: { new in
            value.wrappedValue = step.map { (new / $0).rounded() * $0 } ?? new
        }), in: range)
            .controlSize(.small)
            .onSliderDoubleClick { value.wrappedValue = standard }
    }
}
