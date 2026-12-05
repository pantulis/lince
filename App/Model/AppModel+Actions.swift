import AppKit
import LinceCore
import SwiftUI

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

    func setCalculateFolderSizes(_ on: Bool) {
        prefs.calculateFolderSizes = on
        tabs.forEach { $0.tree.resortAll() }
    }

    func setColumnVisible(_ col: Column, _ visible: Bool) {
        if prefs.visibleColumns.contains(col) != visible { toggleColumn(col) }
    }

    private func applyListAppearance() {
        tabs.forEach { $0.listController?.applyAppearance() }
    }

    func showInspector() {
        prefs.inspectorVisible = true
    }

    /// Shows or hides the sidebar, sliding it in or out unless Reduce Motion is on.
    func setSidebarVisible(_ visible: Bool) {
        guard prefs.sidebarVisible != visible else { return }
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.22)) {
            prefs.sidebarVisible = visible
        }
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
        prefs.favoritesBarVisible = true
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
        let url = prefs.newTabLocation == .currentFolder ? (activeTab?.url ?? prefs.startFolder) : prefs.startFolder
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
