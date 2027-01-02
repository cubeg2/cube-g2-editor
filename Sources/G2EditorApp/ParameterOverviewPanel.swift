// ParameterOverviewPanel.swift
// Wszystkie 120 przypisań stron parametrów w jednym pływającym oknie.
// Układ i przełączniki są oparte na Knob Floater Overview oryginalnej Clavii;
// kontrolki zachowują współczesną optykę `ParameterPagesPanel`.
//
// Pole = Knob Floater Overview Group: nazwa modułu (55 × 15, u nas wyśrodkowana
// względem ekranu — oryginał pisze ją do lewej) i pod nią
// ekran Knob Floater Knob View w trybie `EDisplay = 1`, czyli **sama nazwa
// parametru, bez wartości**. Wartość widać w oknie Parameter Pages. Odstępstwo od
// oryginału: przycisk **Values** podmienia nazwy na bieżące wartości (domyślnie
// wyłączony — widok zostaje klasyczny).

import G2Core
import G2EditorCore
import SwiftUI
import UniformTypeIdentifiers

private enum ParameterOverviewMetrics {
    /// 765 pt to pięć grup i rząd przycisków Clavii; +22 pt to nasz rząd Auto Assign.
    static let contentSize = CGSize(width: 530, height: 787)
    static let groupSpacing: CGFloat = 4
    static let groupPadding: CGFloat = 3
    static let rowSpacing: CGFloat = 2
    /// Osiem kolumn plus numer rzędu wypełnia dokładnie 504 pt wnętrza grupy;
    /// ekran zajmuje całą kolumnę, więc odstęp między ekranami to same `cellSpacing`.
    static let cellWidth: CGFloat = 58.375
    static let cellSpacing: CGFloat = 3
    static let cellHeight: CGFloat = 38
    static let displayWidth = cellWidth
    static let displayHeight: CGFloat = 21
    static let moduleNameHeight: CGFloat = 16
    static let labelWidth: CGFloat = 13
    static let labelFont = PanelTypography.label
    static let displayFont: CGFloat = 10
    static let buttonHeight: CGFloat = 18
}

/// Pełna mapa piętnastu stron i 120 gałek. Kliknięcie pola ustawia tę stronę jako
/// aktywną w zwykłym oknie Parameter Pages, tak aby oba okna zawsze wskazywały ten sam cel.
struct ParameterOverviewPanel: View {
    @Bindable var state: PatchState
    @State private var showsButtons = false
    @State private var showsMidi = false
    /// Ekrany pokazują wartości zamiast nazw (nasze rozszerzenie; domyślnie klasyczne nazwy).
    @AppStorage("parameterOverviewShowsValues") private var showsValues = false
    /// Gałki zaznaczone do skasowania (⌘-klik, Shift + przeciąganie) — nasze rozszerzenie.
    @State private var selection: Set<Int> = []
    /// Ramki ekranów w układzie okna — warstwa zaznaczania zamienia na nie punkt myszy.
    @State private var cellFrames: [Int: CGRect] = [:]
    /// ⌘ albo Shift wciśnięte — ekrany przestają być przeciągalne, żeby przeciąganie zaznaczało,
    /// a nie przenosiło przypisania (samo zjadanie zdarzeń myszy nie zatrzymywało `onDrag`).
    @State private var selectionKeysDown = false

