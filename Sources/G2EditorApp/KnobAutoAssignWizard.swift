// KnobAutoAssignWizard.swift
// Assign Wizard… — cztery pytania o to, do czego ma służyć mapa gałek, i jedno
// przypisanie na koniec. Wybór parametrów → `G2KnobAutoAssign`, zasady →
// [[Docs/ui/parameter-pages-auto]].
//
// Okno w stylu Settings: karty, przyciski z górnej belki, jeden stały rozmiar, bez przewijania.

import G2Core
import G2EditorCore
import SwiftUI

struct KnobAutoAssignWizard: View {
    @Bindable var state: PatchState

    @State private var purpose: G2KnobAutoAssign.Purpose = .explore
    @State private var depth: G2KnobAutoAssign.Depth = .main
    @State private var groups = Set(0 ..< G2KnobPages.groupNames.count)
    @State private var keepExisting = false
    @State private var includeSequencers = true
    /// Sekwencery odznaczone na liście — reszta dostaje gałki.
    @State private var skippedSequencers: Set<G2KnobAutoAssign.ModuleRef> = []
    @State private var showsSequencerList = false

    /// Pięć części patcha = pięć liter stron (A–E) — moduł dostaje strony swojej litery.
    private static let groupTitles = ["A  Oscillators", "B  LFOs", "C  Envelopes", "D  Filters", "E  Effects"]
    /// Tyle sekwencerów w jednej kolumnie rozwijanej listy — dłuższa lista dostaje kolejne kolumny.
    private static let sequencersPerColumn = 12
    private static let width: CGFloat = 900
    /// Stały rozmiar okna kreatora — bez nagłówka (tytuł niesie pasek okna).
    static let size = CGSize(width: width, height: 330)
    /// Trzy karty w rzędzie: szerokość okna bez marginesów (2 × 16) i odstępów (2 × 12).
    private static let cardWidth: CGFloat = (width - 32 - 24) / 3

    private var options: G2KnobAutoAssign.Options {
        G2KnobAutoAssign.Options(purpose: purpose, depth: depth, groups: groups,
                                 includeSequencers: includeSequencers, excludedModules: skippedSequencers,
                                 keepExisting: keepExisting)
    }

    /// Sekwencery slotu; powtórzone nazwy (częste w patchach fabrycznych) dostają numer kolejny.
    private var sequencers: [(ref: G2KnobAutoAssign.ModuleRef, name: String)] {
        guard state.slots.indices.contains(state.selectedSlot) else { return [] }
        let list = G2KnobAutoAssign.sequencers(in: state.slots[state.selectedSlot])
        let counts = Dictionary(list.map { ($0.name, 1) }, uniquingKeysWith: +)
        var seen: [String: Int] = [:]
        return list.map { item in
            guard counts[item.name, default: 0] > 1 else { return item }
            seen[item.name, default: 0] += 1
            return (item.ref, "\(item.name) #\(seen[item.name]!)")
        }
    }

    private var choosesAnything: Bool {
        state.slots.indices.contains(state.selectedSlot)
            && options.choosesAnything(in: state.slots[state.selectedSlot])
    }

    private var hasExistingKnobs: Bool {
        state.slots.indices.contains(state.selectedSlot)
            && state.slots[state.selectedSlot].knobAssignments.contains { $0 != nil }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Grid(horizontalSpacing: 12, verticalSpacing: 12) {
                GridRow {
                    purposeCard.frame(width: Self.cardWidth)
                    depthCard.frame(width: Self.cardWidth)
                    existingCard.frame(width: Self.cardWidth)
                }
                GridRow {
                    // Stała szerokość: bez niej `Grid` bierze długość opisu w jednej linii i rozpycha okno.
                    groupsCard.frame(width: Self.width - 32).gridCellColumns(3)
                }
            }
            .padding()
            .frame(maxHeight: .infinity, alignment: .top)
            Divider()
            footer.padding()
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .onAppear { keepExisting = hasExistingKnobs }
    }

    // MARK: - Pytania

