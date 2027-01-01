// PatchState+LoopParts.swift
// "Add bass", "Add drums" and "Add chords" of Make a loop: what a patch lacks for a whole loop, in one click — a sequencer that walks
// with the one there is, a simple sound, and an output of its own to the jacks the patch already plays through. The new
// steps are empty in every variation, so nothing changes until a loop fills them. One ⌘Z takes a part away.
// Levels and rhythm were checked in the emulator → [[Docs/ui/sequence-editor-redesign]] "Make a loop"

import Foundation
import G2Core

public extension PatchState {
    /// Why a part cannot be added; `nil` = it can. The arguments are those of the function that adds it.
    func loopBassRefusal(slot: Int, area: PatchArea, following sequencerID: Int, parts: Int = 1) -> TouchRefusal? {
        let refusal = loopPartRefusal(Array(repeating: .sequencer, count: parts) + [.oscillator, .filter, .envelope, .level, .output], slot: slot, area: area)
        return refusal ?? weighed("bass \(parts)", slot: slot, area: area, following: sequencerID) { trial in
            let bass = trial.buildLoopBass(slot: slot, area: area, following: sequencerID, parts: parts)
            return bass.map { trial.sequencerParts(slot: slot, area: area, sequencerID: $0).count } == parts
        }
    }

    func loopDrumsRefusal(slot: Int, area: PatchArea, following sequencerID: Int, roles: [SequenceLoopRole]) -> TouchRefusal? {
        let rows = Array(repeating: LoopModule.drumSequencer, count: (roles.count + 1) / 2)
        let sounds = roles.flatMap { $0 == .kick ? [LoopModule.kick] : [.highPass, .decay] }
        let noise = roles.contains { $0 != .kick } ? [LoopModule.noise] : []
        let refusal = loopPartRefusal(rows + sounds + noise + [.drumMixer, .output], slot: slot, area: area)
        return refusal ?? weighed("drums \(roles.map(\.rawValue))", slot: slot, area: area, following: sequencerID) { trial in
            trial.buildLoopDrums(slot: slot, area: area, following: sequencerID, roles: roles) != nil
        }
    }

    func loopChordsRefusal(slot: Int, area: PatchArea, following sequencerID: Int, parts: Int = 1) -> TouchRefusal? {
        let voices = Array(repeating: [LoopModule.lightOscillator] + Array(repeating: .sequencer, count: parts), count: SequenceVoicing.voices).flatMap { $0 }
        let refusal = loopPartRefusal(voices + [.drumMixer, .filter, .envelope, .level, .output], slot: slot, area: area)
        return refusal ?? weighed("chords \(parts)", slot: slot, area: area, following: sequencerID) { trial in
            let voices = trial.buildLoopChords(slot: slot, area: area, following: sequencerID, parts: parts, lines: [])
            return voices.map { $0.allSatisfy { trial.sequencerParts(slot: slot, area: area, sequencerID: $0).count == parts } } == true
        }
    }

    /// Whether every one of these patterns can get 16 steps more, all of them together.
    func loopStepsRefusal(slot: Int, area: PatchArea, sequencerIDs: [Int]) -> TouchRefusal? {
        guard let first = sequencerIDs.first else { return nil }
        return weighed("steps \(sequencerIDs)", slot: slot, area: area, following: first) { trial in
            sequencerIDs.allSatisfy { trial.addSequencerPart(slot: slot, area: area, sequencerID: $0) != nil }
        }
    }

    /// Whether at least one of these sequencers can get an accent lane, and all that can fit together.
    func loopAccentsRefusal(slot: Int, area: PatchArea, sequencerIDs: [Int]) -> TouchRefusal? {
        let refusals = sequencerIDs.map { touchRefusal(slot: slot, area: area, sequencerID: $0) }
        let able = zip(sequencerIDs, refusals).filter { $0.1 == nil }.map(\.0)
        guard let first = able.first else { return refusals.compactMap { $0 }.first { $0 != .noEnvelope } ?? .noEnvelope }
        return weighed("accents \(able)", slot: slot, area: area, following: first) { trial in
            able.allSatisfy { trial.addTouchLane(slot: slot, area: area, sequencerID: $0, label: Self.accentLabel(sequencerName: "\($0)")) != nil }
        }
    }

