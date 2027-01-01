// PatchCanvasView+TextLabels.swift
// Napisy na panelach modułów: gdzie stanąć, żeby podpis czytał się jako opis swojej kontrolki
// i na nią nie nachodził. Wejście: `drawBVTextLabels`.

import AppKit
import G2Core
import G2EditorCore
import SwiftUI

extension PatchCanvasView {
    // MARK: - Miejsce dla napisu

    // Rysuje statyczne etykiety z plików .txt wyłącznie gdy brak PNG —
    // w modułach z PNG napisy są już wypieczone w bitmapie CBMP.

    /// Najbliższa "kontrolka wiersza" (TextField/ButtonFlat/ButtonText/ButtonRadio/
    /// PartSelector/Graph/Knob) leżąca POD etykietą i zachodząca z nią w poziomie —
    /// używana do dociśnięcia etykiety w górę, gdy standardowa korekta Y (chroniąca
    /// tylko przed nagłówkiem, patrz gałąź `!isBeside, yPt < headerH`) zostawia
    /// za mało miejsca. Gałki uwzględniamy od 2026-08-11: BVerhue czasem zostawia
    /// dokładnie 0pt odstępu (np. OscDual „PW"/„Lvl"/„Sub" — dolna krawędź napisu
    /// i górna krawędź gałki wypadały piksel w piksel). Funkcja tylko PODNOSI
    /// etykietę przy realnej kolizji, nigdy nie obniża — dopisanie gałek nie może
    /// więc zepsuć układów, które już miały wystarczający odstęp.
    /// Górna krawędź trójkąta resetu gałki stojącej pod etykietą (i pokrywającej się
    /// z nią poziomo). Trójkąt siedzi tuż nad tarczą, więc w ciasnych modułach
    /// (OscA/OscPerc/OscString „Cent") opis musi mu ustąpić — inaczej grot dotyka
    /// zejść liter. Szerokość odniesienia = szerokość widżetu gałki (22 Gen1px).
    private func resetTriangleTopBelow(ui: ModuleUIDef, label lbl: BVTextLabel) -> CGFloat? {
        let estWidth = 0.52 * lbl.fontSize * CGFloat(lbl.text.count)
        return ui.knobs
            .filter(\.type.hasResetButton)
            .filter { knob in
                let top = knobResetTriangleTopY(knobTopY: knob.yPt)
                let w = knob.type.btnsSizePt.width
                return top > lbl.yPt + 0.5
                    && max(lbl.xPt, knob.xPt) < min(lbl.xPt + estWidth, knob.xPt + w)
            }
            .map { knobResetTriangleTopY(knobTopY: $0.yPt) }
            .min()
    }

    /// Odległość od GÓRNEJ krawędzi pudełka wiersza (`anchor: .top`) do WIDOCZNEGO
    /// dołu liter — czyli do podstawy liter, a dla napisów z ogonkiem („g/j/p/q/y")
    /// do końca ogonka.
    ///
    /// SwiftUI kotwiczy `Text` po pudełku wiersza (line box), nie po samych literach.
    /// Zmierzone na headless renderze (condensed SF): pudełko ma ≈1.42×fontSize, a
    /// podstawa liter leży ≈0.36×fontSize NAD jego dolną krawędzią (zapas na ogonki
    /// + leading). Napis BEZ ogonka kończy się więc wizualnie sporo nad krawędzią
    /// pudełka i wygląda na odsunięty od elementu pod nim, mimo że liczbowo margines
    /// się zgadza — dokładnie ten efekt sprawiał, że kolejne zmniejszanie marginesu
    /// w Operatorze nie dawało rezultatu. Licząc od WIDOCZNEGO dołu, napisy bez
    /// ogonków siadają bliżej gniazd/kontrolek, a te z ogonkami przestają ich dotykać.
    private func visibleTextBottomOffset(_ text: String, fontSize: CGFloat) -> CGFloat {
        let hasDescender = text.contains { "gjpqy".contains($0) }
        return hasDescender
            ? labelBaselineOffset(fontSize: fontSize) + 0.211 * fontSize
            : labelBaselineOffset(fontSize: fontSize)
    }

    /// Odległość od GÓRNEJ krawędzi pudełka wiersza do PODSTAWY liter (bez ogonków).
    private func labelBaselineOffset(fontSize: CGFloat) -> CGFloat {
        1.059 * fontSize
    }

    /// Odległość od GÓRNEJ krawędzi pudełka wiersza do GÓRY wielkich liter — o tyle
    /// wyżej niż widoczny napis leży jego line-box SwiftUI.
    private func labelCapTopOffset(fontSize: CGFloat) -> CGFloat {
        labelBaselineOffset(fontSize: fontSize) - NSFont.systemFont(ofSize: fontSize).capHeight
    }

    /// Y dla anchora `.top` tak, żeby WIDOCZNE litery stanęły dokładnie pośrodku
    /// wolnej przestrzeni `top ... bottom` — po tyle samo światła nad i pod napisem.
    /// Liczone od góry wielkich liter do podstawy (albo do końca ogonków), nie od
    /// pudełka wiersza, które ma zapas z obu stron.
    private func labelTopCenteredInGap(
        top: CGFloat, bottom: CGFloat, label lbl: BVTextLabel
    ) -> CGFloat {
        let capTop = labelCapTopOffset(fontSize: lbl.fontSize)
        let inkHeight = visibleTextBottomOffset(lbl.text, fontSize: lbl.fontSize) - capTop
        return (top + bottom) / 2 - inkHeight / 2 - capTop
    }

    /// Y dla anchora `.top` tak, żeby WIDOCZNE litery napisu wypadły środkiem
    /// dokładnie na wskazanej osi (np. na środku gniazda obok).
    private func labelTopCenteredOn(_ centerY: CGFloat, label lbl: BVTextLabel) -> CGFloat {
        labelTopCenteredInGap(top: centerY, bottom: centerY, label: lbl)
    }

    /// Realna szerokość napisu w kroju, którym rysujemy etykiety (system condensed).
    /// `GraphicsContext.resolve(…).measure(…)` zaokrągla wynik W GÓRĘ do pełnych punktów
    /// („Rate" 9.28 → 10.0), a przy czcionce ~5pt to za gruby błąd, żeby na nim opierać
    /// decyzję „czy napis się jeszcze mieści".
    func labelWidth(_ text: String, fontSize: CGFloat) -> CGFloat {
        let font = NSFont.systemFont(ofSize: fontSize, weight: .regular, width: .condensed)
        return (text as NSString).size(withAttributes: [.font: font]).width
    }

    /// Sufit pozycji Y etykiety (anchor `.top`) tak, by WIDOCZNY dół jej liter
    /// zostawił jednakowy odstęp nad elementem zaczynającym się na `elementTop`.
    private func labelTopClearing(above elementTop: CGFloat, label lbl: BVTextLabel,
                                  reserveDescender: Bool = false) -> CGFloat
    {
        // ≈0.7pt przy typowym foncie etykiet 4.92pt — ten sam realny odstęp,
        // niezależnie od tego, czy napis ma ogonek.
        let gap = 0.145 * lbl.fontSize
        // Nad PRZYCISKIEM rezerwujemy ogonek nawet napisom, które go nie mają.
        // Ramka z zaokrąglonym narożnikiem ciśnie tekst bardziej niż gniazdo, a bez
        // tego napisy w jednym rzędzie rozjeżdżały się o ~1 pt: „Shape" (z ogonkiem)
        // szło w górę, „Glide" i „Echo" zostawały na ramce swojego Off/On.
        let bottom = reserveDescender
            ? labelBaselineOffset(fontSize: lbl.fontSize) + 0.211 * lbl.fontSize
            : visibleTextBottomOffset(lbl.text, fontSize: lbl.fontSize)
        return elementTop - gap - bottom
    }

    /// Sufit pozycji Y etykiety (anchor `.top`) tak, by jej widoczny dół zostawił
    /// odstęp nad trójkątem resetu. Bez trójkąta pod spodem zwraca `y` bez zmian.
    private func labelTopClearingResetTriangle(
        _ y: CGFloat, ui: ModuleUIDef, label lbl: BVTextLabel
    ) -> CGFloat {
        guard let top = resetTriangleTopBelow(ui: ui, label: lbl) else { return y }
        return min(y, labelTopClearing(above: top, label: lbl))
    }

    /// Górna krawędź kontrolki stojącej bezpośrednio pod etykietą oraz informacja,
    /// czy jest nią PRZYCISK — ten potrzebuje większego zapasu (patrz `labelTopClearing`).
    private func nearestControlBelow(ui: ModuleUIDef,
                                     label lbl: BVTextLabel) -> (y: CGFloat, isButton: Bool)?
    {
        let estWidth = 0.52 * lbl.fontSize * CGFloat(lbl.text.count)
        func overlaps(_ x: CGFloat, _ w: CGFloat) -> Bool {
            max(lbl.xPt, x) < min(lbl.xPt + estWidth, x + w)
        }
        var best: (y: CGFloat, isButton: Bool)?
        func consider(_ y: CGFloat, _ x: CGFloat, _ w: CGFloat, isButton: Bool = false) {
            guard y > lbl.yPt + 0.5, overlaps(x, w) else { return }
            if best == nil || y < best!.y { best = (y, isButton) }
        }
        for tf in ui.textFields {
            consider(tf.yPt, tf.xPt, tf.widthPt)
        }
        for b in ui.buttonsFlat {
            consider(b.yPt, b.xPt, b.widthPt, isButton: true)
        }
        for b in ui.buttonsText {
            consider(b.yPt, b.xPt, b.widthPt, isButton: true)
        }
        for b in ui.buttonsRadio {
            consider(b.yPt, b.xPt, CGFloat(b.buttonCount) * b.buttonWidthPt)
        }
        for g in ui.graphs {
            consider(g.yPt, g.xPt, g.widthPt)
        }
        for p in ui.partSelectors {
            consider(p.yPt, p.xPt, p.widthPt)
        }
        for k in ui.knobs where k.type.isRotary {
            consider(k.yPt, k.xPt, k.type.centerOffsetPt.x * 2)
        }
        return best
    }

    /// Gałka bezpośrednio pod etykietą, gdy surowy XPos etykiety faktycznie leży
    /// nad jej szerokością (nie tylko "gdzieś blisko" — próg 2pt, znacznie ściślejszy
    /// niż `aboveConnMatch`, żeby nie łapać napisów opisujących coś innego obok).
    /// Fallback dla modułów bez dedykowanej obsługi centrowania (np. OscPM „Cent").
    private func aboveKnobMatch(_ l: BVTextLabel, ui: ModuleUIDef) -> BVKnob? {
        ui.knobs.first { k in
            // Próg 2 pt (nie 0.5) odróżnia napis STOJĄCY NAD gałką (wyraźna przerwa
            // pionowa, np. OscA/OscPM "Cent": 4.4 pt) od napisu OBOK niej w tym samym
            // wierszu (np. MetNoise "Freq"/"Color": 0.5 pt, XPos zaczyna się dokładnie
            // na prawej krawędzi gałki — to poprawna pozycja z BVerhue, nie błąd do
            // centrowania). Zbyt mały próg centrował "Freq"/"Color" na gałce i wciągał
            // tekst w jej obrys, mimo że surowy XPos już był poprawny.
            guard k.type.isRotary, k.yPt > l.yPt + 2.0 else { return false }
            let w = k.type.centerOffsetPt.x * 2
            if l.xPt >= k.xPt - 2.0, l.xPt <= k.xPt + w + 2.0 { return true }
            // Napis szerszy od gałki bywa zapisany z XPos na lewo od jej obrysu
            // (Mux8-1X „X-Fade": 183 wobec gałki na 190) — o przynależności decyduje
            // wtedy jego ŚRODEK, a nie początek.
            let centerX = l.xPt + 0.52 * l.fontSize * CGFloat(l.text.count) / 2
            return centerX >= k.xPt && centerX <= k.xPt + w
        }
    }

    /// Po której stronie własnego przycisku Off/On stoi etykieta „KBT".
    enum KBTPlacement {
        /// Wyśrodkowana NAD przyciskiem (tak zapisuje ją BVerhue w filtrach i LFO).
        /// `topY` to gotowa pozycja Y dla anchora `.top` — liczona razem z decyzją,
        /// bo od niej zależy, czy napis w ogóle mieści się nad przyciskiem.
        case above(topY: CGFloat)
        /// Dosunięta do LEWEJ krawędzi przycisku, w jego wierszu (oscylatory) —
        /// tam nad przyciskiem stoi ekran LCD.
        case leftOf
    }

    /// Przycisk keyboard-trackingu (Off/On albo Off/25%…/100%), przy którym ma stać
    /// etykieta „KBT". CodeRef bywa różny w każdym module (LfoA/LfoShpA: 2, LfoB: 3,
    /// Operator: 0), więc szukamy geometrycznie: przycisk leżący PONIŻEJ etykiety
    /// i najbliższy jej w poziomie.
    ///
    /// `placement` mówi, po której stronie przycisku napis ma stanąć — patrz
    /// `KBTPlacement`. `nil` = w module nie ma na niego miejsca nad przyciskiem,
    /// więc zostaje na surowej pozycji z BVerhue.
    private func kbtOwnButton(ui: ModuleUIDef,
                              label lbl: BVTextLabel) -> (button: BVButtonFlat, placement: KBTPlacement)?
    {
        // Przycisk keyboard-trackingu poznajemy po opcjach: pierwsza to zawsze „Off"
        // („Off,On" w oscylatorach, „Off,25%,50%,75%,100%" w LFO i filtrach). CodeRef
        // jest w każdym module inny (LfoA/LfoShpA: 2, LfoB: 3, Operator: 0), a szukanie
        // „najbliższego przycisku poniżej" myliło się tam, gdzie przycisk KBT stoi w tym
        // samym wierszu co etykieta (OscShpA/OscB) — wybierało wtedy przycisk FM Lin.
        let labelCenterX = lbl.xPt + 0.52 * lbl.fontSize * CGFloat(lbl.text.count) / 2
        func score(_ b: BVButtonFlat) -> CGFloat {
            abs(b.xPt + b.widthPt / 2 - labelCenterX) + abs(b.yPt - lbl.yPt)
        }
        guard let button = ui.buttonsFlat
            .filter({ $0.options.first == "Off" })
            .min(by: { score($0) < score($1) })
        else { return nil }

        // BVerhue stawia „KBT" na dwa sposoby i oba trzeba uszanować: NAD przyciskiem
        // (YPos etykiety ~5pt wyżej — filtry, LfoB/LfoShpA, OscDual, LevScaler) albo
        // w JEGO WIERSZU po lewej stronie (YPos równy lub niższy — oscylatory, LfoA,
        // FltHP/FltLP, Resonator). W tej drugiej grupie nad przyciskiem stoi ekran LCD
        // i wypychanie napisu w górę chowało go pod ekranem (OscA/OscC/OscMaster…).
        guard button.yPt > lbl.yPt + 1.0 else { return (button, .leftOf) }

        // Wariant „nad": napis musi się zmieścić w module i nie wejść pod pasek
        // z nazwą modułu. Gdy pełny prześwit nad przyciskiem wypycha litery w pasek
        // (LfoShpA, FltPhase, Operator — przycisk stoi wysoko), napis siada tuż POD
        // paskiem zamiast wracać na surową pozycję BVerhue, gdzie stał w lewo od
        // własnego przycisku. Dociskamy tylko wtedy, gdy nadal mieści się nad
        // przyciskiem — inaczej zostaje pełny prześwit (RandomB).
        let clearance = labelTopClearing(above: button.yPt, label: lbl)
        let underHeader = PatchLayout.headerH - labelCapTopOffset(fontSize: lbl.fontSize)
        let fitsUnderHeader = underHeader + labelBaselineOffset(fontSize: lbl.fontSize) <= button.yPt
        let top = fitsUnderHeader ? max(clearance, underHeader) : clearance
        guard top >= 1.5 else { return nil }
        return (button, .above(topY: top))
    }

    /// Ekran (TextField) leżący BEZPOŚREDNIO POD etykietą, którą opisuje
    /// (OscShpA/OscB „Shape", Compressor, Glide „Time"…). Warunki są ciasne, żeby nie
    /// łapać nagłówków grup ani napisów opisujących coś innego obok:
    /// – ekran musi być w NASTĘPNYM wierszu (4…8 pt niżej), nie w tym samym,
    /// – napis w czcionce ORYGINAŁU musi się w całości MIEŚCIĆ w szerokości ekranu
    ///   (samo „zachodzenie" łapało np. Eq3band „Mid" czy Glide „Glide" — nagłówki
    ///   grup stojące nad kilkoma ekranami naraz).
    private func fieldBelowLabel(ui: ModuleUIDef, label lbl: BVTextLabel) -> BVTextField? {
        // Szerokosc mierzona NASZA czcionka (do 2026-08-20: szacunek szerszej czcionki
        // oryginalu). Kryterium brzmi „napis miesci sie w ekranie" — a miesci sie ten,
        // ktory faktycznie rysujemy. Dziesiec dwuczlonowych opisow stojacych dokladnie
        // nad swoim ekranem (PitchTrack/NoiseGate „Threshold", Compressor „Release"
        // i „Ref Lvl", FreqShift, PShift, Scratch, SyncOsc, EnvFollow, PulseOsc)
        // przekraczalo limit o 0.4-4.9pt tylko w tym szacunku i zostawalo bez
        // wysrodkowania. Pelna tabela pomiarow → Docs/ui/bverhue-behavior.
        let width = labelWidth(lbl.text, fontSize: lbl.fontSize)
        return ui.textFields.first {
            let gap = $0.yPt - lbl.yPt
            return gap >= 4.0 && gap <= 8.0
                && lbl.xPt >= $0.xPt - 2.0
                && lbl.xPt + width <= $0.xPt + $0.widthPt + 2.0
        }
    }

