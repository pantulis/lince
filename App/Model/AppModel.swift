import AppKit
import LinceCore
import Observation

/// Root application state (single window).
@Observable
final class AppModel {
    static let shared = AppModel()

    let prefs = Preferences()
    let favorites = FavoritesStore()
    let favoritesBar = FavoritesBarStore()
    let volumes = VolumeMonitor()
    let sizer = FolderSizer()
    @ObservationIgnored let undoManager = UndoManager()
    @ObservationIgnored private(set) lazy var operations = OperationCenter(app: self)

    private(set) var tabs: [TabModel] = []
    var selectedTabID: UUID?
    /// True while the file list is first responder: gates item commands so text fields keep their shortcuts.
    var listHasFocus = false
    var focusSearchToken = 0
    var editLocationToken = 0
    var showFullDiskAccessSheet = false
    private(set) var recentFolders: [URL] = []

    @ObservationIgnored private var closedTabs: [SessionState.Tab] = []
    @ObservationIgnored private var watcher: DirectoryWatcher?
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var pollTimer: Timer?

    var activeTab: TabModel? {
        tabs.first { $0.id == selectedTabID } ?? tabs.first
    }

    private init() {
        undoManager.levelsOfUndo = 50
    }

    // MARK: Lifecycle

    func start() {
        guard tabs.isEmpty else { return }
        watcher = DirectoryWatcher { [weak self] dirs in
            Task { @MainActor in self?.fileSystemChanged(dirs) }
        }
        restoreSession()
        if tabs.isEmpty { newTab(at: FileManager.default.homeDirectoryForCurrentUser) }
        pollTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.pollNetworkVolumes() }
        }
        checkFullDiskAccess()
    }

    // MARK: Tabs

    @discardableResult
    func newTab(at url: URL, select: Bool = true, state: SessionState.Tab? = nil, after: TabModel? = nil) -> TabModel {
        let tab = TabModel(url: url, prefs: prefs, sizer: sizer)
        tab.onNavigate = { [weak self] t in self?.didNavigate(t) }
        if let state {
            tab.restoreHistory(back: state.back.map { URL(fileURLWithPath: $0) },
                               forward: state.forward.map { URL(fileURLWithPath: $0) })
            tab.pendingSelection = state.selection.map { URL(fileURLWithPath: $0) }
            tab.pendingExpanded = Set(state.expanded)
            tab.pendingTopVisible = state.topVisible
        }
        tab.tree.onLoaded = { [weak self] _ in self?.updateWatchedPaths() }
        if let after, let i = tabs.firstIndex(where: { $0.id == after.id }) {
            tabs.insert(tab, at: i + 1)
        } else {
            tabs.append(tab)
        }
        if select || selectedTabID == nil { selectedTabID = tab.id }
        tab.start()
        noteRecent(url)
        scheduleSave()
        return tab
    }

    func closeTab(_ tab: TabModel) {
        guard let i = tabs.firstIndex(where: { $0.id == tab.id }) else { return }
        if tabs.count == 1 {
            NSApp.keyWindow?.performClose(nil)
            return
        }
        closedTabs.append(tab.sessionState)
        tab.tree.root.cancel()
        tab.clearSearch()
        tabs.remove(at: i)
        if selectedTabID == tab.id {
            selectedTabID = tabs[min(i, tabs.count - 1)].id
        }
        updateWatchedPaths()
        scheduleSave()
    }

    func reopenClosedTab() {
        guard let state = closedTabs.popLast() else { return }
        newTab(at: URL(fileURLWithPath: SessionState.nearestExisting(state.path)), state: state)
    }

    var canReopenTab: Bool { !closedTabs.isEmpty }

    func selectTab(offset: Int) {
        guard let current = activeTab, let i = tabs.firstIndex(where: { $0.id == current.id }), !tabs.isEmpty else { return }
        let next = (i + offset + tabs.count) % tabs.count
        selectedTabID = tabs[next].id
    }

    func moveTab(_ id: UUID, before target: UUID?) {
        guard let from = tabs.firstIndex(where: { $0.id == id }) else { return }
        let tab = tabs.remove(at: from)
        if let target, let to = tabs.firstIndex(where: { $0.id == target }) {
            tabs.insert(tab, at: to)
        } else {
            tabs.append(tab)
        }
        scheduleSave()
    }

    // MARK: Navigation helpers

    func open(_ url: URL, inNewTab: Bool = false) {
        if inNewTab {
            newTab(at: url, after: activeTab)
        } else {
            activeTab?.navigate(to: url)
        }
    }

    private func didNavigate(_ tab: TabModel) {
        noteRecent(tab.url)
        updateWatchedPaths()
        scheduleSave()
    }

    private func noteRecent(_ url: URL) {
        recentFolders.removeAll { $0 == url }
        recentFolders.insert(url, at: 0)
        if recentFolders.count > 10 { recentFolders.removeLast() }
    }

    static let iCloudDriveURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)

    // MARK: File system events

    func updateWatchedPaths() {
        var paths: Set<String> = []
        for tab in tabs {
            for node in tab.tree.loadedNodes where node.isLocalVolume {
                paths.insert(node.url.path)
            }
        }
        watcher?.watch(paths)
    }

    private func fileSystemChanged(_ dirs: Set<String>) {
        for tab in tabs { tab.tree.refresh(paths: dirs) }
    }

    /// Refreshes the given directories now (after our own operations, without waiting for FSEvents).
    func refresh(directories: [URL]) {
        let paths = Set(directories.map { $0.standardizedFileURL.path })
        for tab in tabs { tab.tree.refresh(paths: paths) }
    }

    /// Network volumes often don't deliver FSEvents: poll visible directories while the window is key.
    private func pollNetworkVolumes() {
        guard NSApp.isActive else { return }
        for tab in tabs where tab.id == selectedTabID {
            for node in tab.tree.loadedNodes where !node.isLocalVolume && node.state == .loaded {
                tab.tree.load(node)
            }
        }
    }

    // MARK: Session

    func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            saveSession()
        }
    }

    func saveSession() {
        guard !tabs.isEmpty else { return }
        let index = tabs.firstIndex { $0.id == selectedTabID } ?? 0
        let state = SessionState(tabs: tabs.map(\.sessionState), selectedIndex: index)
        AppStorageFiles.save(state, to: "session.json")
    }

    private func restoreSession() {
        guard let state = AppStorageFiles.load(SessionState.self, from: "session.json"), !state.tabs.isEmpty else { return }
        for (i, tabState) in state.tabs.enumerated() {
            let path = SessionState.nearestExisting(tabState.path)
            newTab(at: URL(fileURLWithPath: path, isDirectory: true), select: i == state.selectedIndex, state: tabState)
        }
    }

    // MARK: Full Disk Access

    private func checkFullDiskAccess() {
        guard !UserDefaults.standard.bool(forKey: "fdaPromptDismissed") else { return }
        let probe = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Safari").path
        if (try? FileManager.default.contentsOfDirectory(atPath: probe)) == nil,
           FileManager.default.fileExists(atPath: probe) {
            showFullDiskAccessSheet = true
        }
    }
}