    /// A SeqNote called Bass with a saw, a low-pass filter and an envelope that holds, so notes can be tied.
    /// `parts` = how many times 16 steps. Returns the number of the SeqNote.
    @discardableResult
    func addLoopBass(slot: Int, area: PatchArea, following sequencerID: Int, parts: Int = 1) -> Int? {
        guard loopBassRefusal(slot: slot, area: area, following: sequencerID, parts: parts) == nil else { return nil }
        return buildLoopBass(slot: slot, area: area, following: sequencerID, parts: parts)
    }

    private func buildLoopBass(slot: Int, area: PatchArea, following sequencerID: Int, parts: Int) -> Int? {
        addLoopPart("Add Bass", slot: slot, area: area, following: sequencerID) { rack in
            let layout = SequencerLayout(typeID: Self.noteSequencerTypeID)
            let notes = layout.map { layout in
                layout.indices(ofRow: 0).map { ($0, Self.loopBassNote) } + layout.indices(ofRow: 1).map { ($0, 0) }
            } ?? []
            guard let sequencer = rack.addSequencer(.sequencer, "Bass", Dictionary(uniqueKeysWithValues: notes)) else { return nil }
            let oscillator = rack.add(.oscillator, "Bass Osc", ["Kbt": 0, "Waveform": 2])
            let filter = rack.add(.filter, "Bass Filter", ["Freq": 38, "Res": 60, "PitchMod": 85, "Kbt": 0])
            let envelope = rack.add(.envelope, "Bass Env", ["Attack": 0, "Decay": 60, "Sustain": 70, "Release": 48, "KB": 0])
            let level = rack.add(.level, "Bass Level", ["Lev": 124])
            rack.wire(sequencer, "Note", to: oscillator, "Pitch", .blue)
            rack.wire(sequencer, "Trig", to: envelope, "Gate", .yellow)
            rack.wire(oscillator, "Out", to: filter, "In", .red)
            rack.wire(envelope, "Env", to: filter, "PitchVar", .blue)
            rack.wire(filter, "Out", to: envelope, "In", .red)
            rack.wire(envelope, "Out", to: level, "In", .red)
            rack.wireToOutput(level, "Bass Out")
            for _ in 1 ..< max(1, parts) {
                addSequencerPart(slot: slot, area: area, sequencerID: sequencer)
            }
            return sequencer
        }
    }

    /// The drums named in `roles`, two rows to a SeqEvent, mixed into one output.
    /// Returns the number of the first SeqEvent.
    @discardableResult
    func addLoopDrums(slot: Int, area: PatchArea, following sequencerID: Int, roles: [SequenceLoopRole]) -> Int? {
        guard !roles.isEmpty, loopDrumsRefusal(slot: slot, area: area, following: sequencerID, roles: roles) == nil else { return nil }
        return buildLoopDrums(slot: slot, area: area, following: sequencerID, roles: roles)
    }

