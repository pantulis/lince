import AppKit
import LinceCore
import Observation

/// App-wide state: preferences, bookmarks, file operations, and the list of windows.
/// What belongs to one window (tabs, layout, focus) is in `WindowModel`.
@Observable
final class AppModel {
    static let shared = AppModel()

    let prefs = Preferences()
    let favorites = FavoritesStore()
    let favoritesBar = FavoritesBarStore()
    let volumes = VolumeMonitor()
    let trash = TrashMonitor()
    let sizer = FolderSizer()
    @ObservationIgnored let undoManager = UndoManager()
    @ObservationIgnored private(set) lazy var operations = OperationCenter(app: self)

    /// Front to back: the window used last comes first.
    private(set) var windows: [WindowModel] = []
    private(set) var recentFolders: [URL] = []

    /// Something ⇧⌘T can bring back.
    enum Closed {
        case tab(SessionState.Tab)
        case window(SessionState.Window)
    }

    private var closed: [Closed] = []
    @ObservationIgnored private var watcher: DirectoryWatcher?
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var pollTimer: Timer?
    /// Set once quitting starts, so windows closing then stay in the saved session.
    @ObservationIgnored var isTerminating = false

    /// The window menu commands act on.
    var activeWindow: WindowModel? { windows.first(where: \.isOpen) }
    var activeTab: TabModel? { activeWindow?.activeTab }
    var allTabs: [TabModel] { windows.flatMap(\.panes) }

    private init() {
        undoManager.levelsOfUndo = 50
    }

    // MARK: Lifecycle

