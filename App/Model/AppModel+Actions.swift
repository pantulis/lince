import AppKit
import LinceCore

/// User-facing actions shared by menus, toolbar, context menus and keyboard shortcuts.
extension AppModel {
    var activeList: FileListViewController? { activeTab?.listController }

    /// Items commands act on: the list selection.
    var selectedURLs: [URL] { activeTab?.selection.map(\.url) ?? [] }

    var hasSelection: Bool { !(activeTab?.selection.isEmpty ?? true) }

    // MARK: View settings

    func toggleHidden() {
        prefs.showHidden.toggle()
        allTabs.forEach { $0.tree.resortAll() }
    }

    func toggleExtensions() {
        prefs.showExtensions.toggle()
        allTabs.forEach { $0.listController?.reloadVisibleCells() }
    }

    func toggleFoldersFirst() {
        prefs.sortOrder.foldersFirst.toggle()
        allTabs.forEach { $0.tree.resortAll() }
    }

    func setSort(key: SortKey, ascending: Bool? = nil) {
        var order = prefs.sortOrder
        if let ascending {
            order.ascending = ascending
        } else if order.key == key {
            order.ascending.toggle()
        } else {
            order.ascending = key == .name || key == .kind
        }
        order.key = key
        guard order != prefs.sortOrder else { return }
        prefs.sortOrder = order
        for tab in allTabs {
            tab.tree.resortAll()
            tab.listController?.rebuildColumns()
        }
    }

    func toggleColumn(_ col: Column) {
        guard col != .name else { return }
        if prefs.visibleColumns.contains(col) {
            prefs.visibleColumns.remove(col)
        } else {
            prefs.visibleColumns.insert(col)
        }
        allTabs.forEach { $0.listController?.rebuildColumns() }
        if col == .size { allTabs.forEach { $0.tree.resortAll() } }
    }

    // MARK: View options

    func setListTextSize(_ size: Double) {
        prefs.listTextSize = min(16, max(10, size))
        applyListAppearance()
    }

    func setListIconSize(_ size: ListIconSize) {
        prefs.listIconSize = size
        applyListAppearance()
    }

    func setRelativeDates(_ on: Bool) {
        prefs.relativeDates = on
        applyListAppearance()
    }

    func setIconPreviews(_ on: Bool) {
        prefs.iconPreviews = on
        applyListAppearance()
    }

    func setShowParentRow(_ on: Bool) {
        prefs.showParentRow = on
        applyListAppearance()
    }

    func setCalculateFolderSizes(_ on: Bool) {
        prefs.calculateFolderSizes = on
        allTabs.forEach { $0.tree.resortAll() }
    }

    func setColumnVisible(_ col: Column, _ visible: Bool) {
        if prefs.visibleColumns.contains(col) != visible { toggleColumn(col) }
    }

    private func applyListAppearance() {
        allTabs.forEach { $0.listController?.applyAppearance() }
    }

    func showInspector() {
        activeWindow?.inspectorVisible = true
    }

    /// Settings › show the sidebar, inspector or favorites bar: applies to every window.
    func setLayout<Value>(_ preference: ReferenceWritableKeyPath<Preferences, Value>,
                          _ property: ReferenceWritableKeyPath<WindowModel, Value>, _ value: Value) {
        prefs[keyPath: preference] = value
        windows.forEach { $0[keyPath: property] = value }
    }

    // MARK: Item actions

    func openSelection(inNewTab: Bool = false) {
        activeList?.openSelection(inNewTab: inNewTab)
    }

    /// ⌘⌫: in the Trash it puts items back, as in Finder.
    func trashSelection() {
        let urls = selectedURLs
        if TrashMonitor.areTrashed(urls) { operations.putBack(urls) } else { operations.trash(urls) }
    }

    func deleteSelectionImmediately() {
        operations.deleteImmediately(selectedURLs)
    }

    func duplicateSelection() {
        operations.duplicate(selectedURLs)
    }

