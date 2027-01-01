// ManualWindow.swift
// Okno instrukcji G2: strony PDF, spis treści z zakładek pliku, szukanie i powiększanie.
// Jedno okno — następny moduł przewija je, zamiast otwierać kolejne.

import AppKit
import PDFKit
import SwiftUI

@MainActor
enum ManualWindow {
    private static var window: NSWindow?
    private static let reader = ManualReader()
    private static var activationObservers: [NSObjectProtocol] = []

    static func show(_ document: PDFDocument, at destination: PDFDestination?) {
        let isNew = window == nil
        let window = window ?? makeWindow()
        reader.open(document)
        window.makeKeyAndOrderFront(nil)
        guard let destination else { return }
        // Skala dopasowana do okna musi być policzona przed skokiem, inaczej trafia obok.
        window.contentView?.layoutSubtreeIfNeeded()
        reader.applyFit(keeping: nil)
        if isNew { reader.hugPage() }
        reader.go(to: destination)
    }

    private static func makeWindow() -> NSWindow {
        // Jak Settings: stoi nad patchem, żeby dało się czytać i kręcić gałkami.
        let window = FloatingPanel(contentRect: NSRect(x: 0, y: 0, width: 620, height: 900),
                                   styleMask: [.titled, .closable, .miniaturizable, .resizable],
                                   backing: .buffered, defer: false)
        window.title = "Nord Modular G2 Manual"
        window.contentView = NSHostingView(rootView: ManualWindowRoot(reader: reader))
        window.isFloatingPanel = true
        window.hidesOnDeactivate = false
        window.level = NSApp.isActive ? .floating : .normal
        window.collectionBehavior = [.fullScreenAuxiliary, .moveToActiveSpace]
        window.isReleasedWhenClosed = false
        if !window.setFrameUsingName("g2_manual_window") { window.center() }
        window.setFrameAutosaveName("g2_manual_window")
        for (name, level) in [(NSApplication.didBecomeActiveNotification, NSWindow.Level.floating),
                              (NSApplication.didResignActiveNotification, .normal)]
        {
            activationObservers.append(NotificationCenter.default.addObserver(
                forName: name, object: nil, queue: .main
            ) { _ in MainActor.assumeIsolated { self.window?.level = level } })
        }
        self.window = window
        return window
    }
}

// MARK: - Reader

/// Stan okna: miejsce w instrukcji, powiększenie, szukanie i spis treści.
@MainActor
@Observable
final class ManualReader {
    /// Wiersz spisu treści. `children == nil` = bez trójkąta do rozwijania.
    struct Entry: Identifiable {
        let id: Int
        let title: String
        let page: Int?
        let destination: PDFDestination?
        let children: [Entry]?
    }

    /// Szerokość spisu treści razem z kreską.
    static let contentsWidth: CGFloat = 231
    static let contentsKey = "g2_manual_contents"
    private static let minScale: CGFloat = 0.5
    private static let zoomStep: CGFloat = 1.2

    @ObservationIgnored let view = ManualPDFView()
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    /// Strona powiększona gestem na gładziku ponad okno; ⌘+, ⌘− i ⌘0 wracają do całej strony.
    private(set) var isMagnified = false
    private(set) var canZoomIn = true
    private(set) var canZoomOut = true
    private(set) var contents: [Entry] = []
    private(set) var canGoBack = false
    private(set) var canGoForward = false
    private(set) var pageText = ""
    private(set) var zoomText = ""

    private(set) var hits: [PDFSelection] = []
    private(set) var currentHit = 0
    /// Tekst, dla którego policzono `hits`.
    private(set) var searched = ""
    /// Rośnie przy ⌘F — okno stawia wtedy kursor w polu szukania.
    private(set) var searchFocusRequests = 0

    init() {
        view.displayMode = .singlePageContinuous
        view.onShortcut = { [weak self] in self?.perform($0) }
        view.onMagnify = { [weak self] in self?.isMagnified = true }
        view.onResize = { [weak self] in self?.applyFit(keeping: $0) }
        for name in [Notification.Name.PDFViewPageChanged, .PDFViewChangedHistory,
                     .PDFViewDocumentChanged, .PDFViewScaleChanged]
        {
            observers.append(NotificationCenter.default.addObserver(
                forName: name, object: view, queue: .main
            ) { [weak self] _ in MainActor.assumeIsolated { self?.refresh() } })
        }
    }

