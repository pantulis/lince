import Foundation
import LinceCore
import Observation

/// One entry in a window's tab strip: a folder browser, or two side by side (a split tab).
@Observable
final class WindowTab: Identifiable {
    let id = UUID()
    /// Left to right: one, or two.
    private(set) var panes: [TabModel]
    private(set) var focusedIndex = 0
    /// How much of the width the left pane takes.
    var fraction = 0.5

    init(_ pane: TabModel) {
        panes = [pane]
        pane.group = self
    }

    /// The pane the toolbar, sidebar, inspector and menus act on.
    var focused: TabModel { panes[min(focusedIndex, panes.count - 1)] }
    var other: TabModel? { panes.first { $0 !== focused } }
    var isSplit: Bool { panes.count > 1 }

    var title: String { panes.map(\.title).joined(separator: " ⇆ ") }

    func focus(_ pane: TabModel) {
        guard let i = panes.firstIndex(where: { $0 === pane }), i != focusedIndex else { return }
        focusedIndex = i
    }

    /// Adds a pane on the right.
    func add(_ pane: TabModel) {
        guard !isSplit else { return }
        pane.group = self
        pane.window = focused.window
        panes.append(pane)
    }

    /// Takes a pane away from a split tab, leaving the other one focused.
    func remove(_ pane: TabModel) {
        guard isSplit else { return }
        panes.removeAll { $0 === pane }
        focusedIndex = 0
        fraction = 0.5
    }

    func swap() {
        guard isSplit else { return }
        panes.reverse()
        focusedIndex = 1 - focusedIndex
        fraction = 1 - fraction
    }

    var sessionState: SessionState.Tab {
        var state = panes[0].sessionState
        if isSplit {
            state.split = SessionState.Split(right: panes[1].sessionState, fraction: fraction, focused: focusedIndex)
        }
        return state
    }
}