    /// Ekranik-selektor (PartSelector) leżący BEZPOŚREDNIO POD etykietą, którą opisuje
    /// (EnvADDSR „Shape"). Odpowiednik `fieldBelowLabel` dla ekranów z ikoną zamiast
    /// tekstu. Kryterium poziome jest luźniejsze niż tam — nie „cały napis mieści się
    /// w ekranie", tylko „jego ŚRODEK leży w obrębie ekranu": ekraniki ikonowe są
    /// węższe od pól tekstowych i napis bywa od nich szerszy („Shape" nad polem 20
    /// Gen1px), a i tak jednoznacznie do nich należy.
    private func selectorBelowLabel(ui: ModuleUIDef, label lbl: BVTextLabel) -> BVPartSelector? {
        // 0.58 × rozmiar fontu ≈ szerokość znaku w czcionce oryginału.
        let originalCenter = lbl.xPt + 0.58 * lbl.fontSize * CGFloat(lbl.text.count) / 2
        return ui.partSelectors.first {
            let gap = $0.yPt - lbl.yPt
            // OutputType i Normal/Reset nie są ekranami, tylko kwadratowymi przyciskami
            // przy gnieździe (patrz `partSelectorRect`) — ich prostokąt tu nie obowiązuje.
            return PatchCanvasView.shortLabelButtonTitle(infoFunc: $0.infoFunc, value: 0) == nil
                && gap >= 3.0 && gap <= 9.0
                && originalCenter >= $0.xPt && originalCenter <= $0.xPt + $0.widthPt
        }
    }

    /// Górna krawędź najwyżej położonego elementu leżącego pod prostokątem tekstu —
    /// razem z GNIAZDAMI, których `nearestControlBelow` nie bierze pod uwagę.
    /// `knobRowY` — wysokosc rzedu galek, w ktorym stoi opisywana galka. Galki tego
    /// rzedu sa wtedy pomijane: stoja OBOK etykiety, w jednej z nia linii, a nie pod
    /// nia. Traktowanie ich jak „elementu pod spodem" podbijalo opis o ~4.7pt — tak
    /// wjezdzal pod ekrany („A"/„D"/„S"/„R" w obwiedniach, „1…4" w Mix4-1B) i tak
    /// powstawal odstajacy „D2" w EnvADDSR (jego prostokat nachodzil na sasiednia
    /// galke „L1" o 0.11pt).
    private func topOfElementBelow(ui: ModuleUIDef, xRange: ClosedRange<CGFloat>,
                                   below y: CGFloat,
                                   knobRowY: CGFloat? = nil) -> CGFloat?
    {
        var best: CGFloat?
        func consider(_ top: CGFloat, _ x: CGFloat, _ w: CGFloat) {
            guard top > y + 0.5, max(xRange.lowerBound, x) < min(xRange.upperBound, x + w)
            else { return }
            if best == nil || top < best! { best = top }
        }
        let connSide: CGFloat = 11.0 * (140.0 / 256.0)
        for c in ui.inputs + ui.outputs {
            consider(c.yPt, c.xPt, connSide)
        }
        for f in ui.textFields {
            consider(f.yPt, f.xPt, f.widthPt)
        }
        for b in ui.buttonsFlat {
            consider(b.yPt, b.xPt, b.widthPt)
        }
        for b in ui.buttonsText {
            consider(b.yPt, b.xPt, b.widthPt)
        }
        for k in ui.knobs where k.type.isRotary {
            if let knobRowY, abs(k.yPt - knobRowY) < 2.5 { continue }
            consider(k.yPt, k.xPt, k.type.centerOffsetPt.x * 2)
        }
        return best
    }

    /// Ekran (TextField) stojący W TYM SAMYM WIERSZU tuż PO PRAWEJ stronie etykiety.
    /// BVerhue zapisuje XPos etykiety tak, żeby jej PRAWA krawędź w szerokiej czcionce
    /// oryginału kończyła się dokładnie przy ekranie (ClkGen „Sync every" → ekran liczby
    /// taktów, LfoB „Phase" → ekran stopni). Nasza czcionka jest węższa, więc trzymany
    /// surowy XPos zostawia dużą dziurę — zamiast tego dosuwamy napis do ekranu.
    private func fieldRightOfLabel(ui: ModuleUIDef, label lbl: BVTextLabel) -> BVTextField? {
        // 0.58 × rozmiar fontu ≈ szerokość znaku w czcionce oryginału (9 Gen1px → ~5.2px).
        let originalRightEdge = lbl.xPt + 0.58 * lbl.fontSize * CGFloat(lbl.text.count)
        return ui.textFields.first {
            abs($0.yPt - lbl.yPt) < 2.5 && abs($0.xPt - originalRightEdge) < 1.5
        }
    }

    /// Gałka opisywana przez etykietę stojącą bezpośrednio PO JEJ LEWEJ w tym samym
    /// wierszu (EnvADSR „A/D/S/R", Eq3band „Gain/Freq/Lev", ModADSR, EqPeak, DelayB
    /// „HP/LP"…). Tak jak przy ekranach: BVerhue tak dobiera `XPos`, żeby PRAWA
    /// krawędź napisu w szerokiej czcionce oryginału kończyła się tuż przy gałce —
    /// przy naszej, węższej, zostaje wyraźna dziura i napis wygląda na zgubiony.
    private func knobRightOfLabel(ui: ModuleUIDef, label lbl: BVTextLabel) -> BVKnob? {
        // 0.58 × rozmiar fontu ≈ szerokość znaku w czcionce oryginału.
        let originalRightEdge = lbl.xPt + 0.58 * lbl.fontSize * CGFloat(lbl.text.count)
        // Próg 4.0 pt (do 2026-08-20: 3.0): jednoznakowe opisy w EnvAHD/EnvADR/AR-Env
        // („A", „D", „H") mają w źródle 3.7 pt luzu i wypadały tuż POZA regułą — zostawały
        // na surowym XPos, wyraźnie oderwane od swoich gałek, podczas gdy sąsiedzi w tym
        // samym rzędzie byli już dosunięci. Przeskan wszystkich 168 modułów: przy 4.0 pt
        // dochodzi 18 dopasowań i wszystkie są opisami gałki w tym samym wierszu.
        // NAJBLIŻSZA, nie pierwsza z listy — luźniejszy próg mógłby inaczej złapać
        // dalszą gałkę tylko dlatego, że stoi wcześniej w pliku.
        return ui.knobs
            .filter {
                $0.type.isRotary
                    && abs($0.yPt - lbl.yPt) < 2.5
                    && abs($0.xPt - originalRightEdge) < 4.0
            }
            .min { abs($0.xPt - originalRightEdge) < abs($1.xPt - originalRightEdge) }
    }

    /// Prawa krawędź opisu stojącego przed gałką — 0.5pt od WIDOCZNEJ tarczy, nie od
    /// lewej krawędzi widżetu (ta leży jeszcze ~0.55pt dalej, bo widżet jest szerszy
    /// niż tarcza). Poprzednie `knob.xPt - 1.0` dawało 1.55pt prześwitu, a szczelina
    /// między gałkami rzędu to ~8.2pt: 5-punktowy opis wypadał niemal dokładnie w jej
    /// środku i nie było widać, do której gałki należy (EnvADDSR „L2"). Napis rośnie
    /// w lewo, więc dosunięcie ODDALA go od gałki sąsiedniej — nie może jej dotknąć
    /// bardziej niż dotąd.
    private func labelRightEdgeAtKnob(_ knob: BVKnob) -> CGFloat {
        knob.xPt + knob.type.centerOffsetPt.x - knob.type.radiusPt - 0.5
    }

    /// Najwyzej, jak opis moze usiasc, zeby nie dotykac gornej ramki modulu.
    /// Wielkie litery zaczynaja sie jeszcze ~1.8pt nizej, wiec to realny margines.
    /// 0.3pt (do 2026-08-20: 1.2pt) — ta sama wartość, co "podłoga przy kolizji" już
    /// ustalona w gałęzi "etykiety wewnątrz nagłówka" (patrz linia z `hasCollisionBelow
    /// ? 0.3 : 0.7`). 1.2pt było arbitralnym wyborem, który przy okazji ZWIĘKSZAŁ Y
    /// (przesuwał w DÓŁ, bliżej pola poniżej) dla etykiet, których naturalna pozycja
    /// była dodatnia, ale mniejsza niż 1.2 — PitchTrack "Threshold" (naturalne 0.64pt)
    /// dostawało przez to ciaśniejszy odstęp niż zaprojektowany (0.15pt zamiast 0.71pt),
    /// mimo że w ogóle nie potrzebowało podłogi. 0.3pt koliduje tylko z etykietami,
    /// które NAPRAWDĘ wychodziłyby poza moduł (wartość ujemna) — i wtedy zabiera im
    /// najmniej możliwe z zaprojektowanego prześwitu nad polem poniżej.
    private static let labelTopFloor: CGFloat = 0.3

    /// Wysokosc opisu stojacego przed galka.
    ///
    /// Rzad wychodzi rowny sam z siebie: wszystkie galki rzedu maja ten sam `yPt`,
    /// a kolizji szukamy z pominieciem galek TEGO rzedu (`knobRowY`). Wczesniejsza
    /// proba wyrownania przez „najnizszy sufit calego rzedu" byla bledna: roznosila
    /// kolizje jednej etykiety na wszystkie pozostale i wpychala rzad pod ekrany.
    ///
    /// W ciasnych modulach napis nie miesci sie miedzy gorna ramka a ekranem pod
    /// spodem — dotad uciekal wtedy w gore, az POZA modul (Clip „Clip Lev", KeyQuant
    /// i NoteQuant „Range", PCSend „Program", RndClkA „Step" wychodzily na -0.4pt;
    /// PitchTrack „Threshold" wjezdzal na nazwe modulu). Zamiast tego zatrzymujemy go
    /// na podlodze `labelTopFloor` — przeswit nad ekranem robi sie ciasny, ale napis
    /// zostaje w calosci w module i zachowuje ten sam rozmiar czcionki co reszta.
    private func knobRowLabelTopY(ui: ModuleUIDef, label lbl: BVTextLabel, knob: BVKnob) -> CGFloat {
        let base = knob.yPt - lbl.fontSize * 0.25
        let rightX = labelRightEdgeAtKnob(knob)
        let leftX = rightX - labelWidth(lbl.text, fontSize: lbl.fontSize)
        guard let below = topOfElementBelow(ui: ui, xRange: leftX ... rightX,
                                            below: base, knobRowY: knob.yPt)
        else { return base }
        return clampedLabelTop(min(base, labelTopClearing(above: below, label: lbl)))
    }

    /// Podloga dla kazdego opisu dosunietego w gore przez `labelTopClearing`. Czcionka
    /// zostaje bez zmian — wszystkie etykiety maja jeden rozmiar; napis po prostu
    /// zatrzymuje sie przy ramce zamiast z niej wyjezdzac.
    private func clampedLabelTop(_ y: CGFloat) -> CGFloat {
        max(Self.labelTopFloor, y)
    }

    /// Pionowy środek WIELKICH LITER etykiety — w miejscu, w którym naprawdę ją
    /// rysujemy, nie na jej surowym `yPt`. Potrzebne kresce łączącej dwa opisy:
    /// ma trafiać w ich oś, a nie w górną krawędź liter.
    func labelCapCenterY(ui: ModuleUIDef, label lbl: BVTextLabel) -> CGFloat {
        let top = fieldBelowLabel(ui: ui, label: lbl)
            .map { labelTopClearing(above: $0.yPt, label: lbl) } ?? lbl.yPt
        let capHeight = NSFont.systemFont(ofSize: lbl.fontSize).capHeight
        return top + labelCapTopOffset(fontSize: lbl.fontSize) + capHeight / 2
    }

    /// Etykieta stojąca bezpośrednio PRZED poziomą kreską, która po drugiej stronie
    /// też kończy się przy etykiecie (EnvMulti „T1—L1", „T2—L2"…). Skan wszystkich
    /// 168 modułów: taki układ ma tylko EnvMulti, więc reguła nie rusza kresek
    /// łączących gniazdo z gałką ani podkreśleń grup.
    func labelLeftOfLine(_ line: BVLine, ui: ModuleUIDef) -> BVTextLabel? {
        guard line.isHorizontal else { return nil }
        func inRow(_ l: BVTextLabel) -> Bool {
            abs(l.yPt - line.yPt) < 4.0
        }
        func gapAfter(_ l: BVTextLabel) -> CGFloat {
            line.xPt - (l.xPt + labelWidth(l.text, fontSize: l.fontSize))
        }
        let left = ui.textLabels.first { inRow($0) && (-1.0 ... 4.0).contains(gapAfter($0)) }
        let hasRight = ui.textLabels.contains {
            inRow($0) && (-1.0 ... 4.0).contains($0.xPt - (line.xPt + line.lengthPt))
        }
        return hasRight ? left : nil
    }

    /// Strzałka resetu/wyzwalania (Symbol „Trig 1") stojąca bezpośrednio PRZED etykietą
    /// w tym samym wierszu — napis ma się do niej dosunąć zamiast trzymać surowy XPos.
    private func resetArrowLeftOf(ui: ModuleUIDef, label lbl: BVTextLabel) -> BVSymbol? {
        ui.symbols.first {
            $0.type == "Trig 1"
                && abs($0.yPt - lbl.yPt) < 3.0
                && lbl.xPt > $0.xPt
                && lbl.xPt - ($0.xPt + $0.widthPt) < 3.0
        }
    }

    /// The exact title row used by the Operator's Coarse and Fine controls.
    private func operatorTopLabelRowY(ui: ModuleUIDef, rect: CGRect) -> CGFloat? {
        guard let label = ui.textLabels.first(where: { $0.text == "Coarse" }),
              let knob = ui.knobs.first(where: { $0.codeRef == 3 })
        else { return nil }

        let textBottom = label.yPt + label.fontSize
        let shiftUp: CGFloat = textBottom > PatchLayout.headerH - 1.0 ? 1.0 : 0.0
        let sourceY = max(1.5, label.yPt - shiftUp)
        let clearedY = labelTopClearing(above: knob.yPt, label: label)
        return rect.minY + min(sourceY, clearedY)
    }

    /// The shared title row used by BrPoint, L-Depth and R-Depth.
    private func operatorBottomLabelRowY(
        module: G2Module,
        ui: ModuleUIDef,
        rect: CGRect
    ) -> CGFloat? {
        guard let label = ui.textLabels.first(where: { $0.text == "L-Depth" }),
              let field = ui.textFields.first(where: { $0.id == 67 })
        else { return nil }
        let frame = operatorTextFieldFrame(module: module, field: field)
        return rect.minY + labelTopClearing(above: frame.y, label: label)
    }

    /// Horizontal bounds and top edge of an Operator LCD combined with its vertical +/- pair.
    private func operatorIncDecGroupLayout(
        module: G2Module,
        field: BVTextField,
        button: BVButtonIncDec
    ) -> (centerX: CGFloat, rightX: CGFloat, topY: CGFloat) {
        let frame = operatorTextFieldFrame(module: module, field: field)
        let buttonOrigin = operatorIncDecOrigin(module: module, button: button)
        let groupLeft = min(frame.x, buttonOrigin.x)
        let groupRight = max(
            frame.x + frame.width,
            buttonOrigin.x + UIMetrics.incDecHeight
        )
        return ((groupLeft + groupRight) / 2, groupRight, min(frame.y, buttonOrigin.y))
    }

    /// Moduł, którego napisy rysujemy, razem z tym, co wystarczy policzyć raz na moduł.
    private struct LabelPanel {
        let module: G2Module
        let rect: CGRect
        let ui: ModuleUIDef
        let allConnectors: [BVConnector]
        /// Gniazdo, jego numer we własnej tablicy i strona — do `connectorCenterForDraw`.
        let indexedConns: [(conn: BVConnector, idx: Int, isOutput: Bool)]
        /// Liczby w kolejności X, bez powtórzeń — do sparowania z diodami (`ledsSorted`).
        let numericLabelsSorted: [BVTextLabel]
        let ledsSorted: [BVLED]
        /// Mux: numer napisu → numer zielonej diody, którą opisuje.
        let muxNumericTargets: [Int: Int]
        let duplicateSwitchLabelIDs: Set<Int>
        let vocoderControlLabelCenterY: CGFloat?

        /// Etykieta powyżej gniazda (yPt < conn.yPt, podobne X ≤ 5 pt) → centrujemy poziomo
        /// na gniazdo. Wydzielone jako funkcja (nie tylko inline dla `lbl`), bo używane też
        /// niżej do sprawdzenia, czy INNA etykieta w tym samym wierszu korzysta z tej gałęzi
        /// (i jej przesunięcia -1pt) — potrzebne do spójnego wyrównania "skrajnego prawego
        /// gniazda" (patrz nearbyRightSocket niżej).
        func aboveConnMatch(_ l: BVTextLabel) -> (conn: BVConnector, idx: Int, isOutput: Bool)? {
            indexedConns.first(where: {
                $0.conn.yPt > l.yPt + 1.5 && abs($0.conn.xPt - l.xPt) < 5.0
            })
        }

        /// Gniazdo tuż przy prawej krawędzi modułu, którego BVerhue XPos leży za daleko od
        /// etykiety, by trafić w aboveConnMatch (próg 5pt) — ale nadal opisuje realne gniazdo
        /// poniżej (np. PitchTrack/ZeroCnt/OscMaster "Pitch", OscPerc "Punch", BinCounter "128",
        /// Status "Voice No." — wszystkie mają Output tuż przy XPos:240/256). Rysowanie na
        /// surowym XPos etykiety wypycha wtedy tekst POZA moduł, bo nie ma miejsca żeby go
        /// wycentrować. Zwraca gniazdo tylko gdy surowe pozycjonowanie faktycznie by przelało.
        func nearbyRightSocket(_ l: BVTextLabel) -> BVConnector? {
            let estWidth = 0.52 * l.fontSize * CGFloat(l.text.count)
            guard rect.minX + l.xPt + estWidth > rect.maxX - 1.5 else { return nil }
            return indexedConns.first(where: {
                $0.conn.yPt > l.yPt + 1.5 && $0.conn.xPt > l.xPt - 2.0 && $0.conn.xPt - l.xPt < 10.0
            })?.conn
        }

        /// Liczba stojąca przed gniazdem w tym samym wierszu może nachodzić na jego obrys,
        /// bo BVerhue zapisuje pozycję węższego fontu Delphi. Korygujemy wyłącznie realne
        /// kolizje, pozostawiając wszystkie etykiety z prawidłowym odstępem bez zmian.
        func numericLabelOverlappingRightSocket(_ l: BVTextLabel) -> BVConnector? {
            guard Int(l.text) != nil else { return nil }
            let estimatedRightEdge = l.xPt + 0.52 * l.fontSize * CGFloat(l.text.count)
            return allConnectors
                .filter {
                    $0.xPt >= l.xPt && abs($0.yPt - l.yPt) <= 3.0
                        && estimatedRightEdge > $0.xPt - 1.0
                }
                .min { $0.xPt < $1.xPt }
        }
    }

