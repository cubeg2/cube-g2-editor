// HandControlPanel.swift
// The Hand Control window (Tools ▸ Hand Control): one or two hands in front of the camera turn
// morph knobs of the slot with focus. Each hand has seven gestures, and each gesture in use turns
// one morph; an open hand turns, a fist holds. With the second set the same gestures turn other
// morphs while the other hand holds thumb and middle finger together. Below, the move can be recorded and played in a
// loop. The knobs reach the G2 the same way as when turned by mouse → [[Docs/ui/hand-control]].

import AVFoundation
import G2Core
import G2EditorCore
import SwiftUI

struct HandControlPanel: View {
    let state: PatchState
    let device: DeviceConnection

    @State private var camera = HandCamera()
    @State private var player = HandMorphPlayer()
    @State private var clock = LoopClock()

    @AppStorage("handControlCamera") private var cameraID = ""
    /// The morph of each gesture of each hand.
    @AppStorage("handControlMorphs") private var morphs = HandMorphs()
    /// The hand whose gestures the window lists.
    @State private var shownHand = Hand.right
    @State private var showsSecondSet = false
    @State private var heights: [CGFloat] = [0, 0]
    /// How much of the picture is the whole range of a knob.
    @AppStorage("handControlCoverage") private var coverage = 1.0
    @AppStorage("handControlReturns") private var returns = false
    @AppStorage("handControlLoopLength") private var length = MotionLoop.Length.free

    private static let labelWidth: CGFloat = 104
    private static let symbolWidth: CGFloat = 16