    /// Restores the session and starts watching. Called before the first window shows.
    func start() {
        guard !started else { return }
        started = true
        watcher = DirectoryWatcher { [weak self] dirs in
            Task { @MainActor in self?.fileSystemChanged(dirs) }
        }
        trash.start()
        if prefs.restoreTabs { restoreSession() }
        if !pendingOpens.isEmpty {
            // Folders Lince was launched to open get a window of their own, in front.
            let window = WindowModel(app: self, template: windows.first)
            window.openTabs(pendingOpens)
            pendingOpens = []
            if !window.tabs.isEmpty { windows.insert(window, at: 0) }
        }
        pollTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.pollNetworkVolumes() }
        }
    }

    // MARK: Windows

    private var started = false
    @ObservationIgnored private var didShowFirstWindow = false
    /// Opens a main window for a model's id (SwiftUI's `openWindow`, set by the menu commands,
    /// which exist even when no window does).
    @ObservationIgnored var openScene: ((UUID) -> Void)?
    /// Opens the View Options panel (set by the main window, which has `openWindow`).
    @ObservationIgnored var openViewOptions: (() -> Void)?
    /// Whether the View Options panel is open, for the menu item's title.
    var isViewOptionsOpen = false

    /// The model a main window should show. `id` is the one the window was opened for; the
    /// window SwiftUI creates at launch has none, and takes the backmost one waiting.
    func windowAppeared(_ id: UUID?) -> WindowModel {
        start()
        let window: WindowModel
        if let existing = windows.first(where: { $0.id == id }) ?? windows.last(where: { !$0.isOpen }) {
            window = existing
        } else {
            window = WindowModel(app: self, template: activeWindow)
            windows.insert(window, at: 0)
        }
        window.isOpen = true
        if !didShowFirstWindow {
            didShowFirstWindow = true
            if prefs.remindFullDiskAccess, !Self.hasFullDiskAccess { window.showFullDiskAccessSheet = true }
            // The other restored windows, back to front so they stack as they did.
            for other in windows.reversed() where !other.isOpen {
                openScene?(other.id)
            }
        }
        if window.tabs.isEmpty {
            // No saved tabs. If Lince was launched to open folders (`lince`, `open -a`), they
            // arrive a moment after the window appears; only fall back to Home if nothing came.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self, weak window] in
                guard let self, let window, window.tabs.isEmpty else { return }
                window.newTab(at: self.prefs.startFolder)
            }
        }
        return window
    }

    func showLaunchWindowIfNeeded() {
        guard !didShowFirstWindow else { return }
        start()
        // The backmost first: `windowAppeared` then opens the others on top of it.
        if let back = windows.last { openScene?(back.id) } else { newWindow() }
    }

    func windowBecameKey(_ window: WindowModel) {
        window.isOpen = true
        guard windows.first !== window, let i = windows.firstIndex(where: { $0 === window }) else { return }
        windows.remove(at: i)
        windows.insert(window, at: 0)
        scheduleSave()
    }

    func windowClosed(_ window: WindowModel) {
        guard !isTerminating, let i = windows.firstIndex(where: { $0 === window }) else { return }
        window.panes.forEach { $0.keepListState() }
        window.unbind()
        window.isOpen = false
        window.listHasFocus = false
        // The last window is kept, so clicking the Dock icon brings it back as it was.
        if windows.count == 1, !window.tabs.isEmpty {
            saveSession()
            return
        }
        if !window.tabs.isEmpty { noteClosed(.window(window.sessionState)) }
        window.panes.forEach { $0.shutDown() }
        windows.remove(at: i)
        updateWatchedPaths()
        scheduleSave()
    }

    /// A new window showing `urls` (or the start folder).
    @discardableResult
    func newWindow(_ urls: [URL] = []) -> WindowModel {
        let window = WindowModel(app: self, template: activeWindow ?? windows.first)
        window.openTabs(urls)
        if window.tabs.isEmpty { window.newTab(at: prefs.startFolder) }
        show(window)
        return window
    }

    private func show(_ window: WindowModel) {
        // A closed window kept for the Dock icon is superseded by the new one.
        for old in windows where !old.isOpen && old.nsWindow == nil && activeWindow == nil {
            noteClosed(.window(old.sessionState))
            old.panes.forEach { $0.shutDown() }
            windows.removeAll { $0 === old }
        }
        windows.insert(window, at: 0)
        openScene?(window.id)
        scheduleSave()
    }

    /// The active window, opening one if there is none.
    @discardableResult
    func ensureWindow() -> WindowModel {
        if let window = activeWindow { return window }
        if let kept = windows.first {
            openScene?(kept.id)
            return kept
        }
        return newWindow()
    }

    func moveTabToNewWindow(_ group: WindowTab) {
        guard let source = group.focused.window, source.tabs.count > 1 else { return }
        let window = WindowModel(app: self, template: source)
        group.panes.forEach { $0.keepListState() }
        source.remove(group)
        window.insert(group, before: nil)
        window.selectedTabID = group.id
        show(window)
    }

    /// Moves a tab, within its window or from another one. A window left without tabs closes.
    func moveTab(_ id: UUID, to destination: WindowModel, before target: UUID?) {
        guard id != target, let source = windows.first(where: { $0.tabs.contains { $0.id == id } }),
              let tab = source.tabs.first(where: { $0.id == id }) else { return }
        if source === destination {
            let selected = source.selectedTabID
            source.remove(tab)
            source.insert(tab, before: target)
            source.selectedTabID = selected
        } else {
            // The other window builds new lists for the tab.
            tab.panes.forEach { $0.keepListState() }
            source.remove(tab)
            destination.insert(tab, before: target)
            destination.selectedTabID = tab.id
            destination.nsWindow?.makeKeyAndOrderFront(nil)
            if source.tabs.isEmpty {
                // Not during the drop that is still using this window.
                DispatchQueue.main.async { source.nsWindow?.close() }
            }
        }
        scheduleSave()
    }

    func mergeAllWindows() {
        guard let destination = activeWindow else { return }
        let selected = destination.selectedTabID
        for source in windows where source !== destination {
            for tab in source.tabs {
                moveTab(tab.id, to: destination, before: nil)
            }
        }
        destination.selectedTabID = selected
    }

    // MARK: Opening from outside (the `lince` command, `open -a Lince`, drops on the Dock icon)

    /// Paths that arrived before the windows and session were set up.
    @ObservationIgnored private var pendingOpens: [URL] = []

    /// Opens the folders as tabs of a new window; for a file, its folder with the file selected.
    func open(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        guard started else {
            pendingOpens.append(contentsOf: urls)
            return
        }
        if let empty = windows.first(where: { $0.isOpen && $0.tabs.isEmpty }) {
            // The window Lince is just launching with.
            empty.openTabs(urls)
        } else if urls.contains(where: { FileManager.default.fileExists(atPath: $0.path) }) {
            newWindow(urls)
        }
        NSApp.activate()
    }

    // MARK: Tabs

    /// A tab wired to the app, for `WindowModel` to add.
    func makeTab(at url: URL, state: SessionState.Tab?) -> TabModel {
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
        return tab
    }

    func noteClosed(_ item: Closed) {
        closed.append(item)
        if closed.count > 20 { closed.removeFirst() }
    }

    var canReopenClosed: Bool { !closed.isEmpty }

    func reopenClosed() {
        switch closed.popLast() {
        case .tab(let state)?:
            let url = URL(fileURLWithPath: SessionState.nearestExisting(state.path))
            ensureWindow().newTab(at: url, state: state)
        case .window(let state)?:
            show(makeWindow(state))
        case nil:
            break
        }
    }

    // MARK: Navigation helpers

    private func didNavigate(_ tab: TabModel) {
        noteRecent(tab.url)
        updateWatchedPaths()
        scheduleSave()
    }

    func noteRecent(_ url: URL) {
        recentFolders.removeAll { $0 == url }
        recentFolders.insert(url, at: 0)
        if recentFolders.count > 10 { recentFolders.removeLast() }
    }

    static let iCloudDriveURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)

    // MARK: File system events

    func updateWatchedPaths() {
        var paths: Set<String> = []
        for tab in allTabs {
            for node in tab.tree.loadedNodes where node.isLocalVolume {
                paths.insert(node.url.path)
            }
        }
        watcher?.watch(paths)
    }

    private func fileSystemChanged(_ dirs: Set<String>) {
        for tab in allTabs { tab.tree.refresh(paths: dirs) }
    }

    /// Refreshes the given directories now (after our own operations, without waiting for FSEvents).
    func refresh(directories: [URL]) {
        let paths = Set(directories.map { $0.standardizedFileURL.path })
        for tab in allTabs { tab.tree.refresh(paths: paths) }
        trash.refresh()
    }

    /// Selects `urls` once they show up, in every window currently showing `directory`.
    func selectWhenListed(_ urls: [URL], in directory: URL) {
        for window in windows {
            for pane in window.activeGroup?.panes ?? [] where pane.url.standardizedFileURL == directory.standardizedFileURL {
                pane.pendingSelection = urls
            }
        }
    }

    /// Network volumes often don't deliver FSEvents: poll visible directories while the window is key.
    private func pollNetworkVolumes() {
        guard NSApp.isActive, let group = activeWindow?.activeGroup else { return }
        for tab in group.panes {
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
        let states = windows.filter { !$0.tabs.isEmpty }.map(\.sessionState)
        guard started, !states.isEmpty else { return }
        AppStorageFiles.save(SessionState(windows: states), to: "session.json")
    }

    private func restoreSession() {
        guard let state = AppStorageFiles.load(SessionState.self, from: "session.json") else { return }
        windows = state.windows.filter { !$0.tabs.isEmpty }.map(makeWindow)
    }

    private func makeWindow(_ state: SessionState.Window) -> WindowModel {
        let window = WindowModel(app: self, state: state)
        for (i, tabState) in state.tabs.enumerated() {
            let path = SessionState.nearestExisting(tabState.path)
            window.newTab(at: URL(fileURLWithPath: path, isDirectory: true), select: i == state.selectedIndex, state: tabState)
        }
        return window
    }

    // MARK: Full Disk Access

    /// Probes a protected folder; only apps with Full Disk Access can list it.
    static var hasFullDiskAccess: Bool {
        let probe = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Safari").path
        guard FileManager.default.fileExists(atPath: probe) else { return true }
        return (try? FileManager.default.contentsOfDirectory(atPath: probe)) != nil
    }
}