    /// Gdzie stoi napis względem gniazd i na jakiej wysokości go rysować.
    private struct LabelSpot {
        /// Gniazdo w tym samym wierszu, tuż obok.
        let besideConn: BVConnector?
        /// Gniazdo pod napisem, w tej samej kolumnie.
        let aboveConn: (conn: BVConnector, idx: Int, isOutput: Bool)?
        let drawY: CGFloat
        /// Podpis rozbity na dwa wiersze — zachowuje odstępy z definicji panelu.
        let keepsCompoundLabelSpacing: Bool

        var isBeside: Bool {
            besideConn != nil
        }
    }

    private static let switchLabelModuleIDs: Set = [
        15, 17, 21, 36, 53, 60, 76, 78, 79, 85, 88, 90, 100, 105, 124, 139, 186, 187,
    ]
    private static let muxLabelModuleIDs: Set = [21, 60, 124]

    /// Napis z panelu: krój i kolor wspólne dla wszystkich, miejsce podaje wołający.
    private func drawLabel(_ ctx: GraphicsContext, _ lbl: BVTextLabel, text: String? = nil, scale: CGFloat = 1,
                           at point: CGPoint, anchor: UnitPoint)
    {
        ctx.draw(
            Text(text ?? lbl.text)
                .font(.system(size: lbl.fontSize * scale, weight: .regular))
                .fontWidth(.condensed)
                .foregroundColor(theme.textLabel),
            at: point, anchor: anchor
        )
    }

    /// Napisy modułu. Każdy trafia do pierwszej reguły, która go rozpozna — kolejność niżej
    /// jest istotna: najpierw napisy o własnym, dokładnym miejscu, potem reguły dla modułów,
    /// na końcu ogólne.
    func drawBVTextLabels(_ ctx: GraphicsContext, module: G2Module, rect: CGRect) {
        guard let ui = ModuleUIDatabase.shared.uiDef(forID: module.typeID) else { return }
        guard !ui.textLabels.isEmpty else { return }

        drawGroupTitles(ctx, module: module, rect: rect)
        let panel = labelPanel(module: module, ui: ui, rect: rect)
        for lbl in ui.textLabels {
            if drawSwitchLabel(ctx, lbl, panel)
                || drawLevelLabel(ctx, lbl, panel)
                || drawVocoderLabel(ctx, lbl, panel)
                || drawBitLabel(ctx, lbl, panel)
            {
                continue
            }
            let spot = labelSpot(lbl, panel)
            if drawSequencerLabel(ctx, lbl, panel, spot)
                || drawMixerLabel(ctx, lbl, panel, spot)
                || drawFilterLabel(ctx, lbl, panel, spot)
                || drawOperatorLabel(ctx, lbl, panel, spot)
                || drawCenteredLabel(ctx, lbl, panel, spot)
                || drawLabelByNeighbour(ctx, lbl, panel, spot)
                || drawOscillatorLabel(ctx, lbl, panel, spot)
                || drawDisplayLabel(ctx, lbl, panel, spot)
            {
                continue
            }
            drawPlainLabel(ctx, lbl, panel, spot)
        }
    }

    /// Tytuły sekcji z linią (DrumSynth, Operator).
    private func drawGroupTitles(_ ctx: GraphicsContext, module: G2Module, rect: CGRect) {
        // Nazwy grup kontrolek z oryginalnego edytora Clavii. Ani pliki paneli, ani
        // pliki Gen1 BVerhue ich nie zawierają (są wypalone w bitmapach CBMP), więc
        // rysujemy je wektorowo — inaczej moduł traci podział na sekcje.
        // `lineYPx` bywa POD napisem (DrumSynth) albo NAD nim (Operator) — kod rysuje
        // linię po prostu na podanej wysokości, kolejność nie ma znaczenia.
        let groupLabels: [(text: String, xPx: CGFloat, yPx: CGFloat, lineYPx: CGFloat, lineEndPx: CGFloat)] = switch module.typeID {
        case 58:
            // DrumSynth. lineYPx = yPx (góra napisu) + 9 Gen1px — przy foncie 9×scale≈4.92pt
            // (dopasowanym do opisów gałek, patrz niżej) sam napis zajmuje ~7.3 Gen1px
            // wysokości; +9 daje ~2px marginesu pod nim, żeby linia nie dotykała liter
            // (2026-08-12, druga korekta: poprzednie +8 nadal stykało się z podstawą liter).
            // Budżet do wiersza PONIŻEJ (Freq/Res/Swp/Dcy, Amt/Dcy, TextField ekranów) jest
            // ciasny (12-13 Gen1px), więc zostaje z tego tylko 3-4px — mniej niż poprzednie 5,
            // ale brak dotykania napisu nad linią ma pierwszeństwo.
            [
                ("MasterOsc", 24, 14, 25, 115),
                ("NoiseFilter", 123, 26, 37, 228),
                ("SlaveOsc", 24, 67, 78, 115),
                ("Bend", 125, 72, 83, 174),
            ]
        case 180:
            // Operator: dwie sekcje oddzielone poziomą kreską NAD nazwą, biegnącą
            // przez całą szerokość modułu — „Envelope" nad wykresem obwiedni i
            // „KBLevScale" nad wykresem skalowania. Odczytane ze zrzutu oryginału.
            // xPx:42 (nie 35) — para +/- AMod (CodeRef:16) stoi na XPos:29-40,
            // węższy start nachodził na przycisk i chował literę „K" za nim.
            // yPx tuż pod linią (0.5 Gen1px, nie 2) — napis ma stać blisko niej.
            [
                ("Envelope", 42, 40.5, 40, 250),
                ("KBLevScale", 42, 123.5, 123, 250),
            ]
        default:
            []
        }
        if !groupLabels.isEmpty {
            for group in groupLabels {
                let scale = PatchLayout.bverhuePixelScale
                let lineY = rect.minY + group.lineYPx * scale
                var line = Path()
                line.move(to: CGPoint(x: rect.minX + group.xPx * scale, y: lineY))
                line.addLine(to: CGPoint(x: rect.minX + group.lineEndPx * scale, y: lineY))
                ctx.stroke(line, with: .color(theme.knobOuter), lineWidth: 0.5)
                ctx.draw(
                    Text(group.text)
                        // Ta sama wielkość co prawdziwe opisy gałek tego modułu w BVerhue
                        // (Text "Freq"/"Res"/"Dcy"… FontSize:9 w DrumSynth.txt) — parser
                        // (BVerhueParser.makeTextLabel) skaluje surowe FontSize przez
                        // bverhuePixelScale przy zapisie do BVTextLabel.fontSize, więc
                        // realny rozmiar to 9×scale ≈ 4.92pt, nie surowe 9 (próba z 9pt
                        // nachodziła katastrofalnie na resztę modułu) ani osobna wartość 4.2.
                        .font(.system(size: 9.0 * PatchLayout.bverhuePixelScale, weight: .regular))
                        .fontWidth(.condensed)
                        .foregroundColor(theme.textLabel),
                    at: CGPoint(
                        x: rect.minX + group.xPx * PatchLayout.bverhuePixelScale,
                        y: rect.minY + group.yPx * PatchLayout.bverhuePixelScale
                    ),
                    anchor: .topLeading
                )
            }
        }
    }

    private func labelPanel(module: G2Module, ui: ModuleUIDef, rect: CGRect) -> LabelPanel {
        // Indeksowana lista: (connector, index w swoim tablicy, isOutput) — do connectorCenterForDraw
        let indexedConns: [(conn: BVConnector, idx: Int, isOutput: Bool)] =
            ui.outputs.enumerated().map { (conn: $0.element, idx: $0.offset, isOutput: true) }
                + ui.inputs.enumerated().map { (conn: $0.element, idx: $0.offset, isOutput: false) }

        // 8Counter/BinCounter: etykiety wag bitowych ("1".."128") w kolejności X, do
        // sparowania z diodami tym samym indeksem (patrz niżej — dopasowanie "najbliższa
        // dioda" zawodzi dla "128", bo odstęp etykieta→własna dioda rośnie z szerokością
        // tekstu i "128" wypada bliżej cudzej diody "64" niż swojej). 8Counter.txt ma
        // dla każdej wagi bitowej DWA identyczne <#Text> (zdublowane w źródle BVerhue,
        // prawdopodobnie kopiuj-wklej przy tworzeniu pliku) — bez odfiltrowania duplikatów
        // sortowanie po X przeplata obie kopie i psuje indeksację (8 diod dostawało
        // pierwsze 8 z 16 posortowanych etykiet = "1,1,2,2,3,3,4,4"). Dedup po treści
        // (pierwsze wystąpienie w kolejności X) usuwa problem niezależnie od tego, która
        // kopia zostaje.
        var seenWeightTexts = Set<String>()
        let numericLabelsSorted = ui.textLabels
            .filter { Int($0.text) != nil }
            .sorted { $0.xPt < $1.xPt }
            .filter { seenWeightTexts.insert($0.text).inserted }
        let ledsSorted = ui.leds.sorted { $0.xPt < $1.xPt }

        // Mux8-1/Mux8-1X oraz Mux1-8: źródło ma numery bardzo blisko diod, a Mux1-8
        // dodatkowo zawiera dwa kompletne zestawy 1...8. Każdej zielonej diodzie
        // przypisujemy dokładnie jedną etykietę i później rysujemy ją ze stałym
        // prześwitem po lewej, na osi diody.
        let muxNumericTargets: [Int: Int] = {
            guard Self.muxLabelModuleIDs.contains(module.typeID) else { return [:] }
            let greenLEDs = ui.leds.filter { $0.type == .green }.sorted { $0.xPt < $1.xPt }
            var result: [Int: Int] = [:]
            for (index, led) in greenLEDs.enumerated() {
                let expected = String(index + 1)
                let candidates = ui.textLabels.filter { $0.text == expected }
                guard let label = candidates.min(by: { lhs, rhs in
                    let lhsPenalty: CGFloat = lhs.xPt <= led.xPt ? 0 : 1000
                    let rhsPenalty: CGFloat = rhs.xPt <= led.xPt ? 0 : 1000
                    return lhsPenalty + abs(led.xPt - lhs.xPt)
                        < rhsPenalty + abs(led.xPt - rhs.xPt)
                }) else { continue }
                result[label.id] = led.id
            }
            return result
        }()

        // W kilku plikach Switch (m.in. Mux1-8 i oba ValSw) ten sam napis Ctrl
        // występuje dwa razy praktycznie w tym samym punkcie. Zachowujemy pierwszą
        // kopię, a kolejne bliskie duplikaty pomijamy.
        let duplicateSwitchLabelIDs: Set<Int> = {
            guard Self.switchLabelModuleIDs.contains(module.typeID) else { return [] }
            var skipped = Set<Int>()
            for (index, label) in ui.textLabels.enumerated() {
                guard ui.textLabels[..<index].contains(where: {
                    $0.text == label.text
                        && abs($0.xPt - label.xPt) <= 1.5
                        && abs($0.yPt - label.yPt) <= 1.5
                }) else { continue }
                skipped.insert(label.id)
            }
            return skipped
        }()

        // Vocoder: wspólny poziom etykiety Ctrl i numerów pasm wypada dokładnie
        // pośrodku wolnej przestrzeni między dolną krawędzią ikonki podmiany
        // a górną krawędzią gniazda Ctrl. Dzięki temu napis nie ciąży ku nagłówkowi,
        // a wszystkie numery stoją na jednej osi i zachowują światło nad magistralą.
        let vocoderControlLabelCenterY: CGFloat? = {
            guard module.typeID == 108,
                  let controlIndex = ui.inputs.firstIndex(where: { $0.codeRef == 0 })
            else { return nil }
            let iconBottom = PatchLayout.replacementIconRect(in: rect).maxY
            let controlCenter = connectorCenterForDraw(
                module: module,
                connIndex: controlIndex,
                isOutput: false
            )
            let socketTop = controlCenter.y - UIMetrics.connectorHalf - UIMetrics.socketOuterMargin
            return (iconBottom + socketTop) / 2
        }()

        return LabelPanel(module: module, rect: rect, ui: ui,
                          allConnectors: ui.inputs + ui.outputs, indexedConns: indexedConns,
                          numericLabelsSorted: numericLabelsSorted, ledsSorted: ledsSorted,
                          muxNumericTargets: muxNumericTargets,
                          duplicateSwitchLabelIDs: duplicateSwitchLabelIDs,
                          vocoderControlLabelCenterY: vocoderControlLabelCenterY)
    }

    /// Przełączniki i multipleksery: numery przy diodach i gniazdach, „Ctrl" za swoim ekranem.
    private func drawSwitchLabel(_ ctx: GraphicsContext, _ lbl: BVTextLabel, _ panel: LabelPanel) -> Bool {
        let (module, rect, ui) = (panel.module, panel.rect, panel.ui)
        if Self.muxLabelModuleIDs.contains(module.typeID), Int(lbl.text) != nil {
            guard let ledID = panel.muxNumericTargets[lbl.id],
                  let led = ui.leds.first(where: { $0.id == ledID })
            else { return true }
            drawLabel(
                ctx, lbl,
                at: CGPoint(
                    x: rect.minX + led.xPt - 1.2,
                    y: rect.minY + led.yPt + UIMetrics.ledGreenSize / 2
                ),
                anchor: .trailing
            )
            return true
        }

        if panel.duplicateSwitchLabelIDs.contains(lbl.id) {
            return true
        }

        if [36, 76, 90, 100, 186, 187].contains(module.typeID), lbl.text == "Ctrl",
           let field = ui.textFields.first(where: { $0.masterRef == 0 })
        {
            // Te ekrany są w źródle węższe niż nasze minimum rysowania
            // (17 px ≈ 9,3 pt wobec textFieldMinWidth 12 pt), więc napis stojący
            // na oryginalnym XPos wchodził na zielone tło. Odstęp liczymy od
            // prawej krawędzi ekranu w rozmiarze, w jakim faktycznie go rysujemy.
            let fieldWidth = max(field.widthPt, UIMetrics.textFieldMinWidth)
            drawLabel(
                ctx, lbl,
                at: CGPoint(
                    x: rect.minX + field.xPt + fieldWidth + 1.5,
                    y: rect.minY + field.yPt + UIMetrics.textFieldHeight / 2
                ),
                anchor: .leading
            )
            return true
        }

        if Self.switchLabelModuleIDs.contains(module.typeID), Int(lbl.text) != nil {
            // Numery stojące po lewej stronie gniazd dostają wspólny prześwit
            // od rzeczywistego obrysu gniazda i jego oś Y. To usuwa różnicę,
            // przez którą np. 1/2 były bliżej swoich gniazd niż 3/4.
            let connectors = ui.inputs.enumerated().map {
                (index: $0.offset, conn: $0.element, isOutput: false)
            } + ui.outputs.enumerated().map {
                (index: $0.offset, conn: $0.element, isOutput: true)
            }
            if let target = connectors
                .filter({
                    $0.conn.xPt >= lbl.xPt
                        && $0.conn.xPt - lbl.xPt < 15
                        && abs($0.conn.yPt - lbl.yPt) < 4
                })
                .min(by: { $0.conn.xPt - lbl.xPt < $1.conn.xPt - lbl.xPt })
            {
                let center = connectorCenterForDraw(
                    module: module,
                    connIndex: target.index,
                    isOutput: target.isOutput
                )
                let socketLeft = center.x - UIMetrics.connectorHalf
                    - UIMetrics.socketOuterMargin
                drawLabel(
                    ctx, lbl,
                    at: CGPoint(x: socketLeft - 1.2, y: center.y),
                    anchor: .trailing
                )
                return true
            }
        }
        return false
    }

    /// LevConv, MinMax i skala kompresora.
    private func drawLevelLabel(_ ctx: GraphicsContext, _ lbl: BVTextLabel, _ panel: LabelPanel) -> Bool {
        let (module, rect, ui) = (panel.module, panel.rect, panel.ui)
        if module.typeID == 157, lbl.text == "In signal type",
           let button = ui.buttonsRadio.first(where: { $0.codeRef == 1 })
        {
            // LevConv: tytuł należy do całej trzyczęściowej grupy
            // BiPol/Pos/Neg, więc jego oś X wynika z szerokości grupy. Oś Y
            // jest środkiem rzeczywistej wolnej przestrzeni między wewnętrzną
            // krawędzią ramki a górą przycisków, nie stałym przesunięciem.
            let groupWidth = CGFloat(button.buttonCount) * button.buttonWidthPt
            let panelTop = rect.minY + 0.7
            let buttonTop = rect.minY
                + buttonRadioYPt(moduleTypeID: module.typeID, button: button, ui: ui)
            let titleCenterY = (panelTop + buttonTop) / 2
            drawLabel(
                ctx, lbl,
                at: CGPoint(
                    x: rect.minX + button.xPt + groupWidth / 2,
                    y: titleCenterY
                ),
                anchor: .center
            )
            return true
        }

        if module.typeID == 128, ["Min", "Max"].contains(lbl.text) {
            let codeRef = lbl.text == "Min" ? 0 : 1
            if let index = ui.outputs.firstIndex(where: { $0.codeRef == codeRef }) {
                let center = connectorCenterForDraw(
                    module: module,
                    connIndex: index,
                    isOutput: true
                )
                let socketLeft = center.x - UIMetrics.connectorHalf
                    - UIMetrics.socketOuterMargin
                drawLabel(
                    ctx, lbl,
                    at: CGPoint(x: socketLeft + 0.2, y: center.y),
                    anchor: .trailing
                )
                return true
            }
        }

        if module.typeID == 150 {
            let scale = PatchLayout.bverhuePixelScale
            let meterCenterX = rect.minX + 200 * scale
            let meterBottom = LedGeometry.compressorPowerBottomY(ui: ui, rect: rect)
            let ledTop = LedGeometry.compressorMeterBars(ui: ui, rect: rect).first?.minY ?? meterBottom
            let ledStrokeHalf: CGFloat = 0.175

            if lbl.text == "Gain Reduction" {
                // Tytuł miernika ma wspólną oś z dziesięcioma segmentami, nie ze
                // skalą po lewej. Wtedy nie styka się też z najwyższą cyfrą „1”.
                drawLabel(
                    ctx, lbl,
                    at: CGPoint(x: meterCenterX, y: rect.minY + 2 * scale),
                    anchor: .top
                )
                return true
            }

            // Skala ma równe pionowe odstępy. Widoczna góra „1” pokrywa się z
            // górą pierwszego segmentu (łącznie z obrysem), a widoczny dół „30”
            // z dołem Power.
            let reductionScale = ["1", "4", "9", "15", "24", "30"]
            if let index = reductionScale.firstIndex(of: lbl.text) {
                let firstTop = ledTop - ledStrokeHalf - labelCapTopOffset(fontSize: lbl.fontSize)
                let lastTop = meterBottom - visibleTextBottomOffset(lbl.text, fontSize: lbl.fontSize)
                let y = firstTop + CGFloat(index) * (lastTop - firstTop) / 5
                ctx.draw(
                    Text(lbl.text)
                        .font(.system(size: lbl.fontSize, weight: .regular))
                        .foregroundColor(theme.textLabel),
                    at: CGPoint(x: rect.minX + 194 * scale, y: y),
                    anchor: .topTrailing
                )
                return true
            }
        }
        return false
    }

