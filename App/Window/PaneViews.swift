import LinceCore
import SwiftUI

/// The folder browsers of one tab: one filling the space, or two side by side.
struct SplitTabView: View {
    @Environment(WindowModel.self) private var window
    let group: WindowTab
    let isSelected: Bool

    static let minimumPaneWidth: Double = 240

    var body: some View {
        GeometryReader { geometry in
            let total = geometry.size.width - (group.isSplit ? PaneDivider.width : 0)
            HStack(spacing: 0) {
                // Keyed by pane, so splitting doesn't rebuild the list that was already there.
                ForEach(group.panes) { pane in
                    let left = pane === group.panes[0]
                    HStack(spacing: 0) {
                        PaneView(group: group, tab: pane, isSelected: isSelected)
                            .frame(width: group.isSplit ? max(0, total * (left ? fraction(total) : 1 - fraction(total))) : nil)
                        if left, group.isSplit {
                            PaneDivider(group: group, total: total)
                        }
                    }
                }
            }
        }
    }

    /// The chosen proportion, kept within what leaves both panes usable.
    private func fraction(_ total: Double) -> Double {
        guard total > 2 * Self.minimumPaneWidth else { return 0.5 }
        let least = Self.minimumPaneWidth / total
        return min(1 - least, max(least, group.fraction))
    }
}

/// One folder browser: path bar, search bar, list (or search results) and status line.
private struct PaneView: View {
    @Environment(WindowModel.self) private var window
    let group: WindowTab
    let tab: TabModel
    let isSelected: Bool

    var body: some View {
        let focused = group.focused === tab
        let searching = tab.spotlight != nil
        VStack(spacing: 0) {
            PaneHeader(tab: tab, isSplit: group.isSplit, isFocused: focused)
                // Above the list, for the path suggestions.
                .zIndex(10)
            if !tab.searchText.isEmpty {
                SearchScopeBar(tab: tab)
                Divider()
            }
            ZStack {
                FileListContainer(tab: tab, isActive: isSelected && !searching, isFocused: isSelected && !searching && focused)
                    .opacity(searching ? 0 : 1)
                    .allowsHitTesting(!searching)
                if isSelected, let search = tab.spotlight {
                    SearchResultsView(tab: tab, search: search)
                        .simultaneousGesture(TapGesture().onEnded { group.focus(tab) })
                }
            }
            Divider()
            StatusBarView(tab: tab)
        }
        // Never wider than its share, whatever its contents ask for.
        .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
    }
}

/// The path bar above a list. In a split tab it also has a close button and marks the focused pane.
private struct PaneHeader: View {
    @Environment(AppModel.self) private var app
    @Environment(WindowModel.self) private var window
    let tab: TabModel
    let isSplit: Bool
    let isFocused: Bool
    @State private var dropTargeted = false

    var body: some View {
        VStack(spacing: 0) {
            Rectangle()
                .fill(isSplit && isFocused ? Color.accentColor : .clear)
                .frame(height: 2)
            HStack(spacing: 4) {
                LocationBarView(tab: tab)
                if isSplit {
                    Button {
                        window.closePane(tab)
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 9, weight: .bold))
                            .frame(width: 18, height: 18)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                    .help("Close this pane")
                    .accessibilityLabel("Close pane \(tab.title)")
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 5)
            Divider()
        }
        .background(Color.accentColor.opacity(dropTargeted ? 0.2 : 0))
        .contentShape(Rectangle())
        .onTapGesture { window.focus(tab) }
        // Between the crumbs, which take drops themselves, files go into the pane's folder.
        .onDrop(of: [.fileURL], delegate: FolderDropDelegate(destination: tab.url, operations: app.operations, window: window) {
            dropTargeted = $0
        })
    }
}

/// Drag to share the width between the panes; double-click for half and half.
private struct PaneDivider: View {
    static let width: CGFloat = 7
    let group: WindowTab
    let total: Double
    @State private var start: Double?
    @State private var cursorPushed = false

    var body: some View {
        Rectangle()
            .fill(Color(nsColor: .separatorColor))
            .frame(width: 1)
            .frame(width: Self.width)
            .contentShape(Rectangle())
            .onHover { setCursor($0) }
            .onDisappear { setCursor(false) }
            .onTapGesture(count: 2) { group.fraction = 0.5 }
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { value in
                        guard total > 0 else { return }
                        if start == nil { start = group.fraction }
                        let least = min(0.5, SplitTabView.minimumPaneWidth / total)
                        group.fraction = min(1 - least, max(least, (start ?? 0.5) + value.translation.width / total))
                    }
                    .onEnded { _ in
                        start = nil
                        AppModel.shared.scheduleSave()
                    }
            )
    }

    private func setCursor(_ inside: Bool) {
        if inside, !cursorPushed {
            NSCursor.resizeLeftRight.push()
            cursorPushed = true
        } else if !inside, cursorPushed {
            NSCursor.pop()
            cursorPushed = false
        }
    }
}
