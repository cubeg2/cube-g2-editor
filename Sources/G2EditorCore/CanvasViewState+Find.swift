// CanvasViewState+Find.swift
// Edit ▸ Find in Patch: what is searched and which found module the canvas shows. The matches
// themselves are worked out from the patch each time, so they follow every edit.

import G2Core

/// The open Find bar.
public struct CanvasFind: Equatable, Sendable {
    public var text = ""
    /// The found module in view; Enter goes to the next one.
    public var current: PatchFind.Match?
    /// Goes up with every jump, so Enter returns to the module even when it is the only match.
    public var jumps = 0
    /// Goes up with every ⌘F, so an open bar takes the cursor back.
    public var focusRequests = 0
}

public extension CanvasViewState {
    func openFind() {
        var find = find ?? CanvasFind()
        find.focusRequests += 1
        self.find = find
    }

    func closeFind() {
        find = nil
    }

    /// New text: the first match in an area on screen, so typing does not switch the areas
    /// as long as there is something to show here.
    func setFindText(_ text: String, in patch: G2Patch) {
        guard find != nil, find?.text != text else { return }
        find?.text = text
        let matches = PatchFind.matches(of: text, in: patch)
        jump(to: matches.first { visibleAreas.contains($0.area) } ?? matches.first)
    }

    /// The next (or previous) match, round and round.
    func findNext(forward: Bool = true, in patch: G2Patch) {
        guard let find else { return }
        let matches = PatchFind.matches(of: find.text, in: patch)
        guard !matches.isEmpty else { return jump(to: nil) }
        guard let current = find.current, let index = matches.firstIndex(of: current) else {
            return jump(to: forward ? matches.first : matches.last)
        }
        jump(to: matches[(index + (forward ? 1 : matches.count - 1)) % matches.count])
    }

    private func jump(to match: PatchFind.Match?) {
        if let match, !visibleAreas.contains(match.area) { showOnly(match.area) }
        find?.current = match
        find?.jumps += 1
    }
}