    /// Vocoder i dwuwierszowy podpis w DlyClock.
    private func drawVocoderLabel(_ ctx: GraphicsContext, _ lbl: BVTextLabel, _ panel: LabelPanel) -> Bool {
        let (module, rect, ui) = (panel.module, panel.rect, panel.ui)
        // Tytuł sekcji Vocodera ma tę samą oś pionową co nazwa modułu w nagłówku.
        if module.typeID == 108, lbl.text == "Analysis" {
            drawLabel(
                ctx, lbl,
                at: CGPoint(
                    x: rect.minX + lbl.xPt,
                    y: rect.minY + PatchLayout.headerH / 2
                ),
                anchor: .leading
            )
            return true
        }

        if module.typeID == 108, lbl.text == "Ctrl",
           let centerY = panel.vocoderControlLabelCenterY
        {
            drawLabel(
                ctx, lbl,
                at: CGPoint(x: rect.minX + lbl.xPt, y: centerY),
                anchor: .leading
            )
            return true
        }

        if module.typeID == 178, ["Sample", "Delay"].contains(lbl.text) {
            // DlyClock: oba wiersze są jednym podpisem pola „Sample Delay”.
            // Osadzamy całą parę na środku modułu, zamiast pozwolić ogólnej
            // regule nagłówka rozdzielić je po dwóch stronach tej samej osi.
            let lineGap: CGFloat = 0.8
            let pairHeight = 2 * lbl.fontSize + lineGap
            let top = PatchLayout.ySpan - pairHeight / 2
            let y = lbl.text == "Sample" ? top : top + lbl.fontSize + lineGap
            drawLabel(
                ctx, lbl,
                at: CGPoint(x: rect.minX + lbl.xPt, y: rect.minY + y),
                anchor: .topLeading
            )
            return true
        }

        // Vocoder: numery 1...16 muszą stać dokładnie nad osiami swoich
        // pionowych przewodów i par +/-. Surowe XPos opisuje lewą krawędź
        // węższego fontu Clavii, przez co u nas szczególnie 15 nachodziło na 16.
        if module.typeID == 108,
           let band = Int(lbl.text), (1 ... 16).contains(band),
           let button = ui.incDecButtons.first(where: { $0.codeRef == band - 1 }),
           let centerY = panel.vocoderControlLabelCenterY
        {
            let origin = operatorIncDecOrigin(module: module, button: button)
            let centerX = rect.minX + origin.x + UIMetrics.incDecHeight / 2
            drawLabel(
                ctx, lbl,
                at: CGPoint(x: centerX, y: centerY),
                anchor: .center
            )
            return true
        }
        return false
    }

    /// Wagi bitowe liczników przy diodach i numery wyjść ADConv przy gniazdach.
    private func drawBitLabel(_ ctx: GraphicsContext, _ lbl: BVTextLabel, _ panel: LabelPanel) -> Bool {
        let (module, rect, ui) = (panel.module, panel.rect, panel.ui)
        // 8Counter/BinCounter (wagi bitowe "1".."128") i ADConv ("D0".."D7"): BVerhue
        // zostawia bardzo ciasny, stały odstęp etykieta→dioda/gniazdo (4-13px Gen1) —
        // przy naszej czcionce tekst nachodzi na kontrolkę, a dla najdłuższych ("128")
        // wypycha się poza moduł. Zamiast surowego XPos: dopasuj wg pozycji w
        // posortowanej liście (8Counter/BinCounter) lub najbliższe gniazdo wyjściowe
        // (ADConv) i narysuj etykietę tuż przed nią, wyśrodkowaną pionowo na jej
        // wysokości. Warunek na treść (tylko cyfry / tylko "Dn") wyklucza inne
        // etykiety modułu ("Clk", "Rst", "Input"), które opisują coś innego.
        if [86, 130].contains(module.typeID), Int(lbl.text) != nil,
           let idx = panel.numericLabelsSorted.firstIndex(where: { $0.text == lbl.text }),
           idx < panel.ledsSorted.count
        {
            let led = panel.ledsSorted[idx]
            let centerY = rect.minY + led.yPt + UIMetrics.ledGreenSize / 2
            let leftEdge = rect.minX + led.xPt
            // Odstęp między sąsiednimi diodami bywa za wąski, żeby zmieścić 2-3-znakowe
            // wagi ("16".."128") bez nachodzenia na poprzednią diodę — jeśli szacowana
            // szerokość tekstu przekracza dostępną przestrzeń, skaluj czcionkę w dół
            // (podłoga 70%), żeby etykieta zmieściła się w szczelinie.
            let estWidth = 0.52 * lbl.fontSize * CGFloat(lbl.text.count)
            let availableWidth: CGFloat = idx > 0
                ? (led.xPt - panel.ledsSorted[idx - 1].xPt - UIMetrics.ledGreenSize) - 2.0
                : .infinity
            let fitScale = availableWidth.isFinite && estWidth > availableWidth && estWidth > 0
                ? max(0.7, availableWidth / estWidth) : 1.0
            // Przesunięcie o pół szerokości znaku w prawo (bliżej diody) na życzenie użytkownika.
            let halfCharWidth = 0.26 * lbl.fontSize * fitScale
            drawLabel(
                ctx, lbl, scale: fitScale,
                at: CGPoint(x: leftEdge - 1.5 + halfCharWidth, y: centerY),
                anchor: .trailing
            )
            return true
        }
        if module.typeID == 131, lbl.text.count == 2, lbl.text.hasPrefix("D"), lbl.text.dropFirst().first?.isNumber == true,
           let outputConn = ui.outputs.min(by: { abs($0.xPt - lbl.xPt) < abs($1.xPt - lbl.xPt) })
        {
            let connHalf: CGFloat = 5.5 * (140.0 / 256.0)
            let side = connHalf * 2
            let centerY = rect.minY + outputConn.yPt + connHalf
            let leftEdge = rect.minX + outputConn.xPt
            // Gniazda są równo rozstawione (jack co ~12.6pt, szerokość ~6pt), więc
            // szczelina na 2-znakowy tekst "Dn" jest bardzo ciasna — jak w
            // 8Counter/BinCounter, skaluj czcionkę w dół (podłoga 70%), gdy szacowana
            // szerokość przekracza dostępną przestrzeń do POPRZEDNIEGO gniazda.
            let outputsSorted = ui.outputs.sorted { $0.xPt < $1.xPt }
            let estWidth = 0.52 * lbl.fontSize * CGFloat(lbl.text.count)
            let availableWidth: CGFloat = {
                guard let idx = outputsSorted.firstIndex(where: { $0.id == outputConn.id }), idx > 0 else {
                    return .infinity
                }
                return (outputConn.xPt - outputsSorted[idx - 1].xPt - side) - 1.0
            }()
            let fitScale = availableWidth.isFinite && estWidth > availableWidth && estWidth > 0
                ? max(0.7, availableWidth / estWidth) : 1.0
            drawLabel(
                ctx, lbl, scale: fitScale,
                at: CGPoint(x: leftEdge - 0.2, y: centerY),
                anchor: .trailing
            )
            return true
        }
        return false
    }

    /// Sąsiednie gniazda i wysokość napisu.
    private func labelSpot(_ lbl: BVTextLabel, _ panel: LabelPanel) -> LabelSpot {
        let (module, rect, ui) = (panel.module, panel.rect, panel.ui)
        // Etykieta na tej samej osi Y co gniazdo I blisko w X → .leading (pionowo
        // wyśrodkowana z gniazdem). Samo Y nie wystarczy: etykiety opisujące coś
        // INNEGO (np. "KBT" nad przyciskiem) trafiają czasem przypadkiem na tę
        // samą wysokość co odległe gniazdo z drugiej strony modułu (np. Input z
        // lewej krawędzi) — bez warunku na X takie etykiety dziedziczyłyby zły,
        // przypadkowy środek (zob. bug-history: OscA/OscB/LfoA "KBT").
        let besideConn = panel.allConnectors.first(where: {
            abs($0.yPt - lbl.yPt) < 1.5 && abs($0.xPt - lbl.xPt) < 15.0
        })
        let isBeside = besideConn != nil
        // Etykiety w dolnych 2 pt nagłówka (YPos ≈ 12-14) nakładają się na nazwę modułu → zepchnij poniżej
        let headerPushThreshold = PatchLayout.headerH - 2.0

        // Dwa rozbite na wiersze podpisy (`Phase Mod` i `Step/ Prob`) przecinają
        // dolną strefę nagłówka. To jeden opis, więc jego dolny wiersz zachowuje
        // dokładne odstępy BVerhue zamiast zostać zepchniętym poniżej nagłówka.
        // RndPattern "Prob" (dolny wiersz pary "Step/ Prob") wyleciał stąd
        // 2026-08-21: generyczna gałąź `aboveConn` (dopasowuje gniazdo
        // modulacji pod gałką Prob) daje TAKI SAM prześwit jak „Seed" w
        // RndTrig — użytkownik chciał dokładnie tego wyglądu, nie ciasnego
        // `labelTopClearing` nad samą gałką, który tu był wcześniej.
        let keepsCompoundLabelSpacing =
            (module.typeID == 183 && ["Phase", "Mod"].contains(lbl.text))
                || (module.typeID == 208 && lbl.text == "Step/")

        let drawY: CGFloat
        if lbl.text == "Sync", isBeside, let trig = ui.symbols.first(where: { $0.type == "Trig 1" }) {
            // "Sync" wyrównane do wysokości strzałki "Trig 1" (która jest już
            // dobrze wycentrowana na gnieździe) — dla modułów, gdzie napis stoi
            // OBOK gniazda na tej samej wysokości (OscB/OscDual/OscShpA/OscShpB:
            // `besideConn` łapie gniazdo w promieniu 1.5pt Y / 15pt X). Warunek
            // `isBeside` dodany 2026-08-11: bez niego ta sama reguła łapała też
            // moduły, gdzie "Sync" stoi NAD gniazdem o dobry kawałek wyżej
            // (OscC/OscPM, ~6.6pt luzu w źródle) — wyrównanie do środka strzałki
            // ściągało wtedy napis w dół, prosto na gniazdo (które rysuje się
            // później i go zasłaniało). Te moduły spadają teraz do zwykłej
            // gałęzi Y (nagłówek/pod nagłówkiem), z zapasem miejsca nad gniazdem.
            drawY = rect.minY + trig.yPt + trig.heightPt / 2
        } else if module.typeID == 197 {
            // Status: "Patch Active"/"Var. Active"/"Voice No." leżą tuż nad swoim
            // gniazdem (BVerhue YPos zostawia ~0.5pt odstępu) — prawie się stykają.
            // Gniazda są już na wysokości zbliżonej do Keyboard (nie ruszamy ich —
            // to realna pozycja podłączenia kabli), więc odsuwamy tylko etykietę.
            drawY = rect.minY + max(0.5, lbl.yPt - 1.0)
        } else if module.typeID == 156, lbl.text == "Note" {
            // NoteDet: "Note" leży tuż nad wyświetlaczem tekstowym (BVerhue YPos
            // zostawia ~0.5pt odstępu) — prawie dotyka ekranu. Odsuń pod górną ramkę.
            drawY = rect.minY + 0.5
        } else if module.typeID == 158, lbl.text == "Time" {
            // Glide: "Time" leży tuż nad wyświetlaczem tekstowym (BVerhue YPos
            // zostawia ~0.5pt odstępu) — prawie dotyka ekranu. Odsuń pod górną ramkę.
            drawY = rect.minY + 0.5
        } else if [41, 55].contains(module.typeID), lbl.text == "Env",
                  let envOutput = ui.outputs.first(where: { $0.codeRef == 0 })
        {
            // EnvH/EnvD: przy naszym kroju widoczny dół „Env” prawie styka się
            // z własnym gniazdem Control. Ten sam stały prześwit co nad ekranami.
            drawY = rect.minY + max(0.3, labelTopClearing(above: envOutput.yPt, label: lbl))
        } else if module.typeID == 158, lbl.text == "Shape" {
            // Glide: "Shape" leży tuż nad przyciskiem "Log,Lin" (yPt≈7.66) —
            // ogólny warunek shiftUp (tekst pcha się w dół gdy jego dolna
            // krawędź przekracza headerH-1) o włos (~0.1pt) NIE się uruchamiał,
            // więc zejście litery "p" dotykało przycisku. Ta sama podłoga 1.5pt
            // co inne etykiety w nagłówku (patrz gałąź "!isBeside, yPt<headerH"
            // niżej) — wystarczający odstęp od zejść liter.
            drawY = rect.minY + 1.5
        } else if module.typeID == 25, ["Shape", "Phase"].contains(lbl.text),
                  let radio = ui.buttonsRadio.first(where: { $0.codeRef == 11 })
        {
            // LfoShpA: "Shape"/"Phase" (YPos:19) stoją w źródle tuż pod wierszem
            // przycisków fal (ButtonRadio YPos:4, wysokość ~buttonRadioHeight) —
            // ta sama kategoria kolizji co Glide "Shape" wyżej, tylko górna
            // krawędź kolidującego elementu jest tu zmienna (zależy od
            // buttonRadioHeight), więc liczymy prześwit zamiast sztywnej stałej.
            let radioBottom = radio.yPt + UIMetrics.buttonRadioHeight
            var y = max(lbl.yPt, radioBottom + 1.0)
            // „Shape" ma pod sobą własną gałkę zaledwie 9 Gen1px niżej — dosuwamy
            // napis DO NIEJ, żeby czytał się jako jej podpis, a nie jako opis wiersza
            // przycisków fal nad nim. Prześwit liczymy od PODSTAWY liter, nie od końca
            // ogonka „p" jak wspólny `labelTopClearing`: napis jest wyśrodkowany na osi
            // gałki, a ogonek stoi ~1.3pt w bok od niej, gdzie okrągła krawędź tarczy
            // zeszła już niżej — mieści się więc w prześwicie, którego „nie widać".
            if lbl.text == "Shape", let knob = ui.knobs.first(where: { $0.codeRef == 5 }) {
                let baselineAboveDial: CGFloat = 0.9
                y = knob.yPt - baselineAboveDial - labelBaselineOffset(fontSize: lbl.fontSize)
            }
            drawY = rect.minY + y
        } else if module.typeID == 117, lbl.text == "AM",
                  let modDepthLbl = ui.textLabels.first(where: { $0.text == "Mod depth" })
        {
            // LevMod: "AM" ma mieć tę samą wysokość co "Mod depth" — przelicz
            // Y "Mod depth" tą samą formułą co domyślna gałąź "wewnątrz nagłówka"
            // (poniżej), żeby obie etykiety wypadły na identycznej linii.
            let textBottom = modDepthLbl.yPt + modDepthLbl.fontSize
            let shiftUp: CGFloat = textBottom > PatchLayout.headerH - 1.0 ? 1.0 : 0.0
            drawY = rect.minY + max(1.5, modDepthLbl.yPt - shiftUp)
        } else if module.typeID == 102, lbl.text == "KBT" {
            // FltPhase: SwiftUI ma wyższy line box niż etykieta Clavii, więc
            // surowe YPos zostawiało KBT niemal na przycisku pod nim.
            drawY = rect.minY + max(1.5, lbl.yPt - 4.0)
        } else if module.typeID == 102, lbl.text == "FB", lbl.yPt < PatchLayout.headerH {
            // Górne „FB” opisuje gałkę ze strzałką resetu. Podnieś wyłącznie ten
            // podpis, aby nie stykał się z trójkątem; dolne „FB” pozostaje opisem
            // własnego gniazda w drugim rzędzie.
            drawY = rect.minY + max(1.5, lbl.yPt - 1.0)
        } else if module.typeID == 51, lbl.yPt < PatchLayout.headerH,
                  lbl.text == "Freq" || lbl.text == "Res",
                  let knob = ui.knobs.filter({ $0.type.isRotary && $0.yPt > lbl.yPt })
                  .min(by: { abs($0.xPt - lbl.xPt) < abs($1.xPt - lbl.xPt) })
        {
            // FltNord: "Freq"/"Res" mają BVerhue yPt≈2.2-2.7pt — bardzo blisko
            // górnej ramki modułu, a gałka pod nimi zaczyna się już przy yPt≈7.7-8.2pt
            // (mało miejsca w sumie). Wyśrodkuj tekst w dostępnej szczelinie między
            // górną ramką i górną krawędzią gałki, zamiast sztywnej wartości, która
            // dla "Freq" (gałka Big, wyżej) i "Res" (gałka Medium, niżej) inaczej się sprawdza.
            drawY = rect.minY + max(1.0, (knob.yPt - lbl.fontSize) / 2)
        } else if module.typeID == 177, lbl.text == "HP" {
            // DelayB: "HP" leży tuż pod granicą nagłówka (yPt≈7.7 < headerH≈8.2)
            // i błędnie trafia w gałąź "wewnątrz nagłówka" — przez co wypada
            // wyżej niż "LP" względem swojej gałki. Wymuszamy tę samą gałąź
            // pozycjonowania co dla "LP" (poniżej nagłówka).
            drawY = rect.minY + lbl.yPt - 1.5
        } else if module.typeID == 182, lbl.text == "FB" || lbl.text == "X-FB",
                  let lp = ui.textLabels.first(where: { $0.text == "LP" })
        {
            // DlyStereo: "FB"/"X-FB" mają yPt tuż pod progiem nagłówka (≈7.1pt),
            // więc trafiały w gałąź "zepchnij poniżej nagłówka" i lądowały na
            // swoich gałkach. Wyrównaj do linii "LP"/"HP" w tym samym wierszu.
            drawY = rect.minY + lp.yPt - 1.5
        } else if module.typeID == 9, lbl.text == "Sync" {
            // OscC: Sync jest etykietą NAD wejściem (XPos:155, YPos:17; wejście
            // XPos:158, YPos:29 w panelu Clavii). Ogólna ochrona nagłówka mylnie
            // przesuwała ją pod gniazdo, bo napis leży przy dolnej granicy headera.
            drawY = rect.minY + lbl.yPt
        } else if keepsCompoundLabelSpacing {
            drawY = rect.minY + lbl.yPt
        } else if lbl.yPt > headerPushThreshold, lbl.yPt < PatchLayout.headerH {
            // Dolne 2 pt nagłówka: nakładają się na nazwę → zepchnij poniżej nagłówka
            drawY = rect.minY + PatchLayout.headerH + 1.0
        } else if !isBeside, lbl.yPt >= PatchLayout.headerH {
            // Etykiety poniżej nagłówka: SwiftUI font ma większy line box niż Delphi TLabel
            // → przesunięcie 1.5 pt w górę zapobiega nachodeniu na elementy poniżej.
            // Ta sama podłoga co w gałęzi nagłówkowej niżej — tylko podnosi przy
            // realnej kolizji (np. OscDual "Phase"/"Lvl" dotykały gałek poniżej).
            let y = lbl.yPt - 1.5
            let belowLimit = nearestControlBelow(ui: ui, label: lbl)
                .map { labelTopClearing(above: $0.y, label: lbl, reserveDescender: $0.isButton) }
            let clamped = belowLimit.map { min(y, $0) } ?? y
            drawY = rect.minY + labelTopClearingResetTriangle(clamped, ui: ui, label: lbl)
        } else if !isBeside, lbl.yPt < PatchLayout.headerH {
            // Etykiety wewnątrz nagłówka (górna część):
            // – podłoga 1.5 pt od górnej ramki (ramka highlight = 0.7 pt)
            // – jeśli dolna krawędź tekstu sięga granicy nagłówka → przesuń 1 pt w górę
            let textBottom = lbl.yPt + lbl.fontSize
            let shiftUp: CGFloat = textBottom > PatchLayout.headerH - 1.0 ? 1.0 : 0.0
            var y = max(1.5, lbl.yPt - shiftUp)
            // Powyższe chroni tylko przed nagłówkiem — nie przed kontrolką
            // BEZPOŚREDNIO pod etykietą (np. Glide "Shape" nad przyciskiem
            // Log/Lin, KeyQuant "Range" nad wyświetlaczem LCD). Jeśli taka
            // jest blisko, dociśnij tekst wyżej (nigdy niżej), żeby zejścia
            // liter ("p"/"g") jej nie dotykały — `labelTopClearing` liczy to od
            // WIDOCZNEGO dołu liter, więc napisy bez ogonków siadają bliżej.
            let belowLimit = nearestControlBelow(ui: ui, label: lbl)
                .map { labelTopClearing(above: $0.y, label: lbl, reserveDescender: $0.isButton) }
            if let belowLimit {
                y = min(y, belowLimit)
            }
            // Podłoga tylko gdy NIE ma kolizji od dołu — inaczej cofałaby
            // dociśnięcie z powyższej linii i pchała etykietę z powrotem w
            // stronę kontrolki (dokładnie odwrotnie niż trzeba), tak jak w
            // przypadku KeyQuant "Range" dotykającego ekranu LCD poniżej.
            // Gdy kolizja jest tak ciasna że i tak wychodzi ujemne — 0.3pt
            // (subtelne zbliżenie do cienkiej ramki highlight 0.7pt jest
            // mniej widoczne niż dotknięcie ekranu/przycisku).
            // Trójkąt resetu nie jest „kontrolką" z nearestControlBelow, a stoi
            // dokładnie pod opisem swojej gałki — traktujemy go tak samo.
            let triangleY = labelTopClearingResetTriangle(y, ui: ui, label: lbl)
            let hasCollisionBelow = belowLimit != nil || triangleY < y
            let floor: CGFloat = hasCollisionBelow ? 0.3 : 0.7
            drawY = rect.minY + max(floor, min(y, triangleY))
        } else if let bc = besideConn {
            // Etykieta "beside" gniazda: wyśrodkuj pionowo na rzeczywistym środku
            // gniazda (BVerhue XPos/YPos = lewy-górny róg widżetu 11×11 Gen1px),
            // nie na surowym YPos etykiety — inaczej tekst wypada nad kropką.
            let connHalf: CGFloat = 5.5 * (140.0 / 256.0)
            drawY = rect.minY + bc.yPt + connHalf
        } else {
            drawY = rect.minY + lbl.yPt
        }
        return LabelSpot(besideConn: besideConn, aboveConn: panel.aboveConnMatch(lbl), drawY: drawY,
                         keepsCompoundLabelSpacing: keepsCompoundLabelSpacing)
    }

