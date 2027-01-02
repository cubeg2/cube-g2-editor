// PatchCanvasView+ValueEntry.swift
// Wartość gałki z klawiatury i dymek wartości po strzałkach.
//
// Dwuklik na gałce (albo „Enter Value…" z menu) otwiera pole w miejscu paska ▼▲
// — wygląda jak dymek wartości, więc nie przynosi na kanwę nowego rodzaju okienka.
// Enter ustawia najbliższą pozycję (`G2ValueEntry`), Esc i kliknięcie obok zamykają
// bez zmian. Wynik pokazuje ten sam dymek, co strzałki.
// Życzenie z forum electro-music, wątek 6195.

import AppKit
import G2Core
import G2EditorCore
import SwiftUI

/// The text being typed, apart from the state of the canvas: each letter draws the field again, not the whole patch.
@MainActor
@Observable
final class ValueEntryInput {
    var text: String
    /// The last thing typed is not a value of this knob: the message under the field is up.
    var isRefused = false

    init(text: String) {
        self.text = text
    }
}

/// Otwarte pole wpisywania wartości.
struct ValueEntryState {
    let moduleID: Int
    let paramIndex: Int
    /// Pasek ▼▲ gałki obrotowej (albo pas tej samej wysokości pod suwakiem) w pt kanwy.
    let strip: CGRect
    let input: ValueEntryInput
    /// Set when the field holds the name of a button: which one of the switch (0 for a single button).
    var namePosition: Int?
    /// What this knob lets you type; `nil` for a name.
    var filter: G2ValueEntry.Filter?
    /// The ends of the knob's scale, as the module shows them: "0 – 100".
    var scale = ""
}

extension PatchCanvasView {
    /// Jak długo dymek stoi po ostatnim naciśnięciu strzałki.
    private static let keyHintDuration: UInt64 = 1_500_000_000

    // MARK: - Dymek po strzałkach

    /// Ten sam dymek co pod kursorem, przy kontrolce z focusem. Przytrzymana strzałka
    /// przesuwa termin zgaszenia, więc dymek stoi przez cały ruch.
    func showKeyHint(_ focus: ParameterFocus) {
        guard let rect = focusRect(focus),
              let hit = findHoverHit(at: CGPoint(x: rect.midX, y: rect.midY)),
              hit.moduleID == focus.moduleID, hit.paramIndex == focus.paramIndex
        else { return }
        keyHint = hit
        keyHintTask?.cancel()
        keyHintTask = Task {
            try? await Task.sleep(nanoseconds: Self.keyHintDuration)
            guard !Task.isCancelled else { return }
            await MainActor.run { keyHint = nil }
        }
    }

    // MARK: - Pole wpisywania

    func beginValueEntry(moduleID: Int, paramIndex: Int) {
        let focus = ParameterFocus(moduleID: moduleID, paramIndex: paramIndex)
        guard let rect = focusRect(focus),
              let hit = findHoverHit(at: CGPoint(x: rect.midX, y: rect.midY)),
              let module = modules.first(where: { $0.id == moduleID }),
              module.parameters.indices.contains(paramIndex)
        else { return }
        let strip = hit.btnsRect ?? CGRect(x: rect.minX, y: rect.maxY + 0.5,
                                           width: rect.width, height: UIMetrics.textFieldHeight)
        focusedParam = focus
        activeModuleID = moduleID
        keyHint = nil
        let current = module.parameters[paramIndex]
        let input = ValueEntryInput(text: valueEntryReading(hit, module: module, value: current))
        let range = knobRange(module, paramIndex)
        let filter = G2ValueEntry.filter(in: range) { valueEntryReading(hit, module: module, value: $0) }
        let ends = [range.lowerBound, range.upperBound].map { valueEntryReading(hit, module: module, value: $0) }
        valueEntry = ValueEntryState(moduleID: moduleID, paramIndex: paramIndex, strip: strip, input: input,
                                     filter: filter, scale: ends.joined(separator: " – "))
    }

    /// A beep and the message under the field; typing something the knob takes puts the message away.
    private func refuseValueEntry(_ refused: Bool) {
        guard let entry = valueEntry, entry.namePosition == nil else { return }
        if refused { NSSound.beep() }
        if entry.input.isRefused != refused { entry.input.isRefused = refused }
    }

