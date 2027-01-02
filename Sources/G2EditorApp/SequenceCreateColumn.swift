// SequenceCreateColumn.swift
// Right side of the Sequence Editor: Create. Rhythm, notes, chords and motion, with twelve ideas to click through. A
// click plays an idea; Keep or Back under the steps decides.
// → [[Docs/ui/sequence-editor-redesign]]

import G2Core
import G2EditorCore
import SwiftUI

struct SequenceCreateColumn: RestingPatchView {
    let context: SequenceSlotContext
    let lane: SequenceLane
    @Bindable private var settings = SequenceEditorMemory.shared.create
    @State private var height: CGFloat = 1000

    /// Under this height the loop side is short of room.
    private static let low: CGFloat = 640

    init(context: SequenceSlotContext, lane: SequenceLane) {
        self.context = context
        self.lane = lane
    }

    private var memory: SequenceEditorMemory {
        .shared
    }

    private var creator: SequenceCreator {
        SequenceCreator(context: context, lane: lane)
    }

    private var isHeld: Bool {
        memory.held.contains(lane.editor.target)
    }

    private var isValue: Bool {
        lane.editor.layout.kind == .value || lane.editor.layout.kind == .controlled
    }

    var content: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("Create").font(.system(size: 13, weight: .semibold))
                Spacer()
                Text(scope).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            }
            HStack(spacing: 6) {
                ForEach(SequenceCreateSettings.Mode.allCases) { mode in
                    TopBarButton(content: .text(mode.rawValue), isOn: settings.mode == mode, tint: SeqColor.blue, fillsWidth: true) {
                        change { settings.mode = mode }
                    }
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if let obstacle {
                        Text(obstacle).font(.system(size: 12)).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 8)
                        if settings.mode == .loop { LoopAdditions(maker: SequenceLoopMaker(creator: creator)) }
                    } else {
                        controls
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize)
            .background(GeometryReader { geometry in
                Color.clear.onAppear { height = geometry.size.height }.onChange(of: geometry.size.height) { height = $1 }
            })
            if obstacle == nil {
                Text(hint).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
    }

    // MARK: Words

    private var scope: String {
        switch settings.mode {
        case .loop: "all sequencers"
        case .rhythm where settings.together: "all rhythm rows"
        case .chords: "all note sequencers" + stepsShown
        case .motion where settings.motion == .orbit:
            creator.orbitPair?.y.map { "\(lane.name) and \(context.name($0))" } ?? lane.name
        default: lane.name + stepsShown
        }
    }

    /// Which steps of a chain Create works on.
    private var stepsShown: String {
        guard lane.editor.isChain else { return "" }
        let shown = settings.mode == .notes && creator.fitting.isOn ? creator.fitted(lane.editor) : lane.editor
        return " · steps \(shown.stepsText)"
    }

    /// Why this side has nothing to offer for the chosen sequencer.
    private var obstacle: String? {
        switch settings.mode {
        case .loop: SequenceLoopMaker(creator: creator).obstacle
        case .rhythm: !settings.together && isHeld ? held : nil
        case .notes:
            lane.editor.layout.kind != .note ? "Notes are for note sequencers. Choose a SeqNote on the left." : isHeld ? held : nil
        case .chords: context.noteSequencers.isEmpty ? "Chords move the notes of note sequencers, and this slot has none." : nil
        case .motion:
            !isValue && !(settings.motion == .accent && context.accentPair(lane.editor) != nil)
                ? "Motion is for sequencers of values. Choose a SeqVal, SeqLev or SeqCtr on the left, or add one with + Accent."
                : isHeld ? held : nil
        }
    }

    private var held: String {
        "\(lane.name) is on Hold. Release it on the left to get ideas."
    }

    private var hint: String {
        switch settings.mode {
        case .loop: SequenceLoopMaker(creator: creator).hint
        case .rhythm: settings.together ? "Sequencers on Hold stay out of it." : "Changes only which steps play. Notes and locked steps stay."
        case .notes where creator.fitting.isOn: "The other sequencer stays as it is. Locked steps stay."
        case .notes: "Notes follow the chord above each step. Locked steps stay."
        case .chords: creator.shortUnderChords.first.map { editor in
                "\(context.name(editor)) repeats after \(editor.total) steps, so it follows only chords 1–\(max(1, editor.steps / SequenceHarmony.stepsPerChord)). "
                    + "Make it longer to follow all."
            } ?? "Only notes under a changed chord move. Sequencers on Hold stay."
        case .motion:
            switch settings.motion {
            case .orbit: creator.orbitPair?.y.map { "One orbit draws two sequencers: left–right is \(lane.name), up–down is \(context.name($0))." }
                ?? "Draws \(lane.name). With a second value sequencer the orbit draws both."
            case .curve, .humanize: "Writes into \(lane.name). Locked steps stay."
            case .accent: "Fills the bars of the accent lane. Cable its Val output where you want it."
            }
        }
    }

    // MARK: Controls

    /// A setting that makes the idea being heard out of date.
    private func change(_ action: () -> Void) {
        memory.dropIdea(in: context.state)
        action()
    }

    @ViewBuilder
    private var controls: some View {
        switch settings.mode {
        case .loop: SequenceLoopControls(maker: SequenceLoopMaker(creator: creator), settings: settings, isLow: height < Self.low)
        case .rhythm:
            HStack(spacing: 6) {
                option("\(lane.name) only", isOn: !settings.together) { settings.together = false }
                option("All together", isOn: settings.together) { settings.together = true }
            }
            if settings.together {
                SequenceTogetherControls(creator: creator, settings: settings)
            } else {
                SequenceRhythmControls(creator: creator, lane: lane, settings: settings)
                ideas { changeSlider }
            }
        case .notes: SequenceMelodyTools(creator: creator, lane: lane, settings: settings)
            CreateSection("New melodies") {
                HStack(spacing: 6) {
                    option("On its own", isOn: !creator.fitting.isOn) { creator.fitting.isOn = false }
                    option("Fit to another", isOn: creator.fitting.isOn) { creator.fitting.isOn = true }
                        .help("Makes a second melody, notes and rhythm, for the one another sequencer plays")
                }
                Divider()
                if creator.fitting.isOn { SequenceFitControls(creator: creator) } else { notes }
            }
            if !creator.fitting.isOn || creator.fitObstacle == nil { ideas {} }
        case .chords: SequenceChordControls(creator: creator, settings: settings)
            ideas {}
        case .motion: motion
        }
    }

    private func option(_ title: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        TopBarButton(content: .text(title), isOn: isOn, tint: SeqColor.blue) { change(action) }
    }

    @ViewBuilder
    private var notes: some View {
        SeqWrapLayout(hSpacing: 6, vSpacing: 6) {
            ForEach(SequenceNoteStyle.allCases) { style in
                option(style.rawValue, isOn: settings.noteStyle == style) { settings.noteStyle = style }.help(style.help)
            }
        }
        if settings.noteStyle == .shape {
            ShapePad(creator: creator, settings: settings, color: lane.color)
            rangeSlider
        } else if settings.noteStyle == .arpeggio {
            CreatePicker(title: "Chord", options: arpeggioChords.map { ($0.title, $0.chord) }, selection: settings.arpChord) { chord in
                change { settings.arpChord = chord }
            }
            CreatePicker(title: "Direction", options: directions.flatMap(\.directions).map { ($0.title, $0) },
                         groups: directions.map { ($0.rawValue, $0.directions.count) }, selection: settings.arpDirection)
            { direction in
                change { settings.arpDirection = direction }
            }
            .help("\(settings.arpDirection.summary). With three notes some orders sound alike; more octaves tell them apart.")
            CreateSlider(title: "Octaves", value: settings.arpOctaves, range: 1 ... 3) { value in change { settings.arpOctaves = value } }
        } else {
            rangeSlider
            changeSlider
        }
    }

    private var rangeSlider: some View {
        CreateSlider(title: "Range", value: settings.range, range: 5 ... 24) { value in change { settings.range = value } }
            .help("How far above its lowest note the melody may go, in semitones")
    }

    private var changeSlider: some View {
        CreateSlider(title: "Change %", value: settings.change, range: 5 ... 100) { value in change { settings.change = value } }
            .help("The share of the steps an idea may change; the rest stay as they are")
    }

    /// The chord above each step, a chord type on the key note, a chord of the scale, or the notes the pattern has.
    private var directions: [ArpeggioDirection.Group] {
        ArpeggioDirection.Group.allCases
    }

    private var arpeggioChords: [(title: String, chord: ArpeggioChord?)] {
        let root = NoteName.pitchClass(memory.root)
        let degrees = 0 ..< SequenceArpeggio.degreeCount(of: memory.scale)
        func name(_ degree: Int, _ seventh: Bool) -> String {
            SequenceArpeggio.scaleChordName(degree: degree, seventh: seventh, scale: memory.scale, root: memory.root) { NoteName.pitchClass($0) }
        }
        return [("Chords above the steps", nil), ("Notes of the pattern", .pattern)]
            + ChordType.allCases.map { ("\(root)\($0.suffix)  \($0.title)", .type($0)) }
            + degrees.map { ("Degree \($0 + 1)  \(name($0, false))", .scaleDegree($0, seventh: false)) }
            + degrees.map { ("Degree \($0 + 1), seventh  \(name($0, true))", .scaleDegree($0, seventh: true)) }
    }

    private func keep() {
        memory.keepIdea(slot: context.slot, in: context.state)
    }

    /// `above` = a setting only the ideas have.
    private func ideas(@ViewBuilder above: () -> some View) -> some View {
        let shown = creator.ideas
        return CreateSection("Ideas", text: "click to listen") {
            above()
            if shown.isEmpty {
                Text("Nothing to change here: the steps are locked, or none of them plays.").font(.system(size: 11)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                ForEach(shown) { idea in
                    IdeaButton(idea: idea, isPicked: memory.audition.isActive && settings.picked == idea.id, keep: keep) {
                        creator.show(idea)
                    }
                }
            }
        } trailing: {
            TopBarButton(content: .text("New ideas"), isOn: true, tint: SeqColor.orange) { change { settings.seed += 1 } }
                .help("\(SequenceIdeas.count) other ideas. The one you hear goes away; Keep it first if you like it.")
        }
    }

    // MARK: Motion

    @ViewBuilder
    private var motion: some View {
        HStack(spacing: 6) {
            ForEach(SequenceCreateSettings.Motion.allCases) { motion in
                if motion != .accent || context.accentPair(lane.editor) != nil {
                    option(motion.rawValue, isOn: settings.motion == motion) { settings.motion = motion }
                }
            }
        }
        if settings.motion == .orbit, let pair = creator.orbitPair { orbitPicture(pair) }
        CreateSection(settings.motion.rawValue) { motionControls }
    }

    @ViewBuilder
    private var motionControls: some View {
        switch settings.motion {
        case .orbit:
            orbitSlider("Width", \.orbitWidth, 0 ... 63)
            orbitSlider("Height", \.orbitHeight, 0 ... 63)
            orbitSlider("Turns", \.orbitTurns, 1 ... 4)
            orbitSlider("Start", \.orbitStart, 0 ... lane.editor.steps - 1)
            generate("Draw orbit") { creator.showOrbit() }
        case .curve:
            CreatePicker(title: "Shape", options: SequenceCurve.allCases.map { ($0.title, $0) }, selection: settings.curveShape) { shape in
                settings.curveShape = shape
                creator.showCurve()
            }
            .help(settings.curveShape.help)
            curveSlider("Cycles", \.curveCycles, 1 ... 4)
            curveSlider("Phase", \.curvePhase, 0 ... lane.editor.steps - 1)
            curveSlider("Min %", \.curveLow, 0 ... 100)
            curveSlider("Max %", \.curveHigh, 0 ... 100)
            generate("Draw curve") {
                settings.seed += 1 // the random shapes come out different every time
                creator.showCurve()
            }
        case .humanize:
            CreateSlider(title: "Amount %", value: settings.humanize, range: 1 ... 100) { settings.humanize = $0 }
            generate("Humanize") { creator.showHumanized() }
                .help("Nudges the value of every step that plays by a small random amount. Every click is another try.")
        case .accent:
            CreateSlider(title: "Every", value: settings.accentEvery, range: 1 ... 8) { value in
                settings.accentEvery = value
                creator.showAccent()
            }
            .help("Every n-th hit is loud, the rest are soft (1 = all loud)")
            generate("Draw accents") { creator.showAccent() }
        }
    }

    private func orbitPicture(_ pair: (x: SequenceEditing, y: SequenceEditing?)) -> some View {
        CreateSection("Path") {
            OrbitPad(points: creator.orbit(), x: (lane.name, lane.color), y: pair.y.map { (context.name($0), context.lanes(of: $0)[0].color) },
                     editor: lane.editor)
                .frame(width: 210, height: 210)
                .frame(maxWidth: .infinity)
            let others = context.valueSequencers.filter { $0.target != lane.editor.target }
            if others.count > 1, let y = pair.y {
                CreatePicker(title: "Up–down", options: others.map { (context.name($0), $0.target) }, selection: y.target) { target in
                    change { settings.orbitY = target }
                }
            }
        }
    }

    private func orbitSlider(_ title: String, _ value: ReferenceWritableKeyPath<SequenceCreateSettings, Int>,
                             _ range: ClosedRange<Int>) -> some View
    {
        CreateSlider(title: title, value: settings[keyPath: value], range: range) {
            settings[keyPath: value] = $0
            creator.showOrbit()
        }
    }

    private func curveSlider(_ title: String, _ value: ReferenceWritableKeyPath<SequenceCreateSettings, Int>,
                             _ range: ClosedRange<Int>) -> some View
    {
        CreateSlider(title: title, value: settings[keyPath: value], range: range) {
            settings[keyPath: value] = $0
            creator.showCurve()
        }
    }

    private func generate(_ title: String, action: @escaping () -> Void) -> some View {
        TopBarButton(content: .text(title), isOn: true, tint: SeqColor.orange, action: action)
    }
}

// MARK: - One rhythm

private struct SequenceRhythmControls: RestingPatchView {
    let creator: SequenceCreator
    let lane: SequenceLane
    let settings: SequenceCreateSettings

    private var editor: SequenceEditing {
        lane.editor
    }

    var content: some View {
        let reading = creator.rhythm(of: lane)
        let euclid = reading.euclid
        let layer = min(settings.layer, euclid.extra.count)
        let played = editor.gates.prefix(editor.length)
        CreateSection("Rhythm") {
            RhythmRings(rings: [.init(gates: Array(played), color: SeqColor.green, editor: editor)],
                        big: "\(played.filter { $0 != 0 }.count)", small: "of \(editor.length) play")
            { step in
                editor.write(editor.changes(row: editor.gateRow, editor.gates.enumerated().map { $0.offset == step ? 1 - $0.element : $0.element }))
            }
            .frame(width: 170, height: 170)
            .frame(maxWidth: .infinity)
            .help("Click a dot to switch its step")
            RhythmBankPicker(selection: editor.memory.rhythmCursor[editor.target]) { creator.showRhythmBank($0) }
            WorldRhythmPicker(creator: creator, editor: editor)
        }
        CreateSection("Spread", text: "the hits evenly over the steps") {
            CreateSlider(title: "Hits", value: layer == 0 ? euclid.hits : euclid.extra[layer - 1].hits, range: 0 ... editor.length) { hits in
                apply(euclid, layer) { $0.hits = hits } extra: { $0.hits = hits }
            }
            .help("How many steps play, spread evenly")
            CreateSlider(title: "Rotate", value: layer == 0 ? euclid.rotation : euclid.extra[layer - 1].rotation,
                         range: 0 ... max(1, editor.length - 1))
            { rotation in
                apply(euclid, layer) { $0.rotation = rotation } extra: { $0.rotation = rotation }
            }
            tools(euclid, layer: layer, isEuclidean: reading.isEuclidean)
        }
    }

    /// Layers: the rhythm is the sum of up to four even spreads; Hits and Rotate act on the chosen one.
    private func tools(_ euclid: SequenceEditorMemory.Euclid, layer: Int, isEuclidean: Bool) -> some View {
        SeqWrapLayout(hSpacing: 6, vSpacing: 6) {
            ForEach(0 ... euclid.extra.count, id: \.self) { index in
                TopBarButton(content: .text(index == layer ? "Layer \(index + 1)" : "\(index + 1)"), isOn: index == layer, tint: SeqColor.blue) {
                    settings.layer = index
                }
                .help("Hits and Rotate act on this layer")
            }
            TopBarButton(content: .text("+"), isEnabled: euclid.extra.count < SequenceEditorMemory.Euclid.maxExtra) {
                var new = euclid
                new.extra.append(.init())
                settings.layer = new.extra.count
                creator.show(new)
            }
            .help("Add a layer: another rhythm played together with this one")
            if layer > 0 {
                TopBarButton(content: .text("−")) {
                    var new = euclid
                    new.extra.remove(at: layer - 1)
                    settings.layer = layer - 1
                    creator.show(new)
                }
                .help("Remove layer \(layer + 1)")
            }
            TopBarButton(content: .text("Invert"), isOn: euclid.invert, tint: SeqColor.blue) {
                var new = euclid
                new.invert.toggle()
                creator.show(new)
            }
            .help("Play the rests instead of the hits")
            if !isEuclidean {
                TopBarButton(content: .text("Even out")) { creator.show(euclid) }
                    .help("The same number of hits, spread evenly")
            }
            if editor.layout.kind == .note {
                TopBarButton(content: .text("Fill notes")) { creator.showFilledNotes() }
                    .help("Gives every step that plays a new note of the scale")
            }
            if editor.layout.kind == .event, editor.gateRow == 1 {
                TopBarButton(content: .text("Rests of row 1"), isOn: editor.memory.linkedRests.contains(editor.target), tint: SeqColor.blue) {
                    creator.toggleRests()
                }
                .help("Plays exactly where row 1 rests and follows every change of row 1 made in this window. "
                    + "Editing this row by hand, or a click here, ends it.")
            }
        }
    }

    private func apply(_ euclid: SequenceEditorMemory.Euclid, _ layer: Int,
                       first: (inout SequenceEditorMemory.Euclid) -> Void, extra: (inout SequenceEditorMemory.EuclidLayer) -> Void)
    {
        var new = euclid
        if layer == 0 { first(&new) } else { extra(&new.extra[layer - 1]) }
        creator.show(new)
    }
}

/// The 122 rhythms of the bank, by role in the menu and one after the other with the arrows.
struct RhythmBankPicker: View {
    let selection: Int?
    let choose: (Int) -> Void

    var body: some View {
        let total = SequenceRhythmBank.patterns.count
        CreateRow(title: "Bank") {
            CreateStepper { delta in choose(selection.map { ($0 + delta + total) % total } ?? (delta > 0 ? 0 : total - 1)) } content: {
                Menu(selection.map { SequenceRhythmBank.label(at: $0) } ?? "\(total) rhythms") {
                    ForEach(SequenceRhythmBank.Role.allCases) { role in
                        pages(role.title, SequenceRhythmBank.indices(of: role))
                    }
                    Divider()
                    pages("All rhythms", Array(SequenceRhythmBank.patterns.indices))
                }
            }
        }
    }

    private func pages(_ title: String, _ indices: [Int]) -> some View {
        Menu("\(title) (\(indices.count))") {
            ForEach(SequenceRhythmBank.pages(of: indices), id: \.first) { page in
                Menu("\(page[0] + 1)–\(page[page.count - 1] + 1)") {
                    ForEach(page, id: \.self) { index in
                        Toggle(SequenceRhythmBank.label(at: index), isOn: .init(get: { selection == index }, set: { _ in choose(index) }))
                    }
                }
            }
        }
    }
}

// MARK: - All together

private struct SequenceTogetherControls: RestingPatchView {
    let creator: SequenceCreator
    let settings: SequenceCreateSettings

    var content: some View {
        let lanes = creator.togetherLanes
        let meeting = creator.meeting
        CreateSection("All rhythms") {
            RhythmRings(rings: lanes.map { .init(gates: Array($0.editor.gates.prefix($0.editor.length)), color: $0.color, editor: $0.editor) })
                .frame(width: 180, height: 180)
                .frame(maxWidth: .infinity)
            CreatePicker(title: "Lengths", options: SequenceCreator.lengthSets.map { ($0.name, $0.name) }, selection: settings.lengths,
                         placeholder: "As they are") { creator.showLengths($0) }
                .help("Different lengths let the rhythms drift against each other")
            CreatePicker(title: "Kit", options: EuclidKit.all.map { ($0.name, $0.name) },
                         groups: EuclidKit.Group.allCases.map { ($0.rawValue, $0.kits.count) }, selection: settings.kit, placeholder: "Choose…")
            { name in
                if let kit = EuclidKit.all.first(where: { $0.name == name }) { creator.show(kit) }
            }
            .help(EuclidKit.all.first { $0.name == settings.kit }?.summary ?? "A ready set of rhythms, in the order of the list")
            TopBarButton(content: .text("Random for all"), isOn: true, tint: SeqColor.orange) { creator.showRandomTogether() }
                .help("A new rhythm for every row: sparse in the first (a kick), busy in the last (a hat)")
        }
        CreateSection("One rhythm for all rows") {
            CreatePicker(title: "Shared", options: SequenceCreateSettings.Shared.allCases.map { ($0.rawValue, $0) }, selection: settings.shared) { shared in
                settings.shared = shared
                creator.showShared()
            }
            .help("One rhythm for all rows: the same, each row shifted by Offset, its hits dealt out, or the first row plays it and the others fill its gaps")
            CreateSlider(title: "Hits", value: settings.sharedHits, range: 0 ... creator.longest) {
                settings.sharedHits = $0
                creator.showShared()
            }
            CreateSlider(title: "Offset", value: settings.sharedOffset, range: 0 ... creator.longest - 1) {
                settings.sharedOffset = $0
                creator.showShared()
            }
        }
        CreateSection("Meeting points") {
            MeetingPoints(counts: meeting.counts, rows: lanes.count)
            Text("The whole rhythm repeats after \(meeting.repeats) steps.").font(.system(size: 11)).foregroundStyle(.secondary)
        }
    }
}

/// How many rows hit on each step; two or more are a meeting.
private struct MeetingPoints: View {
    let counts: [Int]
    let rows: Int

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: SequencerLayout.steps), spacing: 2) {
            ForEach(counts.indices, id: \.self) { step in
                let count = counts[step]
                Text(count > 1 ? "\(count)" : "")
                    .font(.system(size: 10, weight: .semibold))
                    .frame(maxWidth: .infinity).frame(height: 18)
                    .background(RoundedRectangle(cornerRadius: 2)
                        .fill(count > 1 ? SeqColor.orange.opacity(count == rows ? 0.7 : 0.4) : count == 1 ? SeqColor.gridAlt : SeqColor.empty))
            }
        }
        .help("Steps where two or more rows hit together, and how many")
    }
}

