import AppKit
import LinceCore
import Observation
import SwiftUI

/// One main window: its tabs, which panels it shows and what is focused in it.
/// State shared by every window lives in `AppModel`.
@Observable
final class WindowModel: Identifiable {
    let id = UUID()
    @ObservationIgnored unowned let app: AppModel

    private(set) var tabs: [TabModel] = []
    var selectedTabID: UUID?

    /// True while the file list is first responder: gates item commands so text fields keep their shortcuts.
    var listHasFocus = false
    var focusSearchToken = 0
    var editLocationToken = 0
    var showFullDiskAccessSheet = false
    var showCLIInstaller = false

    // Layout. Each change is also remembered in Preferences, as the default for a first window.
    var sidebarVisible: Bool { didSet { app.prefs.sidebarVisible = sidebarVisible; app.scheduleSave() } }
    var inspectorVisible: Bool { didSet { app.prefs.inspectorVisible = inspectorVisible; app.scheduleSave() } }
    var favoritesBarVisible: Bool { didSet { app.prefs.favoritesBarVisible = favoritesBarVisible; app.scheduleSave() } }
    var sidebarWidth: Double { didSet { app.prefs.sidebarWidth = sidebarWidth; app.scheduleSave() } }
    var inspectorWidth: Double { didSet { app.prefs.inspectorWidth = inspectorWidth; app.scheduleSave() } }

    /// Whether a window on screen is showing this model. False for a restored window that hasn't
    /// opened yet, and for the last window after it was closed (it's kept so it can come back).
    var isOpen = false
    @ObservationIgnored private(set) weak var nsWindow: NSWindow?
    /// Where to put the window when it opens.
    @ObservationIgnored private var frame: String?
    @ObservationIgnored private var observers: [any NSObjectProtocol] = []

    /// A new window. Its layout comes from `state` (session restore), else from `template`
    /// (the front window), else from the user's last choice.
    init(app: AppModel, state: SessionState.Window? = nil, template: WindowModel? = nil) {
        self.app = app
        let prefs = app.prefs
        sidebarVisible = state?.sidebarVisible ?? template?.sidebarVisible ?? prefs.sidebarVisible
        inspectorVisible = state?.inspectorVisible ?? template?.inspectorVisible ?? prefs.inspectorVisible
        favoritesBarVisible = state?.favoritesBarVisible ?? template?.favoritesBarVisible ?? prefs.favoritesBarVisible
        sidebarWidth = state?.sidebarWidth ?? template?.sidebarWidth ?? prefs.sidebarWidth
        inspectorWidth = state?.inspectorWidth ?? template?.inspectorWidth ?? prefs.inspectorWidth
        frame = state?.frame
    }

    var activeTab: TabModel? {
        tabs.first { $0.id == selectedTabID } ?? tabs.first
    }

    // MARK: The window on screen

    func bind(_ window: NSWindow) {
        isOpen = true
        guard window !== nsWindow else { return }
        unbind()
        nsWindow = window
        place(window)
        observe(window, NSWindow.didBecomeKeyNotification) { $0.app.windowBecameKey($0) }
        observe(window, NSWindow.willCloseNotification) { $0.app.windowClosed($0) }
        observe(window, NSWindow.didMoveNotification) { $0.app.scheduleSave() }
        observe(window, NSWindow.didEndLiveResizeNotification) { $0.app.scheduleSave() }
        if window.isKeyWindow { app.windowBecameKey(self) }
    }

    /// Puts a restored window where it was, and a new one a step down and right of the front one
    /// so it doesn't hide it.
    private func place(_ window: NSWindow) {
        let saved = frame.map(NSRectFromString)
        let front = app.windows.lazy.filter { $0 !== self }.compactMap(\.nsWindow).first
        guard saved != nil || front != nil else { return }
        // After SwiftUI has placed the window, or it would move it again.
        DispatchQueue.main.async { [weak window, weak front] in
            guard let window else { return }
            if let saved {
                window.setFrame(saved, display: true)
            } else if let front {
                window.setFrame(front.frame, display: false)
                // `cascadeTopLeft(from: .zero)` gives the next position without moving `front`.
                window.cascadeTopLeft(from: front.cascadeTopLeft(from: .zero))
            }
        }
    }

    /// Forgets the window on screen, remembering where it was.
    func unbind() {
        if let nsWindow { frame = NSStringFromRect(nsWindow.frame) }
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        nsWindow = nil
    }

