// MutatorSlot.swift
// The Patch Mutator of one slot. The original editor keeps it with the patch, so nothing bred
// in one slot shows up in another.

import G2Core
import Observation

/// One per slot, held by `PatchState`. A class of its own, so that under `@Observable` a change
/// to one of its properties wakes only the views that read that property.
@MainActor
@Observable
final class MutatorSlot {
    var settings = G2MutatorSettings()
    var locks = G2MutatorLocks()
    var parents: [G2Individual?] = Array(repeating: nil, count: G2Mutator.parentBoxCount)
    var storage: [G2Individual?] = Array(repeating: nil, count: G2Mutator.storageCount)
    var focus: G2MutatorBox?
    var parentCount = 1
    var tree = G2MutatorTree()
    var axis: G2MutationAxis?
    var axisAmount = 0.0
    /// The sound the Amount fader last put into the audition buffer; `nil` once a box plays.
    var axisSound: G2Individual?
    /// „Repair sound" over what the fader or the box plays; counts only while `axisSound` does.
    var repair: Repair?
    var compareBox: G2MutatorBox?
    var compareAgainstFather = false
    var treePlayingNode: G2MutatorTree.NodeID?

    struct Repair {
        /// The sound with every repair slider at 0 %.
        var base: G2Individual
        var amounts: G2SoundRepair.Amounts
        /// Whether the base lies on the way of the Amount fader.
        var onAxis: Bool
    }

    /// The Amount fader and the repair sliders as one value, for undo.
    struct AmountFader {
        var axis: G2MutationAxis?
        var amount: Double
        var sound: G2Individual?
        var repair: Repair?
    }

    var amountFader: AmountFader {
        get { AmountFader(axis: axis, amount: axisAmount, sound: axisSound, repair: repair) }
        set {
            (axis, axisAmount) = (newValue.axis, newValue.amount)
            (axisSound, repair) = (newValue.sound, newValue.repair)
        }
    }

    /// Another patch arrived in the slot: the bred sounds belonged to the old modules.
    /// Knobs and Quick Locks stay as they were set.
    func clear() {
        parents = Array(repeating: nil, count: G2Mutator.parentBoxCount)
        storage = Array(repeating: nil, count: G2Mutator.storageCount)
        focus = nil
        parentCount = 1
        tree = G2MutatorTree()
        axis = nil
        axisAmount = 0
        axisSound = nil
        repair = nil
        compareBox = nil
        compareAgainstFather = false
        treePlayingNode = nil
    }
}
