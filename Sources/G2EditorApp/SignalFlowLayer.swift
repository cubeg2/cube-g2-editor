// SignalFlowLayer.swift
// Animacja sygnału na kanwie (⌘-klik w Shake Cables): jasny impuls biegnie kablem, a gniazdo,
// z którego wyszedł, rozbłyska swoim kształtem. Co i kiedy rusza, liczy `SignalFlowEngine`;
// tu jest sam rysunek. To osobna warstwa, więc kanwa modułów się nie przerysowuje.
// → [[Docs/ui/canvas-looks]]

import G2Core
import G2EditorCore
import SwiftUI

/// Patch i położenie jego kabli, policzone raz na zmianę, a nie co klatkę.
struct SignalFlowScene {
    struct Wire {
        /// Od zapisanego początku kabla do końca, czasem pod prąd sygnału (`Hop.isReversed`).
        let path: Path
        let start: CGPoint
        let end: CGPoint
        let color: Color
        let length: CGFloat
        let bounds: CGRect
    }

    var modules: [G2Module] = []
    var cables: [G2Cable] = []
    /// `nil` = kabel schowany: nie widać go, ale sygnał idzie nim dalej.
    var wires: [Wire?] = []
    /// Wyjścia z widocznym kablem.
    var sources: [G2Connector: (center: CGPoint, color: Color)] = [:]
    /// Grubość kabli z ustawień (`CableTone.width`): impuls rośnie razem z kablem.
    var cableWidth: CGFloat = 1
}

/// Silnik między klatkami. Zwykły obiekt, celowo nie `@Observable`: rysuje go zegar warstwy.
@MainActor
final class SignalFlowRunner {
    private(set) var engine = SignalFlowEngine()
    /// Diody przychodzą rzadziej niż klatki, więc ich odczyt liczy się raz na zmianę.
    private var latestLights: (input: LightsInput, lights: SignalLights)?

    private struct LightsInput: Equatable {
        let leds: [G2LedReading]
        let groups: [G2LedGroupReading]
        let area: PatchArea
        let modules: [G2Module]
    }

    func lights(leds: [G2LedReading], groups: [G2LedGroupReading], area: PatchArea, modules: [G2Module]) -> SignalLights {
        let input = LightsInput(leds: leds, groups: groups, area: area, modules: modules)
        if let latestLights, latestLights.input == input { return latestLights.lights }
        let lights = SignalLights(leds: leds, groups: groups, area: area, modules: modules)
        latestLights = (input, lights)
        return lights
    }

    func frame(_ scene: SignalFlowScene, time: Double, style: SignalAnimationStyle,
               lights: SignalLights?, clock: SignalClock?) -> SignalFlowEngine
    {
        engine.update(modules: scene.modules, cables: scene.cables)
        engine.advance(to: time, rate: style.rate, lights: lights, clock: clock)
        return engine
    }
}

struct SignalFlowLayer: View {
    let scene: SignalFlowScene
    let zoom: CGFloat
    let start: Date
    var device: DeviceConnection?
    var area = PatchArea.voice
    var slot = 0

    @AppStorage(SignalAnimationStyle.strengthKey) private var strength = SignalAnimationStyle.defaultStrength
    @AppStorage(SignalAnimationStyle.rateKey) private var rate = SignalAnimationStyle.defaultRate
    @AppStorage(SignalAnimationStyle.flashKey) private var flash = SignalAnimationStyle.defaultFlash
    @State private var runner = SignalFlowRunner()