    /// Sekwencery: numery kroków, „Length", „Park", opisy gniazd lewej kolumny.
    private func drawSequencerLabel(_ ctx: GraphicsContext, _ lbl: BVTextLabel, _ panel: LabelPanel,
                                    _: LabelSpot) -> Bool
    {
        let (module, rect, ui) = (panel.module, panel.rect, panel.ui)
        if [121, 144, 145, 146, 154].contains(module.typeID), Int(lbl.text) != nil,
           !ui.leds.filter({ $0.type == .sequencer }).isEmpty
        {
            // Numery kroków opisują diody pod sobą: stoją na osi swojej diody
            // i wszystkie w jednym rzędzie. W źródle skrajny numer („16") bywa
            // szerszy od pozostałych i wpadał w inną gałąź wyrównania, przez co
            // siadał niżej niż reszta rzędu.
            let labelCenter = lbl.xPt + labelWidth(lbl.text, fontSize: lbl.fontSize) / 2
            let leds = ui.leds.filter { $0.type == .sequencer }
            let led = leds.min {
                abs($0.xPt + UIMetrics.ledSeqWidth / 2 - labelCenter)
                    < abs($1.xPt + UIMetrics.ledSeqWidth / 2 - labelCenter)
            }!
            let rowTop = leds.map(\.yPt).min() ?? led.yPt
            drawLabel(
                ctx, lbl,
                at: CGPoint(x: rect.minX + led.xPt + UIMetrics.ledSeqWidth / 2,
                            y: labelTopClearing(above: rect.minY + rowTop, label: lbl)),
                anchor: .top
            )
        } else if lbl.text == "Length", let row = sequencerLengthRow(module: module, ui: ui) {
            // Napis należy do rozkładu całego rzędu (patrz `sequencerLengthRow`)
            // i stoi na osi ekranu oraz pary −/+.
            drawLabel(
                ctx, lbl,
                at: CGPoint(x: rect.minX + row.labelX,
                            y: labelTopCenteredOn(rect.minY + row.rowCenterY, label: lbl)),
                anchor: .topLeading
            )
        } else if [121, 144, 145, 146, 154].contains(module.typeID),
                  parkArrowLayout(module: module, ui: ui) == nil || lbl.text != "Park",
                  let target = sequencerLabelTarget(lbl, ui: ui)
        {
            // Opis stoi tuż przy kontrolce, którą nazywa, i na jej osi.
            drawLabel(
                ctx, lbl,
                at: CGPoint(x: rect.minX + target.leftEdge - 1.5,
                            y: labelTopCenteredOn(rect.minY + target.centerY, label: lbl)),
                anchor: .topTrailing
            )
        } else if lbl.text == "Park", let park = parkArrowLayout(module: module, ui: ui) {
            // Napis ustępuje miejsca strzałce przeniesionej za gniazdo i siada
            // na jego osi — w źródle wisiał pod nią.
            drawLabel(
                ctx, lbl,
                at: CGPoint(x: rect.minX + park.labelX,
                            y: labelTopCenteredOn(rect.minY + park.socketCenterY, label: lbl)),
                anchor: .topLeading
            )
        } else if [121, 144, 145, 146, 154].contains(module.typeID), lbl.xPt < 5.0,
                  let socketIdx = ui.inputs.indices
                  .filter({ ui.inputs[$0].xPt < 5.0 && ui.inputs[$0].yPt > lbl.yPt + 1.5 })
                  .min(by: { ui.inputs[$0].yPt < ui.inputs[$1].yPt })
        {
            // Sekwencery: opisy gniazd w lewej kolumnie („Clk", „Rst", „Loop")
            // wisiały wysoko nad swoim gniazdem, bo BVerhue rozstawia je w rytmie
            // wyższego panelu oryginału. Napis siada tuż nad obrysem SWOJEGO
            // gniazda, czyli najbliższego w tej samej kolumnie poniżej — szukamy
            // go wprost, bo ogólne dopasowanie łapało czasem gniazdo wyjściowe
            // z drugiej strony panelu.
            let center = connectorCenterForDraw(module: module,
                                                connIndex: socketIdx,
                                                isOutput: false)
            let socketTop = center.y - UIMetrics.connectorHalf - UIMetrics.socketOuterMargin
            // Prześwit liczymy od PODSTAWY liter, nie od końca ogonka: inaczej
            // „Loop" (ogonek „p") siadałby o punkt wyżej niż „Clk" czy „Rst"
            // i cała kolumna opisów wyglądałaby na nierówną. Ogonek schodzi
            // w prześwit, którego i tak nie widać.
            let clearance = socketTop - 0.145 * lbl.fontSize
                - labelBaselineOffset(fontSize: lbl.fontSize)
            drawLabel(
                ctx, lbl,
                at: CGPoint(x: rect.minX + max(1.5, ui.inputs[socketIdx].xPt),
                            y: clearance),
                anchor: .topLeading
            )
        } else {
            return false
        }
        return true
    }

    /// MixFader, Mix4-1S, MixStereo.
    private func drawMixerLabel(_ ctx: GraphicsContext, _ lbl: BVTextLabel, _ panel: LabelPanel,
                                _ spot: LabelSpot) -> Bool
    {
        let (module, rect, ui) = (panel.module, panel.rect, panel.ui)
        if module.typeID == 161, lbl.text == "Pad",
           let button = ui.buttonsFlat.first(where: { $0.codeRef == 17 })
        {
            // MixFader: „Pad" opisuje przycisk obok, więc stoi tuż przy jego
            // lewej krawędzi i na jego osi — w źródle wisiał wyżej (YPos:6 przy
            // YPos:4 przycisku) i o ~2,4pt dalej, przez co czytał się jak osobny
            // napis nagłówka, a nie podpis tej kontrolki.
            let gap: CGFloat = 1.5
            drawLabel(
                ctx, lbl,
                at: CGPoint(
                    x: rect.minX + button.xPt - gap,
                    y: rect.minY + button.yPt + UIMetrics.buttonFlatHeight / 2
                ),
                anchor: .trailing
            )
        } else if module.typeID == 140, ["L", "R"].contains(lbl.text), lbl.xPt < 100,
                  let match = panel.aboveConnMatch(lbl)
        {
            // Mix4-1S: opisy wejść stereo należą do gniazda pod sobą. Pierwsza
            // para stoi przy lewej krawędzi modułu i jako jedyna wpadała w ogólną
            // regułę „napisy nad kolumną wejść wyrównaj do lewej" — cała czwórka
            // par liczy się teraz tak samo, każdy napis na osi swojego gniazda.
            let center = connectorCenterForDraw(module: module,
                                                connIndex: match.idx,
                                                isOutput: match.isOutput)
            drawLabel(
                ctx, lbl,
                at: CGPoint(x: center.x, y: spot.drawY - 1.0),
                anchor: .top
            )
        } else if module.typeID == 140, ["L", "R"].contains(lbl.text),
                  let vu = MiniVUDatabase.defs(forModuleID: module.typeID)
                  .min(by: { abs($0.xPt - lbl.xPt) < abs($1.xPt - lbl.xPt) }),
                  let socketIdx = ui.inputs.firstIndex(where: {
                      abs($0.xPt - lbl.xPt) < 5.0 && $0.yPt < lbl.yPt
                  })
        {
            // Mix4-1S: „L"/„R" nad wskaźnikami wyjścia dotykały ich górnej
            // krawędzi. Napis siada w środku wolnej przestrzeni między gniazdem
            // Chain nad nim a wskaźnikiem pod nim i stoi na osi wskaźnika.
            let socketCenter = connectorCenterForDraw(module: module,
                                                      connIndex: socketIdx,
                                                      isOutput: false)
            let socketBottom = socketCenter.y + UIMetrics.connectorHalf + UIMetrics.socketOuterMargin
            let vuTop = rect.minY + vu.yPt - UIMetrics.miniVUTopShift
            drawLabel(
                ctx, lbl,
                at: CGPoint(
                    x: rect.minX + vu.xPt + UIMetrics.miniVUWidth / 2,
                    y: labelTopCenteredInGap(top: socketBottom, bottom: vuTop, label: lbl)
                ),
                anchor: .top
            )
        } else if module.typeID == 48, Int(lbl.text) != nil,
                  let match = panel.aboveConnMatch(lbl)
        {
            // MixStereo: numery kanałów zachodziły na obrys swojego gniazda.
            // Wolnego miejsca jest tu dokładnie tyle, ile mierzy sama cyfra, więc
            // sadzamy ją pośrodku między dolną krawędzią nagłówka a górą gniazda.
            let center = connectorCenterForDraw(module: module,
                                                connIndex: match.idx,
                                                isOutput: match.isOutput)
            let socketTop = center.y - UIMetrics.connectorHalf - UIMetrics.socketOuterMargin
            drawLabel(
                ctx, lbl,
                at: CGPoint(
                    x: center.x,
                    y: labelTopCenteredInGap(top: rect.minY + PatchLayout.headerH,
                                             bottom: socketTop, label: lbl)
                ),
                anchor: .top
            )
        } else if module.typeID == 48, ["Main Out", "Master"].contains(lbl.text),
                  let knob = ui.knobs.first(where: { $0.type == .big })
        {
            // MixStereo: oba podpisy należą do gałki Main Out, więc stoją na jej
            // osi (BVerhue zapisał je jako lewą krawędź napisu — obydwa wypadały
            // wyraźnie w lewo). „Master" dodatkowo schodzi na środek przestrzeni
            // między tarczą a wskaźnikami, zamiast wisieć tuż pod gałką.
            var y = spot.drawY
            if lbl.text == "Master",
               let vuTopPt = MiniVUDatabase.defs(forModuleID: module.typeID).map(\.yPt).min()
            {
                let knobBottom = rect.minY + knob.yPt + knob.type.centerOffsetPt.y + knob.type.radiusPt
                let vuTop = rect.minY + vuTopPt - UIMetrics.miniVUTopShift
                y = labelTopCenteredInGap(top: knobBottom, bottom: vuTop, label: lbl)
            }
            drawLabel(
                ctx, lbl,
                at: CGPoint(x: rect.minX + knob.xPt + knob.type.centerOffsetPt.x, y: y),
                anchor: .top
            )
        } else {
            return false
        }
        return true
    }

