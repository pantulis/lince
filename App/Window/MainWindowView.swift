import LinceCore
import SwiftUI

/// A main window: finds its `WindowModel` and shows it.
struct MainWindowScene: View {
    @Environment(AppModel.self) private var app
    @Environment(\.openWindow) private var openWindow
    @Binding var windowID: UUID?
    @State private var window: WindowModel?

    var body: some View {
        Group {
            if let window {
                MainWindowView()
                    .environment(window)
                    .background(WindowReader { if let nsWindow = $0 { window.bind(nsWindow) } })
                    // Names the window in the Window menu and Mission Control.
                    .navigationTitle(window.activeTab?.title ?? "Lince")
            } else {
                Color.clear
            }
        }
        .frame(minWidth: 820, minHeight: 480)
        .onAppear {
            app.openViewOptions = { [openWindow] in openWindow(id: "viewOptions") }
            let model = app.windowAppeared(window?.id ?? windowID)
            window = model
            windowID = model.id
        }
    }
}

struct MainWindowView: View {
    @Environment(AppModel.self) private var app
    @Environment(WindowModel.self) private var window
    #if DEBUG
    @Environment(\.openWindow) private var openWindow
    #endif

    var body: some View {
        VStack(spacing: 0) {
            TabStripView()
            if let tab = window.activeTab {
                ToolbarView(tab: tab)
                    .zIndex(5)
                if window.favoritesBarVisible {
                    FavoritesBarView()
                }
                Divider()
                if !tab.searchText.isEmpty {
                    SearchScopeBar(tab: tab)
                    Divider()
                }
            }
            HStack(spacing: 0) {
                if window.sidebarVisible {
                    SidebarView()
                        .frame(width: window.sidebarWidth)
                        .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(PanelBackground.sidebar))
                        .padding(8)
                        .transition(.move(edge: .leading).combined(with: .opacity))
                    ResizeHandle(width: Binding(get: { window.sidebarWidth }, set: { window.sidebarWidth = $0 }),
                                 range: 160...360, edge: .leading,
                                 collapse: { window.setSidebarVisible(false) })
                } else {
                    // Drag from the window's left edge to bring the sidebar back.
                    RevealHandle(edge: .leading) { window.setSidebarVisible(true) }
                }
                content
                if window.inspectorVisible, let tab = window.activeTab {
                    ResizeHandle(width: Binding(get: { window.inspectorWidth }, set: { window.inspectorWidth = $0 }),
                                 range: 240...480, edge: .trailing)
                    Divider()
                    InspectorView(tab: tab)
                        .frame(width: window.inspectorWidth)
                        .background(PanelBackground.inspector)
                }
            }
        }
        .ignoresSafeArea(.container, edges: .top)
        .background(Color(nsColor: .controlBackgroundColor))
        .sheet(item: Binding(get: { app.operations.conflict(for: window) }, set: { _ in })) { request in
            ConflictSheet(request: request)
                .environment(app)
        }
        .sheet(isPresented: Binding(get: { window.showFullDiskAccessSheet }, set: { window.showFullDiskAccessSheet = $0 })) {
            FullDiskAccessSheet()
                .environment(app)
                .environment(window)
        }
        .sheet(isPresented: Binding(get: { window.showCLIInstaller }, set: { window.showCLIInstaller = $0 })) {
            CLIInstallView()
                .environment(app)
                .environment(window)
        }
        #if DEBUG
        .onReceive(NotificationCenter.default.publisher(for: .debugOpenWindow)) { note in
            if let id = note.object as? String { openWindow(id: id) }
        }
        #endif
    }

    private var content: some View {
        VStack(spacing: 0) {
            ZStack {
                ForEach(window.tabs) { tab in
                    let active = tab.id == window.activeTab?.id
                    FileListContainer(tab: tab, isActive: active && tab.spotlight == nil)
                        .opacity(active && tab.spotlight == nil ? 1 : 0)
                        .allowsHitTesting(active && tab.spotlight == nil)
                }
                if let tab = window.activeTab, let search = tab.spotlight {
                    SearchResultsView(tab: tab, search: search)
                }
            }
            Divider()
            StatusBarView()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct StatusBarView: View {
    @Environment(WindowModel.self) private var window
    @State private var available: Int64?

    var body: some View {
        HStack {
            if let tab = window.activeTab {
                Text(summary(tab))
                    .task(id: tab.url) {
                        let url = tab.url
                        available = await Task.detached { VolumeMonitor.availableCapacity(for: url) }.value
                    }
            }
        }
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
        .monospacedDigit()
        .frame(maxWidth: .infinity)
        .frame(height: 26)
    }

    private func summary(_ tab: TabModel) -> String {
        var parts: [String] = []
        let count = tab.spotlight?.results.count ?? tab.tree.itemCount
        parts.append(count == 1 ? "1 item" : "\(count.formatted()) items")
        if !tab.selection.isEmpty { parts.append("\(tab.selection.count) selected") }
        var text = parts.joined(separator: ", ")
        if let available { text += " · \(Format.size(available)) available" }
        return text
    }
}

/// A thin draggable divider that resizes an adjacent panel.
struct ResizeHandle: View {
    @Binding var width: Double
    let range: ClosedRange<Double>
    enum Edge { case leading, trailing }
    let edge: Edge
    /// If set, dragging well past the minimum width collapses the panel (like Finder's sidebar).
    var collapse: (() -> Void)?
    @State private var start: Double?
    @State private var cursorPushed = false

    var body: some View {
        Color.clear
            .frame(width: 5)
            .contentShape(Rectangle())
            .onHover { setCursor($0) }
            .onDisappear { setCursor(false) }
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { value in
                        if start == nil { start = width }
                        let delta = edge == .leading ? value.translation.width : -value.translation.width
                        let proposed = (start ?? width) + delta
                        if let collapse, proposed < range.lowerBound - 80 {
                            start = nil
                            collapse()
                            return
                        }
                        width = min(range.upperBound, max(range.lowerBound, proposed))
                    }
                    .onEnded { _ in start = nil }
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

/// A thin strip at a window edge where a collapsed panel can be dragged back open.
struct RevealHandle: View {
    let edge: ResizeHandle.Edge
    let reveal: () -> Void
    @State private var cursorPushed = false

    var body: some View {
        Color.clear
            .frame(width: 5)
            .contentShape(Rectangle())
            .onHover { inside in
                if inside, !cursorPushed {
                    (edge == .leading ? NSCursor.resizeRight : NSCursor.resizeLeft).push()
                    cursorPushed = true
                } else if !inside, cursorPushed {
                    NSCursor.pop()
                    cursorPushed = false
                }
            }
            .onDisappear {
                if cursorPushed { NSCursor.pop(); cursorPushed = false }
            }
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { value in
                        let delta = edge == .leading ? value.translation.width : -value.translation.width
                        if delta > 40 { reveal() }
                    }
            )
            .accessibilityHidden(true)
    }
}

/// Side panel backgrounds. The system's under-page and window colors are much darker on
/// macOS 15 than on 26, so there the panels get a light tint over the content background.
enum PanelBackground {
    static var sidebar: Color {
        if #available(macOS 26, *) { return Color(nsColor: .underPageBackgroundColor).opacity(0.6) }
        return Color.primary.opacity(0.05)
    }
    static var inspector: Color {
        if #available(macOS 26, *) { return Color(nsColor: .windowBackgroundColor) }
        return Color(nsColor: .controlBackgroundColor)
    }
}