    private func observe(_ window: NSWindow, _ name: Notification.Name, _ handler: @escaping @MainActor (WindowModel) -> Void) {
        observers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                if let self { handler(self) }
            }
        })
    }

    func close() {
        nsWindow?.performClose(nil)
    }

    // MARK: Tabs

    @discardableResult
    func newTab(at url: URL, select: Bool = true, state: SessionState.Tab? = nil, after: TabModel? = nil) -> TabModel {
        let tab = app.makeTab(at: url, state: state)
        tab.window = self
        if let after, let i = tabs.firstIndex(where: { $0.id == after.id }) {
            tabs.insert(tab, at: i + 1)
        } else {
            tabs.append(tab)
        }
        if select || selectedTabID == nil { selectedTabID = tab.id }
        tab.start()
        app.noteRecent(url)
        app.scheduleSave()
        return tab
    }

    /// Opens each folder in a new tab; for a file, opens its folder with the file selected.
    func openTabs(_ urls: [URL]) {
        var last: TabModel?
        for url in urls {
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else { continue }
            if isDir.boolValue && !NSWorkspace.shared.isFilePackage(atPath: url.path) {
                last = newTab(at: url, after: last ?? activeTab)
            } else {
                let tab = newTab(at: url.deletingLastPathComponent(), after: last ?? activeTab)
                tab.pendingSelection = [url]
                last = tab
            }
        }
    }

    func newTabFromCurrent() {
        let prefs = app.prefs
        let url = prefs.newTabLocation == .currentFolder ? (activeTab?.url ?? prefs.startFolder) : prefs.startFolder
        newTab(at: url, after: activeTab)
    }

    /// Closing the last tab closes the window.
    func closeTab(_ tab: TabModel) {
        guard tabs.contains(where: { $0.id == tab.id }) else { return }
        if tabs.count == 1 {
            close()
            return
        }
        app.noteClosed(.tab(tab.sessionState))
        tab.shutDown()
        remove(tab)
        app.updateWatchedPaths()
        app.scheduleSave()
    }

    /// Takes a tab out of this window without closing it.
    func remove(_ tab: TabModel) {
        guard let i = tabs.firstIndex(where: { $0.id == tab.id }) else { return }
        tabs.remove(at: i)
        if selectedTabID == tab.id {
            selectedTabID = tabs.isEmpty ? nil : tabs[min(i, tabs.count - 1)].id
        }
    }

    /// Puts a tab before `target`, or at the end.
    func insert(_ tab: TabModel, before target: UUID?) {
        tab.window = self
        if let target, let i = tabs.firstIndex(where: { $0.id == target }) {
            tabs.insert(tab, at: i)
        } else {
            tabs.append(tab)
        }
    }

    func selectTab(offset: Int) {
        guard let current = activeTab, let i = tabs.firstIndex(where: { $0.id == current.id }) else { return }
        selectedTabID = tabs[(i + offset + tabs.count) % tabs.count].id
    }

    // MARK: Navigation

    func go(to url: URL) {
        guard let tab = activeTab else {
            newTab(at: url)
            return
        }
        tab.navigate(to: url)
        tab.listController?.focus()
    }

    /// Folders open in Lince (current tab, or a new one); files open in their default app.
    func openBarLocation(_ node: BarNode, inNewTab: Bool) {
        guard let url = node.url else { return }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else {
            NSSound.beep()
            return
        }
        if isDir.boolValue && !NSWorkspace.shared.isFilePackage(atPath: url.path) {
            if inNewTab || activeTab == nil {
                newTab(at: url, after: activeTab)
            } else {
                activeTab?.navigate(to: url)
            }
        } else {
            NSWorkspace.shared.open(url)
        }
    }

    func openAllInTabs(_ folder: BarNode) {
        var after = activeTab
        for url in BarNodes.directLocations(folder) {
            after = newTab(at: url, select: false, after: after)
        }
    }

    /// Shows the item selected in its enclosing folder, in the current tab.
    func revealInLince(_ url: URL) {
        let parent = url.deletingLastPathComponent()
        if let tab = activeTab { tab.navigate(to: parent, select: [url]) } else { newTab(at: parent) }
    }

    // MARK: Layout

    /// Shows or hides the sidebar, sliding it in or out unless Reduce Motion is on.
    func setSidebarVisible(_ visible: Bool) {
        guard sidebarVisible != visible else { return }
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.22)) {
            sidebarVisible = visible
        }
    }

    // MARK: Session

    var sessionState: SessionState.Window {
        SessionState.Window(
            tabs: tabs.map(\.sessionState),
            selectedIndex: tabs.firstIndex { $0.id == selectedTabID } ?? 0,
            frame: nsWindow.map { NSStringFromRect($0.frame) } ?? frame,
            sidebarVisible: sidebarVisible,
            inspectorVisible: inspectorVisible,
            favoritesBarVisible: favoritesBarVisible,
            sidebarWidth: sidebarWidth,
            inspectorWidth: inspectorWidth
        )
    }
}