    private var purposeCard: some View {
        SettingsCard(title: "What is the knob map for?",
                     caption: purpose == .playLive
                         ? "Page A1 gets eight key controls from different modules: filter, envelope, LFO, effect."
                         : "Every module gets its own page, like in the factory patches.")
        {
            BarChoice(selection: $purpose, options: [(.explore, "Explore the patch"), (.playLive, "Play live")])
        }
    }

    private var groupsCard: some View {
        SettingsCard(title: "What matters to you?", caption: groupsCaption) {
            HStack(spacing: 3) {
                ForEach(Self.groupTitles.indices, id: \.self) { group in
                    TopBarButton(content: .text(Self.groupTitles[group]), isOn: groups.contains(group)) {
                        if groups.contains(group) { groups.remove(group) } else { groups.insert(group) }
                    }
                }
                TopBarButton(content: .text("Sequencers"), isOn: includeSequencers) {
                    includeSequencers.toggle()
                }
                .padding(.leading, 9)
                if sequencers.count > 1 {
                    TopBarButton(content: .text("Choose… (\(chosenSequencerCount) of \(sequencers.count))"),
                                 isEnabled: includeSequencers)
                    {
                        showsSequencerList = true
                    }
                    .popover(isPresented: $showsSequencerList, arrowEdge: .bottom) { sequencerList }
                }
            }
            .fixedSize()
        }
    }

    private var chosenSequencerCount: Int {
        sequencers.filter { !skippedSequencers.contains($0.ref) }.count
    }

    /// Rozwijana lista sekwencerów z polami wyboru — przy wielu sekwencerach karta zostaje
    /// czytelna, a lista nie zamyka się po każdym kliknięciu (w przeciwieństwie do menu).
    private var sequencerList: some View {
        let list = sequencers
        let columns = stride(from: 0, to: list.count, by: Self.sequencersPerColumn)
            .map { Array(list[$0 ..< min($0 + Self.sequencersPerColumn, list.count)]) }
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 3) {
                TopBarButton(content: .text("All")) { skippedSequencers = [] }
                TopBarButton(content: .text("None")) { skippedSequencers = Set(list.map(\.ref)) }
            }
            HStack(alignment: .top, spacing: 18) {
                ForEach(columns.indices, id: \.self) { column in
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(columns[column], id: \.ref) { sequencer in
                            Toggle(sequencer.name, isOn: Binding(
                                get: { !skippedSequencers.contains(sequencer.ref) },
                                set: { on in
                                    if on {
                                        skippedSequencers.remove(sequencer.ref)
                                    } else {
                                        skippedSequencers.insert(sequencer.ref)
                                    }
                                }
                            ))
                            .toggleStyle(.checkbox)
                        }
                    }
                }
            }
        }
        .padding(14)
        .fixedSize()
    }

    private var groupsCaption: String {
        let base = "Each part uses the pages of its letter, A to E."
        guard includeSequencers else { return base }
        return base + " Each sequencer takes two pages: step value on the knob, step on/off on its button."
    }

    private var depthCard: some View {
        SettingsCard(title: "Parameters per module",
                     caption: depth == .main
                         ? "What patch authors usually put on knobs (e.g. Attack, Decay), plus modulation amounts with a cable."
                         : "Every parameter of each module — fewer modules fit.")
        {
            BarChoice(selection: $depth, options: [(.main, "Main ones"), (.all, "All")])
        }
    }

    private var existingCard: some View {
        SettingsCard(title: "Knobs already assigned",
                     caption: hasExistingKnobs
                         ? (keepExisting ? "They stay; new parameters go on free knobs only."
                             : "The whole map is rebuilt. ⌘Z brings the old one back.")
                         : "This patch has no knobs assigned yet.")
        {
            BarChoice(selection: $keepExisting, options: [(true, "Keep"), (false, "Replace")],
                      tint: { $0 ? .accentColor : .orange })
                .disabled(!hasExistingKnobs)
        }
    }

    // MARK: - Podsumowanie

    private var footer: some View {
        HStack {
            Text(summary)
                .foregroundStyle(.secondary)
            Spacer()
            Button("Cancel") { state.showKnobAutoAssignWizard = false }
                .keyboardShortcut(.cancelAction)
            Button("Assign") {
                state.autoAssignKnobs(options)
                state.showKnobAutoAssignWizard = false
            }
            .keyboardShortcut(.defaultAction)
            .disabled(!choosesAnything || (state.knobAutoAssignPreview(options)?.changedKnobs ?? 0) == 0)
        }
    }

    private var summary: String {
        guard choosesAnything else { return "Choose at least one part of the patch." }
        guard let preview = state.knobAutoAssignPreview(options) else { return "Global pages are shown." }
        guard preview.changedKnobs > 0 else { return "Nothing to change." }
        let pages = preview.usedPages == 1 ? "1 page" : "\(preview.usedPages) pages"
        return "\(preview.assignedKnobs) knobs on \(pages) · \(preview.changedKnobs) change"
    }
}