// MARK: - Pictures

/// Rhythms on circles, step 1 at the top, clockwise. The dot of the step playing now is bright.
private struct RhythmRings: View {
    struct Ring {
        let gates: [Int]
        let color: Color
        let editor: SequenceEditing
    }

    let rings: [Ring]
    var big: String?
    var small: String?
    var toggle: ((Int) -> Void)?

    var body: some View {
        GeometryReader { geometry in
            let center = CGPoint(x: geometry.size.width / 2, y: geometry.size.height / 2)
            Canvas { context, size in
                for index in rings.indices {
                    draw(rings[index], radius: radius(index, size: size), center: center, in: context)
                }
            }
            ForEach(rings.indices, id: \.self) { index in
                RingPlayhead(ring: rings[index], radius: radius(index, size: geometry.size), center: center, dot: dot + 2)
            }
            if let big, let small {
                VStack(spacing: 0) {
                    Text(big).font(.system(size: 24, weight: .bold))
                    Text(small).font(.system(size: 11)).foregroundStyle(.secondary)
                }
                .position(center)
                .allowsHitTesting(false)
            }
        }
        .contentShape(Rectangle())
        .overlay {
            if let toggle, let ring = rings.first {
                GeometryReader { geometry in
                    Color.clear.contentShape(Rectangle()).onTapGesture { point in
                        let center = CGPoint(x: geometry.size.width / 2, y: geometry.size.height / 2)
                        let radius = radius(0, size: geometry.size)
                        let hit = ring.gates.indices.first { step in
                            let place = Self.place(step, of: ring.gates.count, radius: radius, center: center)
                            return hypot(place.x - point.x, place.y - point.y) < dot * 2
                        }
                        if let hit { toggle(hit) }
                    }
                }
            }
        }
    }

