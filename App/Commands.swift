import LinceCore
import SwiftUI

/// Menus with Finder's keyboard shortcuts. Item commands are disabled unless the file list has focus,
/// so text fields keep shortcuts like ⌘⌫ and ⌘↑.
struct LinceCommands: Commands {
    let app: AppModel
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow

    private var window: WindowModel? { app.activeWindow }
    private var listFocused: Bool { window?.listHasFocus ?? false }
    private var hasSelection: Bool { listFocused && app.hasSelection }

    /// Lets the app open main windows when it has none to ask.
    private func registerWindowOpener() {
        app.openScene = { [openWindow] in openWindow(id: "main", value: $0) }
    }

    private static func functionKey(_ code: Int) -> KeyEquivalent {
        KeyEquivalent(Character(UnicodeScalar(code)!))
    }

    var body: some Commands {
        let _ = registerWindowOpener()
        CommandGroup(replacing: .appInfo) {
            Button("About Lince") { openWindow(id: "about") }
        }
        CommandGroup(after: .appInfo) {
            Button("Check for Updates…") { Updater.shared.checkForUpdates() }
                .disabled(!Updater.shared.canCheckForUpdates)
            Button("Install Command Line Tool…") { app.showCLIInstaller() }
        }

        CommandGroup(replacing: .newItem) {
            Button("New Window") { app.newWindow() }
                .keyboardShortcut("n")
            Button("New Tab") { app.newTabFromCurrent() }
                .keyboardShortcut("t")
            Button("New Folder") { app.newFolder() }
                .keyboardShortcut("n", modifiers: [.command, .shift])
            Divider()
            Button("Open") { app.openSelection() }
                .keyboardShortcut("o")
                .disabled(!hasSelection)
            Button("Open in New Tab") { app.openSelection(inNewTab: true) }
                .disabled(!hasSelection)
            Button("Open in New Window") { app.openSelectionInNewWindow() }
                .disabled(!hasSelection)
            Divider()
            Button(app.isSplit ? "Close Pane" : "Close Tab") { app.closeActiveTab() }
                .keyboardShortcut("w")
            Button("Close Window") { NSApp.keyWindow?.performClose(nil) }
                .keyboardShortcut("w", modifiers: [.command, .shift])
            Button("Reopen Closed Tab or Window") { app.reopenClosed() }
                .keyboardShortcut("t", modifiers: [.command, .shift])
                .disabled(!app.canReopenClosed)
            Divider()
            Button("Copy to Other Pane") { app.transferToOtherPane(move: false) }
                .keyboardShortcut(Self.functionKey(NSF5FunctionKey), modifiers: [])
                .disabled(!hasSelection || !app.isSplit)
            Button("Move to Other Pane") { app.transferToOtherPane(move: true) }
                .keyboardShortcut(Self.functionKey(NSF6FunctionKey), modifiers: [])
                .disabled(!hasSelection || !app.isSplit)
            Divider()
            Button("Get Info") { app.showInspector() }
                .keyboardShortcut("i")
            Button("Rename") { app.renameSelection() }
                .disabled(!hasSelection || app.selectedURLs.count != 1)
            Button("Compress") { app.compressSelection() }
                .disabled(!hasSelection)
            Button("Duplicate") { app.duplicateSelection() }
                .keyboardShortcut("d")
                .disabled(!hasSelection)
            Button("Quick Look") { app.quickLook() }
                .keyboardShortcut("y")
                .disabled(!hasSelection)
            Divider()
            Button("Copy as Pathname") { app.copyPaths(app.selectedURLs) }
                .keyboardShortcut("c", modifiers: [.command, .option])
                .disabled(!listFocused)
            Button("Add to Sidebar") { app.addSelectionToSidebar() }
                .keyboardShortcut("t", modifiers: [.command, .control])
            Button("Add to Favorites Bar") { app.addSelectionToFavoritesBar() }
                .keyboardShortcut("b", modifiers: [.command, .option])
            Divider()
            Button(app.activeTab.map { TrashMonitor.isTrash($0.url) } == true ? "Put Back" : "Move to Trash") { app.trashSelection() }
                .keyboardShortcut(.delete)
                .disabled(!hasSelection)
            Button("Delete Immediately…") { app.deleteSelectionImmediately() }
                .keyboardShortcut(.delete, modifiers: [.command, .option])
                .disabled(!hasSelection)
        }

        CommandGroup(after: .pasteboard) {
            Button("Move Item Here") { app.moveItemHere() }
                .keyboardShortcut("v", modifiers: [.command, .option])
                .disabled(!listFocused)
        }

        CommandGroup(replacing: .textEditing) {
            Button("Find") { app.focusSearch() }
                .keyboardShortcut("f")
        }

        CommandGroup(before: .sidebar) {
            Toggle("Show Hidden Files", isOn: Binding(get: { app.prefs.showHidden }, set: { _ in app.toggleHidden() }))
                .keyboardShortcut(".", modifiers: [.command, .shift])
            Toggle("Show File Extensions", isOn: Binding(get: { app.prefs.showExtensions }, set: { _ in app.toggleExtensions() }))
            Toggle("Keep Folders on Top", isOn: Binding(get: { app.prefs.sortOrder.foldersFirst }, set: { _ in app.toggleFoldersFirst() }))
            Toggle("Calculate Folder Sizes", isOn: Binding(get: { app.prefs.calculateFolderSizes },
                                                          set: { app.setCalculateFolderSizes($0) }))
            Menu("Sort By") {
                ForEach(Column.allCases) { col in
                    Toggle(col.title, isOn: Binding(get: { app.prefs.sortOrder.key == col.sortKey },
                                                    set: { _ in app.setSort(key: col.sortKey) }))
                }
                Divider()
                Toggle("Ascending", isOn: Binding(get: { app.prefs.sortOrder.ascending },
                                                  set: { app.setSort(key: app.prefs.sortOrder.key, ascending: $0) }))
            }
            Menu("Columns") {
                ForEach(Column.allCases.filter { $0 != .name }) { col in
                    Toggle(col.title, isOn: Binding(get: { app.prefs.visibleColumns.contains(col) }, set: { _ in app.toggleColumn(col) }))
                }
            }
            Button(app.isViewOptionsOpen ? "Hide View Options" : "Show View Options") {
                if app.isViewOptionsOpen { dismissWindow(id: "viewOptions") } else { openWindow(id: "viewOptions") }
            }
            .keyboardShortcut("j")
            Divider()
            Toggle("Split View", isOn: Binding(get: { app.isSplit }, set: { _ in window?.toggleSplit() }))
                .keyboardShortcut("\\")
            Button("Swap Panes") { window?.swapPanes() }
                .keyboardShortcut("u")
                .disabled(!app.isSplit)
            Button("Show This Folder in Other Pane") { if let url = app.activeTab?.url { window?.openInOtherPane(url) } }
                .keyboardShortcut("u", modifiers: [.command, .option])
            Divider()
            Toggle("Show Sidebar", isOn: Binding(get: { window?.sidebarVisible ?? false }, set: { window?.setSidebarVisible($0) }))
                .keyboardShortcut("s", modifiers: [.command, .control])
            Toggle("Always Show Tab Bar", isOn: Binding(get: { app.prefs.alwaysShowTabBar },
                                                      set: { app.prefs.alwaysShowTabBar = $0 }))
            Toggle("Show Favorites Bar", isOn: Binding(get: { window?.favoritesBarVisible ?? false },
                                                       set: { window?.favoritesBarVisible = $0 }))
                .keyboardShortcut("b", modifiers: [.command, .shift])
            Toggle("Show Inspector", isOn: Binding(get: { window?.inspectorVisible ?? false }, set: { window?.inspectorVisible = $0 }))
                .keyboardShortcut("p", modifiers: [.command, .shift])
            Divider()
        }

        CommandMenu("Go") {
            Button("Back") { app.activeTab?.goBack() }
                .keyboardShortcut("[")
                .disabled(!(app.activeTab?.canGoBack ?? false))
            Button("Forward") { app.activeTab?.goForward() }
                .keyboardShortcut("]")
                .disabled(!(app.activeTab?.canGoForward ?? false))
            Button("Enclosing Folder") { app.activeTab?.goUp() }
                .keyboardShortcut(.upArrow)
                .disabled(!listFocused)
            Divider()
            Button("Computer") { app.go(to: URL(fileURLWithPath: "/Volumes")) }
                .keyboardShortcut("c", modifiers: [.command, .shift])
            Button("Home") { app.goHome() }
                .keyboardShortcut("h", modifiers: [.command, .shift])
            Button("Desktop") { app.goToUserFolder("Desktop") }
                .keyboardShortcut("d", modifiers: [.command, .shift])
            Button("Documents") { app.goToUserFolder("Documents") }
                .keyboardShortcut("o", modifiers: [.command, .shift])
            Button("Downloads") { app.goToUserFolder("Downloads") }
                .keyboardShortcut("l", modifiers: [.command, .option])
            Button("Applications") { app.go(to: URL(fileURLWithPath: "/Applications")) }
                .keyboardShortcut("a", modifiers: [.command, .shift])
            Button("iCloud Drive") { app.go(to: AppModel.iCloudDriveURL) }
                .keyboardShortcut("i", modifiers: [.command, .shift])
            Menu("Recent Folders") {
                ForEach(app.recentFolders, id: \.self) { url in
                    Button(TabModel.displayName(url)) { app.go(to: url) }
                }
            }
            Divider()
            Button("Go to Folder…") { app.editLocation() }
                .keyboardShortcut("g", modifiers: [.command, .shift])
            Button("Edit Location") { app.editLocation() }
                .keyboardShortcut("l")
        }

        CommandGroup(before: .windowList) {
            Button("Show Next Tab") { app.selectTab(offset: 1) }
                .keyboardShortcut(.tab, modifiers: .control)
            Button("Show Previous Tab") { app.selectTab(offset: -1) }
                .keyboardShortcut(.tab, modifiers: [.control, .shift])
            Button("Next Tab") { app.selectTab(offset: 1) }
                .keyboardShortcut("]", modifiers: [.command, .shift])
            Button("Previous Tab") { app.selectTab(offset: -1) }
                .keyboardShortcut("[", modifiers: [.command, .shift])
            Divider()
            Button("Move Tab to New Window") { if let group = window?.activeGroup { app.moveTabToNewWindow(group) } }
                .disabled((window?.tabs.count ?? 0) < 2)
            Button("Merge All Windows") { app.mergeAllWindows() }
                .disabled(app.windows.count < 2)
            Divider()
        }
    }
}
