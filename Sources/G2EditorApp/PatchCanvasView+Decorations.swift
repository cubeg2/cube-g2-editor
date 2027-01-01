import AppKit
import G2Core
import G2EditorCore
import SwiftUI

extension PatchCanvasView {
    // MARK: - Cables

    func drawCables(_ ctx: GraphicsContext) {
        var byID = [Int: G2Module]()
        for m in modules {
            byID[m.id] = m
        }
        // Kable zaznaczone ⇧-klikiem świecą tak samo jak łańcuch pod kursorem
        // (decyzja użytkownika 2026-11-04).
        let highlighted = highlightedCables()
        // Przy dużym powiększeniu kanwa rysuje się kafelkami — kabel spoza kafelka pomijamy.
        let clip = ctx.clipBoundingRect

        let rowOffset = rowOffset
        for (idx, cable) in cables.enumerated() {
            guard !hiddenColors.contains(cable.color) else { continue }
            guard let src = byID[cable.fromModule],
                  let dst = byID[cable.toModule] else { continue }

            // Kabel wejście→wejście zaczyna się na wejściu — z `isOutput: true` jego
            // początek lądował w miejscu nieistniejącego wyjścia o tym numerze.
            let p1 = connectorCenterForDraw(module: src, connIndex: cable.fromConnector,
                                            isOutput: cable.sourceIsOutput, rowOffset: rowOffset)
            let p2 = connectorCenterForDraw(module: dst, connIndex: cable.toConnector, isOutput: false,
                                            rowOffset: rowOffset)
            let shakeX = cableShakeOffset(cableIndex: idx)
            guard Self.cableBounds(from: p1, to: p2, shakeX: shakeX).intersects(clip) else { continue }

            drawCable(ctx, from: p1, to: p2, color: cable.color,
                      shakeX: shakeX,
                      highlighted: highlighted.contains { $0.connectsSameAs(cable) },
                      opacity: cableTone.opacity)
        }

        // Rubber-band: nowy kabel
        if let drag = connectorDrag {
            let color = renderedCableColor(for: drag.source)
            drawCable(ctx, from: drag.source.center, to: drag.tipPt, color: color, shakeX: 0)
        }

        // Rubber-band: repatch (od kotwicy do kursora)
        if let drag = repatchDrag {
            let color = renderedCableColor(for: drag.anchor)
            drawCable(ctx, from: drag.anchor.center, to: drag.tipPt, color: color, shakeX: 0)
        }
    }

    /// The cables of the module picked in the Levels window, once more above the haze. Shown
    /// also when their colour is hidden: the row asks where the signal comes from.
    func drawFeedingCables(_ ctx: GraphicsContext, _ feeding: [G2Cable]) {
        for (index, cable) in cables.enumerated() where feeding.contains(where: { $0.connectsSameAs(cable) }) {
            guard let source = modules.first(where: { $0.id == cable.fromModule }),
                  let destination = modules.first(where: { $0.id == cable.toModule }) else { continue }
            drawCable(ctx, from: connectorCenterForDraw(module: source, connIndex: cable.fromConnector,
                                                        isOutput: cable.sourceIsOutput),
                      to: connectorCenterForDraw(module: destination, connIndex: cable.toConnector, isOutput: false),
                      color: cable.color, shakeX: cableShakeOffset(cableIndex: index))
        }
    }

    func cableShakeOffset(cableIndex: Int) -> CGFloat {
        guard cableShakeSeed != 0 else { return 0 }
        let hash = cableShakeSeed &* 6_364_136_223_846_793_005 &+ UInt64(cableIndex) &* 1_442_695_040_888_963_407
        return (CGFloat(hash >> 32) / CGFloat(UInt32.max) - 0.5) * 100
    }

    /// `opacity` podają tylko kable leżące w patchu: ciągnięty właśnie kabel, podświetlony
    /// łańcuch i kable wskazane w oknie Levels mają być widoczne zawsze.
    private func drawCable(_ ctx: GraphicsContext, from p1: CGPoint, to p2: CGPoint,
                           color: CableColor, shakeX: CGFloat, highlighted: Bool = false, opacity: Double = 1)
    {
        let opacity = highlighted ? 1 : opacity
        let path = Self.cablePath(from: p1, to: p2, shakeX: shakeX, style: cableStyle)
        let scale = CGFloat(cableTone.width)
        // „3D" to gruby kabel z cieniem, „Thin" — sama cienka linia (instrukcja, str. 125).
        if cableStyle.hasShadow {
            ctx.stroke(path, with: .color(.black.opacity(0.25 * opacity)),
                       style: StrokeStyle(lineWidth: UIMetrics.cableShadowWidth * scale, lineCap: .round))
        }
        let width = (cableStyle.hasShadow ? UIMetrics.cableWidth : UIMetrics.cableThinWidth) * scale
        // „The highlighted cable(s) turns light blue" (instrukcja, str. 84).
        let stroke = highlighted ? Self.highlightColor : cableColor(color).saturated(cableTone.saturation).opacity(0.92 * opacity)
        ctx.stroke(path, with: .color(stroke),
                   style: StrokeStyle(lineWidth: highlighted ? width * 1.4 : width, lineCap: .round))
    }

    func highlightedCables() -> [G2Cable] {
        highlightedChain() + (isPreviewMode ? [] : selectedCables)
    }

    private static let highlightColor = Color(red: 0.55, green: 0.85, blue: 1.0)

    /// Łańcuch podświetlony na jasnoniebiesko: ten, który dochodzi do gniazda pod
    /// kursorem. Instrukcja (str. 84) każe pokazywać go przy przytrzymaniu gniazda;
    /// u nas wystarczy nad nim stanąć, bo przytrzymanie zaczyna już nowy kabel.
    private func highlightedChain() -> [G2Cable] {
        guard !isPreviewMode, hoverScreenPt != .zero else { return [] }
        let point = CGPoint(x: hoverScreenPt.x / zoom, y: hoverScreenPt.y / zoom)
        guard let connector = findConnector(at: point),
              let seed = cablesAt(connector: connector).first else { return [] }
        return patch.cableChain(containing: seed, in: area)
    }

    /// Obrys, poza który kabel nie wychodzi: prostokąt na końcach, poszerzony o zwis
    /// (`sag` w `cablePath`) i o wychylenie „potrząśnięcia" — do pomijania kabli
    /// leżących poza rysowanym kafelkiem.
    static func cableBounds(from p1: CGPoint, to p2: CGPoint, shakeX: CGFloat) -> CGRect {
        let sag = max(6, abs(p2.y - p1.y) * 0.35)
        var box = CGRect(x: min(p1.x, p2.x), y: min(p1.y, p2.y),
                         width: abs(p2.x - p1.x), height: abs(p2.y - p1.y))
        box.size.height += sag
        // Zapas na najgrubszy kabel z ustawień.
        let edge = UIMetrics.cableShadowWidth * CGFloat(CableTone.widthRange.upperBound) / 100
        return box.insetBy(dx: -(abs(shakeX) + edge), dy: -edge)
    }

    /// Kształt kabla — jedno miejsce dla rysowania i dla trafiania kursorem, żeby
    /// klik zawsze szedł po tej samej linii, którą widać na ekranie.
    static func cablePath(from p1: CGPoint, to p2: CGPoint, shakeX: CGFloat,
                          style: CableStyle) -> Path
    {
        var path = Path()
        path.move(to: p1)
        guard style.isCurved else {
            path.addLine(to: p2)
            return path
        }
        let dy = abs(p2.y - p1.y)
        let sag = max(6, dy * 0.35)
        let midX = (p1.x + p2.x) / 2 + shakeX
        let cp1 = CGPoint(x: p1.x + (midX - p1.x) * 0.5, y: p1.y + sag)
        let cp2 = CGPoint(x: p2.x + (midX - p2.x) * 0.5, y: p2.y + sag)
        path.addCurve(to: p2, control1: cp1, control2: cp2)
        return path
    }

    // MARK: - BVerhue decorative lines / symbols (live .txt, nie legacy baza)

    /// Moduły rodziny obwiedni z trójkątem "sygnał → gniazdo Env" (dekodowany z
    /// <#Bitmap> — patrz drawBVSymbols) i parą pionowych <#Line> prowadzących do
    /// niego z obu stron. ID linii różni się w każdym pliku BVerhue.
    private static let envJackTriangleLineIDs: [Int: (above: Int, below: Int)] = [
        20: (26, 29), // EnvADSR
        23: (23, 24), // ModADSR
        46: (19, 26), // EnvAHD
        169: (32, 33), // ModAHD
    ]

    /// Geometria lejka "Env" dla jednego modułu: oś (pozioma/pionowa), zakres
    /// wzdłuż osi (`axisStart`...`axisEnd`) i stała współrzędna prostopadła
    /// (`centerAxis`). Cztery moduły z `envJackTriangleLineIDs` mają dedykowaną
    /// parę linii BVerhue; reszta liczy wprost z pozycji gniazd Audio In/Out
    /// (orientacja pozioma gdy gniazda mają tę samą Y, pionowa gdy tę samą X).
    private func envJackFunnelGeometry(
        module: G2Module, ui: ModuleUIDef, rect: CGRect
    ) -> (horizontal: Bool, axisStart: CGFloat, axisEnd: CGFloat, centerAxis: CGFloat, thickness: CGFloat)? {
        if let envTri = Self.envJackTriangleLineIDs[module.typeID],
           let lineAbove = ui.lines.first(where: { $0.id == envTri.above }),
           let lineBelow = ui.lines.first(where: { $0.id == envTri.below })
        {
            return (
                horizontal: false,
                axisStart: rect.minY + lineAbove.yPt,
                axisEnd: rect.minY + lineBelow.yPt + lineBelow.lengthPt,
                centerAxis: rect.minX + lineAbove.xPt,
                thickness: lineAbove.isThick ? 1.0 : 0.5
            )
        }
        let horizontalFunnelModules: Set = [41, 52, 55, 119] // EnvH, EnvMulti, EnvD, EnvADDSR
        let verticalFunnelModules: Set = [84, 115] // EnvADR, LevScaler
        guard horizontalFunnelModules.contains(module.typeID) || verticalFunnelModules.contains(module.typeID),
              let audioIn = ui.inputs.first(where: { $0.signalType == .audio }),
              let audioOut = ui.outputs.first(where: { $0.signalType == .audio })
        else { return nil }
        let connHalf: CGFloat = 5.5 * (140.0 / 256.0)
        let side = connHalf * 2
        if horizontalFunnelModules.contains(module.typeID) {
            return (
                horizontal: true,
                axisStart: rect.minX + audioIn.xPt + side,
                axisEnd: rect.minX + audioOut.xPt,
                centerAxis: rect.minY + audioIn.yPt + connHalf,
                thickness: 0.5
            )
        }
        return (
            horizontal: false,
            axisStart: rect.minY + audioIn.yPt + side,
            axisEnd: rect.minY + audioOut.yPt,
            centerAxis: rect.minX + audioIn.xPt + connHalf,
            thickness: 0.5
        )
    }

