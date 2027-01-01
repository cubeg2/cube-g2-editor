// PatchCanvasView+QuickAdd.swift
// Add Module (key M, or „Add Module…” in the menu of the background): a small window at the
// pointer, a few letters of the name, Enter — and the module is where the pointer was.
// Which modules the letters find → `ModuleSearch`.

import AppKit
import G2Core
import G2EditorCore
import SwiftUI

/// The module types added last, newest first — shared by the module bar and Add Module.
enum RecentModules {
    static let storageKey = "g2_recently_used"
    private static let limit = 10

    static func ids(from stored: String) -> [Int] {
        stored.split(separator: ",").compactMap { Int($0) }
    }

    static func adding(_ typeID: Int, to stored: String) -> String {
        ([typeID] + ids(from: stored).filter { $0 != typeID }).prefix(limit).map(String.init).joined(separator: ",")
    }
}

/// The open Add Module window: where the module goes, what is typed and which module is picked.
///
/// It takes the keys itself from the moment M goes down: the window needs a while to open, and
/// letters typed meanwhile would be lost or work as shortcuts of the patch (A = slot A, F = FX).
@MainActor
@Observable
final class QuickAddModel {
    let point: CGPoint
    let column: Int
    let row: Int
    var text = "" {
        didSet {
            guard text != oldValue else { return }
            results = search()
            picked = 0
        }
    }

    private(set) var results: [ModuleDef] = []
    private(set) var picked = 0

    @ObservationIgnored private let area: PatchArea
    @ObservationIgnored private let onAdd: (Int) -> Void
    @ObservationIgnored private let onCancel: () -> Void
    @ObservationIgnored private var monitor: Any?
    @ObservationIgnored private var caretPlaced = false

    var pickedModule: ModuleDef? {
        results.indices.contains(picked) ? results[picked] : nil
    }

    init(point: CGPoint, column: Int, row: Int, area: PatchArea,
         onAdd: @escaping (Int) -> Void, onCancel: @escaping () -> Void)
    {
        self.point = point
        self.column = column
        self.row = row
        self.area = area
        self.onAdd = onAdd
        self.onCancel = onCancel
        results = search()
        KeyEventScope.quickAddOpen = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            MainActor.assumeIsolated { self?.handle(event) == true } ? nil : event
        }
    }

    /// Always called when the window closes — the keys go back to the patch.
    func close() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        KeyEventScope.quickAddOpen = false
    }

    func add(_ typeID: Int?) {
        guard let typeID else { return NSSound.beep() }
        onAdd(typeID)
    }

    private func search() -> [ModuleDef] {
        let recent = UserDefaults.standard.string(forKey: RecentModules.storageKey) ?? ""
        return ModuleSearch.results(for: text, recent: RecentModules.ids(from: recent), in: area)
    }

    private func move(_ step: Int) {
        picked = min(max(picked + step, 0), max(results.count - 1, 0))
    }

    /// `true` = the key is used up.
    private func handle(_ event: NSEvent) -> Bool {
        guard event.modifierFlags.isDisjoint(with: [.command, .control]) else { return false }
        switch event.keyCode {
        case 125: move(1)
        case 126: move(-1)
        case 36, 76: add(pickedModule?.id)
        case 53: onCancel()
        default: return type(event)
        }
        return true
    }

    /// The field edits the text itself once the cursor is in it; before that the letters go
    /// straight to the text.
    private func type(_ event: NSEvent) -> Bool {
        if let editor = event.window?.firstResponder as? NSTextView, event.window?.parent != nil {
            // The field selects everything when the cursor arrives; the letters already
            // there must not be typed over.
            if !caretPlaced { editor.setSelectedRange(NSRange(location: editor.string.utf16.count, length: 0)) }
            caretPlaced = true
            return false
        }
        if event.keyCode == 51 {
            text = String(text.dropLast())
        } else if let letters = event.characters, letters.allSatisfy({ !$0.isNewline && $0.asciiValue ?? 32 >= 32 }) {
            text += letters
        }
        return true
    }
}

