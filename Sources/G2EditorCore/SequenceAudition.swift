// SequenceAudition.swift
// Trying patterns out in the Sequence Editor: an idea is written into the steps at once, so the G2 plays it, and the
// pattern from before is kept here until Keep or Back. However many ideas are tried, they are one ⌘Z.
// → [[Docs/ui/sequence-editor-redesign]] "Podgląd"

import G2Core
import Observation

@MainActor
@Observable
public final class SequenceAudition {
    public typealias Target = PanelController.SequenceEditorTarget

    /// The values from before the audition. Shared with its undo entry, which has to know every step touched later.
    private final class Before {
        var values: [Target: [Int: Int]] = [:]
        /// What was written last. A step that holds something else by now was changed by other means.
        var shown: [Target: [Int: Int]] = [:]
        /// What else goes back with ⌘Z.
        var undone: () -> Void = {}
        /// The variation each slot played when its first idea was heard: the old pattern belongs there, whichever plays now.
        var variations: [Int: Int] = [:]
    }

    /// Owned by the undo entry alone: when the history is cleared (another patch), the audition is over.
    private struct Session {
        weak var before: Before?
    }

    static let actionName = "Sequence Idea"

    private var session = Session()

    private var before: Before? {
        get { session.before }
        set { session = Session(before: newValue) }
    }

    public init() {}

    public var isActive: Bool {
        before != nil
    }

    /// The module's parameters as they were before the audition.
    public func original(_ parameters: [Int], of target: Target) -> [Int] {
        guard let old = before?.values[target] else { return parameters }
        return parameters.enumerated().map { old[$0.offset] ?? $0.element }
    }

    /// Everything the idea being heard has written, with the values it wrote. Empty when none is.
    public var shown: [Target: [Int: Int]] {
        before?.shown ?? [:]
    }

    /// Plays `changes` (parameter index → value, per sequencer) in place of whatever is being tried now.
    public func show(_ changes: [Target: [Int: Int]], in state: PatchState) {
        guard !changes.isEmpty else { return }
        let session = before ?? begin(in: state)
        for (target, values) in changes {
            guard let parameters = Self.parameters(of: target, in: state) else { continue }
            if session.variations[target.slot] == nil { session.variations[target.slot] = state.slots[target.slot].activeVariation }
            for index in values.keys where session.values[target]?[index] == nil && parameters.indices.contains(index) {
                session.values[target, default: [:]][index] = parameters[index]
            }
        }
        for (target, old) in session.values {
            let values = old.merging(changes[target] ?? [:]) { $1 }
            state.auditionParameters(slot: target.slot, moduleID: target.moduleID, values: values, area: target.area)
            session.shown[target] = values
        }
    }

    /// What else goes back when the idea is undone while it is only being tried, also by Back. Redo plays the idea again,
    /// so `undone` has to register what brings its own things back with it.
    public func onUndo(_ undone: @escaping () -> Void) {
        before?.undone = undone
    }

    /// The pattern from before comes back.
    public func back(in state: PatchState) {
        guard let session = before else { return }
        if state.undoManager.canUndo, state.undoManager.undoActionName == Self.actionName {
            state.undoManager.undo()
        } else {
            // Something else was edited meanwhile: its ⌘Z has to stay on top.
            restore(session, in: state)
        }
        before = nil
    }

    /// What plays now stays. ⌘Z still brings back the pattern from before the first idea, and runs `undone`.
    public func keep(in state: PatchState, undone: @escaping () -> Void = {}) {
        guard let session = before else { return }
        session.undone = undone
        let everywhere = session.values.contains { target, old in
            old.keys.contains { Self.goesIntoAllVariations($0, of: target, in: state) }
        }
        guard everywhere else {
            before = nil
            return
        }
        // Edit all, or a locked parameter: the audition was heard in one variation, now it goes into all of them.
        let chosen = session.values.reduce(into: [Target: [Int: Int]]()) { result, item in
            guard let parameters = Self.parameters(of: item.key, variation: session.variations[item.key.slot], in: state) else { return }
            result[item.key] = item.value.keys.reduce(into: [:]) { $0[$1] = parameters[$1] }
        }
        session.undone = {}
        back(in: state)
        write(chosen, in: state)
        state.undoManager.registerUndo(withTarget: state) { _ in undone() }
    }

    private func begin(in state: PatchState) -> Before {
        let session = Before()
        before = session
        state.undoManager.registerUndo(withTarget: state) { [weak self] state in
            MainActor.assumeIsolated {
                if self?.before === session { self?.before = nil }
                self?.restore(session, in: state)
                session.undone()
            }
        }
        state.undoManager.setActionName(Self.actionName)
        return session
    }

    /// Only the variation the ideas were heard in gets its steps back, also with Edit all on: the others never changed.
    private func restore(_ session: Before, in state: PatchState) {
        let inGesture = state.gestureActive
        if !inGesture { state.beginParameterGesture() }
        defer { if !inGesture { state.endParameterGesture() } }
        for (target, old) in session.values {
            let variation = session.variations[target.slot]
            guard let parameters = Self.parameters(of: target, variation: variation, in: state) else { continue }
            let plays = variation == nil || variation == state.slots[target.slot].activeVariation
            for (index, value) in old.sorted(by: { $0.key < $1.key })
                where parameters.indices.contains(index) && parameters[index] == session.shown[target]?[index]
            {
                if let variation, !plays || Self.goesIntoAllVariations(index, of: target, in: state) {
                    state.setParameter(slot: target.slot, moduleID: target.moduleID, paramIndex: index, value: value, area: target.area,
                                       inVariations: [variation])
                } else {
                    state.setParameter(slot: target.slot, moduleID: target.moduleID, paramIndex: index, value: value, area: target.area)
                }
            }
        }
    }

    /// Edit all is on, or the parameter is locked across the variations.
    private static func goesIntoAllVariations(_ index: Int, of target: Target, in state: PatchState) -> Bool {
        state.editAllVariationSlots.contains(target.slot)
            || state.isParameterVariationLocked(slot: target.slot, moduleID: target.moduleID, paramIndex: index, area: target.area)
    }

    private func write(_ values: [Target: [Int: Int]], in state: PatchState) {
        state.setParameters(values)
    }

    /// The values of `variation`, or of the one that plays.
    private static func parameters(of target: Target, variation: Int? = nil, in state: PatchState) -> [Int]? {
        guard state.slots.indices.contains(target.slot),
              let module = state.slots[target.slot].modules(in: target.area).first(where: { $0.id == target.moduleID }) else { return nil }
        guard let variation, variation != state.slots[target.slot].activeVariation else { return module.parameters }
        return module.parameterVariations.indices.contains(variation) ? module.parameterVariations[variation] : nil
    }
}

public extension PatchState {
    /// Steps of several sequencers as one ⌘Z.
    func setParameters(_ changes: [PanelController.SequenceEditorTarget: [Int: Int]]) {
        let inGesture = gestureActive
        if !inGesture { beginParameterGesture() }
        for (target, values) in changes {
            setParameters(slot: target.slot, moduleID: target.moduleID, values: values, area: target.area)
        }
        if !inGesture { endParameterGesture() }
    }
}