    private func buildLoopDrums(slot: Int, area: PatchArea, following sequencerID: Int, roles: [SequenceLoopRole]) -> Int? {
        addLoopPart("Add Drums", slot: slot, area: area, following: sequencerID) { rack in
            var rows: [(module: Int, output: String)] = []
            for number in 0 ..< (roles.count + 1) / 2 {
                let steps = Dictionary(uniqueKeysWithValues: (0 ..< 2 * SequencerLayout.steps).map { ($0, 0) })
                guard let sequencer = rack.addSequencer(.drumSequencer, roles.count > 2 ? "Drums \(number + 1)" : "Drums", steps) else { return nil }
                rows += [(sequencer, "Trig1"), (sequencer, "Trig2")]
            }
            let noise = roles.contains { $0 != .kick } ? rack.add(.noise, "Drum Noise", ["Color": 0]) : nil
            var sounds: [Int?] = []
            for (role, row) in zip(roles, rows) {
                if role == .kick {
                    let kick = rack.add(.kick, "Kick", ["FreqCoarse": 30, "Decay": 52, "Click": 60, "Punch": 1, "Kbt": 0])
                    rack.wire(row.module, row.output, to: kick, "Trig", .yellow)
                    sounds.append(kick)
                } else {
                    let isSnare = role == .snare
                    let filter = rack.add(.highPass, "\(role.rawValue) Filter", ["Freq": isSnare ? 72 : 110, "Kbt": 0])
                    let decay = rack.add(.decay, role.rawValue, ["Decay": isSnare ? 45 : 24])
                    rack.wire(noise, "Out", to: filter, "In", .red)
                    rack.wire(filter, "Out", to: decay, "In", .red)
                    rack.wire(row.module, row.output, to: decay, "Trig", .yellow)
                    sounds.append(decay)
                }
            }
            let levels = roles.enumerated().map { ("Lev\($0.offset + 1)", $0.element == .kick ? 124 : $0.element == .snare ? 112 : 96) }
            let mixer = rack.add(.drumMixer, "Drum Mix", Dictionary(uniqueKeysWithValues: levels))
            for (index, sound) in sounds.enumerated() {
                rack.wire(sound, "Out", to: mixer, "In\(index + 1)", .red)
            }
            rack.wireToOutput(mixer, "Drum Out")
            return rows[0].module
        }
    }

    private static let loopBassNote = 33

    /// Three SeqNotes called Chord 1–3, one for each voice of the chords above the steps, and a soft sound for them.
    /// `parts` = how many times 16 steps, `lines` = the voices of each variation (`nil` or missing = they rest there).
    /// Returns the numbers of the first SeqNotes.
    @discardableResult
    func addLoopChords(slot: Int, area: PatchArea, following sequencerID: Int, parts: Int = 1, lines: [SequenceVoicing.Lines?]) -> [Int]? {
        guard loopChordsRefusal(slot: slot, area: area, following: sequencerID, parts: parts) == nil else { return nil }
        return buildLoopChords(slot: slot, area: area, following: sequencerID, parts: parts, lines: lines)
    }

    private func buildLoopChords(slot: Int, area: PatchArea, following sequencerID: Int, parts: Int, lines: [SequenceVoicing.Lines?]) -> [Int]? {
        guard let layout = SequencerLayout(typeID: Self.noteSequencerTypeID),
              let gateMode = ModuleDatabase.module(id: Self.noteSequencerTypeID)?.paramNames.firstIndex(of: "TG") else { return nil }
        var voices: [Int] = []
        let first = addLoopPart("Add Chords", slot: slot, area: area, following: sequencerID) { rack in
            let silent = layout.indices(ofRow: 0).map { ($0, Self.loopChordNote) } + layout.indices(ofRow: 1).map { ($0, 0) }
            var sounds: [(sequencer: Int, oscillator: Int?)] = []
            for voice in 0 ..< SequenceVoicing.voices {
                // Gate: a chord sounds as long as its steps are on, not a short pulse for each.
                guard let sequencer = rack.addSequencer(.sequencer, SequenceVoicing.label(ofVoice: voice),
                                                        Dictionary(uniqueKeysWithValues: silent + [(gateMode, 1)])) else { return nil }
                sounds.append((sequencer, nil))
            }
            for voice in sounds.indices {
                sounds[voice].oscillator = rack.add(.lightOscillator, "Chord Osc \(voice + 1)", ["Kbt": 0, "FreqFine": [61, 64, 67][voice % 3]], waveform: 2)
            }
            let mixer = rack.add(.drumMixer, "Chord Mix", ["Lev1": 100, "Lev2": 100, "Lev3": 100])
            let filter = rack.add(.filter, "Chord Filter", ["Freq": 66, "Res": 20, "PitchMod": 0, "Kbt": 0])
            let envelope = rack.add(.envelope, SequenceVoicing.Sound.envelopeLabel, SequenceVoicing.Sound.held.envelope.merging(["KB": 0]) { $1 })
            let level = rack.add(.level, "Chord Level", ["Lev": 100])
            for (voice, sound) in sounds.enumerated() {
                rack.wire(sound.sequencer, "Note", to: sound.oscillator, "Pitch", .blue)
                rack.wire(sound.oscillator, "Out", to: mixer, "In\(voice + 1)", .red)
            }
            rack.wire(sounds[0].sequencer, "Trig", to: envelope, "Gate", .yellow)
            rack.wire(mixer, "Out", to: filter, "In", .red)
            rack.wire(filter, "Out", to: envelope, "In", .red)
            rack.wire(envelope, "Out", to: level, "In", .red)
            rack.wireToOutput(level, "Chord Out")
            voices = sounds.map(\.sequencer)
            for (voice, sequencer) in voices.enumerated() {
                for _ in 1 ..< max(1, parts) {
                    addSequencerPart(slot: slot, area: area, sequencerID: sequencer)
                }
                for (part, id) in sequencerParts(slot: slot, area: area, sequencerID: sequencer).enumerated() {
                    for (variation, line) in lines.prefix(G2Patch.initVariation).enumerated() {
                        guard let line else { continue }
                        for step in 0 ..< SequencerLayout.steps {
                            let place = part * SequencerLayout.steps + step
                            guard line.gates.indices.contains(place) else { continue }
                            let values = [(0, line.notes[voice][place]), (1, line.gates[place] ? 1 : 0)]
                            for (row, value) in values {
                                slots[slot].setParameter(moduleID: id, paramIndex: layout.rowStarts[row] + step, value: value, in: area, variation: variation)
                            }
                        }
                    }
                }
            }
            return voices[0]
        }
        return first == nil ? nil : voices
    }