extension PatchCanvasView {
    /// Opens the window at the pointer, or in the middle of the view when the pointer is elsewhere.
    func beginQuickAdd() {
        guard !isPreviewMode, onAddModuleAt != nil, quickAdd == nil else { return }
        let hover = CGPoint(x: hoverScreenPt.x / zoom, y: hoverScreenPt.y / zoom)
        let point = hoverInCanvas ? hover : zoomPanController?.visibleCenter ?? hover
        var column = PatchLayout.column(under: point.x)
        var row = PatchLayout.gridPosition(at: point, rowOffset: rowOffset).row
        // The pointer has not moved since the last module: the next one goes under it, so
        // „M osc Enter, M flt Enter” builds a column from top to bottom.
        if let last = lastQuickAdd, last.point == point,
           let module = modules.first(where: { $0.id == last.moduleID })
        {
            column = module.column
            row = module.row + PatchLayout.moduleHeight(typeID: module.typeID, def: moduleDefinition(module.typeID))
        }
        quickAdd = QuickAddModel(point: point, column: column, row: row, area: area,
                                 onAdd: { commitQuickAdd($0) }, onCancel: { endQuickAdd() })
    }

    func endQuickAdd() {
        guard let open = quickAdd else { return }
        open.close()
        quickAdd = nil
        zoomPanController?.takeKeysBack()
    }

    private func commitQuickAdd(_ typeID: Int) {
        guard let place = quickAdd else { return }
        endQuickAdd()
        // After the window is gone: a full area answers with an alert of its own.
        DispatchQueue.main.async {
            guard let id = onAddModuleAt?(typeID, place.column, place.row) else { return }
            lastQuickAdd = (place.point, id)
            selectedModuleIDs = []
            selectedCables.removeAll()
            activeModuleID = id
        }
    }

    @ViewBuilder
    var quickAddOverlay: some View {
        if let quickAdd {
            QuickAddOverlay(model: quickAdd, area: area, rowOffset: rowOffset, zoom: zoom,
                            onClose: { endQuickAdd() })
        }
    }
}

/// The outline of the picked module where it will land, with the window next to it.
private struct QuickAddOverlay: View {
    let model: QuickAddModel
    let area: PatchArea
    let rowOffset: Int
    let zoom: CGFloat
    let onClose: () -> Void

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let picked = model.pickedModule {
                BlockDropGhost(modules: [G2Module(id: 0, typeID: picked.id, area: area)], column: model.column,
                               row: model.row, rowOffset: rowOffset, zoom: zoom)
            }
            Color.clear
                .frame(width: anchor.width, height: anchor.height)
                .popover(isPresented: Binding(get: { true }, set: { if !$0 { onClose() } }), arrowEdge: .trailing) {
                    QuickAddList(model: model)
                }
                .offset(x: anchor.minX, y: anchor.minY)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .allowsHitTesting(false)
    }

    /// As wide as the column the module goes to: the window opens on either side of it and does
    /// not cover the outline.
    private var anchor: CGRect {
        var module = G2Module(id: 0, typeID: 0, area: area)
        module.column = model.column
        module.row = model.row
        let rect = PatchLayout.moduleRect(module, def: nil, rowOffset: rowOffset)
        return CGRect(x: rect.minX * zoom, y: model.point.y * zoom, width: rect.width * zoom, height: 1)
    }
}

/// The field and the list under it. Arrows, Enter and Esc → `QuickAddModel`.
private struct QuickAddList: View {
    @Bindable var model: QuickAddModel
    @FocusState private var fieldFocused: Bool

    private static let rowHeight: CGFloat = 24
    private static let visibleRows: CGFloat = 9

    var body: some View {
        VStack(spacing: 0) {
            TextField("Add module…", text: $model.text)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .focused($fieldFocused)
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
            Divider()
            list
        }
        .frame(width: 270)
        .onAppear { fieldFocused = true }
    }

    private var list: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(model.results, id: \.id) { module in
                        Button { model.add(module.id) } label: {
                            row(module, isPicked: module.id == model.pickedModule?.id)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .onChange(of: model.pickedModule?.id) { _, id in if let id { proxy.scrollTo(id) } }
        }
        .frame(height: Self.rowHeight * Self.visibleRows)
        .overlay {
            if model.results.isEmpty { Text("No such module").foregroundStyle(.secondary) }
        }
    }

    private func row(_ module: ModuleDef, isPicked: Bool) -> some View {
        HStack(spacing: 8) {
            Rectangle().fill(ModuleBrowserPalette.color(module.page)).frame(width: 4)
            Text(module.shortName).font(.system(size: 12, weight: .medium))
            Spacer(minLength: 8)
            Text(module.longName)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .padding(.trailing, 10)
        }
        .frame(height: Self.rowHeight)
        .background(isPicked ? Color.accentColor.opacity(0.35) : .clear)
        .contentShape(Rectangle())
    }
}
