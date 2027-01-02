// PatchCanvasView+ButtonNames.swift
// Names on the buttons of mixers, switches and constants: how they are drawn and "Edit Name…".

import AppKit
import G2Core
import G2EditorCore
import SwiftUI

/// Names read from the patch once per change of the section, not at every frame.
final class ButtonNameTable {
    private let raw: [UInt8]?
    private let contents: [Int: [UInt8]]
    private var names: [Int: G2ButtonNames] = [:]
    /// The last tables used: two areas of four slots, and the slots as they were a moment ago.
    private static var recent: [ButtonNameTable] = []
    private static let capacity = 16

    private init(raw: [UInt8]?) {
        self.raw = raw
        let entries = raw.flatMap(G2ModuleLabelSection.init(raw:))?.entries ?? []
        contents = Dictionary(entries.map { ($0.moduleID, $0.content) }, uniquingKeysWith: { first, _ in first })
    }

    static func table(for raw: [UInt8]?) -> ButtonNameTable {
        if let found = recent.first(where: { $0.raw == raw }) { return found }
        let table = ButtonNameTable(raw: raw)
        recent.insert(table, at: 0)
        if recent.count > capacity { recent.removeLast() }
        return table
    }

    func names(of module: G2Module) -> G2ButtonNames? {
        if let known = names[module.id], known.typeID == module.typeID { return known }
        let read = G2ButtonNames(typeID: module.typeID, content: contents[module.id])
        names[module.id] = read
        return read
    }
}

/// A name in the narrow font of the labels, always in the same size. Where the button is too narrow for all of it,
/// as in MixFader, only the beginning is shown: small letters were hard to read (Kuba, 2027-01-02). The G2 and the
/// tooltip show the whole name. The original editor cut names off too, on both sides.
enum ButtonNameFont {
    private struct Key: Hashable {
        let text: String
        let room: CGFloat
    }

    private static var shown: [Key: String] = [:]
    /// A little more than the other buttons: narrow letters look smaller.
    static let size: CGFloat = UIFont.buttonLabel * 1.15
    private static let margin: CGFloat = 0.5

    static func shownPart(of name: String, in buttonWidth: CGFloat) -> String {
        let key = Key(text: name, room: buttonWidth - 2 * margin)
        if let known = shown[key] { return known }
        var part = name
        while part.count > 1, width(of: part) > key.room {
            part = String(part.dropLast()).trimmingCharacters(in: .whitespaces)
        }
        if shown.count > 2000 { shown.removeAll() }
        shown[key] = part
        return part
    }

    private static func width(of text: String) -> CGFloat {
        let font = NSFont.systemFont(ofSize: size, weight: .bold, width: .condensed)
        return NSAttributedString(string: text, attributes: [.font: font]).size().width
    }
}

extension PatchCanvasView {
    /// Names on the buttons of a module; `nil` when its type has none.
    func buttonNames(of module: G2Module) -> G2ButtonNames? {
        guard G2ButtonNames.hasNames(typeID: module.typeID) else { return nil }
        return ButtonNameTable.table(for: patch.moduleCustomData[area.rawValue]).names(of: module)
    }

    func drawButtonName(_ ctx: GraphicsContext, _ name: String, in rect: CGRect, color: Color) {
        ctx.draw(
            Text(ButtonNameFont.shownPart(of: name, in: rect.width))
                .font(.system(size: ButtonNameFont.size, weight: .bold))
                .fontWidth(.condensed)
                .foregroundColor(color),
            at: CGPoint(x: rect.midX, y: rect.midY),
            anchor: .center
        )
    }

    // MARK: - Edit Name

    private struct NamedButton {
        let moduleID: Int
        let paramIndex: Int
        let position: Int
        let name: String
        let rect: CGRect
    }

    /// The button under the cursor, or the one that belongs to the knob under it (a channel of a mixer).
    private func namedButton(for hit: ParamHoverHit, at point: CGPoint) -> NamedButton? {
        guard !hit.usesModes, let module = modules.first(where: { $0.id == hit.moduleID }),
              let names = buttonNames(of: module), let ui = ModuleUIDatabase.shared.uiDef(forID: module.typeID)
        else { return nil }
        let parameter = hit.isKnob
            ? ModuleParameterLinks.buttonParameter(moduleTypeID: module.typeID, knobParameter: hit.paramIndex)
            : hit.paramIndex
        guard let parameter, let own = names.names(of: parameter) else { return nil }
        let rect = PatchLayout.moduleRect(module, def: moduleDefinition(module.typeID),
                                          rowOffset: rowOffset, allModules: modules)
        if let button = ui.buttonsText.first(where: { $0.codeRef == parameter }), let name = own.first {
            return NamedButton(moduleID: module.id, paramIndex: parameter, position: 0, name: name,
                               rect: buttonTextRect(button, module: module, ui: ui, in: rect))
        }
        guard let radio = ui.buttonsRadio.first(where: { $0.codeRef == parameter }) else { return nil }
        let rects = radioButtonRects(radio, module: module, ui: ui, rect: rect)
        guard let position = rects.firstIndex(where: { $0.insetBy(dx: -2, dy: -2).contains(point) }),
              own.indices.contains(position) else { return nil }
        return NamedButton(moduleID: module.id, paramIndex: parameter, position: position,
                           name: own[position], rect: rects[position])
    }

    /// "Edit Name…" (manual, p. 70), also in the menu of the knob of a channel.
    @ViewBuilder
    func editNameItem(for hit: ParamHoverHit) -> some View {
        let point = CGPoint(x: hoverScreenPt.x / zoom, y: hoverScreenPt.y / zoom)
        if let button = namedButton(for: hit, at: point) {
            Button(hit.isKnob ? "Edit Button Name (\(button.name))…" : "Edit Name…") {
                keyHint = nil
                activeModuleID = button.moduleID
                valueEntry = ValueEntryState(moduleID: button.moduleID, paramIndex: button.paramIndex,
                                             strip: button.rect, input: ValueEntryInput(text: button.name),
                                             namePosition: button.position)
            }
            .disabled(commands.renameButton == nil)
        }
    }
}