    /// Rysuje lejek (odcinek → równoboczny trójkąt (tylko kontur) → odcinek).
    /// Trójkąt jest OBRYSOWANY, nie wypełniony — środek zostaje pusty (tło modułu).
    /// Żeby łączące odcinki nie tylko DOTYKAŁY wierzchołków trójkąta (co przy
    /// osobnych ścieżkach dawało niewielką, ale widoczną szczelinę na złączu —
    /// zgłoszone przez użytkownika), każdy odcinek wchodzi w trójkąt o `overlap`
    /// (pół grubości linii) zamiast kończyć się dokładnie na jego krawędzi/wierzchołku.
    /// Rozmiar trójkąta jest STAŁY (`side` = pełna średnica gniazda) — ten sam
    /// niezależnie od orientacji czy modułu.
    private func drawEnvJackFunnel(_ ctx: GraphicsContext, horizontal: Bool,
                                   axisStart: CGFloat, axisEnd: CGFloat, centerAxis: CGFloat,
                                   thickness: CGFloat)
    {
        let connHalf: CGFloat = 5.5 * (140.0 / 256.0)
        let side = connHalf * 2
        let triDepth = side * CGFloat(3.0.squareRoot()) / 2.0 // równoboczny: wszystkie boki = side
        let gap = axisEnd - axisStart
        let capAxis = axisStart + (gap - triDepth) / 2
        let tipAxis = capAxis + triDepth
        let overlap = thickness / 2

        func pt(_ axis: CGFloat, _ cross: CGFloat) -> CGPoint {
            horizontal ? CGPoint(x: axis, y: cross) : CGPoint(x: cross, y: axis)
        }

        var lineIn = Path()
        lineIn.move(to: pt(axisStart, centerAxis))
        lineIn.addLine(to: pt(capAxis + overlap, centerAxis))
        ctx.stroke(lineIn, with: .color(theme.knobOuter),
                   style: StrokeStyle(lineWidth: thickness, lineCap: .butt))

        var lineOut = Path()
        lineOut.move(to: pt(tipAxis - overlap, centerAxis))
        lineOut.addLine(to: pt(axisEnd, centerAxis))
        ctx.stroke(lineOut, with: .color(theme.knobOuter),
                   style: StrokeStyle(lineWidth: thickness, lineCap: .butt))

        var tri = Path()
        tri.move(to: pt(capAxis, centerAxis - side / 2))
        tri.addLine(to: pt(capAxis, centerAxis + side / 2))
        tri.addLine(to: pt(tipAxis, centerAxis))
        tri.closeSubpath()
        ctx.stroke(tri, with: .color(theme.knobOuter),
                   style: StrokeStyle(lineWidth: thickness, lineJoin: .miter))
    }

    /// Vocoder ma jedną wspólną instalację przewodów: 16 pionów przechodzi
    /// za ekranem i przyciskami, a dolna magistrala leży dokładnie na końcach
    /// linii wychodzących z przycisków minus. Osobna geometria usuwa rozjazd
    /// wynikający z tego, że współczesne przyciski mają inną wysokość niż Gen1.
    private func drawVocoderRoutingLines(_ ctx: GraphicsContext,
                                         module: G2Module,
                                         ui: ModuleUIDef,
                                         rect: CGRect)
    {
        let buttons = ui.incDecButtons.sorted { $0.codeRef < $1.codeRef }
        guard buttons.count == 16 else { return }

        let sourceScale = PatchLayout.bverhuePixelScale
        let buttonSide = UIMetrics.incDecHeight
        let buttonGap = UIMetrics.incDecGap
        let totalButtonHeight = 2 * buttonSide + buttonGap
        let centers = buttons.map { button -> CGFloat in
            let origin = operatorIncDecOrigin(module: module, button: button)
            return rect.minX + origin.x + buttonSide / 2
        }
        let firstOrigin = operatorIncDecOrigin(module: module, button: buttons[0])
        let buttonY = min(
            rect.minY + firstOrigin.y,
            rect.maxY - 1.0 - totalButtonHeight
        )
        let routingGap = 2 * sourceScale
        let bottomBusY = buttonY + totalButtonHeight + routingGap
        let topBusY = rect.minY + 23 * sourceScale
        let branchX = rect.minX + 26 * sourceScale

        let connectorSourceHalf = 5.5 * sourceScale
        let connectorSourceSide = 2 * connectorSourceHalf
        let bottomInput = ui.inputs.first(where: { $0.codeRef == 1 })
        let bottomOutput = ui.outputs.first(where: { $0.codeRef == 0 })
        let boxCenterX: CGFloat
        if let bottomInput, let bottomOutput {
            let leftEdge = rect.minX + bottomInput.xPt + connectorSourceSide
            let rightEdge = rect.minX + bottomOutput.xPt
            boxCenterX = (leftEdge + rightEdge) / 2
        } else {
            boxCenterX = rect.minX + 229 * sourceScale
        }

        var routing = Path()
        for centerX in centers {
            routing.move(to: CGPoint(x: centerX, y: topBusY))
            routing.addLine(to: CGPoint(x: centerX, y: bottomBusY))
        }
        routing.move(to: CGPoint(x: branchX, y: topBusY))
        routing.addLine(to: CGPoint(x: centers.last!, y: topBusY))
        routing.move(to: CGPoint(x: centers[0], y: bottomBusY))
        routing.addLine(to: CGPoint(x: boxCenterX, y: bottomBusY))

        if let controlIndex = ui.inputs.firstIndex(where: { $0.codeRef == 0 }) {
            let controlCenter = connectorCenterForDraw(
                module: module,
                connIndex: controlIndex,
                isOutput: false
            )
            routing.move(to: CGPoint(
                x: controlCenter.x + UIMetrics.connectorHalf + UIMetrics.socketOuterMargin,
                y: controlCenter.y
            ))
            routing.addLine(to: CGPoint(x: branchX, y: controlCenter.y))
            routing.addLine(to: CGPoint(x: branchX, y: topBusY))
        }

        if let bottomInput {
            let boxCenterY = rect.minY + bottomInput.yPt + connectorSourceHalf
            let squareSide = connectorSourceSide * 0.8
            routing.move(to: CGPoint(x: boxCenterX, y: bottomBusY))
            routing.addLine(to: CGPoint(x: boxCenterX, y: boxCenterY - squareSide / 2))
        }

        ctx.stroke(
            routing,
            with: .color(theme.knobOuter),
            style: StrokeStyle(lineWidth: 0.5, lineCap: .butt, lineJoin: .miter)
        )
    }

    /// Zewnętrzne obrysy gniazd i przycisków Power razem z ich ciemną obwódką — obszar,
    /// w który nie wchodzą linie panelu. `round` = wejście (koło); reszta to zaokrąglone kwadraty.
    private func socketRims(module: G2Module, ui: ModuleUIDef, rect: CGRect) -> [(box: CGRect, round: Bool)] {
        let margin = UIMetrics.socketOuterMargin
        let half = UIMetrics.connectorHalf + margin
        var rims: [(box: CGRect, round: Bool)] = []
        for isOutput in [false, true] {
            for i in (isOutput ? ui.outputs : ui.inputs).indices {
                let c = connectorCenterForDraw(module: module, connIndex: i, isOutput: isOutput)
                rims.append((CGRect(x: c.x - half, y: c.y - half, width: half * 2, height: half * 2), !isOutput))
            }
        }
        let names = moduleDefinition(module.typeID)?.paramNames ?? []
        for btn in ui.buttonsText where names.indices.contains(btn.codeRef) && names[btn.codeRef] == "Active" {
            let box = powerButtonRect(module: module, button: btn, ui: ui, rect: rect)
            rims.append((box.insetBy(dx: -margin, dy: -margin), false))
        }
        return rims
    }