    /// The positions a knob has on the G2; a few stop before 127.
    func knobRange(_ module: G2Module, _ paramIndex: Int) -> ClosedRange<Int> {
        ParameterRangeDatabase.range(moduleTypeID: module.typeID, codeRef: paramIndex) ?? 0 ... 127
    }

    private func valueEntryReading(_ hit: ParamHoverHit, module: G2Module, value: Int) -> String {
        let text = hintValueText(hit, params: module.parameters, value: value)
        return text.isEmpty ? String(value) : text
    }

    /// A click beside the field: a value is dropped, a name is kept, like the name of a module.
    func closeValueEntry() {
        if valueEntry?.namePosition != nil { commitValueEntry() }
        valueEntry = nil
    }

    private func commitValueEntry() {
        if let entry = valueEntry, let position = entry.namePosition {
            valueEntry = nil
            commands.renameButton?(entry.moduleID, entry.paramIndex, position, entry.input.text)
            return
        }
        guard let entry = valueEntry,
              let module = modules.first(where: { $0.id == entry.moduleID }),
              module.parameters.indices.contains(entry.paramIndex),
              let rect = focusRect(ParameterFocus(moduleID: entry.moduleID, paramIndex: entry.paramIndex)),
              let hit = findHoverHit(at: CGPoint(x: rect.midX, y: rect.midY))
        else {
            valueEntry = nil
            return
        }
        let range = knobRange(module, entry.paramIndex)
        let current = module.parameters[entry.paramIndex]
        guard let value = G2ValueEntry.value(for: entry.input.text, current: current, in: range, text: {
            valueEntryReading(hit, module: module, value: $0)
        }) else {
            // Tekst nie pasuje do żadnej pozycji — pole zostaje, żeby dało się poprawić.
            refuseValueEntry(true)
            return
        }
        valueEntry = nil
        if value != current {
            onParameterChange?(entry.moduleID, entry.paramIndex, value)
        }
        showKeyHint(ParameterFocus(moduleID: entry.moduleID, paramIndex: entry.paramIndex))
    }

    @ViewBuilder
    var valueEntryOverlay: some View {
        if let entry = valueEntry {
            ValueEntryField(entry: entry, input: entry.input, zoom: zoom, background: theme.lcdBackground,
                            onTyped: { refuseValueEntry($0) },
                            onCommit: { commitValueEntry() },
                            onCancel: { valueEntry = nil },
                            onLeave: { closeValueEntry() })
        }
    }
}

// MARK: - Pole z komunikatem

/// Ekranik w miejscu paska ▼▲, jak na modułach (tło, font, wysokość), z obwódką w kolorze ramki focusu,
/// ale napis biały jak w dymku — to pole do pisania, nie odczyt. Leży nad ramką
/// focusu: montowane jako nakładka po niej. Szerszy niż pasek, żeby zmieścił „1.48kHz".
private struct ValueEntryField: View {
    let entry: ValueEntryState
    @Bindable var input: ValueEntryInput
    let zoom: CGFloat
    let background: Color
    let onTyped: (Bool) -> Void
    let onCommit: () -> Void
    let onCancel: () -> Void
    let onLeave: () -> Void

    var body: some View {
        let height = UIMetrics.textFieldHeight
        let fontSize = UIFont.lcdDisplay(boxHeight: height)
        let width = max(entry.strip.width * (entry.namePosition == nil ? 1.7 : 1),
                        fontSize * 0.62 * CGFloat(input.text.count + 1))
        let corner = UIMetrics.socketCornerRadius * zoom
        ZStack {
            ValueEntryTextField(text: $input.text, fontSize: fontSize * zoom,
                                cleaned: { entry.filter?.cleaned($0) ?? String($0.prefix(G2ButtonNames.nameLength)) },
                                onTyped: onTyped, onCommit: onCommit, onCancel: onCancel, onLeave: onLeave)
                .padding(.horizontal, zoom)
                .frame(width: width * zoom, height: height * zoom)
                .background(RoundedRectangle(cornerRadius: corner).fill(background))
                .overlay(RoundedRectangle(cornerRadius: corner)
                    .stroke(Color.accentColor.opacity(0.9), lineWidth: 0.6 * zoom))
                .position(x: entry.strip.midX * zoom, y: entry.strip.midY * zoom)
            if input.isRefused {
                // Looks like the tooltip of a knob and, like it, does not grow with the zoom.
                VStack(spacing: 1) {
                    Text("Value not allowed")
                    Text(entry.scale)
                }
                .font(.system(size: 12, weight: .medium, design: .monospaced))
                .foregroundColor(.white)
                .padding(.horizontal, 5)
                .padding(.vertical, 3)
                .background(RoundedRectangle(cornerRadius: 3).fill(Color.black.opacity(0.80)))
                .fixedSize()
                .position(x: entry.strip.midX * zoom, y: entry.strip.maxY * zoom + 24)
                .allowsHitTesting(false)
            }
        }
    }
}