    var body: some View {
        VStack(spacing: ParameterOverviewMetrics.groupSpacing) {
            controls
            autoAssignControls
            ForEach(0 ..< G2KnobPages.groupNames.count, id: \.self) { group in
                groupSection(group)
            }
        }
        .padding(8)
        .coordinateSpace(name: ParameterOverviewSelection.space)
        .onPreferenceChange(ParameterOverviewCellFrames.self) { cellFrames = $0 }
        .overlay {
            ParameterOverviewSelection(isEnabled: state.canAutoAssignKnobs, frames: cellFrames,
                                       selection: $selection, keysDown: $selectionKeysDown,
                                       isAssigned: isAssigned, delete: clearSelection)
        }
        .onChange(of: state.selectedSlot) { _, _ in selection = [] }
        .onChange(of: state.showsGlobalParameterPages) { _, _ in selection = [] }
        .frame(width: ParameterOverviewMetrics.contentSize.width,
               height: ParameterOverviewMetrics.contentSize.height,
               alignment: .top)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    // MARK: - Clavia control row

    private var controls: some View {
        HStack(spacing: 4) {
            Button {
                showsValues.toggle()
            } label: {
                Text("Values")
            }
            .buttonStyle(PanelButtonStyle(width: 46, height: ParameterOverviewMetrics.buttonHeight, active: showsValues))
            .help(showsValues ? "Show parameter names" : "Show current parameter values")

            Button {
                state.autoAssignMidiControllersFromParameterPages()
            } label: {
                Text("Assign MIDI")
            }
            .buttonStyle(PanelButtonStyle(width: 88, height: ParameterOverviewMetrics.buttonHeight, active: false))
            .disabled(state.showsGlobalParameterPages)
            .opacity(state.showsGlobalParameterPages ? 0 : 1)
            .help("Assign the first available MIDI controllers to the visible local knob map")

            Button {
                state.clearMidiControllersFromParameterPages()
            } label: {
                Text("Clear MIDI")
            }
            .buttonStyle(PanelButtonStyle(width: 84, height: ParameterOverviewMetrics.buttonHeight, active: false))
            .disabled(state.showsGlobalParameterPages)
            .opacity(state.showsGlobalParameterPages ? 0 : 1)
            .help("Clear MIDI controllers assigned through the local knob map")

            Button {
                showsMidi.toggle()
            } label: {
                Text("View MIDI")
            }
            .buttonStyle(PanelButtonStyle(width: 78, height: ParameterOverviewMetrics.buttonHeight, active: showsMidi))
            .help(showsMidi ? "Show parameter names" : "Show MIDI controller numbers")

            Button {
                showsButtons.toggle()
            } label: {
                Text("View Buttons")
            }
            .buttonStyle(PanelButtonStyle(width: 96, height: ParameterOverviewMetrics.buttonHeight, active: showsButtons))
            .help(showsButtons ? "Show linked button assignments" : "Show parameter assignments")

            Button {
                state.showsGlobalParameterPages.toggle()
            } label: {
                Text("Global Pages")
            }
            .buttonStyle(PanelButtonStyle(width: 100, height: ParameterOverviewMetrics.buttonHeight,
                                          active: state.showsGlobalParameterPages))
            .help("Show performance-wide parameter pages")
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    // MARK: - Auto Assign (nasze rozszerzenie)

    /// Rząd przycisków automatycznego przypisania — oryginał go nie ma, dlatego osobny rząd
    /// pod przyciskami Clavii. Te same polecenia są w menu Patch ▸ Auto Assign Knobs.
    private var autoAssignControls: some View {
        HStack(spacing: 4) {
            Button {
                clearSelection()
            } label: {
                Text(selection.isEmpty ? "Clear Selected" : "Clear Selected (\(selection.count))")
            }
            .buttonStyle(PanelButtonStyle(width: 118, height: ParameterOverviewMetrics.buttonHeight, active: false))
            .disabled(selection.isEmpty)
            .opacity(selection.isEmpty ? 0.45 : 1)
            .help("Clear the selected knobs (⌘-click a screen to select it, Shift-drag to select many; Delete)")

            Spacer(minLength: 0)

            Button {
                state.autoAssignKnobs(.autoAssign)
            } label: {
                Text("Auto Assign")
            }
            .buttonStyle(PanelButtonStyle(width: 88, height: ParameterOverviewMetrics.buttonHeight, active: false))
            .help("Replace the knob map with the most important parameters of this patch, one module per page")

            Button {
                state.autoAssignKnobs(.fillFree)
            } label: {
                Text("Fill Free Pages")
            }
            .buttonStyle(PanelButtonStyle(width: 104, height: ParameterOverviewMetrics.buttonHeight, active: false))
            .help("Keep the current knobs and add important parameters on the free ones")

            Button {
                state.showKnobAutoAssignWizard = true
            } label: {
                Text("Assign Wizard…")
            }
            .buttonStyle(PanelButtonStyle(width: 104, height: ParameterOverviewMetrics.buttonHeight, active: false))
            .help("Choose what the knob map is for and which parts of the patch matter")
        }
        .disabled(!state.canAutoAssignKnobs)
        .opacity(state.canAutoAssignKnobs ? 1 : 0)
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    // MARK: - Zaznaczanie

    private func isAssigned(_ index: Int) -> Bool {
        state.slots.indices.contains(state.selectedSlot)
            && state.slots[state.selectedSlot].knobAssignments.indices.contains(index)
            && state.slots[state.selectedSlot].knobAssignments[index] != nil
    }

    private func clearSelection() {
        state.clearKnobs(selection)
        selection = []
    }

    // MARK: - Fifteen pages

    private func groupSection(_ group: Int) -> some View {
        VStack(alignment: .leading, spacing: ParameterOverviewMetrics.rowSpacing) {
            Text("\(String(UnicodeScalar(UInt8(65 + group))))  \(G2KnobPages.groupNames[group])")
                .font(.system(size: PanelTypography.heading, weight: .semibold))
                .fontWidth(.condensed)
                .foregroundStyle(UIColor.panelText)

            ForEach(0 ..< 3, id: \.self) { row in
                overviewRow(page: group * 3 + row, row: row)
            }
        }
        .padding(.horizontal, 5)
        .padding(.vertical, ParameterOverviewMetrics.groupPadding)
        .panelGroupBackground()
    }

    private func overviewRow(page: Int, row: Int) -> some View {
        let items = (0 ..< G2KnobPages.knobsPerPage).map { slot in
            ParameterPagePresentationResolver.presentation(
                at: G2KnobPages.knobIndex(page: page, slot: slot), state: state
            )
        }
        return HStack(spacing: ParameterOverviewMetrics.cellSpacing) {
            Text("\(row + 1)")
                .font(.system(size: ParameterOverviewMetrics.labelFont, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: ParameterOverviewMetrics.labelWidth,
                       height: ParameterOverviewMetrics.cellHeight)

            ForEach(0 ..< G2KnobPages.knobsPerPage, id: \.self) { slot in
                overviewCell(page: page, slot: slot, items: items)
            }
        }
    }

    /// Nazwa modułu zajmuje całą serię jego gałek — oryginał rozciąga ją najwyżej na
    /// dwie kolumny (`SetSize(0x6e, 13)` w Knob Floater Overview (SetupState)), ale
    /// dopiero pełna seria daje myślnikom `ModuleRunLabel` prawdziwy zasięg.
    private func moduleNameWidth(_ slot: Int, items: [ParameterPagePresentation]) -> CGFloat {
        Self.width(ofColumns: ParameterPagePresentation.moduleRunLength(from: slot, in: items))
    }

    private static func width(ofColumns columns: Int) -> CGFloat {
        CGFloat(columns) * ParameterOverviewMetrics.cellWidth + CGFloat(columns - 1) * ParameterOverviewMetrics.cellSpacing
    }

    private func overviewCell(page: Int, slot: Int,
                              items: [ParameterPagePresentation]) -> some View
    {
        let index = G2KnobPages.knobIndex(page: page, slot: slot)
        let item = items[slot]
        let nameWidth = moduleNameWidth(slot, items: items)
        let moduleName = ParameterPagePresentation.moduleLabel(at: slot, in: items, width: Self.width(ofColumns:),
                                                               size: ParameterOverviewMetrics.labelFont)
        let displayedParam = showsButtons && item.buttonParamIndex != nil
            ? item.buttonParamIndex : item.knobParamIndex
        let name = displayName(item, paramIndex: displayedParam)

        let cell = VStack(spacing: 1) {
            Text(moduleName)
                .font(.system(size: ParameterOverviewMetrics.labelFont, weight: .semibold))
                .fontWidth(.condensed)
                .foregroundStyle(UIColor.panelText)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(width: nameWidth, height: ParameterOverviewMetrics.moduleNameHeight,
                       alignment: nameWidth > ParameterOverviewMetrics.cellWidth ? .leading : .center)
                .frame(width: ParameterOverviewMetrics.displayWidth, alignment: .leading)

            ParameterOverviewDisplay(name: name)
                .overlay {
                    if selection.contains(index) {
                        RoundedRectangle(cornerRadius: 3)
                            .fill(Color.accentColor.opacity(0.25))
                            .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Color.accentColor, lineWidth: 2))
                    }
                }
                .background(GeometryReader { proxy in
                    Color.clear.preference(key: ParameterOverviewCellFrames.self,
                                           value: [index: proxy.frame(in: .named(ParameterOverviewSelection.space))])
                })
        }
        .frame(width: ParameterOverviewMetrics.cellWidth,
               height: ParameterOverviewMetrics.cellHeight)
        .contentShape(Rectangle())
        .onTapGesture { state.focusedParameterPage = page }
        .help("\(G2KnobPages.pageLabel(page)) — open in Parameter Pages. ⌘-click to select, Shift-drag to select many.")

        return parameterPageDragInteraction(cell, index: index)
    }

    /// Co pokazuje ekran: nazwę parametru, nazwę powiązanego przycisku („--", gdy
    /// parametr żadnego nie ma) albo numer kontrolera MIDI — dokładnie te trzy
    /// gałęzie ma Knob Floater Overview (SetupState). Przycisk Values (nasz) zamienia
    /// nazwę gałki albo przycisku na jej bieżącą wartość; MIDI ma pierwszeństwo.
    private func displayName(_ item: ParameterPagePresentation, paramIndex: Int?) -> String {
        guard item.knobParamIndex != nil else { return "" }
        guard showsMidi else {
            guard showsButtons else { return showsValues ? item.valueText : item.parameterName }
            guard item.buttonParamIndex != nil else { return "--" }
            return showsValues ? item.buttonValueText : item.buttonName
        }
        guard !showsButtons || item.buttonParamIndex != nil else { return "" }
        return midiController(for: item, paramIndex: paramIndex).map { "CC# \($0)" } ?? ""
    }

    private func midiController(for item: ParameterPagePresentation, paramIndex: Int?) -> Int? {
        // Adres bierzemy z `moduleRef`, nie z `area` — obszar USTAWIEŃ patcha (2) też ma
        // wpisy w tablicy kontrolerów, a `PatchArea` nie umie go wyrazić.
        guard let slot = item.targetSlot, let moduleID = item.moduleID,
              let location = item.moduleRef?.location, let paramIndex,
              state.slots.indices.contains(slot) else { return nil }
        return state.slots[slot].midiController(
            for: location,
            moduleID: moduleID,
            paramIndex: paramIndex
        )
    }

    /// W trybach View MIDI i View Buttons oryginalny `Click` nie zaczyna dragowania.
    /// Poza nimi ciągnie się **każde** pole — także puste, bo tak właśnie robi się
    /// nowe przypisanie (upuszczenie na parametr modułu w patchu).
    @ViewBuilder
    private func parameterPageDragInteraction(_ content: some View, index: Int) -> some View {
        if showsButtons || showsMidi || selectionKeysDown {
            content
        } else {
            content.modifier(ParameterPageDragSource(index: index, state: state))
        }
    }
}

enum ParameterPageDragData {
    private static let prefix = "g2-parameter-page:"

    static func string(index: Int, global: Bool) -> String {
        "\(prefix)\(global ? 1 : 0):\(index)"
    }

    static func parse(_ string: String) -> (global: Bool, index: Int)? {
        guard string.hasPrefix(prefix) else { return nil }
        let fields = string.dropFirst(prefix.count).split(separator: ":")
        guard fields.count == 2, let mode = Int(fields[0]), let index = Int(fields[1]),
              (0 ..< G2KnobPages.knobCount).contains(index) else { return nil }
        return (mode == 1, index)
    }
}

private struct ParameterOverviewDisplay: View {
    let name: String

    var body: some View {
        Text(name)
            .font(.custom("MatrixSansScreen-Regular", size: ParameterOverviewMetrics.displayFont))
            .lineLimit(1)
            .truncationMode(.tail)
            .foregroundStyle(UIColor.lcdText)
            .frame(width: ParameterOverviewMetrics.displayWidth,
                   height: ParameterOverviewMetrics.displayHeight)
            .panelScreen()
    }
}

// MARK: - Zaznaczanie gałek (⌘-klik, Shift + przeciąganie)

private struct ParameterOverviewCellFrames: PreferenceKey {
    static let defaultValue: [Int: CGRect] = [:]

    static func reduce(value: inout [Int: CGRect], nextValue: () -> [Int: CGRect]) {
        value.merge(nextValue()) { $1 }
    }
}

/// Przezroczysta warstwa nad całym oknem. Łapie mysz tylko przy wciśniętym ⌘ albo Shift —
/// bez nich klik i przeciąganie idą do ekranów jak dotąd (strona w Parameter Pages,
/// przenoszenie przypisań). Zaznacza tylko ekrany z przypisaniem; Delete kasuje, Esc odznacza.
private struct ParameterOverviewSelection: NSViewRepresentable {
    static let space = "parameterOverview"

    let isEnabled: Bool
    let frames: [Int: CGRect]
    @Binding var selection: Set<Int>
    @Binding var keysDown: Bool
    let isAssigned: (Int) -> Bool
    let delete: () -> Void

    func makeNSView(context _: Context) -> CatcherView {
        CatcherView()
    }

    func updateNSView(_ view: CatcherView, context _: Context) {
        view.isEnabled = isEnabled
        view.cells = { rect in
            Set(frames.filter { $0.value.intersects(rect) && isAssigned($0.key) }.keys)
        }
        view.getSelection = { selection }
        view.setSelection = { selection = $0 }
        view.setKeysDown = { if keysDown != $0 { keysDown = $0 } }
        view.onDelete = delete
    }

    /// Mysz z ⌘/Shift i klawisze Delete/Esc łapie lokalny monitor zdarzeń okna, ZANIM dotrą do
    /// SwiftUI: zwykły podwidok nie wystarcza, bo przeciąganie ekranów (`onDrag`) siedzi
    /// w widoku nadrzędnym i i tak przenosiło przypisanie. Sam widok jest przezroczysty dla myszy.
    final class CatcherView: NSView {
        var isEnabled = false
        /// Przypisane ekrany, które przecina prostokąt (przy kliknięciu — punkt).
        var cells: (CGRect) -> Set<Int> = { _ in [] }
        var getSelection: () -> Set<Int> = { [] }
        var setSelection: (Set<Int>) -> Void = { _ in }
        var onDelete: () -> Void = {}
        var setKeysDown: (Bool) -> Void = { _ in }
        /// Początek przeciągania z Shiftem i zaznaczenie sprzed niego — trzymane tutaj,
        /// bo SwiftUI podmienia domknięcia przy każdym odświeżeniu widoku.
        private var dragStart: CGPoint?
        private var dragBase: Set<Int> = []
        private var tracking = false
        private var monitor: Any?

        override var isFlipped: Bool {
            true
        }

        override func hitTest(_: NSPoint) -> NSView? {
            nil
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(
                matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp, .keyDown, .flagsChanged]
            ) { [weak self] event in
                self?.handle(event) ?? event
            }
        }

        /// `nil` = zdarzenie zjedzone (zaznaczanie), samo zdarzenie = idzie dalej jak zwykle.
        private func handle(_ event: NSEvent) -> NSEvent? {
            if event.type == .flagsChanged {
                // Każde okno aplikacji: klawisz wciśnięty przed najechaniem na Overview też się liczy.
                setKeysDown(isEnabled && !event.modifierFlags.isDisjoint(with: [.command, .shift]))
                return event
            }
            guard isEnabled, let window, event.window === window else { return event }
            if event.type == .leftMouseDown {
                setKeysDown(!event.modifierFlags.isDisjoint(with: [.command, .shift]))
            }
            switch event.type {
            case .leftMouseDown:
                let point = convert(event.locationInWindow, from: nil)
                guard bounds.contains(point), !event.modifierFlags.isDisjoint(with: [.command, .shift])
                else { return event }
                tracking = true
                let hit = cells(CGRect(origin: point, size: CGSize(width: 1, height: 1)))
                if event.modifierFlags.contains(.shift) {
                    dragStart = point
                    dragBase = getSelection()
                    setSelection(dragBase.union(hit))
                } else {
                    dragStart = nil
                    setSelection(getSelection().symmetricDifference(hit))
                }
                return nil
            case .leftMouseDragged:
                guard tracking else { return event }
                if let start = dragStart {
                    let point = convert(event.locationInWindow, from: nil)
                    let rect = CGRect(x: min(start.x, point.x), y: min(start.y, point.y),
                                      width: max(abs(point.x - start.x), 1), height: max(abs(point.y - start.y), 1))
                    setSelection(dragBase.union(cells(rect)))
                }
                return nil
            case .leftMouseUp:
                guard tracking else { return event }
                tracking = false
                dragStart = nil
                return nil
            case .keyDown:
                guard !getSelection().isEmpty else { return event }
                switch event.keyCode {
                case 51, 117: onDelete() // Delete, Forward Delete
                case 53: setSelection([]) // Esc
                default: return event
                }
                return nil
            default:
                return event
            }
        }
    }
}