    func open(_ document: PDFDocument) {
        guard view.document !== document else { return }
        search("")
        view.document = document
        applyFit(keeping: document.page(at: 0))
        var count = 0
        contents = document.outlineRoot.map { Self.entries(of: $0, in: document, count: &count) } ?? []
        refresh()
    }

    /// Pokazuje całą stronę, a po powiększeniu gestem stawia cel na górze okna.
    func go(to destination: PDFDestination) {
        if !isMagnified, let page = destination.page {
            view.go(to: page)
        } else {
            view.go(to: destination)
        }
    }

    private func refresh() {
        canGoBack = view.canGoBack
        canGoForward = view.canGoForward
        zoomText = "\(Int((view.scaleFactor * 100).rounded()))%"
        canZoomOut = isMagnified || view.scaleFactor > Self.minScale + 0.005
        canZoomIn = view.scaleFactor < maxScale - 0.005
        guard let document = view.document, let page = view.currentPage else { return }
        pageText = "Page \(document.index(for: page) + 1) of \(document.pageCount)"
    }

    private func perform(_ shortcut: ManualPDFView.Shortcut) {
        switch shortcut {
        case .zoomIn: zoom(in: true)
        case .zoomOut: zoom(in: false)
        case .actualSize: resizeWindow(to: 1)
        case .find: searchFocusRequests += 1
        case .nextHit: step(1)
        case .previousHit: step(-1)
        }
    }

    // MARK: Zoom

    /// Powiększa okno razem ze stroną, najwyżej do rozmiaru ekranu.
    func zoom(in larger: Bool) {
        resizeWindow(to: (isMagnified ? pageScale : view.scaleFactor) * (larger ? Self.zoomStep : 1 / Self.zoomStep))
    }

    /// Okno bez pustych pasów wokół strony, w bieżącym powiększeniu.
    func hugPage() {
        resizeWindow(to: pageScale)
    }

    /// Miejsce na spis dokłada okno, więc strona nie zmienia rozmiaru.
    func setContents(shown: Bool, animate: (@escaping () -> Void) -> Void) {
        if shown {
            resizeWindow(to: pageScale, contents: true)
            animate {}
        } else {
            animate { [weak self] in self?.hugPage() }
        }
    }

    private func resizeWindow(to scale: CGFloat, contents: Bool? = nil) {
        guard let window = view.window, let screen = window.screen ?? NSScreen.main else { return }
        isMagnified = false
        let room = screen.visibleFrame
        let scale = min(max(scale, Self.minScale), maxScale)
        let old = window.frame
        let side = (contents ?? Self.showsContents) ? Self.contentsWidth : 0
        // Zaokrąglenie w górę: o ułamek punktu za wąskie okno zmniejszałoby stronę.
        let width = min(max((pageSize.width * scale).rounded(.up) + side + scrollerWidth, window.minSize.width), room.width)
        let height = min((pageSize.height * scale).rounded(.up) + old.height - view.frame.height, room.height)
        // Góra okna i jego środek zostają na miejscu, o ile okno mieści się na ekranie.
        let x = min(max(old.midX - width / 2, room.minX), room.maxX - width)
        let y = min(max(old.maxY - height, room.minY), room.maxY - height)
        window.setFrame(NSRect(x: x, y: y, width: width, height: height), display: true)
        applyFit(keeping: view.currentPage)
    }

    func applyFit(keeping page: PDFPage?) {
        guard !isMagnified, view.document != nil, view.bounds.height > 1 else { return }
        view.scaleFactor = pageScale
        if let page { view.go(to: page) }
        refresh()
    }

    private static var showsContents: Bool {
        UserDefaults.standard.bool(forKey: contentsKey)
    }

    /// Strona z odstępami i paskiem przewijania, jeśli system rysuje go na stałe.
    private var pageSize: CGSize {
        let page = (view.currentPage ?? view.document?.page(at: 0))?.bounds(for: view.displayBox).size
            ?? CGSize(width: 595, height: 842)
        let margins = view.pageBreakMargins
        return CGSize(width: page.width + margins.left + margins.right,
                      height: page.height + margins.top + margins.bottom)
    }