    /// Rysuje elementy <#Line> z plików BVerhue — np. "schodek" łączący gałkę
    /// z podkreśleniem grupy radio-buttonów (OscB: Shape → ostatnie 2 fale).
    func drawBVLines(_ ctx: GraphicsContext, module: G2Module, rect: CGRect) {
        guard let ui = ModuleUIDatabase.shared.uiDef(forID: module.typeID) else { return }
        guard !ui.lines.isEmpty else { return }
        // Obwódka gniazd i przycisku Power jest półprzezroczysta, więc linia wchodząca
        // pod nią prześwitywała (uwaga użytkownika 2026-09-27, FreqShift). Linie
        // kończą się na zewnętrznej krawędzi obwódki.
        let rims = socketRims(module: module, ui: ui, rect: rect)
        var ctx = ctx
        var rimsPath = Path()
        let rimCorner = UIMetrics.socketCornerRadius + UIMetrics.socketOuterMargin
        for rim in rims {
            if rim.round {
                rimsPath.addEllipse(in: rim.box)
            } else {
                rimsPath.addRoundedRect(in: rim.box, cornerSize: CGSize(width: rimCorner, height: rimCorner))
            }
        }
        ctx.clip(to: rimsPath, options: .inverse)
        // Pełny, kryjący szary — bez przezroczystości (decorativeLine ma opacity
        // 0.5 i brunatny odcień, niedopasowany do tej grafiki). Ten sam odcień co
        // ciemny obrys gałek (knobOuter), żeby linia wizualnie "pasowała" do gałek.
        let lineColor = theme.knobOuter

        if module.typeID == 108 {
            drawVocoderRoutingLines(ctx, module: module, ui: ui, rect: rect)
            return
        }

        // ModAmt (typeID:195) / LevMod (typeID:117): linie łączące gniazdo Mod
        // z trójkątem Amplifier rysujemy w całości w drawBVSymbols (razem z
        // trójkątem, bo ich geometria musi być wzajemnie zsynchronizowana —
        // patrz tam). Pozostałe linie tych modułów (np. podkreślenie pod gałką
        // "Mod depth") rysujemy tu normalnie.
        let excludedLineIDs: Set<Int> = if let envTri = Self.envJackTriangleLineIDs[module.typeID] {
            // Rodzina obwiedni z trójkątem "Env" (patrz drawBVSymbols niżej) — te
            // dwie linie kończą się na krawędziach trójkąta, nie rysują się same.
            [envTri.above, envTri.below]
        } else {
            switch module.typeID {
            case 195: [8, 9] // ModAmt: linie do trójkąta Amplifier rysowane w drawBVSymbols
            case 117: [5, 15] // LevMod: jw.
            case 112: [4, 8] // LevAdd: przewody przy kole „+" rysowane razem z symbolem
            case 50, 188: [7] // ConstSw: routing Bitmap ID 4 rysowany niżej jako jeden wektor
            // SeqNote: kreski obrysowujące siatkę nut i pasek lupki. Siatka ma własną
            // ramkę, a kreski biegły przez pół panelu (jedna aż do rzędu ▲/▼)
            // i czytały się jak przypadkowe linie, nie jak obrys. ID 97 to łącznik
            // ekranu nuty z klawiaturą (ID 20 i 97), ID 19 zostawiał ogonek przy
            // pierwszej kolumnie.
            case 121: [19, 20, 97, 99, 100, 102]
            case 81: [4] // LevAmp: magistrala kończy się na pionowym łączniku trójkąta
            // OscString: pięć odcinków ramki tworzy rozgałęziony układ. Ogólny
            // algorytm łączenia linii traktował go jak jedną ścieżkę i wydłużał
            // lewą krawędź kwadratu oraz przewód wejściowy do jego wnętrza.
            case 13: [13, 14, 17, 18, 19, 26]
            // Compress: dwa kwadraty komórek Gain Reduction (L/R), każdy z 4 osobnych
            // linii tworzących ZAMKNIĘTĄ pętlę — generyczny algorytm buduje z nich
            // jeden ŁAŃCUCH, ale nigdy nie zamyka go z powrotem do punktu startowego
            // (ten sam problem co OscString wyżej), więc jedna krawędź wystawała.
            // Rysowane osobno niżej jako właściwy prostokąt (Path(CGRect), który
            // domyka się sam) — patrz "Compress" po bloku OscString.
            case 150: [42, 48, 50, 51, 55, 56, 57, 58]
            // DrumSynth: elementy 22/28 nie wyznaczają grup parametrów. Na skalowanym
            // panelu zaczynały się tuż pod LCD i były widoczne jako samotna kropka.
            case 58: [22, 28]
            default: []
            }
        }
        // Sekwencery: magistrale rzędu ▲/▼ i rzędu przycisków kroku rysujemy jako
        // dwie proste linie (`drawFaderBusLines` niżej). W źródle są „schodkami",
        // które omijają elementy o rozmiarach oryginalnego panelu — przy naszych
        // proporcjach schodek nie ma czego omijać i wygląda jak usterka.
        let busRows = sequencerBusRowsYPt(module: module, ui: ui, rect: rect)
        let bvLines = ui.lines.filter { line in
            !excludedLineIDs.contains(line.id) && !isSequencerBusLine(line, rows: busRows)
        }

        struct Seg { let a: CGPoint
            let b: CGPoint
            let thickness: CGFloat
        }
        // DlyStereo (typeID:182): linia 29 (poziomy "schodek" L→R) w BVerhue kończy się
        // 1 Gen1px (≈0.55pt) za linią 27 (pionowy podział sekcji Filter/Dry-Wet) —
        // niewidoczne na rastrze oryginału, ale w naszej kreślonej linii wystaje jako
        // mały "wąs" przez pionową kreskę. Utnij ją dokładnie na X linii 27.
        let line27X = ui.lines.first(where: { $0.id == 27 })?.xPt
        let segs: [Seg] = bvLines.map { line in
            // Kreska między dwoma opisami siada w osi ich wielkich liter. BVerhue
            // zapisuje YPos wymierzony dla wyższej czcionki oryginału, przez co u nas
            // przechodziła przez górną krawędź liter zamiast przez ich środek.
            let lineY = labelLeftOfLine(line, ui: ui)
                .map { labelCapCenterY(ui: ui, label: $0) } ?? line.yPt
            var a = CGPoint(x: rect.minX + line.xPt, y: rect.minY + lineY)
            var b = line.isHorizontal
                ? CGPoint(x: a.x + line.lengthPt, y: a.y)
                : CGPoint(x: a.x, y: a.y + line.lengthPt)
            if module.typeID == 182, line.id == 29, let clipX = line27X {
                b.x = min(b.x, rect.minX + clipX)
            }
            // Linia dochodząca do gniazda albo Power trafia w jego oś. BVerhue podaje
            // lewą (górną) krawędź piksela linii, a środek elementu wypada pół piksela
            // dalej — przewód nad Power w FreqShift stał obok osi (uwaga 2026-09-27).
            let lo = CGPoint(x: min(a.x, b.x), y: min(a.y, b.y))
            let hi = CGPoint(x: max(a.x, b.x), y: max(a.y, b.y))
            if let rim = rims.first(where: { rim in
                line.isHorizontal
                    ? abs(rim.box.midY - a.y) < 0.8 && hi.x >= rim.box.minX - 1 && lo.x <= rim.box.maxX + 1
                    : abs(rim.box.midX - a.x) < 0.8 && hi.y >= rim.box.minY - 1 && lo.y <= rim.box.maxY + 1
            }) {
                if line.isHorizontal { a.y = rim.box.midY
                    b.y = rim.box.midY
                } else { a.x = rim.box.midX
                    b.x = rim.box.midX
                }
            }
            return Seg(a: a, b: b, thickness: line.isThick ? 1.0 : 0.5)
        }

        // Segmenty typu "schodek" (np. gałka Shape → podkreślenie radio-buttonów)
        // to w BVerhue kilka osobnych <#Line>, które mają się stykać końcami.
        // Rysowanie ich jako niezależnych, "podbitych" prostokątów dawało albo
        // szczelinę w rogu, albo (po podbiciu) krzyżujące się nadlapki. Właściwe
        // rozwiązanie: złącz segmenty o wspólnych końcach (tolerancja 2pt) w JEDNĄ
        // ścieżkę i narysuj ją z miter-joinami — narożnik wychodzi idealnie ostry,
        // bez przecinania się i bez szczeliny.
        func closeEnough(_ p: CGPoint, _ q: CGPoint) -> Bool {
            abs(p.x - q.x) < 2.0 && abs(p.y - q.y) < 2.0
        }

        var used = Set<Int>()
        var chains: [(points: [CGPoint], thickness: CGFloat)] = []
        for i in segs.indices where !used.contains(i) {
            used.insert(i)
            var points = [segs[i].a, segs[i].b]
            var extended = true
            while extended {
                extended = false
                for j in segs.indices where !used.contains(j) {
                    if closeEnough(points.last!, segs[j].a) {
                        points.append(segs[j].b)
                        used.insert(j)
                        extended = true
                    } else if closeEnough(points.last!, segs[j].b) {
                        points.append(segs[j].a)
                        used.insert(j)
                        extended = true
                    } else if closeEnough(points[0], segs[j].a) {
                        points.insert(segs[j].b, at: 0)
                        used.insert(j)
                        extended = true
                    } else if closeEnough(points[0], segs[j].b) {
                        points.insert(segs[j].a, at: 0)
                        used.insert(j)
                        extended = true
                    }
                }
            }
            chains.append((points: points, thickness: segs[i].thickness))
        }

        // Punkty końcowe sąsiednich odcinków z BVerhue rzadko są piksel-w-piksel
        // identyczne (zaokrąglenia przy konwersji Gen1→pt) — łączenie ich
        // bezpośrednio dawało mikroskopijną przekątną w narożniku ("zjazd" widoczny
        // po powiększeniu). Każdy WEWNĘTRZNY punkt (czyli narożnik, nie prawdziwy
        // koniec linii) przeliczamy na dokładne przecięcie: oś, na której leżał
        // poprzedni (już skorygowany) odcinek, × oś następnego — realny kąt 90°.
        for chain in chains {
            guard chain.points.count >= 2 else { continue }
            var corrected = [chain.points[0]]
            for i in 1 ..< chain.points.count - 1 {
                let prev = corrected[i - 1]
                let raw = chain.points[i]
                let next = chain.points[i + 1]
                let isPrevHorizontal = abs(raw.x - prev.x) > abs(raw.y - prev.y)
                corrected.append(isPrevHorizontal
                    ? CGPoint(x: next.x, y: prev.y)
                    : CGPoint(x: prev.x, y: next.y))
            }
            if chain.points.count > 1 { corrected.append(chain.points[chain.points.count - 1]) }

            // OscB (typeID:7): górny odcinek "schodka" od gałki Shape ma podkreślać
            // dwa ostatnie przyciski wyboru fali, ale jego BVerhue Length kończy go
            // w połowie 4. przycisku — dociągnij do prawej krawędzi grupy radio.
            // WARUNEK count > 2: to musi być prawdziwy, wieloodcinkowy "schodek"
            // (po scaleniu segmentów) — inaczej trafiały w to także osobne, proste
            // 2-punktowe podkreślenia pod innymi gałkami (np. pod FM-Lin mod),
            // które przypadkiem są poziome i kończyły się rozciągnięte do tego
            // samego punktu, tworząc jedną fałszywą długą linię.
            if module.typeID == 7, corrected.count > 2,
               let waveRadio = ui.buttonsRadio.first(where: { $0.codeRef == 8 })
            {
                // -1pt marginesu — żeby linia kończyła się tuż przy krawędzi
                // ostatniego przycisku, a nie idealnie na niej (gdzie .square/zoom
                // antyaliasing dawał wrażenie dotykania ramki modułu).
                let groupRight = rect.minX + waveRadio.xPt
                    + CGFloat(waveRadio.buttonCount) * waveRadio.buttonWidthPt - 1.0
                let last = corrected.count - 1
                if abs(corrected[last].y - corrected[last - 1].y) < 0.5, corrected[last].x < groupRight {
                    corrected[last].x = groupRight
                }
            }

            var path = Path()
            path.move(to: corrected[0])
            for p in corrected.dropFirst() {
                path.addLine(to: p)
            }
            // .butt (nie .square) na wolnych końcach — .square dorzuca pół grubości
            // linii ZA punktem końcowym, co przy dosuniętym do krawędzi modułu
            // ostatnim punkcie (patrz wydłużenie do groupRight wyżej) realnie
            // wystawało poza moduł / dotykało ramki.
            ctx.stroke(path, with: .color(lineColor),
                       style: StrokeStyle(lineWidth: chain.thickness, lineCap: .butt, lineJoin: .miter))
        }

        if module.typeID == 13,
           let audioIn = ui.inputs.first(where: { $0.codeRef == 0 }),
           let audioOut = ui.outputs.first(where: { $0.codeRef == 0 })
        {
            // OscString: oryginalny panel ma prosty kwadrat 10×10 px między
            // wejściem i wyjściem. Rysujemy osobno ramkę i dwa przewody, aby każdy
            // dochodził dokładnie do zewnętrznej krawędzi gniazda/kwadratu.
            let scale = PatchLayout.bverhuePixelScale
            let connHalf: CGFloat = 5.5 * scale
            let connSide = connHalf * 2
            let box = CGRect(x: rect.minX + 240 * scale, y: rect.minY + 17 * scale,
                             width: 10 * scale, height: 10 * scale)
            let wireX = rect.minX + audioIn.xPt + connHalf
            let inputBottom = rect.minY + audioIn.yPt + connSide
            let outputTop = rect.minY + audioOut.yPt

            var wires = Path()
            wires.move(to: CGPoint(x: wireX, y: inputBottom))
            wires.addLine(to: CGPoint(x: wireX, y: box.minY))
            wires.move(to: CGPoint(x: wireX, y: box.maxY))
            wires.addLine(to: CGPoint(x: wireX, y: outputTop))
            ctx.stroke(wires, with: .color(lineColor),
                       style: StrokeStyle(lineWidth: 0.5, lineCap: .butt))
            ctx.stroke(Path(box), with: .color(lineColor),
                       style: StrokeStyle(lineWidth: 0.5, lineJoin: .miter))
        }

        // Compress (typeID:150): dwie kwadratowe komórki Gain Reduction. Powstają
        // ręcznie, bo linie panelu tworzą zamknięte pętle, których nie składa renderer.
        // Pozycję wyprowadzamy z rzeczywistych gniazd, aby środek każdego kwadratu
        // pozostawał dokładnie pomiędzy odpowiadającym wejściem i wyjściem.
        if module.typeID == 150 {
            let scale = PatchLayout.bverhuePixelScale
            let connectorSide: CGFloat = 11 * scale
            let boxSide: CGFloat = 10 * scale
            let inputByCode = Dictionary(uniqueKeysWithValues: ui.inputs.map { ($0.codeRef, $0) })
            let outputByCode = Dictionary(uniqueKeysWithValues: ui.outputs.map { ($0.codeRef, $0) })
            for codeRef in [0, 1] {
                guard let input = inputByCode[codeRef], let output = outputByCode[codeRef] else { continue }
                let centerX = rect.minX + input.xPt + connectorSide / 2
                let inputBottom = rect.minY + input.yPt + connectorSide
                let outputTop = rect.minY + output.yPt
                let centerY = (inputBottom + outputTop) / 2
                let box = CGRect(x: centerX - boxSide / 2, y: centerY - boxSide / 2,
                                 width: boxSide, height: boxSide)
                ctx.stroke(Path(box), with: .color(lineColor),
                           style: StrokeStyle(lineWidth: 0.5, lineJoin: .miter))
            }
        }
    }

