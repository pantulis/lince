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
        tabs.forEach { $0.tree.resortAll() }
    }

    func toggleExtensions() {
        prefs.showExtensions.toggle()
        tabs.forEach { $0.listController?.reloadVisibleCells() }
    }

    func toggleFoldersFirst() {
        prefs.sortOrder.foldersFirst.toggle()
        tabs.forEach { $0.tree.resortAll() }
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
        for tab in tabs {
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
        tabs.forEach { $0.listController?.rebuildColumns() }
        if col == .size { tabs.forEach { $0.tree.resortAll() } }
    }

    func showInspector() {
        prefs.inspectorVisible = true
    }

    // MARK: Item actions

    func openSelection(inNewTab: Bool = false) {
        activeList?.openSelection(inNewTab: inNewTab)
    }

    func trashSelection() {
        operations.trash(selectedURLs)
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

    func go(to url: URL) {
        guard let tab = activeTab else { return }
        tab.navigate(to: url)
        tab.listController?.focus()
    }

    func goHome() { go(to: FileManager.default.homeDirectoryForCurrentUser) }

    func goToUserFolder(_ name: String) {
        go(to: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(name))
    }

    func newTabFromCurrent() {
        let url = activeTab?.url ?? FileManager.default.homeDirectoryForCurrentUser
        newTab(at: url, after: activeTab)
    }

    func closeActiveTab() {
        if let tab = activeTab { closeTab(tab) }
    }

    func editLocation() {
        editLocationToken += 1
    }

    func focusSearch() {
        focusSearchToken += 1
    }
}