    private static let loopChordNote = 60

    // MARK: Building

    private func loopPartRefusal(_ modules: [LoopModule], slot: Int, area: PatchArea) -> TouchRefusal? {
        guard slot == selectedSlot, slots.indices.contains(slot) else { return .otherSlot }
        return partRefusal(modules.map(\.rawValue), slot: slot, area: area)
    }

    /// What a part costs depends on its cables as well: a clock that runs fast makes every sequencer on it dearer. So a
    /// patch that is nearly full gets the part in a copy first. `build` returns whether it was built whole.
    private func weighed(_ part: String, slot: Int, area: PatchArea, following sequencerID: Int, _ build: (PatchState) -> Bool) -> TouchRefusal? {
        let load = G2PatchLoad.estimate(area: area, patch: slots[slot])
        guard max(load.cyclesPercent, load.memoryPercent) > Self.nearlyFull else { return nil }
        let key = LoopWeighing.Key(part: part, area: area, sequencer: sequencerID, load: load, cables: slots[slot].cables(in: area).count)
        if let known = LoopWeighing.last[key] { return known ? nil : .tooHeavy }
        let trial = PatchState()
        trial.slots[slot] = slots[slot]
        trial.selectedSlot = slot
        let isWhole = build(trial), after = G2PatchLoad.estimate(area: area, patch: trial.slots[slot])
        let fits = isWhole && after.cyclesPercent <= 100 && after.memoryPercent <= 100
        if LoopWeighing.last.count > 32 { LoopWeighing.last = [:] }
        LoopWeighing.last[key] = fits
        return fits ? nil : .tooHeavy
    }

    /// Below this a part fits whatever its cables add.
    private static let nearlyFull = 60.0

    private func addLoopPart(_ actionName: String, slot: Int, area: PatchArea, following sequencerID: Int, _ build: (LoopRack) -> Int?) -> Int? {
        let first = sequencerParts(slot: slot, area: area, sequencerID: sequencerID)[0]
        var added: Int?
        asOneStructureChange(actionName, slot: slot, area: area, pattern: first) {
            ensureRestart(slot: slot, area: area, sequencerID: first)
            added = build(LoopRack(state: self, slot: slot, area: area, leader: first))
        }
        return added
    }

    /// Out 1/2, unless the patch plays only through Out 3/4.
    internal func loopDestination(slot: Int) -> Int {
        let used = [PatchArea.voice, .fx].flatMap { slots[slot].modules(in: $0) }
            .filter { $0.typeID == LoopModule.output.rawValue && $0.parameters.count > 1 && $0.parameters[1] != 0 }.map { $0.parameters[0] }
        return used.contains(1) && !used.contains(0) ? 1 : 0
    }
}