    /// Kształt strzałki "Trig 1" — ostry szczyt, płaska pozioma podstawa trójkąta,
    /// prostokątny trzon. Wydzielone jako osobna funkcja, bo "Trig 2" to ta sama
    /// strzałka z dodatkową poziomą "czapką" nad nią. Wcześniejsza wersja próbowała
    /// odwzorować zaokrągloną kopułę z referencji piksel-po-pikselu, ale przy
    /// rzeczywistym (bardzo małym) rozmiarze renderowania krzywe gubiły ostrość i
    /// wyglądały jak plamka zamiast strzałki — prosty trójkąt czyta się lepiej
    /// w tej skali, zgodnie z oceną użytkownika.
    private func trigArrowPath(x: CGFloat, y: CGFloat, w: CGFloat, h: CGFloat) -> Path {
        let headH = min(h, w * 1.6)
        var path = Path()
        path.move(to: CGPoint(x: x + w / 2, y: y))
        path.addLine(to: CGPoint(x: x + w, y: y + headH))
        path.addLine(to: CGPoint(x: x, y: y + headH))
        path.closeSubpath()
        let shaftW = max(0.5, w * 0.3)
        path.addRect(CGRect(x: x + (w - shaftW) / 2, y: y + headH,
                            width: shaftW, height: max(0, h - headH)))
        return path
    }

    /// Sekwencery: opis stojący PRZED kontrolką, którą nazywa („XFade" przed
    /// przyciskiem, „Park" przed diodą). BVerhue rozstawia je z zapasem wymierzonym
    /// dla wyższego panelu oryginału i na własnym YPos, więc napis wisiał obok
    /// kontrolki zamiast na jej osi. Zwraca lewą krawędź kontrolki i jej oś.
    func sequencerLabelTarget(_ lbl: BVTextLabel, ui: ModuleUIDef)
        -> (leftEdge: CGFloat, centerY: CGFloat)?
    {
        guard lbl.xPt > 20, lbl.yPt < PatchLayout.headerH else { return nil }
        // Kontrolka musi stać TUŻ za napisem — inaczej to nie jest jego opis, tylko
        // przypadkowy element gdzieś dalej w rzędzie (np. „Rec" i dioda „Park"
        // na drugim końcu panelu).
        let reach: CGFloat = 16.0
        let labelRight = lbl.xPt + labelWidth(lbl.text, fontSize: lbl.fontSize)
        var best: (leftEdge: CGFloat, centerY: CGFloat)?
        func consider(_ x: CGFloat, _ y: CGFloat, _ height: CGFloat) {
            guard x > lbl.xPt, x - labelRight < reach,
                  abs(y + height / 2 - (lbl.yPt + 2.5)) < 5.0 else { return }
            if best == nil || x < best!.leftEdge { best = (x, y + height / 2) }
        }
        for button in ui.buttonsFlat {
            consider(button.xPt, button.yPt, UIMetrics.buttonFlatHeight)
        }
        for led in ui.leds where led.type == .green {
            consider(led.xPt, led.yPt, UIMetrics.ledGreenSize)
        }
        return best
    }

    /// Sekwencery: strzałka „park" stoi w źródle PRZED swoim gniazdem, mimo że
    /// razem z napisem „Park" po prawej stronie opisuje to samo wejście — czytała
    /// się więc jak opis sąsiedniego ekranu. Przenosimy ją między gniazdo a napis
    /// i odsuwamy sam napis o jej szerokość.
    func parkArrowLayout(module: G2Module, ui: ModuleUIDef)
        -> (symbolID: Int, symbolX: CGFloat, labelX: CGFloat, socketCenterY: CGFloat)?
    {
        guard [121, 144, 145, 146, 154].contains(module.typeID),
              let label = ui.textLabels.first(where: { $0.text == "Park" }),
              let sym = ui.symbols.first(where: { $0.type == "Trig 1" && $0.xPt < label.xPt
                      && $0.yPt < PatchLayout.headerH
              }),
              let socket = ui.inputs.first(where: { $0.xPt > sym.xPt && $0.xPt < label.xPt })
        else { return nil }

        let connHalf: CGFloat = 5.5 * PatchLayout.bverhuePixelScale
        let socketRight = socket.xPt + connHalf + UIMetrics.connectorHalf + UIMetrics.socketOuterMargin
        let gap: CGFloat = 0.6
        let symbolX = socketRight + gap
        return (sym.id, symbolX, symbolX + sym.widthPt + gap, socket.yPt + connHalf)
    }

    /// Referencyjny fader modułu — pierwszy tor w kolejności X. `nil` dla modułów
    /// bez faderów.
    private func referenceFader(module: G2Module, ui: ModuleUIDef, rect: CGRect)
        -> FaderLayout?
    {
        guard let knob = ui.knobs
            .filter({ $0.type == .slider || $0.type == .seqSlider })
            .min(by: { $0.xPt < $1.xPt })
        else { return nil }
        return faderLayout(module: module, knob: knob, ui: ui, rect: rect)
    }

    /// Osie magistral sekwencera w układzie panelu: rząd pary ▲/▼ (gdy moduł ma
    /// fadery) i każdy rząd przycisków bez etykiet. SeqEvent ma dwa takie rzędy
    /// i wcale nie ma faderów.
    private func sequencerBusRowsYPt(module: G2Module, ui: ModuleUIDef, rect: CGRect)
        -> [(center: CGFloat, halfHeight: CGFloat)]
    {
        // WYŁĄCZNIE sekwencery. Przyciski bez etykiet i pionowe pary „+/−" mają też
        // moduły, które żadnej magistrali nie mają (Operator, LevScaler, FltPhase,
        // Digitizer, nadajniki MIDI) — bez tego warunku dostawały linię przez cały panel.
        guard [121, 144, 145, 146, 154].contains(module.typeID) else { return [] }
        var rows: [(center: CGFloat, halfHeight: CGFloat)] = []
        if let fader = referenceFader(module: module, ui: ui, rect: rect) {
            let center = (fader.up.minY + fader.down.maxY) / 2 - rect.minY
            rows.append((center, (fader.down.maxY - fader.up.minY) / 2))
        }
        let stepRows = Set(ui.buttonsText
            .filter(\.text.isEmpty)
            .map { ($0.yPt * 10).rounded() / 10 })
        rows.append(contentsOf: stepRows.map {
            ($0 + UIMetrics.buttonTextHeight / 2, UIMetrics.buttonTextHeight / 2)
        })
        // SeqVal: rząd pionowych par „+/−" ma własną magistralę.
        let pairHeight = 2 * UIMetrics.incDecHeight + UIMetrics.incDecGap
        let incRows = Set(ui.incDecButtons.filter(\.isVertical).map { button -> CGFloat in
            let origin = operatorIncDecOrigin(module: module, button: button)
            return ((origin.y + pairHeight / 2) * 10).rounded() / 10
        })
        rows.append(contentsOf: incRows.map { ($0, pairHeight / 2) })
        return rows
    }

    /// Linie źródłowe należące do magistrali — zastępujemy je jedną prostą.
    /// Poza samą magistralą to także krótkie odcinki „schodka", którym źródło
    /// podchodziło do rzędu: poziome na wysokości KRAWĘDZI przycisków (nie osi)
    /// i pionowe haczyki na końcach. Przy prostej magistrali zostają jako
    /// sterczące kreski obok skrajnych przycisków.
    private func isSequencerBusLine(
        _ line: BVLine, rows: [(center: CGFloat, halfHeight: CGFloat)]
    ) -> Bool {
        guard !rows.isEmpty else { return false }
        if line.isHorizontal {
            return rows.contains { abs(line.yPt - $0.center) < $0.halfHeight + 1.5 }
        }
        guard line.lengthPt < 8.0 else { return false }
        let top = line.yPt, bottom = line.yPt + line.lengthPt
        return rows.contains { $0.center > top - 2.0 && $0.center < bottom + 2.0 }
    }

    /// Dwie poziome magistrale sekwencera: jedna przez oś pary ▲/▼, druga przez oś
    /// rzędu przycisków kroku. Obie biegną od gniazda przy lewej krawędzi panelu do
    /// gniazda przy prawej i są rysowane PRZED widżetami, więc przyciski je zasłaniają
    /// — widać tylko odcinki między nimi, dokładnie jak na oryginalnym panelu.
    func drawFaderBusLines(_ ctx: GraphicsContext, module: G2Module, rect: CGRect) {
        guard let ui = ModuleUIDatabase.shared.uiDef(forID: module.typeID) else { return }
        let rows = sequencerBusRowsYPt(module: module, ui: ui, rect: rect)
        guard !rows.isEmpty else { return }

        let connHalf: CGFloat = 5.5 * PatchLayout.bverhuePixelScale
        let conns = ui.inputs + ui.outputs

        /// Returns the socket centers that bound a bus on the requested row.
        func busSpan(at centerY: CGFloat) -> (from: CGFloat, to: CGFloat)? {
            let row = conns
                .filter { abs(rect.minY + $0.yPt + connHalf - centerY) < 4.0 }
                .sorted { $0.xPt < $1.xPt }
            guard let first = row.first, let last = row.last,
                  last.xPt - first.xPt > 1
            else { return nil }

            // SeqEvent has two inputs on the left of each bus. Starting at the
            // outer input incorrectly draws a visible segment between the sockets.
            let left = module.typeID == 144 && row.count >= 3 ? row[1] : first
            return (rect.minX + left.xPt + connHalf,
                    rect.minX + last.xPt + connHalf)
        }

        var path = Path()
        for row in rows {
            let y = rect.minY + row.center
            guard let span = busSpan(at: y) else { continue }
            path.move(to: CGPoint(x: span.from, y: y))
            path.addLine(to: CGPoint(x: span.to, y: y))
        }
        guard !path.isEmpty else { return }
        ctx.stroke(path, with: .color(theme.knobOuter),
                   style: StrokeStyle(lineWidth: 0.5, lineCap: .butt))
    }