    private var dot: CGFloat {
        let most = rings.map(\.gates.count).max() ?? 0
        return rings.count > 1 ? 3.5 : most > 64 ? 2.5 : most > SequencerLayout.steps ? 4 : 7
    }

    private func radius(_ index: Int, size: CGSize) -> CGFloat {
        let outer = min(size.width, size.height) / 2 - 10
        return outer - CGFloat(index) * min(12, (outer - 12) / CGFloat(max(1, rings.count)))
    }

    static func place(_ step: Int, of count: Int, radius: CGFloat, center: CGPoint) -> CGPoint {
        let angle = -CGFloat.pi / 2 + CGFloat(step) * 2 * .pi / CGFloat(max(1, count))
        return CGPoint(x: center.x + radius * cos(angle), y: center.y + radius * sin(angle))
    }

    private func draw(_ ring: Ring, radius: CGFloat, center: CGPoint, in context: GraphicsContext) {
        context.stroke(Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)),
                       with: .color(.gray.opacity(0.35)), lineWidth: 1)
        let hits = ring.gates.indices.filter { ring.gates[$0] != 0 }
            .map { Self.place($0, of: ring.gates.count, radius: radius, center: center) }
        if hits.count > 1 {
            var shape = Path()
            shape.addLines(hits)
            shape.closeSubpath()
            context.fill(shape, with: .color(ring.color.opacity(rings.count > 1 ? 0.05 : 0.2)))
            context.stroke(shape, with: .color(ring.color.opacity(0.8)), style: StrokeStyle(lineWidth: 1.2, lineJoin: .round))
        }
        for (step, gate) in ring.gates.enumerated() {
            let place = Self.place(step, of: ring.gates.count, radius: radius, center: center)
            let circle = Path(ellipseIn: CGRect(x: place.x - dot, y: place.y - dot, width: dot * 2, height: dot * 2))
            if gate != 0 {
                context.fill(circle, with: .color(ring.color))
            } else {
                context.fill(circle, with: .color(SeqColor.field))
                context.stroke(circle, with: .color(.gray), lineWidth: 1.2)
            }
        }
    }
}

