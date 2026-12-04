import LinceCore
import SwiftUI

struct MainWindowView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(spacing: 0) {
            TabStripView()
            if let tab = app.activeTab {
                ToolbarView(tab: tab)
                    .zIndex(5)
                if app.prefs.favoritesBarVisible {
                    FavoritesBarView()
                }
                Divider()
                if !tab.searchText.isEmpty {
                    SearchScopeBar(tab: tab)
                    Divider()
                }
            }
            HStack(spacing: 0) {
                if app.prefs.sidebarVisible {
                    SidebarView()
                        .frame(width: app.prefs.sidebarWidth)
                        .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(Color(nsColor: .underPageBackgroundColor).opacity(0.6)))
                        .padding(8)
                    ResizeHandle(width: Binding(get: { app.prefs.sidebarWidth }, set: { app.prefs.sidebarWidth = $0 }),
                                 range: 160...360, edge: .leading)
                }
                content
                if app.prefs.inspectorVisible, let tab = app.activeTab {
                    ResizeHandle(width: Binding(get: { app.prefs.inspectorWidth }, set: { app.prefs.inspectorWidth = $0 }),
                                 range: 240...480, edge: .trailing)
                    Divider()
                    InspectorView(tab: tab)
                        .frame(width: app.prefs.inspectorWidth)
                        .background(Color(nsColor: .windowBackgroundColor))
                }
            }
        }
        .ignoresSafeArea(.container, edges: .top)
        .frame(minWidth: 820, minHeight: 480)
        .background(Color(nsColor: .controlBackgroundColor))
        .sheet(item: Binding(get: { app.operations.currentConflict }, set: { _ in })) { request in
            ConflictSheet(request: request)
        }
        .sheet(isPresented: Binding(get: { app.showFullDiskAccessSheet }, set: { app.showFullDiskAccessSheet = $0 })) {
            FullDiskAccessSheet()
        }
        .sheet(isPresented: Binding(get: { app.showCLIInstaller }, set: { app.showCLIInstaller = $0 })) {
            CLIInstallView()
        }
        .onAppear {
            app.openMainWindow = { [openWindow] in openWindow(id: "main") }
            app.start()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
            app.saveSession()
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
                ForEach(app.tabs) { tab in
                    let active = tab.id == app.activeTab?.id
                    FileListContainer(tab: tab, isActive: active && tab.spotlight == nil)
                        .opacity(active && tab.spotlight == nil ? 1 : 0)
                        .allowsHitTesting(active && tab.spotlight == nil)
                }
                if let tab = app.activeTab, let search = tab.spotlight {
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
    @Environment(AppModel.self) private var app
    @State private var available: Int64?

    var body: some View {
        HStack {
            if let tab = app.activeTab {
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
    @State private var start: Double?

    var body: some View {
        Color.clear
            .frame(width: 5)
            .contentShape(Rectangle())
            .onHover { inside in
                if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
            }
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { value in
                        if start == nil { start = width }
                        let delta = edge == .leading ? value.translation.width : -value.translation.width
                        width = min(range.upperBound, max(range.lowerBound, (start ?? width) + delta))
                    }
                    .onEnded { _ in start = nil }
            )
    }
}
