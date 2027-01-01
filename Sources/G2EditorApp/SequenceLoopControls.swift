// SequenceLoopControls.swift
// The Loop side of Create: a style, a mood, one button, six loops to click, and what to change in the one you like.
// → [[Docs/ui/sequence-editor-redesign]] "Make a loop"

import G2Core
import G2EditorCore
import SwiftUI

struct SequenceLoopControls: RestingPatchView {
    let maker: SequenceLoopMaker
    let settings: SequenceCreateSettings
    /// The column is low: style and mood are lists, not rows of buttons.
    let isLow: Bool

    private var memory: SequenceEditorMemory {
        .shared
    }

    var content: some View {
        CreateSection("New loop") { recipe }
        ideas
        LoopAdditions(maker: maker)
        CreateSection("Parts", text: "make one anew, or hold what you like") {
            parts
            if maker.hasLoop {
                HStack(spacing: 5) {
                    push("Calmer", maker.canPush(busy: -1), "Fewer notes and hits") { maker.push(busy: -1) }
                    push("Busier", maker.canPush(busy: 1), "More notes and hits") { maker.push(busy: 1) }
                    push("Lower", maker.canPush(octave: -1), "The melody an octave lower") { maker.push(octave: -1) }
                    push("Higher", maker.canPush(octave: 1), "The melody an octave higher") { maker.push(octave: 1) }
                }
            }
        }
        LoopSong(maker: maker, settings: settings)
        LoopFavourites(maker: maker, settings: settings)
        roles
    }

    @ViewBuilder
    private var recipe: some View {
        if isLow {
            CreatePicker(title: "Style", options: [("Free", nil)] + SequenceLoopStyle.allCases.map { ($0.rawValue, Optional($0)) },
                         selection: .some(settings.loopStyle)) { style in maker.choose { $0.loopStyle = style } }
                .help("Gives the drums, the bass and the tempo")
            CreatePicker(title: "Mood", options: SequenceHarmony.Mood.allCases.map { ($0.rawValue, $0) }, selection: settings.loopMood) { mood in
                maker.choose { $0.loopMood = mood }
            }
            .help("Gives the scale, the chords and the melody")
        } else {
            caption("Style", "gives the drums, the bass and the tempo")
            SeqWrapLayout(hSpacing: 5, vSpacing: 5) {
                choice("Free", isOn: settings.loopStyle == nil) { $0.loopStyle = nil }
                    .help("No style: the mood gives the rhythm too")
                ForEach(SequenceLoopStyle.allCases) { style in
                    choice(style.rawValue, isOn: settings.loopStyle == style) { $0.loopStyle = style }
                }
            }
            caption("Mood", "gives the scale, the chords and the melody")
            SeqWrapLayout(hSpacing: 5, vSpacing: 5) {
                ForEach(SequenceHarmony.Mood.allCases) { mood in
                    choice(mood.rawValue, isOn: settings.loopMood == mood) { $0.loopMood = mood }.help(mood.loopScale.title)
                }
            }
        }
        TopBarButton(content: .text("Make a loop"), isOn: true, tint: SeqColor.orange, fillsWidth: true) { maker.make() }
            .help("Six loops for all sequencers of the slot; the first one plays at once. The old pattern is safe until you press Keep.")
        LoopTempo(maker: maker, recipe: SequenceLoopTempo(style: settings.loopStyle, mood: settings.loopMood))
    }

    // MARK: The six