    /// Korektory, filtry, PM Driver i DXRouter.
    private func drawFilterLabel(_ ctx: GraphicsContext, _ lbl: BVTextLabel, _ panel: LabelPanel,
                                 _ spot: LabelSpot) -> Bool
    {
        let (module, rect, ui) = (panel.module, panel.rect, panel.ui)
        if module.typeID == 33, lbl.text == "Mid",
           let line = ui.lines.first(where: { $0.id == 23 })
        {
            // Eq3Band: nagłówek sekcji jest wyśrodkowany na poziomej kresce pod nim.
            let centerX = rect.minX + line.xPt + line.lengthPt / 2
            drawLabel(
                ctx, lbl,
                at: CGPoint(x: centerX, y: spot.drawY),
                anchor: .top
            )
        } else if module.typeID == 33, ["Lo", "Lev"].contains(lbl.text),
                  let codeRef = lbl.text == "Lo" ? 0 : 4,
                  let knob = ui.knobs.first(where: { $0.codeRef == codeRef })
        {
            // Eq3Band: skrajne opisy korzystają z tej samej osi i odstępu od
            // potencjometru co Gain/Freq/Hi, mimo niższego YPos źródłowego „Lev".
            let rightX = labelRightEdgeAtKnob(knob)
            let topY = knobRowLabelTopY(ui: ui, label: lbl, knob: knob)
            drawLabel(
                ctx, lbl,
                at: CGPoint(x: rect.minX + rightX, y: rect.minY + topY),
                anchor: .topTrailing
            )
        } else if module.typeID == 103, lbl.text == "Lev",
                  let knob = ui.knobs.first(where: { $0.codeRef == 4 })
        {
            // EqPeak: Lev należy do tego samego rzędu co Freq/Gain/BW.
            let rightX = labelRightEdgeAtKnob(knob)
            let topY = knobRowLabelTopY(ui: ui, label: lbl, knob: knob)
            drawLabel(
                ctx, lbl,
                at: CGPoint(x: rect.minX + rightX, y: rect.minY + topY),
                anchor: .topTrailing
            )
        } else if module.typeID == 162, lbl.text == "Type",
                  let button = ui.buttonsFlat.first(where: { $0.codeRef == 5 })
        {
            drawLabel(
                ctx, lbl,
                at: CGPoint(x: rect.minX + button.xPt + button.widthPt / 2, y: spot.drawY),
                anchor: .top
            )
        } else if module.typeID == 35, lbl.text == "Type",
                  let selector = ui.partSelectors.first(where: { $0.id == 7 })
        {
            // PM Driver: napis opisuje cały ekran PartSelectora, więc jego oś
            // musi wynikać z faktycznie rysowanego prostokąta, nie z XPos tekstu.
            let centerX = partSelectorRect(selector, moduleTypeID: module.typeID, in: rect).midX
            drawLabel(
                ctx, lbl,
                at: CGPoint(x: centerX, y: spot.drawY),
                anchor: .top
            )
        } else if module.typeID == 35,
                  let codeRef = ["Embouchure": 1, "Stiffness": 0][lbl.text],
                  let knob = ui.knobs.first(where: { $0.codeRef == codeRef })
        {
            // PM Driver: oba napisy mają wspólną oś ze środkiem własnej gałki.
            let origin = knobOrigin(module: module, knob: knob)
            let centerX = rect.minX + origin.x + knob.type.centerOffsetPt.x
            drawLabel(
                ctx, lbl,
                at: CGPoint(x: centerX, y: spot.drawY),
                anchor: .top
            )
        } else if module.typeID == 162, lbl.text == "Lev",
                  let knob = ui.knobs.first(where: { $0.codeRef == 6 })
        {
            let rightX = labelRightEdgeAtKnob(knob)
            let topY = knobRowLabelTopY(ui: ui, label: lbl, knob: knob)
            drawLabel(
                ctx, lbl,
                at: CGPoint(x: rect.minX + rightX, y: rect.minY + topY),
                anchor: .topTrailing
            )
        } else if module.typeID == 102, lbl.text == "Type",
                  let button = ui.buttonsFlat.first(where: { $0.codeRef == 9 })
        {
            drawLabel(
                ctx, lbl,
                at: CGPoint(x: rect.minX + button.xPt + button.widthPt / 2, y: spot.drawY),
                anchor: .top
            )
        } else if module.typeID == 102, lbl.text == "Spread",
                  let knob = ui.knobs.first(where: { $0.codeRef == 5 })
        {
            let centerX = rect.minX + knob.xPt + knob.type.centerOffsetPt.x
            drawLabel(
                ctx, lbl,
                at: CGPoint(x: centerX, y: spot.drawY),
                anchor: .top
            )
        } else if module.typeID == 102, lbl.text == "FB",
                  let knob = ui.knobs.first(where: { $0.codeRef == 3 })
        {
            // FB siedzi bezpośrednio nad trójkątem resetu. Liczymy od widocznej
            // podstawy liter i zostawiamy tylko 0,2pt, żeby napis nie uciekał wysoko.
            let triangleTop = knobResetTriangleTopY(knobTopY: knob.yPt)
            let topY = triangleTop - 0.2 - visibleTextBottomOffset(lbl.text, fontSize: lbl.fontSize)
            let centerX = rect.minX + knob.xPt + knob.type.centerOffsetPt.x
            drawLabel(
                ctx, lbl,
                at: CGPoint(x: centerX, y: rect.minY + max(Self.labelTopFloor, topY)),
                anchor: .top
            )
        } else if module.typeID == 102, lbl.text == "Notch",
                  let field = ui.textFields.first(where: { $0.masterRef == 4 })
        {
            let centerX = rect.minX + field.xPt + field.widthPt / 2
            let topY = clampedLabelTop(labelTopClearing(above: field.yPt, label: lbl))
            drawLabel(
                ctx, lbl,
                at: CGPoint(x: centerX, y: rect.minY + topY),
                anchor: .top
            )
        } else if module.typeID == 92, lbl.text == "dB/Oct",
                  let button = ui.buttonsRadio.first(where: { $0.codeRef == 4 })
        {
            let buttonY = buttonRadioYPt(moduleTypeID: module.typeID, button: button, ui: ui)
            let rawWidth = max(button.buttonWidthPt, UIMetrics.buttonRadioMinWidth)
            let centerX = rect.minX + button.xPt + CGFloat(button.buttonCount) * rawWidth / 2
            let topY = buttonY - 0.2 - visibleTextBottomOffset(lbl.text, fontSize: lbl.fontSize)
            drawLabel(
                ctx, lbl,
                at: CGPoint(x: centerX, y: rect.minY + topY),
                anchor: .top
            )
        } else if module.typeID == 45, lbl.text == "Vowel navigator",
                  let leftLine = ui.lines.first(where: { $0.id == 16 }),
                  let rightLine = ui.lines.first(where: { $0.id == 25 })
        {
            let centerX = rect.minX + (leftLine.xPt + rightLine.xPt) / 2
            drawLabel(
                ctx, lbl,
                at: CGPoint(x: centerX, y: spot.drawY),
                anchor: .top
            )
        } else if module.typeID == 165, ["Feedback", "Algorithm"].contains(lbl.text),
                  let codeRef = lbl.text == "Feedback" ? 1 : 0,
                  let field = ui.textFields.first(where: { $0.masterRef == codeRef }),
                  let incDec = ui.incDecButtons.first(where: { $0.codeRef == codeRef })
        {
            // DXRouter: nagłówek opisuje cały zestaw sterujący — ekran LCD oraz
            // parę +/- — więc środek liczymy z obu elementów, nie z surowego XPos.
            let minX = min(field.xPt, incDec.xPt)
            let maxX = max(field.xPt + field.widthPt, incDec.xPt + UIMetrics.incDecHeight)
            let centerX = rect.minX + (minX + maxX) / 2
            drawLabel(
                ctx, lbl,
                at: CGPoint(x: centerX, y: spot.drawY),
                anchor: .top
            )
        } else {
            return false
        }
        return true
    }

    /// Operator.
    private func drawOperatorLabel(_ ctx: GraphicsContext, _ lbl: BVTextLabel, _ panel: LabelPanel,
                                   _ spot: LabelSpot) -> Bool
    {
        let (module, rect, ui) = (panel.module, panel.rect, panel.ui)
        if module.typeID == 180, lbl.xPt < 10,
           let codeRef = ["Pitch": 6, "Freq": 0, "Gate": 2,
                          "Note": 3, "AMod": 4, "Vel": 5][lbl.text],
           let input = ui.inputs.first(where: { $0.codeRef == codeRef })
        {
            // Warunek `lbl.xPt < 10` jest KONIECZNY: panel ma DWIE etykiety „Vel" —
            // tę z lewej kolumny (XPos:4 → 2.19pt) i tę nad ekranem przy RateScale
            // (ID:47, XPos:182 → 99.5pt). Bez niego obie trafiały na lewą krawędź,
            // jedna na drugą, a ekran przy RateScale zostawał BEZ podpisu.
            // Pozostałe nazwy z tej mapy występują w panelu tylko raz.
            // Operator: podpisy lewej kolumny muszą jednoznacznie wskazywać własne
            // gniazdo. PRAWDZIWA przyczyna, dla której trzy poprzednie tury (0.8 →
            // 0.3 → 0.1pt) nie dawały efektu: `anchor: .bottomLeading` wyrównuje
            // DOLNĄ KRAWĘDŹ PUDEŁKA WIERSZA (line box), a nie widoczną podstawę
            // liter. Przy condensed SF @4.92pt pudełko ma 7.0pt wysokości, ale
            // podstawa liter leży ~1.8pt NAD jego dolną krawędzią (zapas na ogonki
            // „g/q" + leading). Zmierzone na renderze niezależnie dla „Pitch" (1.79pt)
            // i „Note" (1.78pt) — więc margines 0.1pt dawał w rzeczywistości ~1.9pt
            // widocznego odstępu i napis wypadał w połowie drogi między gniazdami.
            // Kompensujemy tę niewidoczną przestrzeń, żeby `ownGap` znaczyło realny,
            // widoczny odstęp podstawy liter od krawędzi gniazda.
            // Litery z ogonkiem („q" w „Freq") schodzą wtedy o ~0.8pt niżej, ale stoją
            // na prawo od gniazda (gniazdo kończy się na 8.2pt, ogonek jest przy ~11pt),
            // więc nie ma kolizji.
            let leadingX = rect.minX + max(1.5, input.xPt)
            let lineBoxDescent: CGFloat = 1.8
            // 1.2pt (nie 0.7) — użytkownik ocenił poprzedni odstęp jako wciąż zbyt
            // ciasny (2026-08-12, piąta tura). `ownMargin = ownGap - lineBoxDescent`
            // sprawia, że `ownGap` to bezpośrednio WIDOCZNY odstęp (patrz wyprowadzenie
            // w komentarzu wyżej) — podnosimy go bez zmiany reszty wzoru.
            let ownGap: CGFloat = 1.2
            let ownMargin: CGFloat = ownGap - lineBoxDescent
            if lbl.text == "AMod",
               let field = ui.textFields.first(where: { $0.id == 55 })
            {
                // AMod opisuje parę gniazdo+ekran, ale gniazdo (yPt≈77.7) jest DALEKO
                // pod ekranem (yPt≈68.9) — licz odstęp od ekranu, tak jak inne opisy
                // liczą margines od swojego gniazda, żeby napis stał tuż nad ekranem,
                // nie osobno gdzieś między Note a ekranem.
                let frame = operatorTextFieldFrame(module: module, field: field)
                drawLabel(
                    ctx, lbl,
                    at: CGPoint(x: leadingX, y: rect.minY + frame.y - ownMargin),
                    anchor: .bottomLeading
                )
            } else {
                let center = connectorCenterForDraw(
                    module: module,
                    connIndex: ui.inputs.firstIndex(where: { $0.id == input.id }) ?? 0,
                    isOutput: false
                )
                drawLabel(
                    ctx, lbl,
                    at: CGPoint(x: leadingX, y: center.y - UIMetrics.connectorHalf - ownMargin),
                    anchor: .bottomLeading
                )
            }
        } else if module.typeID == 180, lbl.xPt >= 10, lbl.text == "RateScale",
                  let field = ui.textFields.first(where: { $0.masterRef == 7 }),
                  let button = ui.incDecButtons.first(where: { $0.codeRef == 7 })
        {
            // Keep the title on one line and center it over the complete group.
            let group = operatorIncDecGroupLayout(module: module, field: field, button: button)
            let labelY = rect.minY + labelTopClearing(
                above: group.topY,
                label: lbl
            )
            drawLabel(
                ctx, lbl, text: "Rate Scale",
                at: CGPoint(x: rect.minX + group.rightX, y: labelY),
                anchor: .topTrailing
            )
        } else if module.typeID == 180, lbl.xPt >= 10, lbl.text == "Vel",
                  let field = ui.textFields.first(where: { $0.masterRef == 6 }),
                  let button = ui.incDecButtons.first(where: { $0.codeRef == 6 })
        {
            // This is the upper Vel title, centered over its LCD and +/- pair.
            let group = operatorIncDecGroupLayout(module: module, field: field, button: button)
            let labelY = rect.minY + labelTopClearing(
                above: group.topY,
                label: lbl
            )
            drawLabel(
                ctx, lbl,
                at: CGPoint(x: rect.minX + group.centerX, y: labelY),
                anchor: .top
            )
        } else if module.typeID == 180, lbl.text == "Detune",
                  let field = ui.textFields.first(where: { $0.id == 38 }),
                  let button = ui.incDecButtons.first(where: { $0.codeRef == 5 })
        {
            // Keep Detune on the same label row as Coarse/Fine and center it
            // over its complete control group: the LCD and the vertical +/- pair.
            let group = operatorIncDecGroupLayout(module: module, field: field, button: button)
            drawLabel(
                ctx, lbl,
                at: CGPoint(
                    x: rect.minX + group.centerX,
                    y: operatorTopLabelRowY(ui: ui, rect: rect) ?? spot.drawY
                ),
                anchor: .top
            )
        } else if module.typeID == 180, lbl.text == "OutLev",
                  let field = ui.textFields.first(where: { $0.masterRef == 22 })
        {
            // OutLev: surowy XPos jest lewą krawędzią napisu, nie środkiem ekranu
            // pod nim — wyśrodkuj nad WŁASNYM ekranem, jak "Coarse"/"Fine" nad gałką
            // niżej (gałąź `aboveKnobMatch`).
            let centerX = rect.minX + field.xPt + field.widthPt / 2
            drawLabel(
                ctx, lbl,
                at: CGPoint(x: centerX, y: rect.minY + labelTopClearing(above: field.yPt, label: lbl)),
                anchor: .top
            )
        } else if module.typeID == 180,
                  ["R1", "L1", "R2", "L2", "R3", "L3", "R4", "L4",
                   "BrPoint", "L-Depth", "R-Depth", "Coarse", "Fine"].contains(lbl.text)
        {
            // Operator: osiem odczytów R/L ma być dokładnie pod własnymi nazwami.
            // Trzy opisy na dole kończą się zaś na prawej krawędzi ekranu poniżej;
            // dzięki temu BrPoint, L-Depth i R-Depth tworzą jeden spokojny wiersz.
            let envelopeRefs: [String: Int] = [
                "R1": 8, "L1": 9, "R2": 10, "L2": 11,
                "R3": 12, "L3": 13, "R4": 14, "L4": 15,
            ]
            let bottomFieldIDs: [String: Int] = ["BrPoint": 71, "L-Depth": 67, "R-Depth": 63]

            if let codeRef = envelopeRefs[lbl.text],
               let field = ui.textFields.first(where: { $0.masterRef == codeRef })
            {
                let frame = operatorTextFieldFrame(module: module, field: field)
                drawLabel(
                    ctx, lbl,
                    // Raise the complete R/L title row by one source pixel. The
                    // readouts below are centered between this row and the knobs.
                    at: CGPoint(x: rect.minX + frame.x + frame.width / 2,
                                y: rect.minY + 73.0 * PatchLayout.bverhuePixelScale),
                    anchor: .top
                )
            } else if let fieldID = bottomFieldIDs[lbl.text],
                      let field = ui.textFields.first(where: { $0.id == fieldID })
            {
                let frame = operatorTextFieldFrame(module: module, field: field)
                let labelY = operatorBottomLabelRowY(module: module, ui: ui, rect: rect)
                    ?? rect.minY + labelTopClearing(above: frame.y, label: lbl)
                drawLabel(
                    ctx, lbl,
                    // Opis jedzie razem ze swoim ekranem (ten zszedł niżej, żeby
                    // dolny rząd stał równo z „-Lin" i „+/−") — wspólna zasada
                    // `labelTopClearing` trzyma stały, widoczny odstęp nad ekranem
                    // zamiast sztywnego poziomu, który trzeba było korygować przy
                    // każdym ruchu ekranów.
                    at: CGPoint(x: rect.minX + frame.x + frame.width,
                                y: labelY),
                    anchor: .topTrailing
                )
            } else if let codeRef = ["Coarse": 3, "Fine": 4][lbl.text],
                      let knob = ui.knobs.first(where: { $0.codeRef == codeRef })
            {
                drawLabel(
                    ctx, lbl,
                    at: CGPoint(x: rect.minX + knob.xPt + knob.type.centerOffsetPt.x, y: spot.drawY),
                    anchor: .top
                )
            }
        } else {
            return false
        }
        return true
    }