    private var scrollerWidth: CGFloat {
        NSScroller.preferredScrollerStyle == .legacy ? NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy) : 0
    }

    /// Skala, przy której w oknie widać całą stronę.
    private var pageScale: CGFloat {
        min((view.bounds.width - scrollerWidth) / pageSize.width, view.bounds.height / pageSize.height)
    }

    private var maxScale: CGFloat {
        guard let window = view.window, let room = (window.screen ?? NSScreen.main)?.visibleFrame else { return 5 }
        let side = (Self.showsContents ? Self.contentsWidth : 0) + scrollerWidth
        return min((room.width - side) / pageSize.width,
                   (room.height - window.frame.height + view.frame.height) / pageSize.height)
    }

    // MARK: Search

    /// Szuka w całej instrukcji i pokazuje pierwsze trafienie od bieżącej strony w dół.
    func search(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespaces)
        guard text != searched else { return }
        searched = text
        currentHit = 0
        // Jedna litera trafia na każdej stronie — szukamy od dwóch.
        hits = text.count < 2 ? [] : view.document?.findString(text, withOptions: .caseInsensitive) ?? []
        hits.forEach { $0.color = .systemYellow }
        view.highlightedSelections = hits.isEmpty ? nil : hits
        guard !hits.isEmpty else {
            view.clearSelection()
            return
        }
        if let document = view.document, let page = view.currentPage {
            let here = document.index(for: page)
            currentHit = hits.firstIndex { hit in
                hit.pages.first.map { document.index(for: $0) >= here } ?? false
            } ?? 0
        }
        showHit()
    }

    func step(_ offset: Int) {
        guard !hits.isEmpty else { return }
        currentHit = (currentHit + offset + hits.count) % hits.count
        showHit()
    }

    private func showHit() {
        let hit = hits[currentHit]
        guard let page = hit.pages.first else { return }
        // Trafienie w jednej trzeciej okna, nie na samej górze — widać, czego dotyczy.
        let rect = hit.bounds(for: page)
        let visible = CGSize(width: view.bounds.width / view.scaleFactor, height: view.bounds.height / view.scaleFactor)
        go(to: PDFDestination(page: page, at: NSPoint(x: max(0, rect.midX - visible.width / 2),
                                                      y: rect.maxY + visible.height / 3)))
        view.setCurrentSelection(hit, animate: false)
    }

    // MARK: Contents

    private static func entries(of outline: PDFOutline, in document: PDFDocument, count: inout Int) -> [Entry] {
        var entries: [Entry] = []
        for child in (0 ..< outline.numberOfChildren).compactMap({ outline.child(at: $0) }) {
            count += 1
            let id = count
            let target = child.destination ?? (child.action as? PDFActionGoTo)?.destination
            let below = Self.entries(of: child, in: document, count: &count)
            entries.append(Entry(id: id, title: child.label ?? "",
                                 page: target?.page.map { document.index(for: $0) + 1 },
                                 destination: target?.atHeading, children: below.isEmpty ? nil : below))
        }
        return entries
    }
}

/// `PDFView`, który łapie skróty okna, zanim dojdą do menu — tam ⌘+ i ⌘− powiększają patch.
final class ManualPDFView: PDFView {
    enum Shortcut {
        case zoomIn, zoomOut, actualSize, find, nextHit, previousHit
    }

    var onShortcut: ((Shortcut) -> Void)?
    /// Nowy rozmiar okna; argument to strona, która była widoczna przed zmianą.
    var onResize: ((PDFPage?) -> Void)?

    var onMagnify: (() -> Void)?

    override func magnify(with event: NSEvent) {
        onMagnify?()
        super.magnify(with: event)
    }

    override func smartMagnify(with event: NSEvent) {
        onMagnify?()
        super.smartMagnify(with: event)
    }

    override func setFrameSize(_ newSize: NSSize) {
        let page = currentPage
        let changed = newSize != frame.size
        super.setFrameSize(newSize)
        if changed { onResize?(page) }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard let shortcut = Self.shortcut(for: event) else { return super.performKeyEquivalent(with: event) }
        onShortcut?(shortcut)
        return true
    }

    private static func shortcut(for event: NSEvent) -> Shortcut? {
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        guard flags == .command || flags == [.command, .shift] else { return nil }
        let shift = flags.contains(.shift)
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "+", "=": return .zoomIn
        case "-" where !shift: return .zoomOut
        case "0" where !shift: return .actualSize
        case "f" where !shift: return .find
        case "g": return shift ? .previousHit : .nextHit
        default: return nil
        }
    }
}

// MARK: - Views

private struct ManualWindowRoot: View {
    let reader: ManualReader

