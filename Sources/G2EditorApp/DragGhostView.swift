// DragGhostView.swift
// Moduł przeciągany z biblioteki, gdy kursor jest już nad kanwą. Ma dokładnie rozmiar,
// jaki moduł zajmie po puszczeniu. Wygląd wybiera się w Settings ▸ Display (`DragGhostStyle`).

import G2Core
import G2EditorCore
import SwiftUI

struct DragGhostView: View {
    let module: ModuleDef
    let zoom: CGFloat

    @AppStorage(DragGhostStyle.storageKey) private var style = DragGhostStyle.picture.rawValue
    @AppStorage(DragGhostLook.opacityKey) private var opacity = DragGhostLook.defaultOpacity
    @AppStorage(DragGhostLook.darkenKey) private var darken = DragGhostLook.defaultDarken
    @AppStorage(DragGhostLook.frameWidthKey) private var frameWidth = DragGhostLook.defaultFrameWidth
    @AppStorage(DragGhostFrameColor.storageKey) private var frameColor = DragGhostFrameColor.defaultColor.rawValue

    static func size(of module: ModuleDef, zoom: CGFloat) -> CGSize {
        CGSize(width: PatchLayout.moduleWidth * zoom,
               height: CGFloat(module.height) * PatchLayout.ySpan * zoom)
    }

    var body: some View {
        let size = Self.size(of: module, zoom: zoom)
        let picture = picture
        Group {
            if let image = picture {
                // Podgląd ma dookoła `capPad` tła — wystaje poza ramkę i jest przycięty.
                let margin = 2 * ModulePreviewCache.capPad * zoom
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: size.width + margin, height: size.height + margin)
                    .overlay {
                        // Pasek tytułu (`Name`) to sam napis, którego podgląd nie ma.
                        if module.height == 1 {
                            Text(module.shortName)
                                .font(.system(size: 5.5 * zoom, weight: .semibold))
                                .foregroundStyle(CanvasTheme.stored.moduleName)
                        }
                    }
                    .overlay(Color.black.opacity(darken))
                    // Najpierw jeden obraz, potem krycie — inaczej każda warstwa
                    // prześwitywałaby osobno.
                    .compositingGroup()
                    .opacity(opacity)
            } else {
                darkBox(height: size.height)
            }
        }
        .frame(width: size.width, height: size.height)
        .clipped()
        .overlay { frame(aroundPicture: picture != nil) }
    }

    /// Ramka grafiki ma zawsze pełne krycie (słabsza ginie na jasnych panelach) i leży do
    /// środka, więc nawet gruba nie zmienia rozmiaru, po którym celuje się w miejsce na kanwie.
    @ViewBuilder
    private func frame(aroundPicture: Bool) -> some View {
        if !aroundPicture {
            Rectangle().stroke(Color.white.opacity(0.6), lineWidth: 1)
        } else if frameWidth > 0 {
            Rectangle().strokeBorder((DragGhostFrameColor(rawValue: frameColor) ?? .defaultColor).color, lineWidth: frameWidth)
        }
    }

    /// `nil` = ciemne pole: z wyboru, bo podgląd jeszcze się nie narysował albo wyszedł
    /// awaryjny rysunek, który ma inne marginesy (`ModulePreviewCache.render`).
    private var picture: NSImage? {
        guard style != DragGhostStyle.darkBox.rawValue,
              let image = ModulePreviewCache.shared.image(forTypeID: module.id),
              image.size == ModulePreviewCache.previewPointSize(typeID: module.id,
                                                                zoom: ModulePreviewCache.previewZoom)
        else { return nil }
        return image
    }

    private func darkBox(height: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            Color.black.opacity(0.80)
            Rectangle()
                .fill(ModuleBrowserPalette.color(module.page))
                .frame(width: 4)
                .frame(maxHeight: .infinity, alignment: .leading)
            Text(module.shortName)
                .font(.system(size: max(min(height * 0.28, 13.0), 9.0), weight: .semibold))
                .foregroundStyle(.white)
                .padding(.leading, PatchLayout.dragGhostLabelLeadingPadding)
                .padding(.top, 3)
        }
    }
}

/// Próbka do Settings ▸ Display: róg przeciąganego modułu nad innym modułem. Tylko wycinek,
/// żeby nie zabierać miejsca — wystarczy, żeby ocenić krycie, przyciemnienie i ramkę.
struct DragGhostSwatch: View {
    static let size = CGSize(width: 74, height: 50)

    private static let zoom: CGFloat = 1.5
    private static let draggedTypeID = 7 // OscB
    private static let belowTypeID = 121 // SeqNote
    /// Róg przeciąganego modułu w próbce — z lewej i z góry widać to, co leży pod nim.
    private static let corner = CGPoint(x: 14, y: 12)
    /// Kawałek modułu pod spodem: ciemne suwaki i jasny panel naraz.
    private static let belowOffset = CGSize(width: -40, height: -8)

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color(white: 0.16)
            if let image = ModulePreviewCache.shared.image(forTypeID: Self.belowTypeID) {
                let scale = Self.zoom / ModulePreviewCache.previewZoom
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: image.size.width * scale, height: image.size.height * scale)
                    .offset(Self.belowOffset)
            }
            if let module = ModuleDatabase.module(id: Self.draggedTypeID) {
                DragGhostView(module: module, zoom: Self.zoom)
                    .offset(x: Self.corner.x, y: Self.corner.y)
            }
        }
        .frame(width: Self.size.width, height: Self.size.height, alignment: .topLeading)
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.primary.opacity(0.25), lineWidth: 1))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

extension DragGhostFrameColor {
    var color: Color {
        switch self {
        case .white: .white
        case .red: Color(red: 0.93, green: 0.13, blue: 0.11)
        case .black: .black
        }
    }
}

/// Kropki z kolorami ramki; wybrana ma obwódkę w kolorze akcentu.
struct DragGhostFrameDots: View {
    @Binding var selection: String

    var body: some View {
        HStack(spacing: 6) {
            ForEach(DragGhostFrameColor.allCases, id: \.self) { choice in
                Button { selection = choice.rawValue } label: {
                    Circle()
                        .fill(choice.color)
                        .overlay(Circle().strokeBorder(Color.primary.opacity(0.35), lineWidth: 0.5))
                        .frame(width: 12, height: 12)
                        .padding(3)
                        .overlay(Circle().strokeBorder(Color.accentColor, lineWidth: 1.5)
                            .opacity(selection == choice.rawValue ? 1 : 0))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("\(choice.title) frame")
                .accessibilityLabel("\(choice.title) frame")
                .accessibilityAddTraits(selection == choice.rawValue ? .isSelected : [])
            }
        }
    }
}