    /// Podpisy ustawione na osi własnej kontrolki: DelayB, DlyStereo, Status, DrumSynth, „KBT",
    /// EnvMulti, LfoShpA, FltNord.
    private func drawCenteredLabel(_ ctx: GraphicsContext, _ lbl: BVTextLabel, _ panel: LabelPanel,
                                   _ spot: LabelSpot) -> Bool
    {
        let (module, rect, ui) = (panel.module, panel.rect, panel.ui)
        // DelayB (typeID:177): nagłówki "FB"/"Filter"/"Dry/Wet" wycentrowane
        // nad odpowiadającą gałką (BVerhue XPos nagłówka nie jest wyśrodkowany
        // względem gałki poniżej). "FB"/"Dry/Wet" → tylko główny potencjometr
        // (bez gałki modulacji pod nim); "Filter" → środek między HP i LP.
        if module.typeID == 177, ["FB", "Filter", "Dry/Wet"].contains(lbl.text),
           let centerX = {
               let codeRefs: [Int] = lbl.text == "FB" ? [1]
                   : lbl.text == "Filter" ? [2, 8] : [3]
               let matching = ui.knobs.filter { codeRefs.contains($0.codeRef) }
               guard !matching.isEmpty else { return nil as CGFloat? }
               let xs = matching.map { $0.xPt + $0.type.centerOffsetPt.x }
               return rect.minX + xs.reduce(0, +) / CGFloat(xs.count)
           }()
        {
            drawLabel(
                ctx, lbl,
                at: CGPoint(x: centerX, y: spot.drawY - 1.0),
                anchor: .top
            )
        } else if module.typeID == 182, lbl.text == "Filter",
                  let centerX = {
                      let filterRefs = Set([7, 10]) // LP i HP
                      let matching = ui.knobs.filter { filterRefs.contains($0.codeRef) }
                      guard matching.count == 2 else { return nil as CGFloat? }
                      return rect.minX + matching
                          .map { $0.xPt + $0.type.centerOffsetPt.x }
                          .reduce(0, +) / 2
                  }()
        {
            // DlyStereo: „Filter” jest nagłówkiem wspólnym dla pary LP/HP,
            // a nie podpisem wyłącznie lewego potencjometru.
            drawLabel(
                ctx, lbl,
                at: CGPoint(x: centerX, y: spot.drawY),
                anchor: .top
            )
        } else if module.typeID == 197,
                  let statusRef = ["Patch Active": 0, "Var. Active": 1, "Voice No.": 2][lbl.text],
                  let conn = ui.outputs.first(where: { $0.codeRef == statusRef })
        {
            // Status: BVerhue XPos nagłówków nie jest wyśrodkowany względem gniazd
            // poniżej — wycentruj każdą etykietę nad jej własnym gniazdem.
            let connHalf: CGFloat = 5.5 * (140.0 / 256.0)
            let centerX = rect.minX + conn.xPt + connHalf
            drawLabel(
                ctx, lbl,
                at: CGPoint(x: centerX, y: spot.drawY),
                anchor: .top
            )
        } else if module.typeID == 58,
                  ["Dcy", "Lev", "Freq", "Res", "Swp", "Amt", "Click", "Noise"].contains(lbl.text),
                  let knob = ui.knobs
                  .filter({ $0.type.isRotary && $0.yPt > lbl.yPt && $0.yPt - lbl.yPt < 18.0 })
                  .min(by: { abs($0.xPt - lbl.xPt) < abs($1.xPt - lbl.xPt) })
        {
            // Napisy parametrów DrumSynth były przesunięte w lewo względem gałek.
            // Każdy podpis dostaje środek własnego potencjometru, bez zmiany jego Y.
            let centerX = rect.minX + knob.xPt + knob.type.centerOffsetPt.x
            drawLabel(
                ctx, lbl,
                at: CGPoint(x: centerX, y: spot.drawY),
                anchor: .top
            )
        } else if lbl.text == "KBT", let kbt = kbtOwnButton(ui: ui, label: lbl) {
            // BVerhue zapisuje XPos etykiety jako LEWĄ krawędź napisu w swojej
            // szerokiej czcionce — przy naszej wąskiej „KBT" wypada wyraźnie w lewo
            // od środka własnego przycisku Off/On (LfoA/LfoB/LfoShpA/OscDual, filtry).
            // Wybór przycisku i strony → `kbtOwnButton`.
            let text = Text(lbl.text)
                .font(.system(size: lbl.fontSize, weight: .regular))
                .fontWidth(.condensed)
                .foregroundColor(theme.textLabel)
            switch kbt.placement {
            case let .above(topY):
                // Odstęp: anchor `.top` + realny prześwit liczony od WIDOCZNEGO dołu liter
                // (`labelTopClearing`), bo `.bottom` mierzy do dolnej krawędzi line-boxa
                // SwiftUI i dawał wyraźnie większy widoczny prześwit niż zamierzony.
                ctx.draw(
                    text,
                    at: CGPoint(x: rect.minX + kbt.button.xPt + kbt.button.widthPt / 2,
                                y: rect.minY + topY),
                    anchor: .top
                )
            case .leftOf:
                // Tuż przy lewej krawędzi przycisku (0.3pt, do 2026-08-20: 0.8pt),
                // wyśrodkowana na jego wysokości. Przycisk Off/On jest znacznie
                // szerszy niż napis "On"/"Off" wewnątrz niego (musi pomieścić
                // dłuższe "Off"), więc nawet przy dosunięciu do PRAWDZIWEJ krawędzi
                // widżetu zostaje widoczny odstęp do samego tekstu — dosuwamy więc
                // maksymalnie ciasno do krawędzi, żeby powiązanie było jednoznaczne.
                ctx.draw(
                    text,
                    at: CGPoint(x: rect.minX + kbt.button.xPt - 0.3,
                                y: rect.minY + kbt.button.yPt + UIMetrics.buttonFlatHeight / 2),
                    anchor: .trailing
                )
            }
        } else if module.typeID == 52, lbl.text == "Sustain",
                  let button = ui.buttonsFlat.first(where: { $0.codeRef == 9 })
        {
            // EnvMulti: „Sustain" opisuje przycisk L1/L2/L3/Trg pod sobą, ale nie da
            // się go nad nim wyśrodkować — napis jest szerszy od przycisku, a tuż po
            // prawej stoi ekran wykresu. Wyrównanie PRAWĄ krawędzią do prawej krawędzi
            // przycisku trzyma go w obrębie własnej kontrolki i z dala od ekranu.
            drawLabel(
                ctx, lbl,
                at: CGPoint(x: rect.minX + button.xPt + button.widthPt,
                            y: rect.minY + labelTopClearing(above: button.yPt, label: lbl)),
                anchor: .topTrailing
            )
        } else if module.typeID == 25, lbl.text == "Shape",
                  let knob = ui.knobs.first(where: { $0.codeRef == 5 })
        {
            // LfoShpA: „Shape" (XPos:119) opisuje gałkę Shape (XPos:121). Tak samo jak
            // przy „KBT" — XPos to lewa krawędź napisu w szerokiej czcionce oryginału,
            // więc przy naszej trzeba wyśrodkować na osi gałki.
            drawLabel(
                ctx, lbl,
                at: CGPoint(x: rect.minX + knob.xPt + knob.type.centerOffsetPt.x, y: spot.drawY),
                anchor: .top
            )
        } else if module.typeID == 51, lbl.text == "Freq" || lbl.text == "FM Lin" {
            // FltNord: „Freq" opisuje dużą gałkę odcięcia (CodeRef:0, XPos:79),
            // a „FM Lin" parę gniazdo (CodeRef:3, XPos:45) + gałka (CodeRef:7,
            // XPos:59) pod sobą. Oba stały na surowym XPos, czyli wyraźnie w lewo
            // od swoich elementów (XPos to lewa krawędź napisu w szerokiej
            // czcionce oryginału) — „Freq" lądowało obok nazwy modułu,
            // a „FM Lin" dotykało sąsiedniej etykiety „Pitch".
            let connHalf: CGFloat = 5.5 * (140.0 / 256.0)
            let centerX: CGFloat? = if lbl.text == "Freq" {
                ui.knobs.first { $0.codeRef == 0 }
                    .map { $0.xPt + $0.type.centerOffsetPt.x }
            } else if let socket = (ui.inputs + ui.outputs).first(where: { $0.codeRef == 3 }),
                      let knob = ui.knobs.first(where: { $0.codeRef == 7 })
            {
                ((socket.xPt + connHalf) + (knob.xPt + knob.type.centerOffsetPt.x)) / 2
            } else {
                nil
            }
            drawLabel(
                ctx, lbl,
                at: CGPoint(x: rect.minX + (centerX ?? lbl.xPt), y: spot.drawY),
                anchor: centerX == nil ? .topLeading : .top
            )
        } else {
            return false
        }
        return true
    }

    /// Napis przy ekranie, gałce, selektorze albo strzałce, którą opisuje — we wszystkich modułach.
    private func drawLabelByNeighbour(_ ctx: GraphicsContext, _ lbl: BVTextLabel, _ panel: LabelPanel,
                                      _ spot: LabelSpot) -> Bool
    {
        let (module, rect, ui) = (panel.module, panel.rect, panel.ui)
        if !spot.isBeside, let field = fieldRightOfLabel(ui: ui, label: lbl) {
            // Dosuń napis do ekranu po prawej (patrz `fieldRightOfLabel`). Gałąź musi
            // stać WYSOKO w łańcuchu — niżej przechwytywały te napisy ogólne reguły
            // „nad gniazdem"/„nad grupą" i dosunięcie nigdy nie dochodziło do skutku.
            drawLabel(
                ctx, lbl,
                at: CGPoint(x: rect.minX + field.xPt - 1.0,
                            y: rect.minY + field.yPt + UIMetrics.textFieldHeight / 2),
                anchor: .trailing
            )
        } else if !spot.isBeside, let field = fieldBelowLabel(ui: ui, label: lbl) {
            // Napis opisujący ekran POD sobą: wyśrodkuj go na ekranie i zostaw
            // prześwit liczony od WIDOCZNEGO dołu liter (dotąd „Shape" w OscShpA/
            // OscB siadał na ekranie i był względem niego przesunięty w lewo).
            // Pozycja ekranu przez `operatorTextFieldFrame` (nie surowy field.yPt) —
            // RndClkA/RndTrig przesuwają tam swój ekran w dół, żeby zrobić miejsce
            // etykiecie („Step"/„Prob" dotykały go inaczej); licząc od surowego
            // źródła prześwit wychodziłby tak, jakby ekran wcale się nie ruszył.
            let frame = operatorTextFieldFrame(module: module, field: field)
            drawLabel(
                ctx, lbl,
                at: CGPoint(x: rect.minX + frame.x + frame.width / 2,
                            y: rect.minY + clampedLabelTop(
                                labelTopClearing(above: frame.y, label: lbl)
                            )),
                anchor: .top
            )
        } else if module.typeID == 106, lbl.text == "Width",
                  let knob = ui.knobs.first(where: { $0.codeRef == 6 })
        {
            // OscNoise: „Width" to nazwa DUŻEJ gałki (na wyświetlaczu G2 mała to „Width M").
            // W oryginale napis stoi między nimi, a ogólna reguła niżej dosuwała go nad małą.
            drawLabel(
                ctx, lbl,
                at: CGPoint(x: rect.minX + knob.xPt + knob.type.centerOffsetPt.x,
                            y: rect.minY + clampedLabelTop(labelTopClearing(above: knob.yPt, label: lbl))),
                anchor: .top
            )
        } else if !spot.isBeside, let knob = knobRightOfLabel(ui: ui, label: lbl) {
            // Dosuń napis do gałki po prawej (patrz `knobRightOfLabel`). Wysokość
            // bierzemy Z GAŁKI, nie z własnego YPos etykiety: wtedy wszystkie opisy
            // jednego rzędu siadają równo (Eq3band „Lev" ma w źródle YPos niższy o
            // 7 Gen1px od „Gain"/„Freq", mimo że wszystkie trzy gałki stoją w linii),
            // a napis nie jest już podnoszony przez ogólną regułę „kontrolka pod
            // spodem" (to ona wypychała „Gain" aż na ekran nad nim).
            // …ale nie kosztem wejścia na to, co leży POD napisem: w LfoShpA „Rate"
            // stoi dokładnie nad dwoma gniazdami i przy wysokości wziętej z gałki
            // dotykało ich zejście litery. Sufit liczymy tak jak wszędzie indziej —
            // od widocznego dołu liter, ale WSPÓLNIE dla całego rzędu, żeby opisy
            // sąsiednich gałek stały na jednej linii (patrz `knobRowLabelTopY`).
            let rightX = labelRightEdgeAtKnob(knob)
            let topY = knobRowLabelTopY(ui: ui, label: lbl, knob: knob)
            let text = Text(lbl.text)
                .font(.system(size: lbl.fontSize, weight: .regular))
                .fontWidth(.condensed)
                .foregroundColor(theme.textLabel)
            // Gałka z gniazdem PRZYPIĘTYM do jej lewej krawędzi (w źródle łączy je
            // gruba kreska: LfoB/LfoShpA „Rate", FltNord „Res", FltComb/FltPhase „FB")
            // to jedna kontrolka — napis nad nią opisuje parę, więc siada na środku
            // GNIAZDA, nie przy krawędzi gałki. Mierzymy realną szerokość napisu:
            // wyśrodkowanie ma sens tylko dopóki nie wsuwa liter na gałkę.
            let textWidth = labelWidth(lbl.text, fontSize: lbl.fontSize)
            let connHalf: CGFloat = 5.5 * (140.0 / 256.0)
            // Lewa krawędź TARCZY gałki (nie widżetu — ten jest szerszy o ~1pt).
            let dialLeftX = knob.xPt + knob.type.centerOffsetPt.x - knob.type.radiusPt
            let pairedSocket: BVConnector? = panel.allConnectors.first { conn in
                let gapToKnob: CGFloat = knob.xPt - (conn.xPt + 2 * connHalf)
                let centerX: CGFloat = conn.xPt + connHalf
                return conn.yPt > lbl.yPt + 1.5
                    && gapToKnob >= 0 && gapToKnob < 4.0
                    && centerX + textWidth / 2 <= dialLeftX - 0.3
            }
            if let socket = pairedSocket {
                ctx.draw(text, at: CGPoint(x: rect.minX + socket.xPt + connHalf, y: rect.minY + topY),
                         anchor: .top)
            } else {
                ctx.draw(text, at: CGPoint(x: rect.minX + rightX, y: rect.minY + topY), anchor: .topTrailing)
            }
        } else if !spot.isBeside, let selector = selectorBelowLabel(ui: ui, label: lbl) {
            // Napis opisujący ekranik-selektor POD sobą (EnvADDSR „Shape", DelayA
            // „Range", Reverb „Type"): ta sama zasada co przy ekranach tekstowych —
            // wyśrodkuj na ekranie i zostaw prześwit liczony od WIDOCZNEGO dołu
            // liter. Gałąź stoi PO `knobRightOfLabel`, bo w modułach obwiedni opis
            // gałki „A" ma przypadkiem pod sobą ekranik Log/Lin — należy do gałki
            // obok, nie do niego.
            drawLabel(
                ctx, lbl,
                at: CGPoint(x: rect.minX + selector.xPt + selector.widthPt / 2,
                            y: rect.minY + clampedLabelTop(
                                labelTopClearing(above: selector.yPt, label: lbl)
                            )),
                anchor: .top
            )
        } else if let arrow = resetArrowLeftOf(ui: ui, label: lbl) {
            // Napis tuż ZA strzałką resetu/wyzwalania (Symbol „Trig 1"): LfoB „Rst",
            // ClkGen „Reset", OscB/OscDual/OscShpA/OscShpB „Sync", liczniki „Clk".
            // W źródle odstęp za grotem jest wymierzony dla szerokiej czcionki
            // oryginału; przy naszej wąskiej napis wygląda na oderwany od strzałki.
            drawLabel(
                ctx, lbl,
                at: CGPoint(x: rect.minX + arrow.xPt + arrow.widthPt + 0.6, y: spot.drawY),
                anchor: spot.isBeside ? .leading : .topLeading
            )
        } else {
            return false
        }
        return true
    }

    /// OscDual, OscShpB, OscPerc, OscString oraz „Dry/Wet" pogłosu i opóźnień.
    private func drawOscillatorLabel(_ ctx: GraphicsContext, _ lbl: BVTextLabel, _ panel: LabelPanel,
                                     _ spot: LabelSpot) -> Bool
    {
        let (module, rect, ui) = (panel.module, panel.rect, panel.ui)
        if module.typeID == 164,
           let codeRef: Int = {
               switch lbl.text {
               case "PW": 11
               case "Phase": 8
               case "Sub": 9
               case "Lvl": lbl.yPt < 20 ? 5 : 7
               default: nil
               }
           }(),
           let knob = ui.knobs.first(where: { $0.codeRef == codeRef })
        {
            // OscDual: BVerhue zapisuje XPos jako lewą krawędź podpisu, przez co
            // PW, dwa Lvl, Phase i Sub nie licują się z własnymi gałkami. Dwa Lvl
            // rozróżnia ich wiersz — górny opisuje CodeRef 5, dolny CodeRef 7.
            // (PW=11/Phase=8 poprawione 2026-08-11 — pomylone z numerem ID gałki
            // w źródłowym .txt zamiast jej CodeRef, więc centrowały złą gałkę.)
            let centerX = rect.minX + knob.xPt + knob.type.centerOffsetPt.x
            drawLabel(
                ctx, lbl,
                at: CGPoint(x: centerX, y: spot.drawY),
                anchor: .top
            )
        } else if module.typeID == 8, lbl.text == "Shape", lbl.yPt < 10,
                  let field = ui.textFields.first(where: { $0.masterRef == 6 })
        {
            // OscShpB: opis "Shape" nad ekranem "50%" ma w źródle XPos tuż za
            // sąsiednim wyświetlaczem "+0 +0" po lewej (2px odstępu) — o wiele
            // bliżej NIEWŁAŚCIWEGO ekranu niż własnego, 26px dalej w prawo.
            // Wyrównaj do prawej krawędzi z małym odstępem od WŁASNEGO ekranu.
            // Pionowo: do PODSTAWY obu ekranów LCD (nie do surowego YPos etykiety,
            // które wypadało w połowie ich wysokości) — ten sam punkt odniesienia
            // co pole "50%" po wyrównaniu jego YPos do "+0 +0" w operatorTextFieldFrame.
            let frame = operatorTextFieldFrame(module: module, field: field)
            let baseY = rect.minY + frame.y + UIMetrics.textFieldHeight
            drawLabel(
                ctx, lbl,
                at: CGPoint(x: rect.minX + field.xPt - 1.5, y: baseY),
                anchor: .bottomTrailing
            )
        } else if module.typeID == 8, lbl.text == "Shape", lbl.yPt >= 10,
                  let input = ui.inputs.first(where: { $0.codeRef == 4 })
        {
            // OscShpB: drugi napis "Shape" (modulacja ShapeMod) opisuje parę
            // gniazdo+gałka (Input CodeRef:4, Knob CodeRef:7) — w źródle miał XPos
            // wsunięty w lewo, pod przycisk "FM Lin" i sąsiednią gałkę FmAmount.
            // Wyśrodkowanie na samej gałce (2026-08-11, pierwsza próba) wypadło
            // za daleko w prawo i weszło na jej obrys — wyśrodkuj na czerwonym
            // gnieździe wejściowym po lewej, tak jak wskazał użytkownik.
            let connHalf: CGFloat = 5.5 * (140.0 / 256.0)
            let centerX = rect.minX + input.xPt + connHalf
            drawLabel(
                ctx, lbl,
                at: CGPoint(x: centerX, y: spot.drawY),
                anchor: .top
            )
        } else if module.typeID == 196,
                  let codeRef = ["Cent": 1, "Dcy": 5, "Click": 6][lbl.text],
                  let knob = ui.knobs.first(where: { $0.codeRef == codeRef }),
                  let dcyLabel = ui.textLabels.first(where: { $0.text == "Dcy" })
        {
            // OscPerc: źródłowy napis „Cent” ma YPos o 4 px wyżej niż „Dcy” i
            // „Click”, mimo że wszystkie trzy opisują jeden rząd gałek. Zachowaj
            // wiersz Dcy jako wspólną bazę i wyśrodkuj każdy napis na jego gałce.
            // Cały wiersz podnosi się o tyle, ile potrzebuje najciaśniejszy z nich —
            // „Cent” stoi nad gałką Reset/medium, więc musi zrobić miejsce trójkątowi.
            let dcyTextBottom = dcyLabel.yPt + dcyLabel.fontSize
            let dcyShiftUp: CGFloat = dcyTextBottom > PatchLayout.headerH - 1.0 ? 1.0 : 0.0
            let rowY = ["Cent", "Dcy", "Click"]
                .compactMap { name in ui.textLabels.first { $0.text == name } }
                .reduce(max(1.5, dcyLabel.yPt - dcyShiftUp)) { acc, l in
                    labelTopClearingResetTriangle(acc, ui: ui, label: l)
                }
            let commonY = rect.minY + max(0.7, rowY)
            let centerX = rect.minX + knob.xPt + knob.type.centerOffsetPt.x
            drawLabel(
                ctx, lbl,
                at: CGPoint(x: centerX, y: commonY),
                anchor: .top
            )
        } else if module.typeID == 13,
                  let codeRef = ["Cent": 1, "Decay": 5, "Damp": 6][lbl.text],
                  let knob = ui.knobs.first(where: { $0.codeRef == codeRef }),
                  let decayLabel = ui.textLabels.first(where: { $0.text == "Decay" })
        {
            // OscString: Cent ma w źródle wyższy YPos niż Decay/Damp, mimo że
            // opisuje ten sam wiersz gałek. Wspólną bazą jest Decay; każdy napis
            // centrujemy na gałce odpowiadającej własnemu CodeRef.
            // Wspólny wiersz Cent/Decay/Damp musi zostawić przerwę nad trójkątem
            // resetu Cent. Oryginał ma osobne pozycje Y, ale w naszym większym
            // kroju bez tej korekty dolna część „Cent” dotykała trójkąta.
            let labelGap = 3 * PatchLayout.bverhuePixelScale
            let rowY = ["Cent", "Decay", "Damp"]
                .compactMap { name in ui.textLabels.first { $0.text == name } }
                .reduce(decayLabel.yPt - labelGap) { acc, l in
                    labelTopClearingResetTriangle(acc, ui: ui, label: l)
                }
            let commonY = rect.minY + max(0.7, rowY)
            let centerX = rect.minX + knob.xPt + knob.type.centerOffsetPt.x
            drawLabel(
                ctx, lbl,
                at: CGPoint(x: centerX, y: commonY),
                anchor: .top
            )
        } else if lbl.text == "Dry/Wet",
                  let dryWetRef = [12: 2, 176: 3, 182: 8][module.typeID],
                  let knob = ui.knobs.first(where: { $0.codeRef == dryWetRef })
        {
            // Reverb (12), DelayA (176) i DlyStereo (182): BVerhue XPos etykiety
            // "Dry/Wet" nie jest wyśrodkowany względem swojej gałki — wycentruj
            // tekst na osi właściwego potencjometru.
            let centerX = rect.minX + knob.xPt + knob.type.centerOffsetPt.x
            drawLabel(
                ctx, lbl,
                at: CGPoint(x: centerX, y: spot.drawY),
                anchor: .top
            )
        } else {
            return false
        }
        return true
    }