    var body: some View {
        VStack(spacing: 0) {
            part(0) {
                picture
                statusRow
                Divider()
            }
            // Scrolls only on a screen too low for all of it; the picture stays in view.
            ScrollView(.vertical) { part(1) { controls } }
                .scrollBounceBehavior(.basedOnSize)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear {
            camera.refreshCameras()
            camera.look(for: morphs.hands.count)
            camera.onPicture = { [player] in player.show($0.hands.map(\.reading), at: $0.time) }
        }
        .onDisappear {
            stop()
            clock.stop()
            player.finish()
        }
        .onChange(of: cameraID) { if isOn { start() } }
        .onChange(of: morphs.hands.count) { _, count in camera.look(for: count) }
        .onChange(of: Subject(state: ObjectIdentifier(state), slot: state.selectedSlot,
                              variation: activeVariation, settings: settings), initial: true)
        {
            player.use(settings, state: state)
        }
        .onChange(of: player.loopMode) { _, mode in
            if mode == .idle { clock.stop() } else { clock.start { [player] in player.tick(at: $0) } }
        }
    }

    /// The picture (0) or the settings below it (1); together they give the window its height.
    private func part(_ index: Int, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8, content: content)
            .font(.system(size: TopBarMetrics.labelSize))
            .controlSize(.small)
            .padding(.horizontal, 12)
            .padding(index == 0 ? .top : .bottom, 12)
            .padding(index == 0 ? .bottom : .top, 4)
            .frame(maxWidth: .infinity)
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                heights[index] = height
                PanelWindows.shared.fitHeight(.handControl, to: heights.reduce(0, +))
            }
    }

    @ViewBuilder
    private var controls: some View {
        Picker("Hand", selection: $shownHand) {
            ForEach([Hand.left, .right], id: \.self) { hand in
                Text(tabTitle(hand)).tag(hand)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .help("With morphs for both hands, each hand turns its own. With morphs for one, any hand turns them.")
        if morphs.switching == shownHand.other { setPicker }
        ForEach(HandMorphControl.Axis.allCases, id: \.self) { gesture(HandKnob(shownHand, $0, isSecond: isSecond)) }
        VStack(alignment: .leading, spacing: 1) {
            row("Fist", symbol: "hand.raised.slash") { Text("Keeps all values of this hand") }
            caption("Open the hand to go on. All gestures work at the same time.")
        }
        Divider()
        MotionLoopSection(player: player, length: $length, bpm: settings.bpm,
                          canRecord: !morphs.morphs.isEmpty)
        Divider()
        row("Hand range") {
            Slider(value: $coverage, in: 0.3 ... 1) { Text("Hand range") }
                .labelsHidden()
                .help("The frame in the picture is the whole range of up – down and left – right. "
                    + "Right: all of the picture.")
        }
        row("When hand leaves") {
            Picker("When hand leaves", selection: $returns) {
                Text("Stay").tag(false)
                Text("Return").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .help("Stay: the knob keeps its value. Return: it goes back to where it was before the hand came.")
        }
        row("Camera") {
            Picker("Camera", selection: $cameraID) {
                if !camera.cameras.contains(where: { $0.uniqueID == cameraID }) {
                    Text("Automatic").tag(cameraID)
                }
                ForEach(camera.cameras, id: \.uniqueID) { Text($0.localizedName).tag($0.uniqueID) }
            }
            .labelsHidden()
        }
    }

    // MARK: - Camera

    private var isOn: Bool {
        camera.state == .running || camera.state == .starting
    }

    private var activeVariation: Int {
        state.header(slot: state.selectedSlot).activeVariation
    }

    /// Everything that decides which knobs move and how.
    private struct Subject: Equatable {
        let state: ObjectIdentifier
        let slot: Int
        let variation: Int
        let settings: HandMorphPlayer.Settings
    }

    private var settings: HandMorphPlayer.Settings {
        // The same source as the Master Clock in the top bar; 120 when there is none.
        let bpm = device.status == .connected ? device.clockBPM
            : state.hasPerformanceSettings ? state.performance.masterClock : nil
        return HandMorphPlayer.Settings(morphs: morphs, coverage: coverage, returnsWhenGone: returns,
                                        length: length, bpm: bpm ?? 120)
    }

    private func start() {
        player.releaseHand()
        Task { await camera.start(cameraID: cameraID) }
    }

    private func stop() {
        camera.stop()
        player.releaseHand()
    }

    private var picture: some View {
        ZStack {
            Color.black
            if camera.state == .running {
                CameraPreview(layer: camera.preview)
                HandDots(hands: camera.hands, places: player.places, statuses: player.statuses,
                         axes: Set(morphs.morphs.keys.map(\.axis)), coverage: coverage)
            } else {
                Image(systemName: PanelController.Panel.handControl.symbol)
                    .font(.system(size: 34))
                    .foregroundStyle(.white.opacity(0.25))
            }
        }
        .aspectRatio(camera.aspect, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: TopBarMetrics.cornerRadius))
        .accessibilityLabel("Camera picture")
    }

    private var statusRow: some View {
        let silent = silentMorph
        return HStack(alignment: .top, spacing: 8) {
            Text(silent.map { "Turning, but nothing is heard from morph \($0 + 1). See below." } ?? statusText)
                .foregroundStyle(silent != nil ? .orange : isTurning ? Color.accentColor : .secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: 20, alignment: .leading)
            Button(isOn ? "Stop" : "Start") { isOn ? stop() : start() }
                .help(isOn ? "Turn the camera off" : "Turn the camera on")
        }
    }

    private var isTurning: Bool {
        player.statuses.values.contains(.moving)
    }

    /// A morph an open hand turns now without any sound.
    private var silentMorph: Int? {
        guard camera.state == .running else { return nil }
        let header = state.header(slot: state.selectedSlot)
        return HandKnob.all.first { knob in
            guard player.status(knob.hand) == .moving, knob.isSecond == (player.onSecondSet == knob.hand),
                  let morph = morphs[knob] else { return false }
            return header.morphModes[morph] != 0 || !header.morphAssigned[morph]
        }.flatMap { morphs[$0] }
    }

    private var statusText: String {
        switch camera.state {
        case .off: return "The camera is off."
        case .starting: return "Starting the camera…"
        case let .failed(reason): return reason
        case .running: break
        }
        guard morphs.hands.count > 1 else {
            switch player.statuses.values.first ?? .noHand {
            case .noHand: return "Show an open hand to the camera."
            case .moving: return player.loopMode == .playing ? "Open hand: takes over from the loop." : "Open hand: turning."
            case .holding: return player.loopMode == .playing ? "Fist: the loop plays." : "Fist: holding."
            }
        }
        guard !player.statuses.isEmpty else { return "Show one or two open hands to the camera." }
        return [Hand.left, .right].map { hand in
            switch player.status(hand) {
            case .noHand: "\(hand.title): not seen."
            case .moving: player.onSecondSet == hand ? "\(hand.title): second set." : "\(hand.title): turning."
            case .holding: "\(hand.title): holding."
            }
        }.joined(separator: " ")
    }

    // MARK: - Settings

    private func row(_ title: String, symbol: String? = nil, @ViewBuilder content: () -> some View) -> some View {
        HStack(spacing: 8) {
            HStack(spacing: 4) {
                if let symbol { Image(systemName: symbol).frame(width: Self.symbolWidth) }
                Text(title)
            }
            .foregroundStyle(.secondary)
            .frame(width: Self.labelWidth, alignment: .leading)
            content().frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minHeight: 22)
    }

    /// How the gesture is made, under its name.
    private func caption(_ text: String) -> some View {
        Text(text)
            .font(.system(size: TopBarMetrics.captionSize))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.leading, Self.symbolWidth + 4)
    }

    private var isSecond: Bool {
        showsSecondSet && morphs.switching == shownHand.other
    }

    private var setPicker: some View {
        VStack(alignment: .leading, spacing: 2) {
            Picker("Set", selection: $showsSecondSet) {
                Text("First set").tag(false)
                Text("Second set").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            Text("The second set plays while the \(shownHand.other.title.lowercased()) hand holds thumb and "
                + "middle finger together.")
                .font(.system(size: TopBarMetrics.captionSize))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private func gesture(_ knob: HandKnob) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            row(knob.axis.title, symbol: knob.axis.symbol) {
                if knob.axis == .touch { touchPicker(knob) } else { morphPicker(knob) }
            }
            caption(knob.axis == .touch && morphs.switching == knob.hand
                ? "Held together: the \(knob.hand.other.title.lowercased()) hand turns its second set. "
                + "Choose its morphs on the other tab."
                : knob.axis.explanation(morphs.range(of: knob)))
            if morphs[knob] != nil { rangeRow(knob) }
        }
        if let morph = morphs[knob] { warning(morph) }
    }

    /// The knob values at the two ends of the gesture.
    private func rangeRow(_ knob: HandKnob) -> some View {
        let range = morphs.range(of: knob)
        func end(_ title: String, _ value: Int, set: @escaping (Int) -> Void) -> some View {
            HStack(spacing: 4) {
                Slider(value: Binding(get: { Double(value) }, set: { set(Int($0.rounded())) }), in: 0 ... 127) {
                    Text(title)
                }
                .labelsHidden()
                .controlSize(.mini)
                Text("\(value)").monospacedDigit().frame(width: 24, alignment: .trailing)
            }
        }
        return HStack(spacing: 6) {
            end("From", range.from) { morphs.setRange(HandRange(from: $0, to: range.to), of: knob) }
                .help("The value at the first end of the gesture")
            Button { morphs.setRange(range.reversed, of: knob) } label: {
                Image(systemName: "arrow.left.arrow.right")
            }
            .buttonStyle(.borderless)
            .help("Turn the gesture the other way round")
            .accessibilityLabel("Reverse")
            end("To", range.to) { morphs.setRange(HandRange(from: range.from, to: $0), of: knob) }
                .help("The value at the other end of the gesture")
        }
        .font(.system(size: TopBarMetrics.captionSize))
        .foregroundStyle(.secondary)
        .padding(.leading, Self.symbolWidth + 4)
    }

    /// The name of a hand with the number of its gestures in use.
    private func tabTitle(_ hand: Hand) -> String {
        let used = morphs.morphs.keys.count { $0.hand == hand } + (morphs.switching == hand ? 1 : 0)
        return used == 0 ? "\(hand.title) hand" : "\(hand.title) hand · \(used)"
    }

    private func morphPicker(_ knob: HandKnob) -> some View {
        let header = state.header(slot: state.selectedSlot)
        let morph = morphs[knob]
        return HStack(spacing: 8) {
            Picker(knob.axis.title, selection: Binding(get: { morphs[knob] }, set: { morphs[knob] = $0 })) {
                Text("Off").tag(Int?.none)
                ForEach(0 ..< G2Morph.count, id: \.self) { Text(morphTitle($0, for: knob)).tag(Int?.some($0)) }
            }
            .labelsHidden()
            dialNumber(morph.map { header.morphDials[$0] }, knob)
        }
    }

    /// The touch of thumb and middle finger switches a morph, or gives the other hand its second set.
    private func touchPicker(_ knob: HandKnob) -> some View {
        enum Choice: Hashable {
            case off
            case morph(Int)
            case secondSet
        }
        let header = state.header(slot: state.selectedSlot)
        let choice = morphs.switching == knob.hand ? Choice.secondSet : morphs[knob].map(Choice.morph) ?? .off
        return HStack(spacing: 8) {
            Picker(knob.axis.title, selection: Binding(get: { choice }, set: { new in
                switch new {
                case .off:
                    if morphs.switching == knob.hand { morphs.switching = nil }
                    morphs[knob] = nil
                case let .morph(morph): morphs[knob] = morph
                case .secondSet: morphs.switching = knob.hand
                }
            })) {
                Text("Off").tag(Choice.off)
                // In its own second set a hand cannot give the other one another set.
                if !knob.isSecond {
                    Text("Second set").tag(Choice.secondSet)
                }
                ForEach(0 ..< G2Morph.count, id: \.self) { Text(morphTitle($0, for: knob)).tag(Choice.morph($0)) }
            }
            .labelsHidden()
            dialNumber(morphs[knob].map { header.morphDials[$0] }, knob)
        }
    }

    private func morphTitle(_ morph: Int, for knob: HandKnob) -> String {
        let name = state.header(slot: state.selectedSlot).morphNames[morph]
        return "Morph \(morph + 1) — \(name)\(taken(morph, except: knob))"
    }

    private func dialNumber(_ value: Int?, _ knob: HandKnob) -> some View {
        Text(value.map { "\($0)" } ?? "–")
            .monospacedDigit()
            .fontWeight(.medium)
            .foregroundStyle(value == nil ? .secondary : knob.colour)
            .frame(width: 28, alignment: .trailing)
    }

    /// One morph cannot follow two gestures: chosen here, it leaves the other one.
    private func taken(_ morph: Int, except knob: HandKnob) -> String {
        guard let other = HandKnob.all.first(where: { $0 != knob && morphs[$0] == morph }) else { return "" }
        return " (\(other.hand.title.lowercased()), \(other.axis.title.lowercased())\(other.isSecond ? ", second set" : ""))"
    }

    /// Why this morph makes no sound. The G2 listens to the knob of a morph only while its source
    /// is Knob (checked 2026-12-25).
    @ViewBuilder
    private func warning(_ morph: Int) -> some View {
        let header = state.header(slot: state.selectedSlot)
        if header.morphModes[morph] != 0 {
            let options = G2Morph.sourceOptions(morph: morph)
            let source = options[min(header.morphModes[morph], options.count - 1)]
            HStack(spacing: 8) {
                warningText("No sound change: this morph follows \(source), not its knob.")
                Button("Use Knob") { state.setMorphMode(morph, value: 0, slot: state.selectedSlot) }
                    .help("Change the source of this morph to Knob in this variation")
            }
        } else if !header.morphAssigned[morph] {
            warningText("No sound change: nothing is assigned to this morph.")
                .help("Click the morph in the slot bar, then right-click a knob in the patch ▸ Morph Assign.")
        }
    }

    private func warningText(_ text: String) -> some View {
        Text(text)
            .foregroundStyle(.orange)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension Hand {
    var title: String {
        self == .right ? "Right" : "Left"
    }
}

extension HandMorphControl.Axis {
    var title: String {
        switch self {
        case .vertical: "Up – down"
        case .horizontal: "Left – right"
        case .pinch: "Pinch"
        case .tilt: "Tilt"
        case .distance: "Near – far"
        case .apart: "Hands apart"
        case .touch: "Finger touch"
        }
    }

    var symbol: String {
        switch self {
        case .vertical: "arrow.up.and.down"
        case .horizontal: "arrow.left.and.right"
        case .pinch: "hand.pinch"
        case .tilt: "angle"
        case .distance: "arrow.up.left.and.arrow.down.right"
        case .apart: "arrow.left.and.line.vertical.and.arrow.right"
        case .touch: "switch.2"
        }
    }

    /// How the gesture is made, with the knob values at its two ends.
    func explanation(_ range: HandRange) -> String {
        let from = range.from
        let to = range.to
        return switch self {
        case .vertical: "Open hand: low = \(from), high = \(to)."
        case .horizontal: "Open hand: on the left = \(from), on the right = \(to)."
        case .pinch: "Thumb and index finger: touching = \(from), wide apart = \(to). Keep the other fingers straight."
        case .tilt: "Lean the open hand: left = \(from), upright = \((from + to + 1) / 2), right = \(to)."
        case .distance: "Open hand: far from the camera = \(from), near = \(to)."
        case .apart: "Both hands open: close together = \(from), wide apart = \(to)."
        case .touch: "Thumb touches the middle finger: each touch switches between \(from) and \(to)."
        }
    }
}

extension HandKnob {
    /// Its number in the list and its line in the motion loop.
    var colour: Color {
        let colour: Color = switch axis {
        case .vertical: .accentColor
        case .horizontal: .purple
        case .pinch: .pink
        case .tilt: .teal
        case .distance: .orange
        case .apart: .green
        case .touch: .yellow
        }
        return colour.opacity((hand == .right ? 1 : 0.6) * (isSecond ? 0.7 : 1))
    }
}

/// The joints over the picture: blue (right) or purple (left) while the hand turns, grey in a
/// fist. The frame is the whole range of up–down and left–right, the ring is the point that
/// turns them. A hand without a morph has no dots.
private struct HandDots: View {
    let hands: [HandPicture.Seen]
    let places: [Hand: Int]
    let statuses: [Hand: HandMorphControl.Status]
    let axes: Set<HandMorphControl.Axis>
    let coverage: Double

    var body: some View {
        Canvas { context, size in
            if axes.contains(.vertical) || axes.contains(.horizontal) {
                context.stroke(Path(frame(in: size)), with: .color(.white.opacity(0.5)), lineWidth: 1)
            }
            for (hand, index) in places where hands.indices.contains(index) {
                let seen = hands[index]
                let isHolding = statuses[hand] == .holding
                func spot(_ point: CGPoint, radius: CGFloat) -> Path {
                    // Mirrored like the preview.
                    Path(ellipseIn: CGRect(x: (1 - point.x) * size.width - radius, y: point.y * size.height - radius,
                                           width: 2 * radius, height: 2 * radius))
                }
                context.stroke(spot(seen.palm, radius: 9), with: .color(isHolding ? .gray : .white), lineWidth: 2)
                let colour: Color = isHolding ? .gray : hand == .right ? .accentColor : .purple
                for joint in seen.joints { context.fill(spot(joint, radius: 3), with: .color(colour)) }
            }
        }
        .accessibilityHidden(true)
    }

    /// A direction without a morph has no limits.
    private func frame(in size: CGSize) -> CGRect {
        func limits(_ axis: HandMorphControl.Axis) -> ClosedRange<Double> {
            !axes.contains(axis) ? 0 ... 1 : HandMorphControl.field(axis, coverage: coverage)
        }
        let across = limits(.horizontal)
        let up = limits(.vertical)
        return CGRect(x: across.lowerBound * size.width, y: (1 - up.upperBound) * size.height,
                      width: (across.upperBound - across.lowerBound) * size.width,
                      height: (up.upperBound - up.lowerBound) * size.height)
    }
}

private struct CameraPreview: NSViewRepresentable {
    let layer: AVCaptureVideoPreviewLayer

    func makeNSView(context _: Context) -> NSView {
        let view = NSView()
        view.layer = layer
        view.wantsLayer = true
        return view
    }

    func updateNSView(_: NSView, context _: Context) {}
}