// MARK: - Pole tekstowe AppKit

/// `TextField` SwiftUI nie pozwala ustawić koloru zaznaczenia, a pole ma je w negatywie
/// (białe tło, napis w kolorze tła ekranu) i biały kursor. Wygląd zaznaczenia należy
/// do edytora pola, wspólnego dla całego okna, więc po edycji wraca poprzedni.
struct ValueEntryTextField: NSViewRepresentable {
    @Binding var text: String
    let fontSize: CGFloat
    /// The typed text without what the field does not take.
    let cleaned: (String) -> String
    /// After every change: whether something typed was refused.
    let onTyped: (Bool) -> Void
    let onCommit: () -> Void
    let onCancel: () -> Void
    /// The cursor left the field: a click beside it, Tab, another window.
    let onLeave: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField(string: text)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.textColor = .white
        field.alignment = .center
        field.font = font
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.delegate = context.coordinator
        // Pole trafia do okna dopiero po tym wywołaniu.
        DispatchQueue.main.async {
            guard let window = field.window, window.makeFirstResponder(field),
                  let editor = field.currentEditor() as? NSTextView else { return }
            context.coordinator.styleEditor(editor)
            editor.selectAll(nil)
        }
        return field
    }

    /// Font ekranów modułów w rozmiarze z bieżącym zoomem.
    private var font: NSFont {
        NSFont(name: "MatrixSansScreen-Regular", size: fontSize)
            ?? .monospacedSystemFont(ofSize: fontSize, weight: .medium)
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.parent = self
        if field.currentEditor() == nil, field.stringValue != text { field.stringValue = text }
        // Zoom w trakcie pisania: pole rośnie razem z kanwą, więc napis też. Tekst
        // w edycji rysuje edytor pola, nie samo pole — jemu też trzeba podać font.
        if field.font?.pointSize != fontSize {
            field.font = font
            (field.currentEditor() as? NSTextView)?.font = font
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: ValueEntryTextField
        private var saved: (attributes: [NSAttributedString.Key: Any], caret: NSColor)?
        private weak var editor: NSTextView?

        init(_ parent: ValueEntryTextField) {
            self.parent = parent
        }

        func styleEditor(_ editor: NSTextView) {
            saved = (editor.selectedTextAttributes, editor.insertionPointColor)
            self.editor = editor
            editor.selectedTextAttributes = [.backgroundColor: NSColor.white,
                                             .foregroundColor: NSColor(UIColor.lcdBackground)]
            editor.insertionPointColor = .white
        }

        func controlTextDidChange(_ note: Notification) {
            guard let field = note.object as? NSTextField else { return }
            let typed = field.stringValue
            let cleaned = parent.cleaned(typed)
            if cleaned != typed {
                // The cursor stays where the refused character was.
                let caret = (field.currentEditor()?.selectedRange.location ?? 0) - (typed.utf16.count - cleaned.utf16.count)
                field.stringValue = cleaned
                field.currentEditor()?.selectedRange = NSRange(location: min(max(0, caret), cleaned.utf16.count), length: 0)
            }
            parent.text = field.stringValue
            parent.onTyped(cleaned != typed)
        }

        func control(_: NSControl, textView _: NSTextView, doCommandBy selector: Selector) -> Bool {
            switch selector {
            case #selector(NSResponder.insertNewline(_:)):
                parent.onCommit()
                return true
            case #selector(NSResponder.cancelOperation(_:)):
                parent.onCancel()
                return true
            default:
                return false
            }
        }

        /// Kursor wyszedł z pola (klik obok, Tab, inne okno).
        func controlTextDidEndEditing(_: Notification) {
            if let editor, let saved {
                editor.selectedTextAttributes = saved.attributes
                editor.insertionPointColor = saved.caret
            }
            saved = nil
            parent.onLeave()
        }
    }
}