    /// Wektorowy odpowiednik `<#Bitmap>` 62×9 (XPos:184 YPos:4) w rodzinie
    /// Pan / X-Fade / Fade1-2 / Fade2-1 — rysunku trasy sygnału nad gniazdami.
    /// Bitmap w BVerhue trzyma surowe piksele, których nie dekodujemy; wzór odczytany
    /// z tych pikseli i odtworzony 1:1 krzywymi (piksel źródłowy = `bverhuePixelScale`).
    ///
    /// Wszystkie cztery mają ten sam szkielet: pionowy „pień" przy POJEDYNCZYM
    /// gnieździe, pozioma linia u góry, grot w dół i pod nim GRUBA belka (3 piksele)
    /// rozpięta między PARĄ gniazd, z nogą do każdego z nich. Różnią się dwiema
    /// rzeczami:
    ///   - stroną: Pan/Fade1-2 rozdzielają (jedno wejście → para wyjść L/R),
    ///     X-Fade/Fade2-1 łączą (para wejść → jedno wyjście) — wynika to wprost
    ///     z tego, którego rodzaju gniazda jest w tym rzędzie tylko jedno;
    ///   - belką: ciągła (Pan, X-Fade) albo przerwana pod grotem szerokością
    ///     grotu (Fade1-2, Fade2-1).
    private func drawFadeRouting(
        _ ctx: GraphicsContext,
        module: G2Module,
        ui: ModuleUIDef,
        rect: CGRect
    ) {
        // Przerwa w belce odróżnia moduły przełączające (Fade) od rozdzielających/
        // sumujących (Pan, X-Fade) — patrz zdekodowany wzór pikseli.
        let brokenBar: Bool
        switch module.typeID {
        case 47, 18: brokenBar = false
        case 113, 114: brokenBar = true
        default: return
        }

        let px = PatchLayout.bverhuePixelScale
        let connHalf: CGFloat = 5.5 * px
        // Rząd gniazd objęty rysunkiem: bitmapa zaczyna się na XPos:184 i sięga
        // prawej krawędzi panelu, a trzy gniazda pod nią leżą w jednym wierszu.
        let bitmapLeft = 184 * px
        let row = (ui.inputs.map { ($0, false) } + ui.outputs.map { ($0, true) })
            .filter { $0.0.xPt + connHalf >= bitmapLeft }
            .sorted { $0.0.xPt < $1.0.xPt }
        guard row.count == 3 else { return }

        // Pojedyncze gniazdo to to, którego rodzaj (wejście/wyjście) występuje raz.
        let outputCount = row.filter(\.1).count
        let singleIsOutput = outputCount == 1
        guard outputCount == 1 || outputCount == 2 else { return }
        guard let single = row.first(where: { $0.1 == singleIsOutput })?.0 else { return }
        let pair = row.filter { $0.1 != singleIsOutput }.map(\.0)
        guard pair.count == 2 else { return }

        func centerX(_ conn: BVConnector) -> CGFloat {
            rect.minX + conn.xPt + connHalf
        }
        let stemX = centerX(single)
        let barLeft = centerX(pair[0])
        let barRight = centerX(pair[1])
        let arrowX = (barLeft + barRight) / 2

        // Wiersze wzoru (piksel źródłowy, licząc od YPos:4 bitmapy).
        let topY = rect.minY + 4 * px // pozioma linia u góry
        let barTopY = rect.minY + 8 * px // czubek grotu = góra belki
        let barBottomY = rect.minY + 11 * px // belka ma 3 piksele grubości
        let legBottomY = rect.minY + 13 * px // nogi wchodzą w obrys gniazd
        let thin = px // linia i noga: 1 piksel
        let color = theme.knobOuter

        // Grot: wierzchołek zostaje na belce, a podstawa sięga GÓRNEJ krawędzi
        // poziomej linii — w bitmapie zaczyna się piksel niżej, przez co między
        // linią a skosem widać uskok. Trójkąt jest powiększony proporcjonalnie
        // (wysokość 4 piksele zamiast 3), więc skos zachowuje kąt ze źródła.
        let arrowTopY = topY
        let arrowScale = (barTopY - arrowTopY) / (3 * px)
        let arrowHalf = 2.5 * px * arrowScale // w źródle 5 pikseli podstawy

        var frame = Path()
        // Pień przy pojedynczym gnieździe + pozioma do osi grotu.
        frame.addRect(CGRect(x: stemX - thin / 2, y: topY,
                             width: thin, height: legBottomY - topY))
        frame.addRect(CGRect(x: min(stemX, arrowX), y: topY,
                             width: abs(arrowX - stemX), height: thin))
        // Nogi z końców belki do obu gniazd pary.
        for x in [barLeft, barRight] {
            frame.addRect(CGRect(x: x - thin / 2, y: barBottomY,
                                 width: thin, height: legBottomY - barBottomY))
        }
        ctx.fill(frame, with: .color(color))

        // Belka — w wariancie „Fade" przerwana dokładnie na szerokość grotu.
        var bar = Path()
        if brokenBar {
            let gapHalf = 1.5 * px
            bar.addRect(CGRect(x: barLeft - thin / 2, y: barTopY,
                               width: (arrowX - gapHalf) - (barLeft - thin / 2),
                               height: barBottomY - barTopY))
            bar.addRect(CGRect(x: arrowX + gapHalf, y: barTopY,
                               width: (barRight + thin / 2) - (arrowX + gapHalf),
                               height: barBottomY - barTopY))
        } else {
            bar.addRect(CGRect(x: barLeft - thin / 2, y: barTopY,
                               width: (barRight + thin / 2) - (barLeft - thin / 2),
                               height: barBottomY - barTopY))
        }
        ctx.fill(bar, with: .color(color))

        // Grot: podstawa u góry, czubek na belce.
        var arrow = Path()
        arrow.move(to: CGPoint(x: arrowX - arrowHalf, y: arrowTopY))
        arrow.addLine(to: CGPoint(x: arrowX + arrowHalf, y: arrowTopY))
        arrow.addLine(to: CGPoint(x: arrowX, y: barTopY))
        arrow.closeSubpath()
        ctx.fill(arrow, with: .color(color))
    }

    /// Wektorowy odpowiednik Bitmap ID:4 w ConstSwT/ConstSwM.
    private func drawConstSwitchRouting(
        _ ctx: GraphicsContext,
        module: G2Module,
        ui: ModuleUIDef,
        rect: CGRect
    ) {
        guard [50, 188].contains(module.typeID),
              let bmp = ui.bitmaps.first(where: { $0.widthPx == 23 && $0.heightPx == 10 })
        else { return }
        let scale = PatchLayout.bverhuePixelScale
        let origin = CGPoint(x: rect.minX + bmp.xPt, y: rect.minY + bmp.yPt)
        let lcdRight = ui.textFields.first(where: { $0.masterRef == 0 })
            .map { rect.minX + $0.xPt + $0.widthPt } ?? origin.x
        let color = theme.knobOuter
        let thickness = max(0.5, scale)

        // Kreska i dźwignia muszą być JEDNĄ łamaną — jako osobne odcinki z płaskim
        // zakończeniem zostawiały w miejscu styku szczerbinę zamiast narożnika.
        var route = Path()
        route.move(to: CGPoint(x: lcdRight, y: origin.y + 6.5 * scale))
        route.addLine(to: CGPoint(x: origin.x + 7 * scale, y: origin.y + 6.5 * scale))
        route.addLine(to: CGPoint(x: origin.x + 15.5 * scale, y: origin.y + 1.5 * scale))
        route.move(to: CGPoint(x: origin.x + 15 * scale, y: origin.y + 6.5 * scale))
        route.addLine(to: CGPoint(x: origin.x + 23 * scale, y: origin.y + 6.5 * scale))
        ctx.stroke(route, with: .color(color),
                   style: StrokeStyle(lineWidth: thickness, lineCap: .butt, lineJoin: .miter))

        let nodeRadius = 1.25 * scale
        let nodeCenter = CGPoint(x: origin.x + 15 * scale, y: origin.y + 6.5 * scale)
        let node = CGRect(x: nodeCenter.x - nodeRadius, y: nodeCenter.y - nodeRadius,
                          width: nodeRadius * 2, height: nodeRadius * 2)
        ctx.fill(Path(ellipseIn: node), with: .color(color))
    }

    /// Wektorowy odpowiednik małego rastra z parą pionowych strzałek ▲▼.
    /// Występuje w dwóch rozmiarach i dwóch rolach, ale to ten sam rysunek:
    /// 7×12 przy przycisku chwilowym (ConstSwM i trzy chwilowe Switche) oraz
    /// 5×13 przy gnieździe Gate w NoteSend. Proporcje bierzemy z wersji 7×12.
    private func drawConstSwitchMomentaryArrows(
        _ ctx: GraphicsContext,
        module: G2Module,
        ui: ModuleUIDef,
        rect: CGRect
    ) {
        guard [36, 143, 186, 187, 188].contains(module.typeID),
              let bmp = ui.bitmaps.first(where: {
                  ($0.widthPx == 7 && $0.heightPx == 12) || ($0.widthPx == 5 && $0.heightPx == 13)
              })
        else { return }
        // `scale` liczymy tak, żeby wzorcowe 7 jednostek szerokości wypadło na
        // rzeczywistą szerokość rastra — dzięki temu obie wersje mają ten sam kształt.
        let pixel = PatchLayout.bverhuePixelScale
        let scale = pixel * CGFloat(bmp.widthPx) / 7
        // Przy przycisku chwilowym strzałki trzymają JEGO oś pionową — inaczej
        // zostałyby na surowym YPos, gdy `ModuleUILayout` wyśrodkuje „Switch".
        // Przy gnieździe (NoteSend) takiego przycisku nie ma i zostaje własny YPos.
        let arrowHeight = 12 * scale
        let centerY = ui.buttonsText
            .first(where: { $0.type == "Push" })
            .map { rect.minY + $0.yPt + UIMetrics.buttonTextHeight / 2 }
            ?? rect.minY + bmp.yPt + CGFloat(bmp.heightPx) * pixel / 2
        let origin = CGPoint(x: rect.minX + bmp.xPt, y: centerY - arrowHeight / 2)
        let centerX = origin.x + 3.5 * scale
        let color = theme.knobOuter

        var arrows = Path()
        arrows.move(to: CGPoint(x: centerX, y: origin.y))
        arrows.addLine(to: CGPoint(x: origin.x, y: origin.y + 3.5 * scale))
        arrows.addLine(to: CGPoint(x: origin.x + 7 * scale, y: origin.y + 3.5 * scale))
        arrows.closeSubpath()
        arrows.addRect(CGRect(x: centerX - 0.6 * scale, y: origin.y + 3.5 * scale,
                              width: 1.2 * scale, height: 5 * scale))
        arrows.move(to: CGPoint(x: origin.x, y: origin.y + 8.5 * scale))
        arrows.addLine(to: CGPoint(x: origin.x + 7 * scale, y: origin.y + 8.5 * scale))
        arrows.addLine(to: CGPoint(x: centerX, y: origin.y + 12 * scale))
        arrows.closeSubpath()
        ctx.fill(arrows, with: .color(color))
    }

