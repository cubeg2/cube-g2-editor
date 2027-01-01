// SequenceChordControls.swift
// Create ▸ Chords: the mood, chords for the melody, the rest of a row, how the chords are played, progressions and rows
// put aside to compare.
// → [[Docs/ui/sequence-editor-redesign]] "Akordy"

import G2Core
import G2EditorCore
import SwiftUI

struct SequenceChordControls: RestingPatchView {
    let creator: SequenceCreator
    let settings: SequenceCreateSettings

    private var context: SequenceSlotContext {
        creator.context
    }

    private var memory: SequenceEditorMemory {
        .shared
    }

    /// A setting that makes the idea being heard out of date.
    private func change(_ action: () -> Void) {
        memory.dropIdea(in: context.state)
        action()
    }

    var content: some View {
        CreateSection("Chords above the steps") { above }
        if !context.chordVoices.isEmpty { CreateSection("How they play") { playing } }
        ChordRowsToTry(creator: creator, settings: settings)
        CreateSection("New chords", text: "what the ideas are like") { recipe }
    }

    @ViewBuilder
    private var above: some View {
        let hasChords = memory.shownChords(of: context.slot, in: context.state).contains { $0 != nil }
        SeqWrapLayout(hSpacing: 6, vSpacing: 6) {
            TopBarButton(content: .text("Fit my melody"), isEnabled: !context.lineSequencers.isEmpty) { creator.showChordsUnderMelody() }
                .help("Finds chords that suit the notes you have, those of all note sequencers together. The notes stay as they are.")
            TopBarButton(content: .text("Fill the rest"), isEnabled: creator.canContinueChords) { creator.continueChords() }
                .help("Choose the first chord above the steps, and this adds the others to suit it. Chords you chose yourself stay; "
                    + "with none missing, only those with a closed padlock do. Every click is another try.")
            TopBarButton(content: .text("Chord hints"), isOn: memory.chordHints, tint: SeqColor.blue) { memory.chordHints.toggle() }
                .help(ChordHintsButton.help)
        }
        LoopAdditions(maker: SequenceLoopMaker(creator: creator), only: .chords)
        if !hasChords {
            Text("No chords yet: choose a progression, or let them fit your melody.").font(.system(size: 11)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        CreatePicker(title: "Ready row", options: SequenceHarmony.progressions.map { progression in
            let names = progression.degrees(in: memory.scale).map { SequenceCreator.chordName(.degree($0)) }.joined(separator: " ")
            return ("\(progression.name)  \(progression.style)  (\(names))", progression.id)
        }, groups: SequenceHarmony.ProgressionGroup.allCases.map { ($0.rawValue, $0.progressions.count) }, selection: settings.progression, placeholder: "Choose…") { id in
            if let progression = SequenceHarmony.progressions.first(where: { $0.id == id }) { creator.show(progression) }
        }
        .help("Ready rows of four chords, by kind. They follow the key and the scale, so each scale gives them another colour.")
        let longest = context.noteSequencers.map(\.steps).max() ?? SequencerLayout.steps
        ForEach(creator.shortUnderChords, id: \.target) { editor in
            TopBarButton(content: .text("Make \(context.name(editor)) \(longest) steps"), isEnabled: editor.partRefusal == nil) {
                creator.lengthen(editor)
            }
            .help(editor.partRefusal?.text ?? "Adds modules that start as a copy of the notes it has. One ⌘Z removes them.")
        }
    }

    @ViewBuilder
    private var recipe: some View {
        SeqWrapLayout(hSpacing: 6, vSpacing: 6) {
            ForEach(SequenceHarmony.Mood.allCases) { mood in
                TopBarButton(content: .text(mood.rawValue), isOn: settings.mood == mood, tint: SeqColor.blue) {
                    change {
                        settings.mood = mood
                        settings.journey = mood.journey
                        settings.tension = mood.tension
                    }
                }
            }
        }
        CreateSlider(title: "Journey", value: settings.journey, range: 0 ... 100) { value in
            change {
                settings.journey = value
                settings.mood = nil
            }
        }
        .help("How often the chord changes")
        CreateSlider(title: "Tension", value: settings.tension, range: 0 ... 100) { value in
            change {
                settings.tension = value
                settings.mood = nil
            }
        }
        .help("How often it goes to a restless chord instead of a settled one")
        CreateSlider(title: "Safe – Bold", value: settings.boldness, range: 0 ... 100) { value in change { settings.boldness = value } }
            .help("For the ideas, Fill the rest and the passing chord. Safe: the plain chords of the scale. Further on: sevenths and other richer "
                + "chords" + (context.keptNotes == nil ? ", past a third also some from outside the scale." : " (Keep in key is on, so all stay in the scale)."))
    }

    // MARK: How the chords are played

    @ViewBuilder
    private var playing: some View {
        let style = creator.chordStyle, refusal = creator.chordStyleRefusal
        Group {
            CreatePicker(title: "Play", options: SequenceVoicing.Rhythm.allCases.map { ($0.rawValue, $0) },
                         groups: SequenceVoicing.RhythmGroup.allCases.map { ($0.rawValue, $0.rhythms.count) }, selection: style.rhythm)
            { rhythm in
                set { $0.rhythm = rhythm }
            }
            .help("How the chord sound plays: \(style.rhythm.summary.prefix(1).lowercased() + style.rhythm.summary.dropFirst())")
            CreateRow(title: "Notes") {
                button("Close", isOn: !style.isOpen) { $0.isOpen = false }
                    .help("The notes of the chord lie next to each other")
                button("Open", isOn: style.isOpen) { $0.isOpen = true }
                    .help("The notes lie further apart: wider, with more air. An arpeggio is doubled an octave lower and higher.")
                Spacer(minLength: 0)
            }
            CreateRow(title: "Height") {
                ForEach([(-1, "Low"), (0, "Middle"), (1, "High")], id: \.0) { octave, name in
                    button(name, isOn: style.octave == octave) { $0.octave = octave }
                        .help(octave == 0 ? "Between the bass and the melody" : "The whole chord an octave \(octave < 0 ? "lower" : "higher")")
                }
                Spacer(minLength: 0)
            }
        }
        .disabled(refusal != nil)
        .opacity(refusal == nil ? 1 : 0.5)
        if let refusal {
            Text("\(refusal), so the way they play stays.").font(.system(size: 11)).foregroundStyle(.secondary)
        }
    }

    private func button(_ title: String, isOn: Bool, _ change: @escaping (inout SequenceVoicing.Style) -> Void) -> some View {
        TopBarButton(content: .text(title), isOn: isOn, tint: SeqColor.blue) { set(change) }
    }

    private func set(_ change: (inout SequenceVoicing.Style) -> Void) {
        var style = creator.chordStyle
        change(&style)
        creator.setChordStyle(style)
    }
}

/// Rows of chords put aside: a click plays one over the melody, a star keeps it for all patches.
private struct ChordRowsToTry: RestingPatchView {
    let creator: SequenceCreator
    let settings: SequenceCreateSettings

    private static let few = 5

    var content: some View {
        let memory = SequenceEditorMemory.shared, heard = creator.heardRow, shelf = memory.chordShelf
        let kept = settings.showsAllChordRows ? shelf.kept[...] : shelf.kept.prefix(Self.few)
        CreateSection("Rows to try", text: shelf.tries.isEmpty && shelf.kept.isEmpty ? "to compare" : nil) {
            ForEach(shelf.tries) { row($0, isKept: false, heard: heard) }
            ForEach(kept) { row($0, isKept: true, heard: heard) }
            if shelf.kept.count > Self.few {
                TopBarButton(content: .text(settings.showsAllChordRows ? "Show fewer" : "Show all \(shelf.kept.count) kept")) {
                    settings.showsAllChordRows.toggle()
                }
            }
        } trailing: {
            TopBarButton(content: .text("Put aside"), isEnabled: heard.contains { $0 != nil } && shelf.row(like: heard) == nil) {
                memory.changeChordShelf { $0.putAside(heard) }
            }
            .help("Remembers the chords you hear now, so you can try others and come back. They stay until the app quits; a star keeps them for good.")
        }
    }

    private func row(_ row: SequenceChordShelf.Row, isKept: Bool, heard: [SequenceChord?]) -> some View {
        let isHeard = row.spread(over: heard.count) == heard
        let names = row.chords.map { $0.map { SequenceCreator.chordName($0) } ?? "–" }.joined(separator: "  ")
        return HStack(spacing: 2) {
            Button { creator.show(row) } label: {
                Text(names).font(.system(size: 12, weight: .medium)).lineLimit(1).truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, 8)
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
            }
            .help("\(names). Click to hear these chords with your melody; Keep or Back decides.")
            Button { SequenceEditorMemory.shared.changeChordShelf { $0.toggleStar(row.id) } } label: {
                icon(isKept ? "star.fill" : "star", isKept ? AnyShapeStyle(SeqColor.orange) : AnyShapeStyle(.secondary))
            }
            .help(isKept ? "Take it off the shelf; it stays here until the app quits" : "Keep it for good, for all patches")
            .accessibilityLabel(isKept ? "Remove from the shelf" : "Keep for good")
            Button { SequenceEditorMemory.shared.changeChordShelf { $0.remove(row.id) } } label: { icon("xmark", AnyShapeStyle(.secondary)) }
                .help("Remove this row")
                .accessibilityLabel("Remove this row")
        }
        .buttonStyle(.plain)
        .frame(height: 24)
        .background(RoundedRectangle(cornerRadius: 5).fill(isHeard ? SeqColor.orange.opacity(0.2) : SeqColor.card))
        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(isHeard ? SeqColor.orange : SeqColor.cardBorder, lineWidth: 1))
    }

    private func icon(_ name: String, _ style: AnyShapeStyle) -> some View {
        Image(systemName: name).font(.system(size: 10)).foregroundStyle(style).frame(width: 22, height: 24).contentShape(Rectangle())
    }
}