private struct RingPlayhead: View {
    let ring: RhythmRings.Ring
    let radius: CGFloat
    let center: CGPoint
    let dot: CGFloat

    var body: some View {
        if let step = SequencePlayhead.column(of: ring.editor), step < ring.gates.count {
            Circle().fill(SeqColor.ice).frame(width: dot * 2, height: dot * 2)
                .position(RhythmRings.place(step, of: ring.gates.count, radius: radius, center: center))
                .allowsHitTesting(false)
        }
    }
}

/// The path an orbit takes: left–right is one sequencer, up–down the other.
private struct OrbitPad: RestingPatchView {
    let points: (x: [Int], y: [Int])
    let x: (name: String, color: Color)
    let y: (name: String, color: Color)?
    let editor: SequenceEditing

    private func places(in size: CGSize) -> [CGPoint] {
        let margin: CGFloat = 12
        let width = size.width - 2 * margin, height = size.height - 2 * margin
        return zip(points.x, points.y).map { x, y in
            CGPoint(x: margin + width * CGFloat(x) / 127, y: margin + height * CGFloat(127 - y) / 127)
        }
    }

    var content: some View {
        GeometryReader { geometry in
            let places = places(in: geometry.size)
            Canvas { context, size in
                let middle = CGPoint(x: size.width / 2, y: size.height / 2)
                var axes = Path()
                axes.move(to: CGPoint(x: 8, y: middle.y))
                axes.addLine(to: CGPoint(x: size.width - 8, y: middle.y))
                axes.move(to: CGPoint(x: middle.x, y: 8))
                axes.addLine(to: CGPoint(x: middle.x, y: size.height - 8))
                context.stroke(axes, with: .color(.gray.opacity(0.4)), lineWidth: 1)
                var path = Path()
                path.addLines(places)
                path.closeSubpath()
                context.stroke(path, with: .color(SeqColor.ice), lineWidth: 1.5)
                for (step, place) in places.enumerated() {
                    let radius: CGFloat = step == 0 ? 6 : 4
                    context.fill(Path(ellipseIn: CGRect(x: place.x - radius, y: place.y - radius, width: radius * 2, height: radius * 2)),
                                 with: .color(SeqColor.ice))
                }
                context.draw(Text("\(x.name) →").font(.system(size: 11, weight: .medium)).foregroundStyle(x.color),
                             at: CGPoint(x: size.width - 8, y: size.height - 11), anchor: .trailing)
                if let y {
                    context.draw(Text("↑ \(y.name)").font(.system(size: 11, weight: .medium)).foregroundStyle(y.color),
                                 at: CGPoint(x: 8, y: 11), anchor: .leading)
                }
            }
            OrbitPlayhead(places: places, editor: editor)
        }
        .background(RoundedRectangle(cornerRadius: 7).fill(SeqColor.field))
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(SeqColor.cardBorder, lineWidth: 1))
    }
}

