// SequenceScalePicker.swift
// The scale list of the Sequence Editor: search, favourites, a picture of the twelve notes, and a filter that keeps
// only the scales holding every note of the patterns.
// → [[Docs/ui/sequence-editor-redesign]] "Lista skal"

import G2Core
import G2EditorCore
import SwiftUI

struct SequenceScalePicker: RestingPatchView {
    let context: SequenceSlotContext
    let choose: (MusicalScale) -> Void
    @Bindable private var memory = SequenceEditorMemory.shared
    @State private var search = ""
    @State private var fitting = false

    init(context: SequenceSlotContext, choose: @escaping (MusicalScale) -> Void) {
        self.context = context
        self.choose = choose
    }

    /// The played notes of every note sequencer, counted from the key.
    private var usedNotes: Set<Int> {
        Set(context.noteSequencers.flatMap { editor in
            (0 ..< editor.length).filter { editor.gates[$0] != 0 }.map { (editor.values[$0] - memory.root + 120) % 12 }
        })
    }

    var content: some View {
        let used = fitting ? usedNotes : []
        let fits = { (scale: MusicalScale) in
            (search.isEmpty || scale.title.localizedCaseInsensitiveContains(search)) && used.isSubset(of: scale.intervals)
        }
        let groups = [("Favourites", MusicalScale.allCases.filter(memory.favouriteScales.contains))]
            + MusicalScale.Group.allCases.map { ($0.rawValue, $0.scales) }
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                TextField("Search scales", text: $search).textFieldStyle(.roundedBorder)
                TopBarButton(content: .text("Fits my notes"), isOn: fitting, tint: SeqColor.blue) { fitting.toggle() }
                    .help("Only scales that contain every note the note sequencers play")
                Text("\(MusicalScale.allCases.filter(fits).count) of \(MusicalScale.allCases.count)")
                    .font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary)
                    .frame(width: 58, alignment: .trailing)
            }
            .padding(10)
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(groups, id: \.0) { name, scales in
                        let shown = scales.filter(fits)
                        if !shown.isEmpty {
                            Text(name).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                                .padding(.top, 8).padding(.leading, 6)
                            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible())], spacing: 2) {
                                ForEach(shown) { row($0) }
                            }
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 12)
            }
        }
        .frame(width: 640, height: 540)
    }

    private func row(_ scale: MusicalScale) -> some View {
        let favourite = memory.favouriteScales.contains(scale)
        return HStack(spacing: 2) {
            Button { choose(scale) } label: {
                HStack(spacing: 8) {
                    ScalePicture(scale: scale)
                    Text(scale.title).font(.system(size: 12)).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 6)
                .frame(height: 26)
                .background(RoundedRectangle(cornerRadius: 5).fill(memory.scale == scale ? SeqColor.blue.opacity(0.25) : .clear))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button { memory.favouriteScales.formSymmetricDifference([scale]) } label: {
                Image(systemName: favourite ? "star.fill" : "star")
                    .font(.system(size: 11))
                    .foregroundStyle(favourite ? SeqColor.yellow : Color.secondary.opacity(0.6))
                    .frame(width: 22, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(favourite ? "Remove \(scale.title) from favourites" : "Add \(scale.title) to favourites")
        }
    }
}

/// Twelve bars, the notes of the scale lit.
private struct ScalePicture: View {
    let scale: MusicalScale

    var body: some View {
        let intervals = Set(scale.intervals)
        Canvas { context, size in
            let width = size.width / 12
            for note in 0 ..< 12 {
                context.fill(Path(CGRect(x: CGFloat(note) * width, y: 0, width: width - 1.2, height: size.height)),
                             with: .color(intervals.contains(note) ? SeqColor.green : SeqColor.rim))
            }
        }
        .frame(width: 74, height: 14)
    }
}