    @ViewBuilder
    private var ideas: some View {
        let takes = maker.takes
        if !takes.isEmpty || maker.current != nil {
            CreateSection("Loops", text: "click to listen") {
                if !takes.isEmpty {
                    LoopGrid {
                        ForEach(maker.ideas) { idea in
                            IdeaButton(idea: idea, isPicked: memory.audition.isActive && settings.picked == idea.id,
                                       star: (maker.isFavourite(takes[idea.id]), { maker.toggleFavourite(takes[idea.id]) }), keep: maker.keep) { maker.pick(idea.id) }
                        }
                    }
                }
                if let current = maker.current {
                    HStack(spacing: 5) {
                        TopBarButton(content: .text("Six more like this one"), isEnabled: maker.canVary, fillsWidth: true) { maker.makeSimilar() }
                            .help("Six loops that differ from this one in a single thing each")
                        let isFavourite = maker.isFavourite(current)
                        TopBarButton(content: .icon(isFavourite ? "star.fill" : "star"), isOn: isFavourite, tint: SeqColor.orange) { maker.toggleFavourite(current) }
                            .help(isFavourite ? "Take this loop off the favourites" : "Put the loop you hear among the favourites")
                            .accessibilityLabel("Favourite")
                    }
                }
            }
        }
    }

    // MARK: Who plays what

    @ViewBuilder
    private var roles: some View {
        Button { settings.showsRoles.toggle() } label: {
            HStack(spacing: 4) {
                Image(systemName: settings.showsRoles ? "chevron.down" : "chevron.right").font(.system(size: 9, weight: .semibold))
                    .frame(width: 10)
                caption("Who plays what", settings.showsRoles ? nil : summary).lineLimit(1)
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Which row plays which part of a loop. Guessed from the names and the cables; choose something else here.")
        if settings.showsRoles {
            ForEach(maker.rows) { row in
                let roles = row.lane.editor.layout.kind == .note ? SequenceLoopRole.notes : SequenceLoopRole.drums
                CreatePicker(title: row.lane.name, options: roles.map { ($0.rawValue, Optional($0)) } + [("Nothing", nil)],
                             selection: .some(row.role)) { maker.setRole($0, of: row) }
                    .disabled(!row.isFree)
                    .help(row.isFree ? "What \(row.lane.name) plays in a loop (\(row.lane.targetText))" : "\(row.lane.name) is on Hold or muted, so a loop leaves it alone")
            }
        }
    }

    private var summary: String {
        maker.rows.compactMap { row in row.role.map { $0.rawValue == row.lane.name ? row.lane.name : "\(row.lane.name): \($0.rawValue.lowercased())" } }
            .joined(separator: ", ")
    }

    private func caption(_ title: String, _ text: String?) -> some View {
        LoopCaption(title: title, text: text)
    }

    private func choice(_ title: String, isOn: Bool, _ change: @escaping (SequenceCreateSettings) -> Void) -> some View {
        TopBarButton(content: .text(title), isOn: isOn, tint: SeqColor.blue) { maker.choose(change) }
    }

    private func push(_ title: String, _ isEnabled: Bool, _ help: String, action: @escaping () -> Void) -> some View {
        TopBarButton(content: .text(title), isEnabled: isEnabled, fillsWidth: true, action: action).help(help)
    }

    // MARK: Parts

    private var parts: some View {
        VStack(spacing: 5) {
            ForEach(SequenceLoop.Part.allCases.filter { maker.available.contains($0) }) { part in
                HStack(spacing: 5) {
                    Text(part.rawValue).font(.system(size: 12)).frame(width: 52, alignment: .leading)
                    if part == .melody {
                        renew("Rhythm", .melodyRhythm, "Another rhythm for the melody; its notes stay")
                        renew("Notes", .melodyNotes, "Other notes in the same rhythm")
                    }
                    renew(part == .melody ? "Both" : "New", .part(part), "Another \(part == .chords ? "set of chords" : part.rawValue.lowercased()); the rest stays")
                    TopBarButton(content: .text("Hold"), isOn: maker.isHeld(part), tint: SeqColor.orange,
                                 isEnabled: maker.isHeld(part) == settings.loopHeld.contains(part)) { maker.toggleHold(part) }
                        .help("The next loops leave the \(part.rawValue.lowercased()) as you hear \(part == .chords || part == .drums ? "them" : "it") now")
                }
            }
        }
    }

    private func renew(_ title: String, _ renewal: SequenceLoop.Renewal, _ help: String) -> some View {
        TopBarButton(content: .text(title), isEnabled: maker.canRenew(renewal.part), fillsWidth: true) { maker.renew(renewal) }
            .help(help)
            .accessibilityLabel("New \(renewal.part.rawValue.lowercased()) \(renewal.part == .melody ? title.lowercased() : "")")
    }
}

private struct LoopCaption: View {
    let title: String
    let text: String?

    var body: some View {
        (Text(title).fontWeight(.semibold) + Text(text.map { " " + $0 } ?? "").foregroundStyle(.secondary))
            .font(.system(size: 11)).padding(.top, 2)
    }
}

private struct LoopGrid<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) { content }
    }
}