    func compressSelection() {
        operations.compress(selectedURLs)
    }

    func renameSelection() {
        activeList?.beginRename()
    }

    func newFolder() {
        guard let tab = activeTab else { return }
        operations.newFolder(in: tab.url)
    }

    func copyPaths(_ urls: [URL]) {
        let list = urls.isEmpty ? [activeTab?.url].compactMap { $0 } : urls
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(list.map(\.path).joined(separator: "\n"), forType: .string)
    }

    func download(_ urls: [URL]) {
        for url in urls { try? CloudStatusProvider.download(url) }
        refresh(directories: urls.map { $0.deletingLastPathComponent() })
    }

    func evict(_ urls: [URL]) {
        for url in urls {
            do { try CloudStatusProvider.evict(url) } catch { operations.present(error) }
        }
        refresh(directories: urls.map { $0.deletingLastPathComponent() })
    }

    // MARK: Favorites bar

    /// Adds the selected items (files or folders) to the favorites bar, or the current folder
    /// when nothing is selected.
    func addSelectionToFavoritesBar() {
        let urls = selectedURLs
        if urls.isEmpty, let url = activeTab?.url {
            favoritesBar.add([url])
        } else {
            favoritesBar.add(urls)
        }
        activeWindow?.favoritesBarVisible = true
    }

    func addSelectionToSidebar() {
        let urls = selectedURLs.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true }
        if urls.isEmpty, let url = activeTab?.url {
            favorites.add(url)
        } else {
            urls.forEach { favorites.add($0) }
        }
    }

    func quickLook() {
        activeList?.toggleQuickLook()
    }

    func moveItemHere() {
        activeList?.pasteFromPasteboard(move: true)
    }

    // MARK: Navigation

    func go(to url: URL) { ensureWindow().go(to: url) }

    func goHome() { go(to: FileManager.default.homeDirectoryForCurrentUser) }

    func goToUserFolder(_ name: String) {
        go(to: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(name))
    }

    func newTabFromCurrent() {
        if let window = activeWindow { window.newTabFromCurrent() } else { ensureWindow() }
    }

    /// ⌘W: closes the focused pane of a split tab, else the tab, or whatever other window is in
    /// front (About, Quick Look…).
    func closeActiveTab() {
        if let key = NSApp.keyWindow, !windows.contains(where: { $0.nsWindow === key }) {
            key.performClose(nil)
        } else if let window = activeWindow, let group = window.activeGroup {
            if group.isSplit { window.closePane(group.focused) } else { window.closeTab(group) }
        }
    }

    // MARK: Split view

    var isSplit: Bool { activeWindow?.activeGroup?.isSplit ?? false }

    /// Copies or moves the selection into the other pane's folder.
    func transferToOtherPane(move: Bool) {
        guard let window = activeWindow, let group = window.activeGroup, let other = group.other else { return }
        let destination = other.url.standardizedFileURL
        let urls = group.focused.selection.map(\.url)
        // Nothing to do where it already is, and a folder can't go inside itself.
        let possible = !urls.isEmpty && urls.allSatisfy { url in
            let path = url.standardizedFileURL.path
            return url.deletingLastPathComponent().standardizedFileURL.path != destination.path
                && destination.path != path && !destination.path.hasPrefix(path + "/")
        }
        guard possible else {
            NSSound.beep()
            return
        }
        operations.transfer(urls, to: destination, move: move, window: window)
    }

    func openSelectionInNewWindow() {
        let folders = activeList?.selectedFolders ?? []
        if !folders.isEmpty { newWindow(folders) }
    }

    func selectTab(offset: Int) { activeWindow?.selectTab(offset: offset) }

    func editLocation() { activeWindow?.editLocationToken += 1 }

    func focusSearch() { activeWindow?.focusSearchToken += 1 }

    func showCLIInstaller() {
        let window = ensureWindow()
        window.showCLIInstaller = true
        window.nsWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }
}