/// The last answers, because the window asks at every redraw.
@MainActor
private enum LoopWeighing {
    struct Key: Hashable {
        let part: String
        let area: PatchArea
        let sequencer: Int
        let cyclesRed, cyclesBlue, zeroPage, programMemory: Int
        let cables: Int

        init(part: String, area: PatchArea, sequencer: Int, load: G2PatchLoad, cables: Int) {
            self.part = part
            self.area = area
            self.sequencer = sequencer
            cyclesRed = load.cyclesRed
            cyclesBlue = load.cyclesBlue
            zeroPage = load.zeroPageMemory
            programMemory = load.programMemory
            self.cables = cables
        }
    }

    static var last: [Key: Bool] = [:]
}

/// The modules the parts are made of.
private enum LoopModule: Int {
    case sequencer = 121, drumSequencer = 144
    /// OscC: the same saw as OscB for a third of its load.
    case lightOscillator = 9
    case oscillator = 7, filter = 92, envelope = 20, level = 184
    case kick = 196, noise = 31, highPass = 134, decay = 55, drumMixer = 123
    case output = 4
}

/// Modules of one part, one under the other in a new column at the right.
@MainActor
private final class LoopRack {
    private let state: PatchState
    private let slot: Int
    private let area: PatchArea
    private let leader: Int
    private let column: Int
    private var row = 0

    init(state: PatchState, slot: Int, area: PatchArea, leader: Int) {
        self.state = state
        self.slot = slot
        self.area = area
        self.leader = leader
        column = (state.slots[slot].modules(in: area).map(\.column).max() ?? -1) + 1
    }

    private func place(_ module: LoopModule) -> (column: Int, row: Int) {
        defer { row += ModuleDatabase.module(id: module.rawValue)?.height ?? 2 }
        return (column, row)
    }

    func addSequencer(_ module: LoopModule, _ label: String, _ values: [Int: Int]) -> Int? {
        state.placeFollower(typeID: module.rawValue, of: leader, slot: slot, area: area, label: label, values: values, at: place(module))
    }

    func add(_ module: LoopModule, _ label: String, _ values: [String: Int], waveform: Int? = nil) -> Int? {
        let place = place(module)
        guard let id = state.addModule(typeID: module.rawValue, area: area, column: place.column, row: place.row) else { return nil }
        state.renameModule(moduleID: id, label: label, area: area, slot: slot)
        let names = ModuleDatabase.module(id: module.rawValue)?.paramNames ?? []
        let indexed = values.compactMap { name, value in names.firstIndex(of: name).map { ($0, value) } }
        state.writeEverywhere(slot: slot, area: area, moduleID: id, values: Dictionary(uniqueKeysWithValues: indexed))
        // The only mode of an OscC.
        if let waveform { state.setMode(moduleID: id, modeIndex: 0, value: waveform, area: area) }
        return id
    }

    func wire(_ from: Int?, _ output: String, to id: Int?, _ input: String, _ color: CableColor) {
        guard let from, let id, let source = state.chainModule(from, slot: slot, area: area), let target = state.chainModule(id, slot: slot, area: area),
              let out = ModuleDatabase.module(id: source.typeID)?.outputs.firstIndex(where: { $0.name == output }),
              let jack = ModuleDatabase.module(id: target.typeID)?.inputs.firstIndex(where: { $0.name == input }) else { return }
        state.connect(.init(module: from, output: out, color: color), to: id, input: jack, slot: slot, area: area)
    }

    /// The outputs add 6 dB. Without that and mixers nearly open these sounds are some 20 dB below a finished patch.
    func wireToOutput(_ sound: Int?, _ label: String) {
        let output = add(.output, label, ["Destination": state.loopDestination(slot: slot), "Pad": 1])
        wire(sound, "Out", to: output, "InL", .red)
        wire(sound, "Out", to: output, "InR", .red)
    }
}