    @AppStorage(ManualReader.contentsKey) private var showContents = false
    @State private var query = ""
    @FocusState private var searchFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            HStack(spacing: 0) {
                if showContents {
                    ManualContents(reader: reader)
                        .frame(width: ManualReader.contentsWidth - 1)
                        .transition(.move(edge: .leading))
                    Divider()
                }
                PDFViewHost(view: reader.view)
            }
            .clipped()
        }
        .frame(minWidth: 560, minHeight: 320)
        .onChange(of: reader.searchFocusRequests) { searchFocused = true }
        // Chwila przerwy w pisaniu, żeby nie szukać po każdej literze.
        .task(id: query) {
            try? await Task.sleep(for: .milliseconds(250))
            if !Task.isCancelled { reader.search(query) }
        }
    }

    private var toolbar: some View {
        HStack(spacing: 6) {
            TopBarButton(content: .icon("list.bullet.indent"), isOn: showContents) {
                let show = !showContents
                reader.setContents(shown: show) { done in
                    withAnimation(.easeInOut(duration: 0.2)) { showContents = show } completion: { done() }
                }
            }
            .help(showContents ? "Hide the table of contents" : "Show the table of contents")
            TopBarButton(content: .icon("chevron.left"), isEnabled: reader.canGoBack) { reader.view.goBack(nil) }
                .help("Back to where you were before the last link")
            TopBarButton(content: .icon("chevron.right"), isEnabled: reader.canGoForward) {
                reader.view.goForward(nil)
            }
            .help("Forward")
            Divider().frame(height: 18)
            TopBarButton(content: .icon("minus"), isEnabled: reader.canZoomOut) { reader.zoom(in: false) }
                .help("Smaller window (⌘−)")
            Text(reader.zoomText)
                .font(.system(size: 11))
                .monospacedDigit()
                .frame(width: 36)
            TopBarButton(content: .icon("plus"), isEnabled: reader.canZoomIn) { reader.zoom(in: true) }
                .help("Larger window (⌘+)")
            Divider().frame(height: 18)
            searchField
            Text(reader.pageText)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .fixedSize()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
    }

    private var searchField: some View {
        HStack(spacing: 5) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            TextField("Search manual…", text: $query)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .focused($searchFocused)
                .onSubmit {
                    // Enter przed końcem przerwy szuka od razu, potem przechodzi do następnego.
                    if reader.searched == query.trimmingCharacters(in: .whitespaces) {
                        reader.step(1)
                    } else {
                        reader.search(query)
                    }
                    searchFocused = true
                }
                .onExitCommand { query = "" }
            if reader.searched.count > 1, !query.isEmpty {
                Text(reader.hits.isEmpty ? "No results" : "\(reader.currentHit + 1) of \(reader.hits.count)")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .fixedSize()
                if !reader.hits.isEmpty {
                    hitButton("chevron.up", "Previous result (⇧⌘G)") { reader.step(-1) }
                    hitButton("chevron.down", "Next result (⌘G or Return)") { reader.step(1) }
                }
            }
            if !query.isEmpty {
                hitButton("xmark.circle.fill", "Clear") { query = "" }
            }
        }
        .padding(.horizontal, 7)
        .frame(maxWidth: .infinity, minHeight: TopBarMetrics.controlSide)
        .background(RoundedRectangle(cornerRadius: TopBarMetrics.cornerRadius).fill(Color.primary.opacity(0.06)))
        .overlay(RoundedRectangle(cornerRadius: TopBarMetrics.cornerRadius)
            .strokeBorder(Color.primary.opacity(0.25), lineWidth: 1))
    }

    private func hitButton(_ symbol: String, _ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

/// Spis treści z zakładek pliku: rozdziały do rozwijania, klik otwiera miejsce w instrukcji.
private struct ManualContents: View {
    let reader: ManualReader

    var body: some View {
        List(reader.contents, children: \.children) { entry in
            Button {
                if let destination = entry.destination { reader.go(to: destination) }
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(entry.title).lineLimit(2)
                    Spacer(minLength: 0)
                    if let page = entry.page {
                        Text("\(page)").foregroundStyle(.secondary).monospacedDigit()
                    }
                }
                .font(.system(size: 11))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .listStyle(.sidebar)
        .environment(\.sidebarRowSize, .small)
        .environment(\.defaultMinListRowHeight, 22)
    }
}

private struct PDFViewHost: NSViewRepresentable {
    let view: PDFView

    func makeNSView(context _: Context) -> PDFView {
        view
    }

    func updateNSView(_: PDFView, context _: Context) {}
}