/// What the patch lacks for a whole loop, each a click away. Also shown when no loop can be made yet.
struct LoopAdditions: RestingPatchView {
    let maker: SequenceLoopMaker
    /// `nil` = all of them.
    var only: SequenceLoopMaker.Addition?

    var content: some View {
        let additions = maker.additions.filter { only == nil || $0.addition == only }
        if !additions.isEmpty {
            if only == nil {
                CreateSection("Add", text: "what this patch does not have yet") { buttons(additions) }
            } else {
                buttons(additions)
            }
        }
    }

    @ViewBuilder
    private func buttons(_ additions: [(addition: SequenceLoopMaker.Addition, refusal: String?)]) -> some View {
        // Each as wide as its name: in equal columns "+ Chord sound" would not fit.
        SeqWrapLayout(hSpacing: 5, vSpacing: 5) {
            ForEach(additions, id: \.addition) { addition, refusal in
                TopBarButton(content: .text("+ \(addition.rawValue)"), isEnabled: refusal == nil) { maker.add(addition) }
                    .help(refusal ?? SequenceLoopMaker.help(addition))
            }
        }
        if additions.allSatisfy({ $0.refusal != nil }), let refusal = additions.first?.refusal {
            Text(refusal).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// One loop as a song in variations 1–8.
private struct LoopSong: RestingPatchView {
    let maker: SequenceLoopMaker
    @Bindable var settings: SequenceCreateSettings

    var content: some View {
        if maker.hasSong || maker.hasLoop {
            CreateSection("Song", text: maker.hasSong ? "in patterns 1–8" : "this loop in eight sections, patterns 1–8") { song }
        }
    }

    @ViewBuilder
    private var song: some View {
        if maker.hasSong {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 5), count: 4), spacing: 5) {
                ForEach(Array(SequenceLoop.Section.allCases.enumerated()), id: \.element) { index, section in
                    TopBarButton(content: .text("\(index + 1) \(section.rawValue)"), isOn: maker.section == section, tint: SeqColor.green, fillsWidth: true) {
                        maker.play(section)
                    }
                    .help("\(section.rawValue): \(section.summary). The same as variation button \(index + 1) on the G2.")
                }
            }
        }
        if maker.hasLoop {
            HStack(spacing: 8) {
                TopBarButton(content: .text(maker.hasSong ? "Make it again" : "Make a song"), fillsWidth: true) { maker.makeSong() }
                    .help("Writes the steps of all eight patterns: intro, groove, main, main 2, break, build, peak, outro. "
                        + "The loop you hear becomes Main. One ⌘Z brings the old patterns back.")
                Toggle("Same sound in all", isOn: .init(get: { !settings.songKeepsSounds }, set: { settings.songKeepsSounds = !$0 }))
                    .toggleStyle(.checkbox).controlSize(.small).font(.system(size: 11))
                    .help("On: every section also gets the knobs of the variation playing now. Off: each variation keeps its own sound.")
            }
        }
    }
}

/// The loops with a star; they play in any patch.
private struct LoopFavourites: RestingPatchView {
    let maker: SequenceLoopMaker
    let settings: SequenceCreateSettings

    /// One row of the grid.
    private static let few = 3