    /// NoteDet, Glide, ClkDiv, ClkGen, LevMod, Keyboard.
    private func drawDisplayLabel(_ ctx: GraphicsContext, _ lbl: BVTextLabel, _ panel: LabelPanel,
                                  _ spot: LabelSpot) -> Bool
    {
        let (module, rect, ui) = (panel.module, panel.rect, panel.ui)
        if module.typeID == 156, lbl.text == "Note",
           let field = ui.textFields.first
        {
            // NoteDet: "Note" wyśrodkowane nad wyświetlaczem tekstowym (oś pionowa
            // ekranu), nie na surowym XPos etykiety z BVerhue.
            let centerX = rect.minX + field.xPt + field.widthPt / 2
            drawLabel(
                ctx, lbl,
                at: CGPoint(x: centerX, y: spot.drawY),
                anchor: .top
            )
        } else if module.typeID == 158, lbl.text == "Time",
                  let field = ui.textFields.first(where: { $0.masterRef == 0 })
        {
            // Glide: "Time" wyśrodkowane nad wyświetlaczem tekstowym (oś pionowa
            // ekranu), nie na surowym XPos etykiety z BVerhue.
            let centerX = rect.minX + field.xPt + field.widthPt / 2
            drawLabel(
                ctx, lbl,
                at: CGPoint(x: centerX, y: spot.drawY),
                anchor: .top
            )
        } else if module.typeID == 69, lbl.text == "Divider",
                  let field = ui.textFields.first(where: { $0.masterRef == 0 })
        {
            // ClkDiv (Logic): "Divider" wyrównane do prawej krawędzi wyświetlacza
            // LCD poniżej, nie na surowym XPos etykiety z BVerhue (nie licuje się).
            let rightEdge = rect.minX + field.xPt + field.widthPt
            drawLabel(
                ctx, lbl,
                at: CGPoint(x: rightEdge, y: spot.drawY),
                anchor: .topTrailing
            )
        } else if module.typeID == 68,
                  let codeRef = ["Clk Active": 2, "1/96": 0, "1/16": 1, "Sync": 3][lbl.text],
                  let conn = ui.outputs.first(where: { $0.codeRef == codeRef })
        {
            // ClkGen: cztery etykiety opisują pionową kolumnę gniazd Logic po prawej
            // stronie modułu — BVerhue XPos każdej zostawia inny odstęp od własnego
            // gniazda (192/220/222/216 dla gniazda przy stałym 240), co dawało
            // nierówne wyrównanie i "Sync" nachodzące na "1/96". Wyrównaj wszystkie
            // do wspólnej prawej krawędzi tuż przed WŁASNYM gniazdem, wyśrodkowane
            // pionowo na jego środku.
            let connHalf: CGFloat = 5.5 * (140.0 / 256.0)
            let leftEdge = rect.minX + conn.xPt
            let centerY = rect.minY + conn.yPt + connHalf
            drawLabel(
                ctx, lbl,
                at: CGPoint(x: leftEdge - 2.0, y: centerY),
                anchor: .trailing
            )
        } else if module.typeID == 117, lbl.text == "Mod depth" || lbl.text == "AM",
                  let centerX = {
                      // LevMod: "AM" → wycentruj na gałce CodeRef:1 ("Reset") poniżej.
                      if lbl.text == "AM" {
                          guard let knob = ui.knobs.first(where: { $0.codeRef == 1 }) else { return nil as CGFloat? }
                          return rect.minX + knob.xPt + knob.type.centerOffsetPt.x
                      }
                      // "Mod depth" → wycentruj na środku między gniazdem (CodeRef:2)
                      // i gałką (CodeRef:0) — opisuje oba razem.
                      guard let knob = ui.knobs.first(where: { $0.codeRef == 0 }) else { return nil as CGFloat? }
                      let knobCenter = knob.xPt + knob.type.centerOffsetPt.x
                      guard let conn = ui.inputs.first(where: { $0.codeRef == 2 }) else {
                          return rect.minX + knobCenter
                      }
                      let connHalf: CGFloat = 5.5 * (140.0 / 256.0)
                      let connCenter = conn.xPt + connHalf
                      return rect.minX + (knobCenter + connCenter) / 2
                  }()
        {
            drawLabel(
                ctx, lbl,
                at: CGPoint(x: centerX, y: spot.drawY - 1.0),
                anchor: .top
            )
        } else if module.typeID == 1, lbl.text == "Velocity",
                  let leftLine = ui.lines.first(where: { $0.id == 14 }),
                  let rightLine = ui.lines.first(where: { $0.id == 13 })
        {
            // Keyboard: "Velocity" siedzi w luce między dwiema natywnymi kreskami
            // BVerhue (ID:14 z lewej, ID:13 z prawej) — wyśrodkuj dokładnie na tej luce
            // zamiast na którymkolwiek z sąsiadujących gniazd (Lin/Exp), inaczej tekst
            // nachodzi na jedną z kresek.
            let gapMinX = leftLine.xPt + leftLine.lengthPt
            let gapMaxX = rightLine.xPt
            let centerX = rect.minX + (gapMinX + gapMaxX) / 2
            drawLabel(
                ctx, lbl,
                at: CGPoint(x: centerX, y: spot.drawY - 2.0),
                anchor: .top
            )
        } else {
            return false
        }
        return true
    }

    /// Reguły ogólne: napis nad gniazdem, grupą gniazd, przyciskami albo gałką; w ostateczności
    /// miejsce z definicji panelu.
    private func drawPlainLabel(_ ctx: GraphicsContext, _ lbl: BVTextLabel, _ panel: LabelPanel, _ spot: LabelSpot) {
        let (module, rect, ui) = (panel.module, panel.rect, panel.ui)
        // Wykryj grupowy nagłówek: gdy spot.aboveConn znalazło gniazdo i w tej samej linii Y
        // są inne gniazda w promieniu 15 pt od etykiety → wycentruj na środku grupy.
        // Podkreślenie rysowane tylko pod dolną etykietą (blisko wiersza gniazd, odległość Y < 8 pt).
        // WHITELIST typeID: aktywne tylko dla jawnie wymienionych modułów.
        // typeID 30 = Device ("Global Wheels" nad gniazdami 1 i 2)
        let connGroupModules: Set = [30]
        let aboveConnGroup: (centerX: CGFloat, lineMinX: CGFloat, lineMaxX: CGFloat, drawLine: Bool)? = {
            guard connGroupModules.contains(module.typeID) else { return nil }
            guard let match = spot.aboveConn else { return nil }
            let matchY = match.conn.yPt
            let nearby = panel.indexedConns.filter {
                abs($0.conn.yPt - matchY) < 2.0 && abs($0.conn.xPt - lbl.xPt) < 15.0
            }
            guard nearby.count >= 2 else { return nil }
            let xs = nearby.map(\.conn.xPt)
            let minX = xs.min()!, maxX = xs.max()!
            // Środek gniazda = xPt + half (BVerhue XPos = lewy-górny róg widżetu 11×11 Gen1px)
            let connHalf: CGFloat = 5.5 * (140.0 / 256.0) // ≈ 3.008 pt
            let drawLine = (matchY - lbl.yPt) < 8.0
            return (
                centerX: rect.minX + (minX + maxX) / 2 + connHalf,
                lineMinX: rect.minX + minX,
                lineMaxX: rect.minX + maxX + 2 * connHalf,
                drawLine: drawLine
            )
        }()

        // Etykieta powyżej grupy radio-buttonów → centerX pary buttonów pod etykietą.
        // Algorytm: znajdź indeks najbliższego buttona, wycentruj na parze [idx, idx+1].
        // Np. "In" nad btn1-2, "Bus" nad btn3-4 w module 2-In.
        let aboveRadioCenterX: CGFloat? = {
            guard let btn = ui.buttonsRadio.first(where: {
                $0.yPt > lbl.yPt + 1.5
                    && lbl.xPt >= $0.xPt - 2.0
                    && lbl.xPt <= $0.xPt + CGFloat($0.buttonCount) * $0.buttonWidthPt + 2.0
            }) else { return nil }
            // Indeks buttona najbliższego xPt etykiety (clamped do [0, count-2])
            let rawIdx = Int((lbl.xPt - btn.xPt) / btn.buttonWidthPt)
            let idx = max(0, min(btn.buttonCount - 2, rawIdx))
            let c0 = btn.xPt + (CGFloat(idx) + 0.5) * btn.buttonWidthPt
            let c1 = btn.xPt + (CGFloat(idx + 1) + 0.5) * btn.buttonWidthPt
            return (c0 + c1) / 2
        }()

        if let group = aboveConnGroup {
            // Grupowy nagłówek: wycentrowany na środku grupy gniazd
            drawLabel(
                ctx, lbl,
                at: CGPoint(x: group.centerX, y: spot.drawY - 1.0),
                anchor: .top
            )
            // Podkreślenie pod dolną etykietą (bliżej wiersza gniazd)
            if group.drawLine {
                let lineY = spot.drawY - 1.0 + lbl.fontSize + 1.0
                var underline = Path()
                underline.move(to: CGPoint(x: group.lineMinX, y: lineY))
                underline.addLine(to: CGPoint(x: group.lineMaxX, y: lineY))
                ctx.stroke(underline, with: .color(theme.textLabel.opacity(0.6)), lineWidth: 0.5)
            }
        } else if !spot.isBeside, let match = spot.aboveConn {
            // `!spot.isBeside` (2026-08-20): etykieta stojąca OBOK gniazda w swoim wierszu
            // opisuje właśnie je, a nie gniazdo z wiersza NIŻEJ, które przypadkiem ma
            // podobny X. Bez tego warunku „A" w RndPattern wjeżdżało na własne gniazdo:
            // Y brało ze swojego (wiersz górny), a X ze środka gniazda „B" pod spodem.
            // Skan 168 modułów: dotyczy 9 etykiet (In, Rst, Chain, L/R, A, Clk) i w
            // każdej z nich opisywane jest gniazdo obok.
            // Centrowanie poziome na gniazdo — X z canvas; Y oryginalne BVerhue
            var connCenter = connectorCenterForDraw(module: module,
                                                    connIndex: match.idx,
                                                    isOutput: match.isOutput)
            // Nazwy nad wejściami stojącymi przy LEWEJ krawędzi nie mogą być
            // centrowane niezależnie na każdym gnieździe. Krótsze napisy dostawały
            // wtedy mniejszy margines od ramki (np. Operator „AMod”), mimo że
            // wszystkie opisują pionową kolumnę wejść. Wspólna oś prowadząca jest
            // zgodna z XPos:4 z paneli Clavii i obejmuje każdy taki moduł.
            if !match.isOutput, match.conn.xPt <= 2.5 {
                let leadingX = rect.minX + max(1.5, match.conn.xPt)
                drawLabel(
                    ctx, lbl,
                    at: CGPoint(x: leadingX, y: spot.drawY - 1.0),
                    anchor: .topLeading
                )
                return
            }
            // Gdy gniazdo leży tuż przy lewej krawędzi modułu (np. LevScaler "Note"
            // nad Input przy XPos:4), wyśrodkowanie na jego środku wypycha tekst na
            // samą krawędź albo poza nią — im dłuższa etykieta, tym gorzej (dotyczy
            // wielu modułów, nie tylko LevScaler). Oszacuj połowę szerokości tekstu
            // (kondensowany font ≈0.52×fontSize na znak) i nie pozwól środkowi zejść
            // poniżej tej połowy + mały margines od ramki modułu.
            let estHalfWidth = 0.52 * lbl.fontSize * CGFloat(lbl.text.count) / 2
            let minCenterX = rect.minX + estHalfWidth + 1.5
            connCenter.x = max(connCenter.x, minCenterX)
            // Podpis lamany na dwa wiersze ma zachowac DOKLADNIE odstepy ze zrodla —
            // wspolny przeswit 1pt podnosil oba jego wiersze ponad pozycje wyliczona
            // przez galaz `spot.keepsCompoundLabelSpacing` (RndPattern „Step/ Prob").
            // "Env" (rodzina modułów obwiedni: EnvADSR/ADR/AHD/Multi) opisuje WŁASNE
            // gniazdo Output tuż pod sobą z wygodnym natywnym odstępem (~5pt BVerhue)
            // — dodatkowy 1pt przeswit tej gałęzi (dostrojony do ciasnych etykiet typu
            // In/Rst/Chain) tylko oddalał napis od gniazda i zbliżał go do ekranu nad nim.
            let clearance: CGFloat = (spot.keepsCompoundLabelSpacing || (lbl.text == "Env" && match.isOutput)) ? 0 : 1.0
            drawLabel(
                ctx, lbl,
                at: CGPoint(x: connCenter.x, y: spot.drawY - clearance),
                anchor: .top
            )
        } else if let cx = aboveRadioCenterX {
            // Centrowanie na parę buttonów; -1pt offset dla clearance.
            // 2-In/2-Out/Fx-In: "In"/"Bus"/"Out"/"Fx" mają BVerhue YPos:2 (tuż w
            // nagłówku, ~1.1pt), a `spot.drawY` tej gałęzi wewnątrz-nagłówkowej dociska
            // je już do ~0.7pt (kolizja z ButtonRadio poniżej) — dodatkowe -1pt tutaj
            // spycha je NA UJEMNĄ współrzędną (nad górną krawędź modułu = dotyka/
            // przebija ramkę). Mała podłoga (0.3pt, ta sama stała co przy kolizji z
            // kontrolką w gałęzi "wewnątrz nagłówka" wyżej) chroni tylko przed tym
            // przypadkiem — nie może zderzyć osobnych wierszy etykiet, bo uruchamia
            // się wyłącznie gdy wynik i tak wypadłby blisko/poza górną krawędzią.
            let y = max(spot.drawY - 1.0, rect.minY + 0.3)
            drawLabel(
                ctx, lbl,
                at: CGPoint(x: rect.minX + cx, y: y),
                anchor: .top
            )
        } else if !spot.isBeside, let rightConn = panel.nearbyRightSocket(lbl) {
            // Skrajne prawe gniazdo (patrz komentarz przy nearbyRightSocket) — zamiast
            // surowego XPos (który wypycha tekst poza moduł), kończymy tekst równo z
            // prawą krawędzią tego gniazda.
            let connHalf: CGFloat = 5.5 * (140.0 / 256.0)
            let connRightEdge = rect.minX + rightConn.xPt + 2 * connHalf
            // Jeśli inna etykieta w TYM SAMYM wierszu trafia w aboveConnMatch (rysowana
            // z przesunięciem -1pt), dopasuj się do jej linii; w przeciwnym razie zostaw
            // Y bez zmian (np. Status "Voice No." — żadna etykieta w wierszu tego nie robi,
            // więc zmiana wprowadziłaby NOWĄ niespójność zamiast ją naprawić).
            let rowAligns = ui.textLabels.contains(where: {
                abs($0.yPt - lbl.yPt) < 1.5 && panel.aboveConnMatch($0) != nil
            })
            drawLabel(
                ctx, lbl,
                at: CGPoint(x: connRightEdge, y: spot.drawY - (rowAligns ? 1.0 : 0.0)),
                anchor: .topTrailing
            )
        } else if let rightConn = panel.numericLabelOverlappingRightSocket(lbl) {
            // Liczby opisujące gniazda (DXRouter „1” i podobne) kończą się z
            // minimalnym, stałym światłem przed obrysem zamiast go dotykać i są
            // pionowo wyśrodkowane na rzeczywistym środku tego gniazda.
            let connHalf: CGFloat = 5.5 * (140.0 / 256.0)
            drawLabel(
                ctx, lbl,
                at: CGPoint(
                    x: rect.minX + rightConn.xPt - 0.5,
                    y: rect.minY + rightConn.yPt + connHalf
                ),
                anchor: .trailing
            )
        } else if !spot.isBeside, let knob = aboveKnobMatch(lbl, ui: ui) {
            // Etykieta nad gałką bez dedykowanej obsługi modułu (np. OscPM/OscA
            // "Cent") — BVerhue zapisuje XPos jako lewą krawędź napisu, nie środek
            // gałki pod nim, więc bez tego tekst wygląda na przesunięty w lewo.
            let centerX = rect.minX + knob.xPt + knob.type.centerOffsetPt.x
            drawLabel(
                ctx, lbl,
                at: CGPoint(x: centerX, y: spot.drawY),
                anchor: .top
            )
        } else {
            // DelayB (typeID:177): "HP"/"LP" leżą tuż przy swojej gałce —
            // dosuń je odrobinę bliżej (BVerhue XPos zostawia zbyt duży odstęp).
            var startX = rect.minX + lbl.xPt
            if module.typeID == 177, lbl.text == "HP" || lbl.text == "LP" { startX += 2.5 }
            // RndPattern: „A"/„B" opisują gniazda modulacji tej samej kolumny —
            // oba wejścia mają IDENTYCZNY XPos w źródle, ale same etykiety różnią
            // się o pół punktu (BVerhue), więc stały jedna pod drugą niedokładnie.
            // Wymuś wspólny X (mniejszy z dwóch), żeby litery stanęły w jednej osi.
            if module.typeID == 208, lbl.text == "A" || lbl.text == "B",
               let sharedX = ui.textLabels.filter({ $0.text == "A" || $0.text == "B" })
               .map(\.xPt).min()
            {
                startX = rect.minX + sharedX
            }
            drawLabel(
                ctx, lbl,
                at: CGPoint(x: startX, y: spot.drawY),
                anchor: spot.isBeside ? .leading : .topLeading
            )
        }
    }
}