    /// Wektorowe odpowiedniki bitmap przełączników z grupy Switch. Cała grupa używa
    /// tylko dwóch rastrów, odczytanych piksel po pikselu z plików Gen1:
    ///
    /// * **23×16 — przełącznik pojedynczy** (SwOnOffM/T, WindSw, S&H, T&H): przewód
    ///   sterujący opadający z poziomej kreski, dźwignia uniesiona w prawo i wypełniony
    ///   styk przy wyjściu. To ten sam rysunek co Bitmap ID:4 w ConstSwT, tyle że
    ///   z dodatkowym pionowym przewodem — dlatego współrzędne są identyczne.
    /// * **24×16 — przełącznik przełączny** (Sw2-1(M), Sw1-2(M), oba ValSw): przewód
    ///   opada z góry, dźwignia odchyla się do lewego z dwóch styków.
    ///
    /// Położenie bierzemy z `<#Bitmap` w danych źródłowych, więc rysunek trafia dokładnie
    /// tam, gdzie był w oryginale — bez zgadywania odstępów od gniazd.
    private func drawSwitchRouting(
        _ ctx: GraphicsContext,
        module: G2Module,
        ui: ModuleUIDef,
        rect: CGRect
    ) {
        let switchIDs: Set = [17, 36, 53, 76, 85, 90, 100, 105, 139, 186, 187]
        guard switchIDs.contains(module.typeID) else { return }

        let scale = PatchLayout.bverhuePixelScale
        let color = theme.knobOuter
        let thickness = max(0.5, scale)
        let nodeRadius = 1.25 * scale

        for bmp in ui.bitmaps where bmp.heightPx == 16 && (bmp.widthPx == 23 || bmp.widthPx == 24) {
            let origin = CGPoint(x: rect.minX + bmp.xPt, y: rect.minY + bmp.yPt)
            func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                CGPoint(x: origin.x + x * scale, y: origin.y + y * scale)
            }
            func fillNode(_ center: CGPoint) {
                ctx.fill(Path(ellipseIn: CGRect(
                    x: center.x - nodeRadius, y: center.y - nodeRadius,
                    width: 2 * nodeRadius, height: 2 * nodeRadius
                )), with: .color(color))
            }

            var route = Path()
            let nodes: [CGPoint]

            if bmp.widthPx == 23 {
                // Przewód sterujący zwisa z poziomej kreski nad rysunkiem. W części
                // modułów kreska stoi piksel wyżej niż raster, więc jej Y bierzemy
                // z danych — inaczej przewód wisiałby w powietrzu. Dół kończymy tak,
                // by przerwa do dźwigni była taka sama jak przerwa dźwignia↔styk.
                let lineTopY = ui.lines
                    .filter { $0.isHorizontal && $0.yPt <= bmp.yPt + 0.01 }
                    .max(by: { $0.yPt < $1.yPt })
                    .map { rect.minY + $0.yPt } ?? p(0, 0).y
                let node = p(15, 12.5)
                // W S&H/T&H zaraz za stykiem stoi ramka komórki „M" — przewód ma
                // dobijać do jej lewej krawędzi, a nie wchodzić do środka.
                let cellLeft = ui.bitmaps
                    .filter { $0.widthPx == 11 && $0.heightPx == 12 && $0.xPt > bmp.xPt }
                    .min(by: { $0.xPt < $1.xPt })
                    .map { rect.minX + $0.xPt }
                route.move(to: p(0, 12.5)) // przewód od gniazda wejściowego
                route.addLine(to: p(7, 12.5))
                route.addLine(to: p(15.5, 7.5)) // dźwignia uniesiona — styk rozwarty
                route.move(to: CGPoint(x: p(10.5, 0).x, y: lineTopY))
                route.addLine(to: p(10.5, 6.5))
                route.move(to: node)
                route.addLine(to: CGPoint(x: min(p(23, 0).x, cellLeft ?? .infinity),
                                          y: p(0, 12.5).y))
                nodes = [node]
            } else {
                let leftNode = p(8, 12.5)
                let rightNode = p(17, 12.5)
                route.move(to: p(0, 12.5))
                route.addLine(to: leftNode)
                route.move(to: rightNode)
                route.addLine(to: p(24, 12.5))
                route.move(to: p(12.5, 0)) // przewód sterujący
                route.addLine(to: p(12.5, 7))
                route.addLine(to: leftNode) // dźwignia opuszczona na lewy styk
                nodes = [leftNode, rightNode]
            }

            ctx.stroke(route, with: .color(color),
                       style: StrokeStyle(lineWidth: thickness, lineCap: .butt, lineJoin: .miter))
            nodes.forEach(fillNode)
        }
    }

    /// Bok kwadratowej ramki z literą, w pikselach źródłowych. Wspólny dla komórki
    /// pamięci S&H/T&H („M") i komórki danych nadajników MIDI („D") — ten sam element
    /// ma wyglądać tak samo niezależnie od modułu, a rastry źródłowe różnią się o piksel.
    private static let letteredCellSidePx: CGFloat = 8.5

    /// Ramka z jedną literą w środku.
    ///
    /// Litera jest centrowana na METRYKACH FONTU, nie na pudełku wiersza: `anchor`
    /// odnosi się do ramki tekstu, w której wielka litera (bez ogonka) siedzi wyżej
    /// niż jej środek — dlatego liczymy pozycję linii bazowej przez `firstBaseline`
    /// i cofamy o połowę wysokości wielkiej litery. Bez tego „D" i „M" uciekały w górę.
    private func drawLetteredCell(_ ctx: GraphicsContext, box: CGRect, letter: String) {
        let color = theme.knobOuter
        ctx.stroke(Path(box), with: .color(color),
                   style: StrokeStyle(lineWidth: max(0.5, PatchLayout.bverhuePixelScale),
                                      lineJoin: .miter))

        let fontSize = box.height * 0.78
        let capHeight = NSFont.systemFont(ofSize: fontSize, weight: .medium).capHeight
        let resolved = ctx.resolve(
            Text(letter)
                .font(.system(size: fontSize, weight: .medium))
                .foregroundColor(color)
        )
        let textSize = resolved.measure(in: CGSize(width: box.width * 4, height: box.height * 4))
        let baseline = resolved.firstBaseline(in: textSize)
        ctx.draw(resolved,
                 at: CGPoint(x: box.midX, y: box.midY + capHeight / 2 - baseline),
                 anchor: .top)
    }

    /// S&H/T&H: komórka Sample/Hold za stykiem to osobna bitmapa 11×12 — ramka „M".
    private func drawSampleHoldCell(
        _ ctx: GraphicsContext,
        module: G2Module,
        ui: ModuleUIDef,
        rect: CGRect
    ) {
        guard [53, 139].contains(module.typeID),
              let bmp = ui.bitmaps.first(where: { $0.widthPx == 11 && $0.heightPx == 12 })
        else { return }
        let scale = PatchLayout.bverhuePixelScale
        // Ramka jest mniejsza niż raster (11×11 → 8,5×8,5), więc wstawiamy ją w jego
        // środek: przewody dochodzą do niej w połowie wysokości, tak jak w źródle.
        let side = Self.letteredCellSidePx * scale
        let inset = (11 * scale - side) / 2
        drawLetteredCell(ctx, box: CGRect(x: rect.minX + bmp.xPt + inset,
                                          y: rect.minY + bmp.yPt + inset,
                                          width: side, height: side),
                         letter: "M")
    }

    /// CtrlSend/PCSend/Automate: Bitmap 20×12 między napisem „Send" a gniazdem to
    /// przewód z lewej, ramka z literą „D" (dana MIDI) i przewód w prawo. Ramka stoi
    /// w rastrze na (6,2) i ma 8×9 pikseli, przewody biegną w połowie jego wysokości.
    private func drawMidiSendCell(
        _ ctx: GraphicsContext,
        module: G2Module,
        ui: ModuleUIDef,
        rect: CGRect
    ) {
        guard [57, 141, 142].contains(module.typeID),
              let bmp = ui.bitmaps.first(where: { $0.widthPx == 20 && $0.heightPx == 12 })
        else { return }

        let scale = PatchLayout.bverhuePixelScale
        let origin = CGPoint(x: rect.minX + bmp.xPt, y: rect.minY + bmp.yPt)
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: origin.x + x * scale, y: origin.y + y * scale)
        }
        // Ramka jest kwadratowa i stoi na środku swojego miejsca w rastrze (6,2)-(13,10).
        let side = Self.letteredCellSidePx * scale
        let wireY = p(0, 6.5).y
        let box = CGRect(x: p(10, 0).x - side / 2, y: wireY - side / 2,
                         width: side, height: side)

        // Lewy przewód zaczyna się tuż za napisem „Send", a nie na krawędzi rastra —
        // w źródle zostawała tam wyraźna dziura między napisem a początkiem kreski.
        let wireStart = ui.textLabels
            .first(where: { $0.text == "Send" })
            .map { rect.minX + $0.xPt + labelWidth($0.text, fontSize: $0.fontSize) + 1.5 }
            .map { min($0, origin.x) } ?? origin.x

        var wires = Path()
        wires.move(to: CGPoint(x: wireStart, y: wireY))
        wires.addLine(to: CGPoint(x: box.minX, y: wireY))
        wires.move(to: CGPoint(x: box.maxX, y: wireY))
        wires.addLine(to: CGPoint(x: p(20, 0).x, y: wireY))
        ctx.stroke(wires, with: .color(theme.knobOuter),
                   style: StrokeStyle(lineWidth: max(0.5, scale), lineCap: .butt))

        drawLetteredCell(ctx, box: box, letter: "D")
    }

    /// Wektorowy odpowiednik Bitmap ID:2 w LevAdd — koło z plusem i komplet przewodów.
    private func drawLevAddSymbol(_ ctx: GraphicsContext, module: G2Module, ui: ModuleUIDef, rect: CGRect) {
        guard module.typeID == 112,
              let input = ui.inputs.first,
              let output = ui.outputs.first
        else { return }

        let scale = PatchLayout.bverhuePixelScale
        let connectorSide = 11 * scale
        let connectorHalf = connectorSide / 2
        let centerY = rect.minY + input.yPt + connectorHalf
        let inputRight = rect.minX + input.xPt + connectorSide
        let outputLeft = rect.minX + output.xPt
        let diameter = connectorSide
        let centerX = (inputRight + outputLeft) / 2
        let circle = CGRect(x: centerX - diameter / 2, y: centerY - diameter / 2,
                            width: diameter, height: diameter)
        let thickness: CGFloat = 0.5
        let color = theme.knobOuter

        var leads = Path()
        leads.move(to: CGPoint(x: inputRight, y: centerY))
        leads.addLine(to: CGPoint(x: circle.minX, y: centerY))
        leads.move(to: CGPoint(x: circle.maxX, y: centerY))
        leads.addLine(to: CGPoint(x: outputLeft, y: centerY))
        if let topLine = ui.lines.first(where: { $0.id == 7 }) {
            leads.move(to: CGPoint(x: centerX, y: rect.minY + topLine.yPt))
            leads.addLine(to: CGPoint(x: centerX, y: circle.minY))
        }
        ctx.stroke(leads, with: .color(color),
                   style: StrokeStyle(lineWidth: thickness, lineCap: .butt, lineJoin: .miter))
        ctx.stroke(Path(ellipseIn: circle), with: .color(color), lineWidth: thickness)

        let plusHalf = diameter * 0.24
        var plus = Path()
        plus.move(to: CGPoint(x: centerX - plusHalf, y: centerY))
        plus.addLine(to: CGPoint(x: centerX + plusHalf, y: centerY))
        plus.move(to: CGPoint(x: centerX, y: centerY - plusHalf))
        plus.addLine(to: CGPoint(x: centerX, y: centerY + plusHalf))
        ctx.stroke(plus, with: .color(color),
                   style: StrokeStyle(lineWidth: thickness, lineCap: .butt))
    }

    /// Rysuje elementy <#Symbol>. Obsługiwane typy: "Trig 1" (mała czarna strzałka
    /// do góry, np. przed "Sync") i "Amplifier" (trójkąt wzmacniacza łączący linie
    /// modulacji z wyjściem, np. ModAmt). Inne typy są pomijane, tak jak wcześniej
    /// gdy Symbol nie był wcale parsowany — moduły z bitmapą PNG mają je już
    /// wypieczone w grafice (np. LevMod) i nie potrzebują rysowania wektorowego.
    func drawBVSymbols(_ ctx: GraphicsContext, module: G2Module, rect: CGRect) {
        guard let ui = ModuleUIDatabase.shared.uiDef(forID: module.typeID) else { return }

        drawSwitchRouting(ctx, module: module, ui: ui, rect: rect)
        drawSampleHoldCell(ctx, module: module, ui: ui, rect: rect)
        drawMidiSendCell(ctx, module: module, ui: ui, rect: rect)
        drawConstSwitchRouting(ctx, module: module, ui: ui, rect: rect)
        drawConstSwitchMomentaryArrows(ctx, module: module, ui: ui, rect: rect)
        drawLevAddSymbol(ctx, module: module, ui: ui, rect: rect)

        // Invert (typeID:5): trójkąt NOT — jak trójkąt "Amplifier" niżej, ale z kółkiem
        // negacji na prawym wierzchołku — wbudowany w kolejność: gniazdo Input, linia,
        // trójkąt, kółko, linia, dioda, linia, gniazdo Output. Linie łączące (Input→trójkąt
        // i dioda→Output, ta druga biegnie POD diodą) to gotowe elementy <#Line> z BVerhue
        // (rysowane w drawBVLines) — tu dorysowujemy TYLKO trójkąt+kółko, bez własnych linii,
        // inaczej dublują się z tamtymi. Moduł ma DWA niezależne inwertery — w pliku źródłowym
        // LED obu grup mają CodeRef:0 (błąd/niekonsekwencja danych BVerhue, InputCodeRef i
        // OutputCodeRef poprawnie 0/1), więc grupowanie po CodeRef zawodzi dla LED — użyte
        // zamiast tego pary kolejnych <#Line> posortowane wg X (dokładnie 2 na grupę: ta przed
        // trójkątem i ta za kółkiem). Trójkąt+kółko skalowane tak, aby dokładnie wypełnić
        // szczelinę między końcem pierwszej linii a początkiem drugiej — bez tego zostaje
        // szczelina (linia "nie dochodzi") albo zachodzi na trójkąt (linia dłuższa niż
        // szczelina), bo obie linie mają stałą długość z pliku, niezależną od pozycji diody.
        // W BVerhue trójkąt+kółko zakodowane jako <#Bitmap> (piksele), które nie dekodujemy.
        if module.typeID == 5 {
            let connHalf: CGFloat = 5.5 * (140.0 / 256.0)
            let side = connHalf * 2
            let baseTriH = side
            let baseTriW = side * CGFloat(3.0.squareRoot()) / 2.0
            let baseBubbleR = side * 0.14
            let baseWidth = baseTriW + baseBubbleR * 2
            let thickness: CGFloat = 0.5

            let horizontalLines = ui.lines.filter(\.isHorizontal).sorted { $0.xPt < $1.xPt }

            for (i, codeRef) in [0, 1].enumerated() {
                guard let input = ui.inputs.first(where: { $0.codeRef == codeRef }),
                      horizontalLines.count >= (i + 1) * 2 else { continue }
                let leftLine = horizontalLines[i * 2]
                let rightLine = horizontalLines[i * 2 + 1]
                let leftX = rect.minX + leftLine.xPt + leftLine.lengthPt
                let rightX = rect.minX + rightLine.xPt
                let availableWidth = rightX - leftX
                guard availableWidth > 0 else { continue }

                let fitScale = availableWidth / baseWidth
                let triW = baseTriW * fitScale
                let triH = baseTriH * fitScale
                let bubbleR = baseBubbleR * fitScale

                let centerY = rect.minY + input.yPt + connHalf
                let topY = centerY - triH / 2

                var tri = Path()
                tri.move(to: CGPoint(x: leftX, y: topY))
                tri.addLine(to: CGPoint(x: leftX, y: topY + triH))
                tri.addLine(to: CGPoint(x: leftX + triW, y: centerY))
                tri.closeSubpath()
                ctx.stroke(tri, with: .color(theme.knobOuter),
                           style: StrokeStyle(lineWidth: thickness, lineJoin: .miter))

                let bubbleCenterX = leftX + triW + bubbleR
                let bubble = CGRect(x: bubbleCenterX - bubbleR, y: centerY - bubbleR,
                                    width: bubbleR * 2, height: bubbleR * 2)
                ctx.stroke(Path(ellipseIn: bubble), with: .color(theme.knobOuter),
                           style: StrokeStyle(lineWidth: thickness))
            }
        }

        drawFadeRouting(ctx, module: module, ui: ui, rect: rect)

        // Rodzina obwiedni z gniazdem "Env"/lejkiem sygnału (LevScaler 115, EnvMulti
        // 52, EnvADSR 20, ModADSR 23, EnvH 41, EnvAHD 46, EnvD 55, EnvADR 84,
        // EnvADDSR 119, ModAHD 169): odcinek → RÓWNOBOCZNY trójkąt (STAŁY rozmiar,
        // side = pełna średnica gniazda, ten sam we WSZYSTKICH tych modułach —
        // zunifikowane, wcześniej EnvADSR/ModADSR/EnvAHD/ModAHD miały większy
        // trójkąt niż reszta, co dawało niespójny wygląd) → odcinek. W BVerhue
        // zakodowany jako <#Bitmap> (piksele, nie dekodujemy) — kształt
        // potwierdzony ręcznym zdekodowaniem pikseli (audyt: "pominięte elementy
        // Bitmap"). Cztery moduły (20/23/46/169) mają dodatkowo osobną parę linii
        // BVerhue prowadzących do trójkąta (`envJackTriangleLineIDs`, wykluczone z
        // generycznego rysowania linii w drawBVLines) — reszta korzysta wprost z
        // pozycji gniazd Audio In/Out.
        if let (horizontal, axisStart, axisEnd, centerAxis, thickness) = envJackFunnelGeometry(
            module: module, ui: ui, rect: rect
        ) {
            drawEnvJackFunnel(ctx, horizontal: horizontal, axisStart: axisStart,
                              axisEnd: axisEnd, centerAxis: centerAxis, thickness: thickness)
        }

        let parkArrow = parkArrowLayout(module: module, ui: ui)
        for sym in ui.symbols {
            let x: CGFloat
            if let park = parkArrow, sym.id == park.symbolID {
                x = rect.minX + park.symbolX
            } else if module.typeID == 84, sym.type == "Trig 1",
                      let end = ui.textLabels.first(where: { $0.text == "End" }),
                      let endOutput = ui.outputs.first(where: { $0.codeRef == 2 })
            {
                // EnvADR: grot ma dzielić wolne miejsce między „End” a gniazdem.
                // Zostawiamy etykietę i gniazdo na ich pozycjach źródłowych.
                let endRight = end.xPt + labelWidth(end.text, fontSize: end.fontSize)
                x = rect.minX + (endRight + endOutput.xPt - sym.widthPt) / 2
            } else {
                x = rect.minX + sym.xPt
            }
            let y = rect.minY + sym.yPt
            let w = sym.widthPt
            let h = sym.heightPt
            switch sym.type {
            case "Trig 1":
                ctx.fill(trigArrowPath(x: x, y: y, w: w, h: h), with: .color(theme.triggerArrow))
            case "Trig 2":
                // Dokładnie ta sama strzałka co "Trig 1" plus prosta pozioma kreska
                // (bez zaokrągleń) tuż nad jej czubkiem. Występuje w 13 modułach
                // BVerhue (ClkDiv, SeqNote, SeqA, SeqLev, SeqVal, SeqEvent, RndClkA/B,
                // RndTrig, RndChaos, RndPattern, NoteSend, ClkDivFix). BVerhue deklaruje
                // Trig1/Trig2 z lekko różnym Width (np. ClkDiv: Trig1=3, Trig2=4 Gen1px)
                // — przy tak małych rozmiarach (rzędu 1-2pt) ta niewielka różnica
                // widocznie zniekształcała proporcje strzałki. Żeby zagwarantować
                // identyczny kształt (nie tylko "ten sam wzór z innym w"), pożycz
                // rozmiar z sąsiedniego "Trig 1" w tym samym module, jeśli istnieje.
                let arrowSize = ui.symbols.first(where: { $0.type == "Trig 1" })
                    .map { (w: $0.widthPt, h: $0.heightPt) } ?? (w: w, h: h)
                let lineH = max(0.6, arrowSize.h * 0.12)
                let lineRect = CGRect(x: x, y: y - lineH, width: arrowSize.w, height: lineH)
                ctx.fill(Path(lineRect), with: .color(theme.triggerArrow))
                ctx.fill(trigArrowPath(x: x, y: y, w: arrowSize.w, h: arrowSize.h), with: .color(theme.triggerArrow))
            case "Amplifier":
                // Trójkąt wzmacniacza: tylko obrys, równoboczny (wszystkie boki =
                // średnica gniazda), wyśrodkowany W SZCZELINIE między prawą krawędzią
                // bliższego (okrągłego) gniazda Input a lewą krawędzią gniazda Output
                // — nie na środku bounding-boxu Symbol z BVerhue (inny margines).
                let connHalf: CGFloat = 5.5 * (140.0 / 256.0)
                let side = connHalf * 2
                let triH = side
                let triW = side * CGFloat(3.0.squareRoot()) / 2.0 // równoboczny: wszystkie boki = side

                /// Wspólne dla obu modułów: trójkąt wyśrodkowany w szczelinie
                /// connNear↔Output, środek pionowego łącznika dokładnie na środku
                /// GÓRNEJ SKOŚNEJ krawędzi (góra-lewo → wierzchołek) — linia pionowa
                /// naturalnie ją przecina, więc nie zlewa się z nią tak jak by się
                /// zlała z płaską, wertykalną lewą krawędzią.
                func triangleGeometry(connNear: BVConnector, outputConn: BVConnector) -> (
                    thickness: CGFloat, centerY: CGFloat, connNearRight: CGFloat,
                    outputLeft: CGFloat, leftX: CGFloat, topY: CGFloat, midX: CGFloat, midY: CGFloat
                ) {
                    let centerY = rect.minY + connNear.yPt + connHalf
                    let connNearRight = rect.minX + connNear.xPt + side
                    let outputLeft = rect.minX + outputConn.xPt
                    let gap = outputLeft - connNearRight
                    let leftX = connNearRight + (gap - triW) / 2
                    let topY = centerY - triH / 2
                    return (0.5, centerY, connNearRight, outputLeft, leftX, topY,
                            leftX + triW / 2, topY + triH / 4)
                }

                func drawTriangleAndOutput(g: (thickness: CGFloat, centerY: CGFloat, connNearRight: CGFloat,
                                               outputLeft: CGFloat, leftX: CGFloat, topY: CGFloat,
                                               midX: CGFloat, midY: CGFloat))
                {
                    var tri = Path()
                    tri.move(to: CGPoint(x: g.leftX, y: g.topY))
                    tri.addLine(to: CGPoint(x: g.leftX, y: g.topY + triH))
                    tri.addLine(to: CGPoint(x: g.leftX + triW, y: g.topY + triH / 2))
                    tri.closeSubpath()
                    ctx.stroke(tri, with: .color(theme.knobOuter),
                               style: StrokeStyle(lineWidth: g.thickness, lineJoin: .miter))

                    var outLine = Path()
                    outLine.move(to: CGPoint(x: g.leftX + triW, y: g.centerY))
                    outLine.addLine(to: CGPoint(x: g.outputLeft, y: g.centerY))
                    ctx.stroke(outLine, with: .color(theme.knobOuter),
                               style: StrokeStyle(lineWidth: g.thickness, lineCap: .butt))
                }

                if module.typeID == 195,
                   let connNear = ui.inputs.max(by: { $0.xPt < $1.xPt }),
                   let connFar = ui.inputs.min(by: { $0.xPt < $1.xPt }),
                   let outputConn = ui.outputs.first,
                   let routingLine = ui.lines.first(where: { $0.id == 9 })
                {
                    let g = triangleGeometry(connNear: connNear, outputConn: outputConn)
                    let thickness: CGFloat = routingLine.isThick ? 1.0 : 0.5
                    let riserX = rect.minX + connFar.xPt + connHalf
                    let topLineY = rect.minY + routingLine.yPt

                    var routing = Path()
                    routing.move(to: CGPoint(x: riserX, y: g.centerY))
                    routing.addLine(to: CGPoint(x: riserX, y: topLineY))
                    routing.addLine(to: CGPoint(x: g.midX, y: topLineY))
                    routing.addLine(to: CGPoint(x: g.midX, y: g.midY))
                    ctx.stroke(routing, with: .color(theme.knobOuter),
                               style: StrokeStyle(lineWidth: thickness, lineCap: .butt, lineJoin: .miter))

                    var directLine = Path()
                    directLine.move(to: CGPoint(x: g.connNearRight, y: g.centerY))
                    directLine.addLine(to: CGPoint(x: g.leftX, y: g.centerY))
                    ctx.stroke(directLine, with: .color(theme.knobOuter),
                               style: StrokeStyle(lineWidth: thickness, lineCap: .butt))

                    drawTriangleAndOutput(g: (thickness, g.centerY, g.connNearRight, g.outputLeft,
                                              g.leftX, g.topY, g.midX, g.midY))
                } else if module.typeID == 117,
                          let connNear = ui.inputs.first(where: { $0.codeRef == 0 }),
                          let modIn = ui.inputs.first(where: { $0.codeRef == 1 }),
                          let outputConn = ui.outputs.first
                {
                    // LevMod: dodatkowo mała prostokątna ikona (BVerhue <#Bitmap>,
                    // pomijana jak inline-bitmapy tła — tu jest jednak małym
                    // elementem trasy sygnału, nie tłem) między gniazdem "Mod"
                    // a "schodkiem" schodzącym do trójkąta.
                    let g = triangleGeometry(connNear: connNear, outputConn: outputConn)
                    let modCenterY = rect.minY + modIn.yPt + connHalf
                    let modRight = rect.minX + modIn.xPt + side

                    // Mniejszy prostokąt niż poprzednio — szerszy wystawał poza
                    // wierzchołek trójkąta, więc pionowy odcinek schodka lądował
                    // na wysokości gniazda Output, nie na skośnej krawędzi trójkąta.
                    let rectGap: CGFloat = side * 0.3
                    let rectW: CGFloat = side * 0.8
                    let rectH: CGFloat = side * 0.55
                    let rectX = modRight + rectGap
                    let rectY = modCenterY - rectH / 2

                    var toRect = Path()
                    toRect.move(to: CGPoint(x: modRight, y: modCenterY))
                    toRect.addLine(to: CGPoint(x: rectX, y: modCenterY))
                    ctx.stroke(toRect, with: .color(theme.knobOuter),
                               style: StrokeStyle(lineWidth: g.thickness, lineCap: .butt))

                    ctx.stroke(Path(CGRect(x: rectX, y: rectY, width: rectW, height: rectH)),
                               with: .color(theme.knobOuter), style: StrokeStyle(lineWidth: g.thickness))

                    // Zygzak: z prawego boku prostokąta najpierw kawałek W PRAWO
                    // (na zewnątrz), potem W DÓŁ, potem W LEWO do X punktu na
                    // skośnej krawędzi, potem znowu W DÓŁ do tego punktu.
                    let outX = rectX + rectW + side * 0.3
                    let midDropY = (modCenterY + g.midY) / 2
                    var routing = Path()
                    routing.move(to: CGPoint(x: rectX + rectW, y: modCenterY))
                    routing.addLine(to: CGPoint(x: outX, y: modCenterY))
                    routing.addLine(to: CGPoint(x: outX, y: midDropY))
                    routing.addLine(to: CGPoint(x: g.midX, y: midDropY))
                    routing.addLine(to: CGPoint(x: g.midX, y: g.midY))
                    ctx.stroke(routing, with: .color(theme.knobOuter),
                               style: StrokeStyle(lineWidth: g.thickness, lineCap: .butt, lineJoin: .miter))

                    var directLine = Path()
                    directLine.move(to: CGPoint(x: g.connNearRight, y: g.centerY))
                    directLine.addLine(to: CGPoint(x: g.leftX, y: g.centerY))
                    ctx.stroke(directLine, with: .color(theme.knobOuter),
                               style: StrokeStyle(lineWidth: g.thickness, lineCap: .butt))

                    drawTriangleAndOutput(g: g)
                } else if [44, 81].contains(module.typeID),
                          let connNear = ui.inputs.first(where: { $0.codeRef == 0 }),
                          let outputConn = ui.outputs.first,
                          let topLine = ui.lines.first(where: { $0.isHorizontal })
                {
                    // LevAmp i LevMult: trójkąt leży dokładnie na osi gniazd,
                    // a pionowy łącznik trafia w środek jego górnej skosnej
                    // krawędzi i dochodzi do poziomej magistrali nad nim.
                    let g = triangleGeometry(connNear: connNear, outputConn: outputConn)
                    let topLineY = rect.minY + topLine.yPt

                    var routing = Path()
                    if module.typeID == 81 {
                        routing.move(to: CGPoint(x: rect.minX + topLine.xPt, y: topLineY))
                        routing.addLine(to: CGPoint(x: g.midX, y: topLineY))
                    }
                    routing.move(to: CGPoint(x: g.connNearRight, y: g.centerY))
                    routing.addLine(to: CGPoint(x: g.leftX, y: g.centerY))
                    routing.move(to: CGPoint(x: g.midX, y: topLineY))
                    routing.addLine(to: CGPoint(x: g.midX, y: g.midY))
                    ctx.stroke(routing, with: .color(theme.knobOuter),
                               style: StrokeStyle(lineWidth: g.thickness, lineCap: .butt,
                                                  lineJoin: .miter))
                    drawTriangleAndOutput(g: g)
                } else {
                    // Pozostałe moduły z symbolem "Amplifier" — prosty równoboczny
                    // trójkąt wyśrodkowany w boksie Symbol.
                    let triHFallback = min(h, side)
                    let triWFallback = triHFallback * CGFloat(3.0.squareRoot()) / 2.0
                    let leftXFallback = x + (w - triWFallback) / 2
                    let topYFallback = y + (h - triHFallback) / 2
                    var triFallback = Path()
                    triFallback.move(to: CGPoint(x: leftXFallback, y: topYFallback))
                    triFallback.addLine(to: CGPoint(x: leftXFallback, y: topYFallback + triHFallback))
                    triFallback.addLine(to: CGPoint(x: leftXFallback + triWFallback, y: topYFallback + triHFallback / 2))
                    triFallback.closeSubpath()
                    ctx.stroke(triFallback, with: .color(theme.knobOuter),
                               style: StrokeStyle(lineWidth: 0.5, lineJoin: .miter))
                }
            case "Box":
                // "Czarna skrzynka" łącząca gniazdo In z Out (np. NoteQuant, KeyQuant,
                // Glide, PartQuant, ZeroCnt) — KWADRAT pośrodku, trochę mniejszy niż
                // gniazdo (0.8×side), krótkie odcinki ("leady") do gniazd po obu
                // stronach. Wyśrodkowane między RZECZYWISTYMI gniazdami In/Out
                // (najbliższe symbolowi po Y — niektóre moduły mają dodatkowe gniazda
                // gdzie indziej, np. Vocoder/DlySingleB), a NIE proporcją z
                // bounding-boxu Symbol z .txt — ten bywał przesunięty względem
                // faktycznych gniazd, przez co "leady" wychodziły nierówne.
                let connHalf: CGFloat = 5.5 * (140.0 / 256.0)
                let side = connHalf * 2
                let squareSide = side * 0.8

                if let input = ui.inputs.min(by: { abs($0.yPt - sym.yPt) < abs($1.yPt - sym.yPt) }),
                   let output = ui.outputs.min(by: { abs($0.yPt - sym.yPt) < abs($1.yPt - sym.yPt) })
                {
                    let leftEdge = rect.minX + input.xPt + side
                    let rightEdge = rect.minX + output.xPt
                    let centerX = (leftEdge + rightEdge) / 2
                    let centerY = rect.minY + input.yPt + connHalf
                    let boxLeft = centerX - squareSide / 2
                    let boxRight = centerX + squareSide / 2

                    var leads = Path()
                    leads.move(to: CGPoint(x: leftEdge, y: centerY))
                    leads.addLine(to: CGPoint(x: boxLeft, y: centerY))
                    leads.move(to: CGPoint(x: boxRight, y: centerY))
                    leads.addLine(to: CGPoint(x: rightEdge, y: centerY))
                    ctx.stroke(leads, with: .color(theme.knobOuter),
                               style: StrokeStyle(lineWidth: 0.5, lineCap: .butt))
                    ctx.stroke(Path(CGRect(x: boxLeft, y: centerY - squareSide / 2,
                                           width: squareSide, height: squareSide)),
                               with: .color(theme.knobOuter), style: StrokeStyle(lineWidth: 0.5))
                }
            default:
                continue
            }
        }
    }

    // MARK: - Color helpers

    // Kolory stron z BVE.NMG2Types.pas — ModulePageColors[0..15]
    // Źródło: MODULECATEGORIES array, format Delphi $00BBGGRR → R=low byte, G=mid, B=high
    func pageColor(_ page: String) -> Color {
        theme.pageIcon(claviaPageColor(page))
    }

    private func claviaPageColor(_ page: String) -> Color {
        switch page {
        case "In/Out": Color(red: 0.392, green: 0.392, blue: 0.392) // idx 0 — $646464
        case "Note": Color(red: 0.549, green: 0.008, blue: 0.992) // idx 1 — $FD028C
        case "Osc": Color(red: 0.792, green: 0.000, blue: 0.000) // idx 2 — $0000CA
        case "LFO": Color(red: 0.000, green: 0.000, blue: 0.792) // idx 3 — $CA0000
        case "Rnd": Color(red: 0.000, green: 0.588, blue: 0.902) // idx 4 — $E69600
        case "Env": Color(red: 0.000, green: 0.733, blue: 0.733) // idx 5 — $BBBB00
        case "Filter": Color(red: 0.000, green: 0.510, blue: 0.518) // idx 6 — $848200
        case "FX": Color(red: 0.918, green: 0.392, blue: 0.690) // idx 7 — $B064EA
        case "Delay": Color(red: 0.514, green: 0.349, blue: 1.000) // idx 8 — $FF5983
        case "Shaper": Color(red: 0.808, green: 0.443, blue: 0.451) // idx 9 — $7371CE
        case "Level": Color(red: 0.251, green: 0.627, blue: 0.000) // idx 10 — $00A040
        case "Mixer": Color(red: 1.000, green: 0.502, blue: 0.251) // idx 11 — $4080FF
        case "Switch": Color(red: 0.400, green: 0.851, blue: 1.000) // idx 12 — $FFD966
        case "Logic": Color(red: 0.961, green: 0.918, blue: 0.004) // idx 13 — $01EAF5
        case "Seq": Color(red: 0.996, green: 0.812, blue: 0.255) // idx 14 — $41CFFE
        case "MIDI": Color(red: 0.753, green: 0.502, blue: 0.000) // idx 15 — $0080C0
        case "PM": Color(red: 0.200, green: 0.600, blue: 0.400) // Physical Modelling
        default: Color(red: 0.39, green: 0.39, blue: 0.39)
        }
    }

    private func connectorColor(_ color: ConnectorColor) -> Color {
        switch color {
        case .audio: Color(red: 0.88, green: 0.18, blue: 0.18)
        case .control: Color(red: 0.20, green: 0.48, blue: 0.95)
        case .logic: Color(red: 0.95, green: 0.88, blue: 0.10)
        case .pitchOrControl: Color(red: 0.58, green: 0.35, blue: 0.95)
        case .logicOrControl: Color(red: 0.98, green: 0.65, blue: 0.08)
        }
    }

    func cableColor(_ color: CableColor) -> Color {
        switch color {
        case .red: Color(red: 0.92, green: 0.18, blue: 0.18)
        case .blue: Color(red: 0.20, green: 0.50, blue: 1.00)
        case .yellow: Color(red: 0.95, green: 0.88, blue: 0.10)
        case .orange: Color(red: 0.98, green: 0.55, blue: 0.08)
        case .green: Color(red: 0.18, green: 0.78, blue: 0.28)
        case .purple: Color(red: 0.62, green: 0.22, blue: 0.88)
        case .white: Color(red: 0.92, green: 0.92, blue: 0.92)
        }
    }
}

extension Color {
    /// 1 = bez zmian, 0 = szarość o tej samej jasności, żeby kable i gniazda nadal dało się odróżnić.
    func saturated(_ amount: Double) -> Color {
        guard amount < 1, let rgb = NSColor(self).usingColorSpace(.sRGB) else { return self }
        let gray = 0.30 * rgb.redComponent + 0.59 * rgb.greenComponent + 0.11 * rgb.blueComponent
        func pull(_ component: CGFloat) -> Double {
            Double(gray + (component - gray) * amount)
        }
        return Color(red: pull(rgb.redComponent), green: pull(rgb.greenComponent), blue: pull(rgb.blueComponent))
    }
}
