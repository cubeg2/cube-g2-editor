// MotionLoopSection.swift
// The lower part of the Hand Control window: records the move of the morph knobs and plays it in
// a loop. The rules are in `MotionLoop` and `HandMorphPlayer` → [[Docs/ui/hand-control]].

import G2EditorCore
import SwiftUI

struct MotionLoopSection: View {
    let player: HandMorphPlayer
    @Binding var length: MotionLoop.Length
    let bpm: Int
    /// False when neither direction has a morph.
    let canRecord: Bool

    var body: some View {
        let mode = player.loopMode
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Motion loop").fontWeight(.medium)
                Spacer()
                LoopTime(player: player, length: length, bpm: bpm)
            }
            LoopLane(player: player, length: length, bpm: bpm)
                .frame(height: 64)
            HStack(spacing: 8) {
                Button {
                    mode == .recording ? player.finishRecording(at: LoopClock.now) : player.record(at: LoopClock.now)
                } label: {
                    Label(mode == .recording ? "Finish" : "Record",
                          systemImage: mode == .recording ? "checkmark" : "record.circle")
                        .foregroundStyle(mode == .recording ? Color.red : .primary)
                        .frame(width: 70)
                }
                .disabled(!canRecord)
                .help(mode == .recording ? "End the recording and play it in a loop"
                    : "Record how the morph knobs move, by hand or by mouse")
                Button {
                    mode == .playing ? player.stopLoop() : player.play(at: LoopClock.now)
                } label: {
                    Label(mode == .playing ? "Stop" : "Play", systemImage: mode == .playing ? "stop.fill" : "play.fill")
                        .frame(width: 56)
                }
                .disabled(mode == .recording || !player.hasLoop || !canRecord)
                .help("Play the recorded move round and round. An open hand takes the knobs over, a fist gives them back.")
                Spacer()
                Button("Clear") { player.clearLoop() }
                    .disabled(mode == .idle && !player.hasLoop)
                    .help("Delete the recorded move")
            }
            Picker("Length", selection: $length) {
                Text("Free").tag(MotionLoop.Length.free)
                Text("1 bar").tag(MotionLoop.Length.oneBar)
                Text("2 bars").tag(MotionLoop.Length.twoBars)
                Text("4 bars").tag(MotionLoop.Length.fourBars)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .disabled(mode == .recording)
            .help("Free: as long as recorded. Bars: stretched to the Master Clock, also after recording.")
        }
    }
}

/// Seconds of the loop, or of the recording under way.
private struct LoopTime: View {
    let player: HandMorphPlayer
    let length: MotionLoop.Length
    let bpm: Int

    var body: some View {
        Text(text).monospacedDigit().foregroundStyle(.secondary)
    }

    private var text: String {
        if player.loopMode == .recording { return String(format: "%.1f s", player.progress) }
        guard player.hasLoop else { return "Empty" }
        return String(format: "%.1f s", player.loop.seconds(length: length, bpm: bpm))
    }
}

/// The recorded move, each gesture in the colour of its number in the list.
private struct LoopLane: View {
    let player: HandMorphPlayer
    let length: MotionLoop.Length
    let bpm: Int

    var body: some View {
        let mode = player.loopMode
        let progress = player.progress
        let hasLoop = player.hasLoop
        Canvas { context, size in
            guard mode == .recording || hasLoop else { return }
            let span = length.seconds(bpm: bpm) ?? max(2, progress)
            for knob in HandKnob.all.reversed() {
                let points = player.loop.curve(knob, span: span).map {
                    CGPoint(x: $0.x * size.width, y: 3 + (1 - $0.y) * (size.height - 6))
                }
                context.stroke(Path { $0.addLines(points) }, with: .color(knob.colour), lineWidth: 1.5)
            }
            guard mode != .idle else { return }
            let x = (mode == .recording ? progress / span : progress) * size.width
            context.fill(Path(CGRect(x: x, y: 0, width: 1, height: size.height)), with: .color(.primary))
        }
        .background(RoundedRectangle(cornerRadius: TopBarMetrics.cornerRadius).fill(Color.primary.opacity(0.06)))
        .clipShape(RoundedRectangle(cornerRadius: TopBarMetrics.cornerRadius))
        .accessibilityLabel("Recorded move")
    }
}

/// Sixty looks a second while the loop records or plays, also with the editor behind another app.
@MainActor
final class LoopClock {
    private var timer: Timer?
    private var activity: NSObjectProtocol?

    static var now: Double {
        ProcessInfo.processInfo.systemUptime
    }

    func start(_ tick: @escaping @MainActor (Double) -> Void) {
        guard timer == nil else { return }
        // A covered window would otherwise make macOS slow the timer down.
        activity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiatedAllowingIdleSystemSleep, .latencyCritical], reason: "Playing a motion loop"
        )
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { _ in
            MainActor.assumeIsolated { tick(Self.now) }
        }
        // Common modes: menus and dragged knobs do not stop the loop.
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
    }
}
