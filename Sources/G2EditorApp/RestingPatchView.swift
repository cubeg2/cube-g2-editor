// RestingPatchView.swift
// A view that shows much of the patch and does not have to follow a knob while it turns.

import G2EditorCore
import SwiftUI

/// Write `content` instead of `body`: what it reads from `PatchState` wakes the view with every other change of the
/// patch at once, and with a knob turned on the canvas, a parameter page or the G2 when the knob rests
/// (→ `PatchState.readingAtRest`). The Sequence Editor, the sounds of the Mutator and the DSP window work this way.
@MainActor
protocol RestingPatchView: View {
    associatedtype Content: View
    @ViewBuilder var content: Content { get }
}

extension RestingPatchView {
    var body: some View {
        PatchState.readingAtRest { content }
    }
}