    var content: some View {
        let all = SequenceEditorMemory.shared.shelf.favourites
        if !all.isEmpty {
            CreateSection("Favourites", text: "in the key of this patch") {
                LoopGrid {
                    ForEach(settings.showsAllFavourites ? all : Array(all.prefix(Self.few))) { favourite in
                        IdeaButton(idea: maker.idea(favourite), isPicked: maker.isHeard(favourite),
                                   star: (true, { SequenceEditorMemory.shared.toggleFavourite(favourite.loop) }), keep: maker.keep) { maker.play(favourite) }
                    }
                }
            } trailing: {
                if all.count > Self.few {
                    TopBarButton(content: .text(settings.showsAllFavourites ? "Show fewer" : "Show all \(all.count)")) { settings.showsAllFavourites.toggle() }
                }
            }
        }
    }
}

/// The tempo the style was made for, and a button that sets it. A loop never changes the tempo by itself: Back would
/// not bring it back.
private struct LoopTempo: RestingPatchView {
    let maker: SequenceLoopMaker
    let recipe: SequenceLoopTempo

    private var state: PatchState {
        maker.creator.context.state
    }

    var content: some View {
        if let clock = maker.clock, let now = clock.bpm {
            let swing = clock.module.parameters[ClockGenSettings.swing], target = ClockGenSettings.swing(forPercent: recipe.swing)
            let isSet = now == clock.nearest(recipe.bpm) && swing == target
            let text = "\(recipe.bpm) BPM" + (recipe.swing > 50 ? ", swing \(recipe.swing)%" : "")
            HStack(spacing: 6) {
                Text(isSet ? "Plays at \(text)" : "Sounds right at \(text)").font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 0)
                if !isSet {
                    TopBarButton(content: .text("Set"), isEnabled: clock.canSet) {
                        clock.set(recipe.bpm)
                        state.setParameter(slot: maker.creator.context.slot, moduleID: clock.module.id, paramIndex: ClockGenSettings.swing,
                                           value: target, area: .voice)
                    }
                    .help(clock.canSet ? "Sets the tempo and the swing of the clock" : "The G2 follows an external MIDI clock")
                }
            }
        }
    }
}

/// A whole loop as a small picture: the melody on top, the bass, then hat, snare and kick.
struct LoopPicture: View {
    let loop: SequenceLoop.Rendered
    let colors: [SequenceLoop.Part: Color]

    var body: some View {
        Canvas { context, size in
            let width = size.width / CGFloat(max(1, loop.melody.count)), unit = size.height / 14
            func draw(_ notes: [Int?], from top: CGFloat, height: CGFloat, _ part: SequenceLoop.Part) {
                guard let color = colors[part] else { return }
                let played = notes.compactMap { $0 }
                let low = played.min() ?? 0, span = max(6, (played.max() ?? 0) - low)
                for (step, note) in notes.enumerated() {
                    guard let note else { continue }
                    let y = top + (height - 1.5) * (1 - CGFloat(note - low) / CGFloat(span))
                    context.fill(Path(CGRect(x: CGFloat(step) * width, y: y * unit, width: width * 0.9, height: unit * 1.5)), with: .color(color))
                }
            }
            draw(loop.melody, from: 0, height: 5, .melody)
            draw(loop.bass, from: 5.5, height: 3, .bass)
            for (line, hits) in [loop.hat, loop.snare, loop.kick].enumerated() {
                draw(hits.map { $0 ? 0 : nil }, from: 9 + CGFloat(line) * 1.7, height: 1.5, .drums)
            }
        }
    }
}

/// Motif, Repeat, Change, Ending: what every eight steps of the melody are.
struct LoopPhraseRow: View {
    let phrases: [SequenceLoop.Phrase]

    var body: some View {
        HStack(spacing: 0) {
            Color.clear.frame(width: labelWidth, height: 1)
            ForEach(phrases.indices, id: \.self) { index in
                Text(phrases[index].rawValue).font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .background(alignment: .bottom) { Rectangle().fill(Color.primary.opacity(0.2)).frame(height: 1).padding(.horizontal, 2) }
            }
        }
        .frame(height: 14)
        .help("The melody is a phrase: a motif, the motif again, the motif changed, and an ending with a rest")
    }
}