private struct OrbitPlayhead: RestingPatchView {
    let places: [CGPoint]
    let editor: SequenceEditing

    var content: some View {
        if let step = SequencePlayhead.column(of: editor), places.indices.contains(step) {
            Circle().strokeBorder(Color.primary, lineWidth: 3).frame(width: 18, height: 18).position(places[step])
        }
    }
}

struct IdeaButton: View {
    let idea: SequenceCreator.Idea
    let isPicked: Bool
    /// A star in the corner: whether it is on, and what a click on it does.
    var star: (isOn: Bool, toggle: () -> Void)?
    /// Makes the idea heard now the pattern.
    let keep: () -> Void
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 5) {
                Group {
                    switch idea.picture {
                    case let .pattern(editor): PatternMiniature(editor: editor, color: SeqColor.orange)
                    case let .chords(degrees): chordPicture(degrees)
                    case let .loop(loop, colors): LoopPicture(loop: loop, colors: colors)
                    }
                }
                .frame(height: idea.detail == nil ? 22 : 34)
                Text(idea.label).font(.system(size: 11, weight: .medium)).lineLimit(1).minimumScaleFactor(0.8)
                if let detail = idea.detail { Text(detail).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1) }
            }
            .padding(6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 6).fill(isPicked ? SeqColor.orange.opacity(0.2) : SeqColor.card))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(isPicked ? SeqColor.orange : SeqColor.cardBorder, lineWidth: isPicked ? 1.5 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Idea \(idea.id + 1): \(idea.label)")
        .help("Play this idea. The old pattern is safe until you press Keep. Right-click to keep it at once.")
        .overlay(alignment: .bottomTrailing) { starButton }
        .contextMenu {
            Button("Keep This Idea") {
                if !isPicked { action() }
                keep()
            }
            if let star { Button(star.isOn ? "Remove from Favourites" : "Add to Favourites", action: star.toggle) }
        }
    }

    @ViewBuilder
    private var starButton: some View {
        if let star {
            Button(action: star.toggle) {
                Image(systemName: star.isOn ? "star.fill" : "star").font(.system(size: 10))
                    .foregroundStyle(star.isOn ? AnyShapeStyle(SeqColor.orange) : AnyShapeStyle(.secondary))
                    .frame(width: 22, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(star.isOn ? "Remove from favourites" : "Add to favourites")
            .help(star.isOn ? "Take this loop off the favourites" : "Put this loop among the favourites; it then plays in any patch")
        }
    }

    private func chordPicture(_ degrees: [Int]) -> some View {
        Canvas { context, size in
            let width = size.width / CGFloat(max(1, degrees.count))
            let height = size.height / 8
            for (position, degree) in degrees.enumerated() {
                let y = (size.height - height) * (1 - CGFloat(min(degree, 6)) / 6)
                context.fill(Path(roundedRect: CGRect(x: CGFloat(position) * width + 1, y: y, width: width - 2, height: height), cornerRadius: 1),
                             with: .color(SeqColor.orange))
            }
        }
    }
}

// MARK: - Rows of controls

struct CreateRow<Content: View>: View {
    let title: String?
    var dot: Color?
    @ViewBuilder let content: Content

    var body: some View {
        HStack(spacing: 8) {
            if let title {
                HStack(spacing: 6) {
                    Text(title).font(.system(size: 12)).lineLimit(1)
                    if let dot { Circle().fill(dot).frame(width: 9, height: 9) }
                }
                .frame(width: 74, alignment: .leading)
            }
            content
        }
        .frame(height: TopBarMetrics.controlSide)
    }
}

struct CreateSlider: View {
    let title: String
    let value: Int
    let range: ClosedRange<Int>
    let set: (Int) -> Void

    var body: some View {
        CreateRow(title: title) {
            Slider(value: .init(get: { Double(value) }, set: { new in
                let new = Int(new.rounded())
                if new != value { set(new) }
            }), in: Double(range.lowerBound) ... Double(range.upperBound))
                .controlSize(.small)
                .tint(SeqColor.orange)
                .accessibilityLabel(title)
            Text("\(value)").font(.system(size: 12).monospacedDigit()).frame(width: 30, alignment: .trailing)
        }
    }
}

/// ‹ menu › — the arrows step through the same list as the menu.
struct CreateStepper<Content: View>: View {
    let step: (Int) -> Void
    @ViewBuilder let content: Content

    var body: some View {
        HStack(spacing: 4) {
            TopBarButton(content: .icon("chevron.left"), repeats: true) { step(-1) }
            content.menuStyle(.button).controlSize(.small).frame(maxWidth: .infinity)
            TopBarButton(content: .icon("chevron.right"), repeats: true) { step(1) }
        }
    }
}

struct CreatePicker<Value: Hashable>: View {
    let title: String?
    /// The colour of the lane that is chosen: two sequencers may have the same name.
    var dot: Color?
    let options: [(title: String, value: Value)]
    /// The names of the submenus and how many of `options` each takes, in their order. Empty = one plain list.
    var groups: [(title: String, count: Int)] = []
    let selection: Value?
    var placeholder = ""
    let choose: (Value) -> Void

    var body: some View {
        CreateRow(title: title, dot: dot) {
            CreateStepper(step: step) {
                Menu(current.map { options[$0].title } ?? placeholder) {
                    if groups.isEmpty {
                        ForEach(options.indices, id: \.self) { item($0) }
                    } else {
                        ForEach(groups.indices, id: \.self) { submenu($0) }
                    }
                }
            }
        }
    }

    private func submenu(_ index: Int) -> some View {
        let first = groups.prefix(index).reduce(0) { $0 + $1.count }, places = first ..< first + groups[index].count
        return Menu {
            ForEach(places, id: \.self) { item($0) }
        } label: {
            // The way to the chosen one is marked, too.
            if let current, places.contains(current) {
                Label(groups[index].title, systemImage: "checkmark")
            } else {
                Text(groups[index].title)
            }
        }
    }

    private var current: Int? {
        options.firstIndex { $0.value == selection }
    }

    private func step(_ delta: Int) {
        let count = options.count
        let next = current.map { ($0 + delta + count) % count } ?? (delta > 0 ? 0 : count - 1)
        choose(options[next].value)
    }

    private func item(_ index: Int) -> some View {
        Toggle(options[index].title, isOn: .init(get: { index == current }, set: { _ in choose(options[index].value) }))
    }
}