    var body: some View {
        let style = SignalAnimationStyle(strength: strength, rate: rate, flash: flash)
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { timeline in
            let time = max(0, timeline.date.timeIntervalSince(start))
            let engine = runner.frame(scene, time: time, style: style, lights: lights, clock: clock)
            Canvas { ctx, _ in
                ctx.scaleBy(x: zoom, y: zoom)
                scene.draw(ctx, engine, time: time, style: style)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Master Clock z Norda. O zegarze z zewnątrz nie wiemy na pewno, czy stoi, więc liczy się jako chodzący.
    private var clock: SignalClock? {
        guard let device, device.status == .connected, let bpm = device.clockBPM else { return nil }
        return SignalClock(bpm: bpm, isRunning: device.clockRunning || device.clockIsExternal)
    }

    /// Diody z Norda, o ile opisują slot, który widać.
    private var lights: SignalLights? {
        guard let device, device.status == .connected, device.meterSlot == slot,
              !device.leds.isEmpty || !device.ledGroups.isEmpty else { return nil }
        return runner.lights(leds: device.leds, groups: device.ledGroups, area: area, modules: scene.modules)
    }
}

// MARK: - Rysunek

extension SignalFlowScene {
    func draw(_ ctx: GraphicsContext, _ engine: SignalFlowEngine, time: Double, style: SignalAnimationStyle) {
        let clip = ctx.clipBoundingRect
        let alpha = min(1, style.strength)
        let size = 1 + max(0, style.strength - 1) * 0.6
        // Przy wielu impulsach ogon dzieli się na mniej kawałków: w tłoku tego nie widać.
        let pieces = engine.pulses.count > 160 ? 3 : engine.pulses.count > 80 ? 5 : 8

        var tails = Tails()
        for pulse in engine.pulses {
            let elapsed = time - pulse.start
            guard elapsed > 0, wires.indices.contains(pulse.hop.cable), let wire = wires[pulse.hop.cable],
                  wire.bounds.intersects(clip) else { continue }
            tails.add(wire, isReversed: pulse.hop.isReversed, progress: elapsed / engine.travel, pieces: pieces)
        }
        tails.draw(ctx, alpha: alpha, size: size * cableWidth, pieces: pieces)
        for pulse in engine.pulses {
            guard wires.indices.contains(pulse.hop.cable), let wire = wires[pulse.hop.cable] else { continue }
            let center = pulse.hop.isReversed ? wire.start : wire.end
            guard clip.insetBy(dx: -20, dy: -20).contains(center) else { continue }
            drawRing(ctx, at: center, isSquare: false, color: wire.color,
                     progress: (time - pulse.start - engine.travel + 0.05) / 0.5, reach: 0.8 * style.flash, alpha: alpha)
        }
        for flash in engine.flashes {
            guard let source = sources[flash.output], clip.insetBy(dx: -20, dy: -20).contains(source.center) else { continue }
            drawRing(ctx, at: source.center, isSquare: true, color: source.color,
                     progress: (time - flash.start) / 0.6, reach: 1.6 * style.flash, alpha: alpha)
        }
    }

    /// Kopia kształtu gniazda, która rośnie i gaśnie.
    private func drawRing(_ ctx: GraphicsContext, at center: CGPoint, isSquare: Bool, color: Color,
                          progress: Double, reach: CGFloat, alpha: Double)
    {
        guard progress > 0, progress < 1, reach > 0 else { return }
        let left = 1 - progress
        let growth = 1 + reach * CGFloat(1 - left * left)
        let half = UIMetrics.connectorHalf * growth
        let rect = CGRect(x: center.x - half, y: center.y - half, width: half * 2, height: half * 2)
        let shape = isSquare
            ? Path(roundedRect: rect, cornerRadius: UIMetrics.socketCornerRadius * growth)
            : Path(ellipseIn: rect)
        ctx.fill(shape, with: .color(color.opacity(0.22 * pow(left, 1.5) * alpha)))
        ctx.stroke(shape, with: .color(color.opacity(0.95 * pow(left, 1.3) * alpha)),
                   lineWidth: 0.9 * CGFloat(1 - progress * 0.6))
    }
}

/// Jasne impulsy z ogonami. Kawałki ogonów tego samego koloru rysują się jedną kreską, a nie każdy osobno: przy stu
/// impulsach to kilkadziesiąt kresek na klatkę zamiast kilku tysięcy.
private struct Tails {
    private var pieces: [Color: [Path]] = [:]

    /// Za końcem kabla ogon dobiega do gniazda.
    mutating func add(_ wire: SignalFlowScene.Wire, isReversed: Bool, progress: Double, pieces count: Int) {
        guard progress > 0, progress < 1.25 else { return }
        let eased = progress < 0.5 ? 2 * progress * progress : 1 - pow(max(0, 2 - 2 * progress), 2) / 2
        let tail = min(46, wire.length * 0.6)
        let head = CGFloat(min(1, eased)) * wire.length + CGFloat(max(0, progress - 1)) * 4 * tail
        for index in 0 ..< count {
            let from = max(0, head - tail * (1 - CGFloat(index) / CGFloat(count))) / wire.length
            let to = min(1, max(0, head - tail * (1 - CGFloat(index + 1) / CGFloat(count))) / wire.length)
            guard to > from else { continue }
            pieces[wire.color, default: Array(repeating: Path(), count: count)][index].addPath(
                isReversed ? wire.path.trimmedPath(from: 1 - to, to: 1 - from) : wire.path.trimmedPath(from: from, to: to)
            )
        }
    }

    func draw(_ ctx: GraphicsContext, alpha: Double, size: CGFloat, pieces count: Int) {
        for index in 0 ..< count {
            let share = Double(index + 1) / Double(count)
            // Zaokrąglone końce kawałków nachodziłyby na siebie jak paciorki.
            let cap: CGLineCap = index == count - 1 ? .round : .butt
            var all = Path()
            for (color, paths) in pieces where !paths[index].isEmpty {
                ctx.stroke(paths[index], with: .color(color.opacity(0.35 * share * alpha)),
                           style: StrokeStyle(lineWidth: 5.5 * share * size, lineCap: cap))
                ctx.stroke(paths[index], with: .color(color.opacity(share * alpha)),
                           style: StrokeStyle(lineWidth: 2.2 * size, lineCap: cap))
                all.addPath(paths[index])
            }
            ctx.stroke(all, with: .color(.white.opacity(0.85 * share * share * alpha)),
                       style: StrokeStyle(lineWidth: size, lineCap: cap))
        }
    }
}

extension PatchCanvasView {
    var signalFlowScene: SignalFlowScene {
        let allModules = modules
        let allCables = cables
        let key = currentCableRasterKey
        let isDragging = moduleDrag != nil
        if !isDragging, let known = rasters.signalFlow, known.key == key {
            var scene = known.scene
            scene.modules = allModules
            return scene
        }
        var scene = SignalFlowScene(modules: allModules, cables: allCables)
        let byID = Dictionary(allModules.map { ($0.id, $0) }) { first, _ in first }
        scene.cableWidth = CGFloat(cableTone.width)
        for (index, cable) in allCables.enumerated() {
            guard !hiddenColors.contains(cable.color),
                  let from = byID[cable.fromModule], let to = byID[cable.toModule]
            else {
                scene.wires.append(nil)
                continue
            }
            let start = connectorCenterForDraw(module: from, connIndex: cable.fromConnector, isOutput: cable.sourceIsOutput)
            let end = connectorCenterForDraw(module: to, connIndex: cable.toConnector, isOutput: false)
            let shakeX = cableShakeOffset(cableIndex: index)
            let color = cableColor(cable.color).saturated(cableTone.saturation)
            scene.wires.append(.init(path: Self.cablePath(from: start, to: end, shakeX: shakeX, style: cableStyle),
                                     start: start, end: end, color: color,
                                     length: max(20, hypot(end.x - start.x, end.y - start.y) * 1.08),
                                     bounds: Self.cableBounds(from: start, to: end, shakeX: shakeX)))
            if cable.sourceIsOutput, scene.sources[cable.sourceConnector] == nil {
                scene.sources[cable.sourceConnector] = (start, color)
            }
        }
        rasters.signalFlow = isDragging ? nil : (key, scene)
        return scene
    }
}