// MARK: - Okno kreatora

/// Kreator we własnym oknie, nie w arkuszu: arkusz wyjeżdżał z okna głównego, a pływający
/// Parameter Overview, z którego zwykle się go otwiera, potrafił go zasłonić (zgłoszenie
/// użytkownika 2026-12-01). Okno stoi poziom wyżej niż panele edytora, dopóki jest otwarte.
enum KnobAutoAssignWizardWindow {
    private static var window: FloatingPanel?
    private static var delegate: Delegate?
    private static var activationObservers: [NSObjectProtocol] = []

    /// Nad panelami (`.floating`) — ale tylko przy aktywnym edytorze, jak okno Settings.
    private static var activeLevel: NSWindow.Level {
        NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
    }

    static func show(state: PatchState) {
        // Za każdym razem świeży kreator: odpowiedzi poprzedniego otwarcia nie zostają.
        let controller = NSHostingController(rootView: KnobAutoAssignWizard(state: state))
        controller.sizingOptions = []
        let window = window ?? makeWindow(state: state)
        delegate?.state = state
        window.contentViewController = controller
        window.setContentSize(KnobAutoAssignWizard.size)
        if let main = NSApp.mainWindow, !(main is FloatingPanel) {
            let frame = main.frame, size = window.frame.size
            window.setFrameOrigin(NSPoint(x: frame.midX - size.width / 2, y: frame.midY - size.height / 2))
        } else {
            window.center()
        }
        window.level = NSApp.isActive ? activeLevel : .normal
        window.makeKeyAndOrderFront(nil)
    }

    static func close() {
        guard let window, window.isVisible else { return }
        window.close()
    }

    private static func makeWindow(state: PatchState) -> FloatingPanel {
        let window = FloatingPanel(contentRect: NSRect(origin: .zero, size: KnobAutoAssignWizard.size),
                                   styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "Assign Wizard"
        window.isFloatingPanel = true
        window.becomesKeyOnlyIfNeeded = false
        window.hidesOnDeactivate = false
        window.collectionBehavior = [.fullScreenAuxiliary, .moveToActiveSpace]
        window.isReleasedWhenClosed = false
        let delegate = Delegate(state: state)
        window.delegate = delegate
        self.window = window
        self.delegate = delegate
        let centre = NotificationCenter.default
        for (name, active) in [(NSApplication.didBecomeActiveNotification, true),
                               (NSApplication.didResignActiveNotification, false)]
        {
            activationObservers.append(centre.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { Self.window?.level = active ? activeLevel : .normal }
            })
        }
        return window
    }

    /// Zamknięcie krzyżykiem gasi flagę w stanie — inaczej kolejne otwarcie z menu nic by nie zmieniło.
    private final class Delegate: NSObject, NSWindowDelegate {
        weak var state: PatchState?

        init(state: PatchState) {
            self.state = state
        }

        func windowWillClose(_: Notification) {
            MainActor.assumeIsolated {
                if state?.showKnobAutoAssignWizard == true { state?.showKnobAutoAssignWizard = false }
            }
        }
    }
}
