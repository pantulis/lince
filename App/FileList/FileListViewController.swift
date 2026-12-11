import AppKit
import LinceCore
import Quartz
import UniformTypeIdentifiers

/// NSOutlineView subclass: Finder keyboard behavior, focus tracking, pasteboard and Quick Look panel.
final class FileOutlineView: NSOutlineView {
    weak var controller: FileListViewController?

    override var undoManager: UndoManager? { AppModel.shared.undoManager }

    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if ok, let tab = controller?.tab {
            tab.window?.listHasFocus = true
            tab.group?.focus(tab)
        }
        return ok
    }

    override func resignFirstResponder() -> Bool {
        let ok = super.resignFirstResponder()
        if ok { controller?.tab?.window?.listHasFocus = false }
        return ok
    }

    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let split = controller?.tab?.group?.isSplit == true
        switch event.keyCode {
        case 48 where split && (flags.isEmpty || flags == .shift): // ⇥: the other pane
            controller?.tab?.window?.focusOtherPane()
        case 96 where split && flags.isEmpty: // F5
            AppModel.shared.transferToOtherPane(move: false)
        case 97 where split && flags.isEmpty: // F6
            AppModel.shared.transferToOtherPane(move: true)
        case 36 where flags.isEmpty, 76 where flags.isEmpty: // Return / Enter: rename (Finder)
            controller?.beginRename()
        case 125 where flags == .command: // ⌘↓ open
            controller?.openSelection(inNewTab: false)
        case 126 where flags == .command: // ⌘↑ enclosing folder
            controller?.tab?.goUp()
        case 49 where flags.isEmpty: // Space: Quick Look
            controller?.toggleQuickLook()
        case 53: // Esc
            if let panel = QLPreviewPanel.shared(), QLPreviewPanel.sharedPreviewPanelExists(), panel.isVisible {
                panel.orderOut(nil)
            } else {
                super.keyDown(with: event)
            }
        default:
            super.keyDown(with: event)
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        // The menu's commands act on this list, so its pane takes the focus.
        window?.makeFirstResponder(self)
        let point = convert(event.locationInWindow, from: nil)
        let row = self.row(at: point)
        if row >= 0, !selectedRowIndexes.contains(row) {
            selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        } else if row < 0 {
            deselectAll(nil)
        }
        return controller?.contextMenu()
    }

    // MARK: Drag source

    /// macOS normally narrows what a drag may do while modifier keys are held, and ⌥⌘ ends up
    /// without "make an alias", so the drop copied instead. Lince reads the keys itself.
    override func ignoreModifierKeys(for session: NSDraggingSession) -> Bool { true }

    override func draggingSession(_ session: NSDraggingSession,
                                  sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        if context == .withinApplication { return [.copy, .move, .link, .generic] }
        // Other apps expect the keys to narrow the choice, as macOS would have.
        let keys = NSEvent.modifierFlags
        if keys.contains([.option, .command]) || keys.contains(.control) { return .link }
        if keys.contains(.option) { return .copy }
        if keys.contains(.command) { return [.move, .generic] }
        return .every
    }

    // MARK: Services

    /// Offers the selected items to macOS Services, so the context menu (and Lince › Services)
    /// lists the services that accept files, folders or their paths, as in Finder.
    override func validRequestor(forSendType sendType: NSPasteboard.PasteboardType?,
                                 returnType: NSPasteboard.PasteboardType?) -> Any? {
        if returnType == nil, let sendType, Self.serviceSendTypes.contains(sendType), selectedRow >= 0,
           controller?.parentRowIsSelected != true {
            return self
        }
        return super.validRequestor(forSendType: sendType, returnType: returnType)
    }

    static let serviceSendTypes: [NSPasteboard.PasteboardType] = [.fileURL, .URL, .string]

    // MARK: Responder-chain edit commands

    @objc func copy(_ sender: Any?) { controller?.copySelectionToPasteboard() }
    @objc func paste(_ sender: Any?) { controller?.pasteFromPasteboard(move: false) }
    @objc func moveItemHere(_ sender: Any?) { controller?.pasteFromPasteboard(move: true) }
    @objc func undo(_ sender: Any?) { AppModel.shared.undoManager.undo() }
    @objc func redo(_ sender: Any?) { AppModel.shared.undoManager.redo() }

    override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        switch item.action {
        case #selector(copy(_:)): return selectedRow >= 0
        case #selector(paste(_:)), #selector(moveItemHere(_:)): return FileListViewController.pasteboardURLs().isEmpty == false
        case #selector(undo(_:)):
            if let mi = item as? NSMenuItem { mi.title = AppModel.shared.undoManager.undoMenuItemTitle }
            return AppModel.shared.undoManager.canUndo
        case #selector(redo(_:)):
            if let mi = item as? NSMenuItem { mi.title = AppModel.shared.undoManager.redoMenuItemTitle }
            return AppModel.shared.undoManager.canRedo
        default: return super.validateUserInterfaceItem(item)
        }
    }

    // MARK: Quick Look panel control

    nonisolated override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { true }

    nonisolated override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        MainActor.assumeIsolated {
            panel.dataSource = controller
            panel.delegate = controller
        }
    }

    nonisolated override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        MainActor.assumeIsolated {
            panel.dataSource = nil
            panel.delegate = nil
        }
    }
}

/// Hosts one tab's outline view and keeps it in sync with the tab's FileTree.
final class FileListViewController: NSViewController {
    let outline = FileOutlineView()
    private let scrollView = NSScrollView()
    private(set) weak var tab: TabModel?
    private let app = AppModel.shared
    private var isRestoringSelection = false
    private var isApplyingSort = false
    private var appliedColumns: [Column] = []
    /// Text size, icon size and so on, from View Options.
    private(set) var style = ListStyle(AppModel.shared.prefs)
    private var renamingURL: URL?
    private var renameCancelled = false
    private var didRestoreScroll = false
    /// The ".." row shown at the top of the list; it opens the enclosing folder.
    let parentRow = ParentRowItem()
    /// Whether the ".." row is currently part of the outline. Captured at each full reload so
    /// incremental updates use the same row offsets the outline was loaded with.
    private var showsParentRow = false
    private var rootOffset: Int { showsParentRow ? 1 : 0 }

    private var wantsParentRow: Bool { app.prefs.showParentRow && tab?.canGoUp == true }

    private func reloadRoot() {
        showsParentRow = wantsParentRow
        outline.reloadData()
    }

    init(tab: TabModel) {
        self.tab = tab
        super.init(nibName: nil, bundle: nil)
        tab.listController = self
        tab.tree.delegate = self
    }

    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        outline.controller = self
        outline.dataSource = self
        outline.delegate = self
        outline.headerView = NSTableHeaderView()
        outline.usesAlternatingRowBackgroundColors = false
        outline.style = .inset
        outline.rowHeight = style.rowHeight
        outline.intercellSpacing = NSSize(width: 6, height: 0)
        outline.allowsMultipleSelection = true
        outline.allowsEmptySelection = true
        outline.allowsColumnReordering = true
        outline.allowsColumnResizing = true
        outline.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        outline.autoresizesOutlineColumn = false
        outline.indentationPerLevel = 16
        outline.allowsTypeSelect = true
        outline.target = self
        outline.doubleAction = #selector(doubleClicked(_:))
        outline.registerForDraggedTypes([.fileURL])
        outline.setDraggingSourceOperationMask(.every, forLocal: false)
        outline.setDraggingSourceOperationMask([.copy, .move, .link, .generic], forLocal: true)
        outline.draggingDestinationFeedbackStyle = .regular

        scrollView.documentView = outline
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        view = scrollView
        rebuildColumns()
        buildHeaderMenu()
    }

    /// A list made for a tab that already has its listing (moved from another window) restores
    /// its selection and scroll position now, as no new listing is coming.
    override func viewDidAppear() {
        super.viewDidAppear()
        guard tab?.tree.rootState == .loaded else { return }
        applyPendingSelection()
        restoreScrollIfNeeded()
    }

    // MARK: Columns

    override func viewDidLayout() {
        super.viewDidLayout()
        fitNameColumn()
    }

    /// The Name column absorbs free space (Finder-like) so the other columns stay visible.
    private func fitNameColumn() {
        guard let name = outline.tableColumn(withIdentifier: .init(Column.name.rawValue)) else { return }
        let available = scrollView.contentSize.width
        hideColumnsThatDoNotFit(in: available)
        let others = outline.tableColumns.filter { $0 !== name && !$0.isHidden }.reduce(CGFloat(0)) { $0 + $1.width }
        let spacing = outline.intercellSpacing.width * CGFloat(outline.numberOfColumns) + 24
        let target = max(name.minWidth, available - others - spacing)
        if abs(name.width - target) > 1 { name.width = target }
    }

    /// In a split tab's narrow panes, leaves out the columns that would push the names off:
    /// Kind first, then the dates, then the rest. The user's column settings don't change.
    private func hideColumnsThatDoNotFit(in available: CGFloat) {
        let others = outline.tableColumns.filter { $0.identifier.rawValue != Column.name.rawValue }
        let split = tab?.group?.isSplit == true
        var needed = others.reduce(CGFloat(0)) { $0 + $1.width + outline.intercellSpacing.width }
        let dropOrder: [Column] = [.kind] + Column.allCases.filter { ![.name, .kind, .size].contains($0) }.reversed() + [.size]
        var hidden: Set<String> = []
        for column in dropOrder where split && needed > available - 180 {
            guard let tc = others.first(where: { $0.identifier.rawValue == column.rawValue }) else { continue }
            hidden.insert(column.rawValue)
            needed -= tc.width + outline.intercellSpacing.width
        }
        for tc in others {
            let hide = hidden.contains(tc.identifier.rawValue)
            if tc.isHidden != hide { tc.isHidden = hide }
        }
    }

    /// Brings the table's columns in line with the visible-columns preference. Columns are
    /// updated in place, never all recreated: NSOutlineView won't remove its outline column
    /// (Name), so recreating everything left two Name columns. Updating in place also keeps the
    /// order the user dragged the headers into.
    func rebuildColumns() {
        let visible = Column.allCases.filter { app.prefs.visibleColumns.contains($0) || $0 == .name }
        guard visible != appliedColumns else { return syncSortIndicator() }
        appliedColumns = visible
        let widths = UserDefaults.standard.dictionary(forKey: "columnWidths") as? [String: Double] ?? [:]

        // Remove hidden columns, and duplicates left by older builds (keeping the outline column).
        var kept: Set<String> = []
        if let outlineColumn = outline.outlineTableColumn { kept.insert(outlineColumn.identifier.rawValue) }
        for tc in outline.tableColumns where tc !== outline.outlineTableColumn {
            let id = tc.identifier.rawValue
            if let col = Column(rawValue: id), visible.contains(col), kept.insert(id).inserted { continue }
            outline.removeTableColumn(tc)
        }

        for (index, col) in visible.enumerated() where outline.tableColumn(withIdentifier: .init(col.rawValue)) == nil {
            let tc = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(col.rawValue))
            tc.title = col.title
            tc.width = widths[col.rawValue].map { CGFloat($0) } ?? col.defaultWidth
            tc.minWidth = col == .name ? 120 : 50
            tc.sortDescriptorPrototype = NSSortDescriptor(key: col.sortKey.rawValue, ascending: col == .name)
            if col == .size { tc.headerCell.alignment = .right }
            outline.addTableColumn(tc)
            if col == .name { outline.outlineTableColumn = tc }
            // Put it after the visible column that precedes it in the default order.
            let previous = visible[..<index].last.map { outline.column(withIdentifier: .init($0.rawValue)) } ?? -1
            let from = outline.numberOfColumns - 1
            let to = min(from, previous + 1)
            if from != to { outline.moveColumn(from, toColumn: to) }
        }
        syncSortIndicator()
        fitNameColumn()
        reloadRoot()
        restoreAfterFullReload(tab?.tree.root)
    }

    private func syncSortIndicator() {
        isApplyingSort = true
        let order = app.prefs.sortOrder
        outline.sortDescriptors = [NSSortDescriptor(key: order.key.rawValue, ascending: order.ascending)]
        isApplyingSort = false
    }

    private func buildHeaderMenu() {
        let menu = NSMenu()
        for col in Column.allCases where col != .name {
            let item = NSMenuItem(title: col.title, action: #selector(toggleColumn(_:)), keyEquivalent: "")
            item.representedObject = col.rawValue
            item.target = self
            menu.addItem(item)
        }
        menu.addItem(.separator())
        let ff = NSMenuItem(title: "Keep Folders on Top", action: #selector(toggleFoldersFirst(_:)), keyEquivalent: "")
        ff.target = self
        menu.addItem(ff)
        menu.delegate = self
        outline.headerView?.menu = menu
    }

    @objc private func toggleColumn(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let col = Column(rawValue: raw) else { return }
        app.toggleColumn(col)
    }

    @objc private func toggleFoldersFirst(_ sender: Any?) {
        app.toggleFoldersFirst()
    }

    /// Re-reads View Options (text and icon size, dates, previews) and redraws the list.
    func applyAppearance() {
        style = ListStyle(app.prefs)
        if outline.rowHeight != style.rowHeight { outline.rowHeight = style.rowHeight }
        // Added or removed on its own, so expanded folders and the selection stay.
        if isViewLoaded, wantsParentRow != showsParentRow {
            showsParentRow = wantsParentRow
            if showsParentRow {
                outline.insertItems(at: IndexSet(integer: 0), inParent: nil)
            } else {
                outline.removeItems(at: IndexSet(integer: 0), inParent: nil)
            }
        }
        reloadVisibleCells()
    }

    func reloadVisibleCells() {
        let rows = outline.rows(in: outline.visibleRect)
        guard rows.length > 0 else { return }
        outline.reloadData(forRowIndexes: IndexSet(integersIn: rows.location..<(rows.location + rows.length)),
                           columnIndexes: IndexSet(integersIn: 0..<outline.numberOfColumns))
    }

    // MARK: Selection helpers

    var selectedRows: [RowItem] {
        outline.selectedRowIndexes.compactMap { outline.item(atRow: $0) as? RowItem }
    }

    var selectedURLs: [URL] { selectedRows.map(\.item.url) }

    /// Items acted on by commands: the selection.
    var targetURLs: [URL] { selectedURLs }

    func select(urls: [URL]) {
        let wanted = Set(urls.map { $0.standardizedFileURL.path })
        var indexes = IndexSet()
        for i in 0..<outline.numberOfRows {
            if let row = outline.item(atRow: i) as? RowItem, wanted.contains(row.item.url.standardizedFileURL.path) {
                indexes.insert(i)
            }
        }
        guard !indexes.isEmpty else { return }
        outline.selectRowIndexes(indexes, byExtendingSelection: false)
        outline.scrollRowToVisible(indexes.first!)
    }

    var topVisiblePath: String? {
        let r = outline.rows(in: outline.visibleRect)
        guard r.length > 0 else { return nil }
        for i in r.location..<(r.location + r.length) {
            if let row = outline.item(atRow: i) as? RowItem { return row.item.url.path }
        }
        return nil
    }

    func focus() {
        view.window?.makeFirstResponder(outline)
    }

    // MARK: Opening

    @objc private func doubleClicked(_ sender: Any?) {
        let row = outline.clickedRow
        guard row >= 0 else { return }
        if outline.item(atRow: row) is ParentRowItem {
            openParent(inNewTab: NSEvent.modifierFlags.contains(.command))
            return
        }
        guard let item = outline.item(atRow: row) as? RowItem else { return }
        let newTab = NSEvent.modifierFlags.contains(.command)
        open(item.item, inNewTab: newTab)
    }

    /// Whether the selection is just the ".." row.
    var parentRowIsSelected: Bool {
        outline.selectedRowIndexes.count == 1 && outline.item(atRow: outline.selectedRow) is ParentRowItem
    }

    func openParent(inNewTab: Bool) {
        guard let tab, tab.canGoUp else { return }
        if inNewTab { tab.window?.newTab(at: tab.url.deletingLastPathComponent(), after: tab) } else { tab.goUp() }
    }

    func openSelection(inNewTab: Bool) {
        if parentRowIsSelected { openParent(inNewTab: inNewTab); return }
        let rows = selectedRows
        if rows.count == 1 {
            open(rows[0].item, inNewTab: inNewTab)
        } else {
            for row in rows {
                if let folder = folderToOpen(row.item) {
                    tab?.window?.newTab(at: folder, select: false, after: tab)
                } else {
                    NSWorkspace.shared.open(row.item.url)
                }
            }
        }
    }

    /// The folder that opening `item` browses to: itself, or the original of an alias or link
    /// to a folder. Nil for everything that opens in an app.
    private func folderToOpen(_ item: FileItem) -> URL? {
        guard item.isAlias || item.isSymlink else { return item.isContainer ? item.url : nil }
        let target = Aliases.original(of: item.url)
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: target.path, isDirectory: &isDir), isDir.boolValue,
              !NSWorkspace.shared.isFilePackage(atPath: target.path) else { return nil }
        return target
    }

    func open(_ item: FileItem, inNewTab: Bool) {
        if let folder = folderToOpen(item) {
            if inNewTab { tab?.window?.newTab(at: folder, after: tab) } else { tab?.navigate(to: folder) }
        } else {
            NSWorkspace.shared.open(item.isAlias || item.isSymlink ? Aliases.original(of: item.url) : item.url)
        }
    }

    /// The selected folders, and the originals of selected aliases to folders.
    var selectedFolders: [URL] { selectedRows.compactMap { folderToOpen($0.item) } }

    // MARK: Rename

    func beginRename() {
        if parentRowIsSelected { openParent(inNewTab: false); return }
        guard outline.selectedRowIndexes.count == 1 else { return }
        beginRename(row: outline.selectedRow)
    }

    func selectAndRename(_ url: URL) {
        tab?.pendingSelection = [url]
        pendingRename = url
        // The new item appears with the next listing; tree(_:didChange:) finishes the job.
    }

    private var pendingRename: URL?

    private func beginRename(row: Int) {
        guard let nameIndex = appliedColumns.firstIndex(of: .name),
              let item = outline.item(atRow: row) as? RowItem else { return }
        outline.scrollRowToVisible(row)
        guard let cell = outline.view(atColumn: outline.column(withIdentifier: .init(Column.name.rawValue)), row: row,
                                      makeIfNecessary: true) as? NameCellView else { return }
        _ = nameIndex
        renamingURL = item.item.url
        renameCancelled = false
        cell.name.stringValue = item.item.name
        cell.name.isEditable = true
        cell.name.isSelectable = true
        cell.name.delegate = self
        view.window?.makeFirstResponder(cell.name)
        if let editor = cell.name.currentEditor() {
            let name = item.item.name as NSString
            let ext = name.pathExtension
            let length = (item.item.isContainer || ext.isEmpty) ? name.length : name.length - ext.count - 1
            editor.selectedRange = NSRange(location: 0, length: max(0, length))
        }
    }

    // MARK: Pasteboard

    static func pasteboardURLs() -> [URL] {
        let pb = NSPasteboard.general
        return (pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
    }

    func copySelectionToPasteboard() {
        let urls = selectedURLs
        guard !urls.isEmpty else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects(urls as [NSURL])
    }

    func pasteFromPasteboard(move: Bool) {
        guard let dest = tab?.url else { return }
        let urls = Self.pasteboardURLs()
        guard !urls.isEmpty else { return }
        app.operations.transfer(urls, to: dest, move: move, window: tab?.window)
    }

    // MARK: Quick Look

    /// The selection when it's a single Markdown file, which Lince previews itself.
    private var selectedMarkdownFile: URL? {
        let urls = selectedURLs
        guard urls.count == 1, !parentRowIsSelected, MarkdownPreview.isMarkdown(urls[0]),
              selectedRows.first?.item.isContainer == false else { return nil }
        return urls[0]
    }

    func toggleQuickLook() {
        if MarkdownPreview.shared.isVisible {
            MarkdownPreview.shared.close()
            return
        }
        if let markdown = selectedMarkdownFile {
            if QLPreviewPanel.sharedPreviewPanelExists(), let ql = QLPreviewPanel.shared(), ql.isVisible { ql.orderOut(nil) }
            MarkdownPreview.shared.show(markdown)
            return
        }
        guard let panel = QLPreviewPanel.shared() else { return }
        if QLPreviewPanel.sharedPreviewPanelExists(), panel.isVisible {
            panel.orderOut(nil)
        } else {
            panel.makeKeyAndOrderFront(nil)
        }
    }

    // MARK: Context menu

    func contextMenu() -> NSMenu {
        let menu = NSMenu()
        let rows = selectedRows
        let add = { (title: String, action: Selector, symbol: String?) -> NSMenuItem in
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            if let symbol { item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
            menu.addItem(item)
            return item
        }
        if rows.isEmpty {
            _ = add("New Folder", #selector(menuNewFolder), "folder.badge.plus")
            if !Self.pasteboardURLs().isEmpty {
                _ = add("Paste", #selector(menuPaste), "doc.on.clipboard")
            }
            menu.addItem(.separator())
            _ = add("Get Info", #selector(menuGetInfo), "info.circle")
            _ = add("Show in Finder", #selector(menuShowInFinder), "macwindow")
            menu.addItem(.separator())
            _ = add("Show View Options", #selector(menuViewOptions), "slider.horizontal.3")
            return menu
        }
        _ = add("Open", #selector(menuOpen), nil)
        if rows.count == 1, folderToOpen(rows[0].item) != nil {
            _ = add("Open in New Tab", #selector(menuOpenInNewTab), nil)
            _ = add("Open in New Window", #selector(menuOpenInNewWindow), nil)
            _ = add("Open in Other Pane", #selector(menuOpenInOtherPane), nil)
        }
        // Settings › Open With: for folders they go with the other Open items, for files after Open With.
        let ruleChoices = OpenWithRules.choices(for: rows.map(\.item), rules: app.prefs.openRules)
        let onlyFolders = rows.allSatisfy { $0.item.isContainer }
        if onlyFolders { addRuleItems(ruleChoices, to: menu) }
        if let other = tab?.group?.other {
            menu.addItem(.separator())
            _ = add("Copy to “\(other.title)”", #selector(menuCopyToOtherPane), "arrow.right.doc.on.clipboard")
            _ = add("Move to “\(other.title)”", #selector(menuMoveToOtherPane), "arrow.right.square")
        }
        if rows.count == 1, !rows[0].item.isContainer {
            let openWith = NSMenuItem(title: "Open With", action: nil, keyEquivalent: "")
            openWith.submenu = openWithMenu(for: rows[0].item.url)
            menu.addItem(openWith)
        }
        if !onlyFolders { addRuleItems(ruleChoices, to: menu) }
        if rows.count == 1, let url = selectedURLs.first, let title = app.openRuleTitle(for: url) { _ = add(title, #selector(menuAddOpenRule), nil) }
        menu.addItem(.separator())
        if TrashMonitor.areTrashed(selectedURLs) {
            _ = add("Put Back", #selector(menuPutBack), "arrow.uturn.backward")
        } else {
            _ = add("Move to Trash", #selector(menuTrash), "trash")
        }
        menu.addItem(.separator())
        _ = add("Get Info", #selector(menuGetInfo), "info.circle")
        if rows.count == 1 { _ = add("Rename", #selector(menuRename), "pencil") }
        _ = add(rows.count == 1 ? "Compress “\(rows[0].item.name)”" : "Compress \(rows.count) Items", #selector(menuCompress), "archivebox")
        _ = add("Duplicate", #selector(menuDuplicate), "plus.square.on.square")
        _ = add("Quick Look", #selector(menuQuickLook), "eye")
        menu.addItem(.separator())
        _ = add("Copy", #selector(menuCopy), "doc.on.doc")
        _ = add("Copy as Pathname", #selector(menuCopyPath), "link")
        if !Self.pasteboardURLs().isEmpty { _ = add("Paste", #selector(menuPaste), "doc.on.clipboard") }
        let statuses = rows.compactMap { tab?.tree.cloudStatus[$0.item.id] }
        if !statuses.isEmpty {
            menu.addItem(.separator())
            if statuses.contains(.notDownloaded) { _ = add("Download Now", #selector(menuDownload), "icloud.and.arrow.down") }
            if statuses.contains(.current) { _ = add("Remove Download", #selector(menuEvict), "icloud.slash") }
        }
        menu.addItem(.separator())
        if rows.count == 1, rows[0].item.isContainer {
            _ = add("Add to Sidebar", #selector(menuAddToSidebar), "sidebar.left")
        }
        if !rows.isEmpty { _ = add("Add to Favorites Bar", #selector(menuAddToBar), "star") }
        _ = add("Show in Finder", #selector(menuShowInFinder), "macwindow")
        return menu
    }

    /// "Open with <app>" for each app a rule in Settings › Open With picked for this selection.
    private func addRuleItems(_ choices: [OpenWithRules.Choice], to menu: NSMenu) {
        for choice in choices {
            let item = NSMenuItem(title: "Open with \(choice.name)", action: #selector(menuOpenWith(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = choice.url
            let icon = NSWorkspace.shared.icon(forFile: choice.url.path)
            icon.size = NSSize(width: 16, height: 16)
            item.image = icon
            if #available(macOS 27.0, *) { item.preferredImageVisibility = .visible }  // macOS 27 hides menu icons unless asked
            menu.addItem(item)
        }
    }

    private func openWithMenu(for url: URL) -> NSMenu {
        let menu = NSMenu()
        let apps = NSWorkspace.shared.urlsForApplications(toOpen: url)
        let def = NSWorkspace.shared.urlForApplication(toOpen: url)
        for appURL in apps.prefix(20) {
            let name = FileManager.default.displayName(atPath: appURL.path)
            let item = NSMenuItem(title: appURL == def ? "\(name) (default)" : name, action: #selector(menuOpenWith(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = appURL
            let icon = NSWorkspace.shared.icon(forFile: appURL.path)
            icon.size = NSSize(width: 16, height: 16)
            item.image = icon
            if #available(macOS 27.0, *) { item.preferredImageVisibility = .visible }  // macOS 27 hides menu icons unless asked
            menu.addItem(item)
            if appURL == def, apps.count > 1 { menu.addItem(.separator()) }
        }
        return menu
    }

    @objc private func menuOpen() { openSelection(inNewTab: false) }
    @objc private func menuOpenInNewTab() { openSelection(inNewTab: true) }
    @objc private func menuOpenInNewWindow() { app.newWindow(selectedFolders) }
    @objc private func menuOpenInOtherPane() { if let folder = selectedFolders.first { tab?.window?.openInOtherPane(folder) } }
    @objc private func menuCopyToOtherPane() { app.transferToOtherPane(move: false) }
    @objc private func menuMoveToOtherPane() { app.transferToOtherPane(move: true) }
    @objc private func menuTrash() { app.operations.trash(selectedURLs) }
    @objc private func menuPutBack() { app.operations.putBack(selectedURLs) }
    @objc private func menuGetInfo() { tab?.window?.inspectorVisible = true }
    @objc private func menuViewOptions() { app.openViewOptions?() }
    @objc private func menuRename() { beginRename() }
    @objc private func menuCompress() { app.operations.compress(selectedURLs) }
    @objc private func menuDuplicate() { app.operations.duplicate(selectedURLs) }
    @objc private func menuQuickLook() { toggleQuickLook() }
    @objc private func menuCopy() { copySelectionToPasteboard() }
    @objc private func menuPaste() { pasteFromPasteboard(move: false) }
    @objc private func menuNewFolder() { if let url = tab?.url { app.operations.newFolder(in: url, window: tab?.window) } }
    @objc private func menuCopyPath() { app.copyPaths(selectedURLs) }
    @objc private func menuDownload() { app.download(selectedURLs) }
    @objc private func menuEvict() { app.evict(selectedURLs) }
    @objc private func menuAddToBar() { app.favoritesBar.add(selectedURLs); tab?.window?.favoritesBarVisible = true }
    @objc private func menuAddToSidebar() { selectedURLs.forEach { app.favorites.add($0) } }

    @objc private func menuShowInFinder() {
        let urls = selectedURLs
        if urls.isEmpty, let url = tab?.url {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else {
            NSWorkspace.shared.activateFileViewerSelecting(urls)
        }
    }

    @objc private func menuAddOpenRule() {
        if let url = selectedURLs.first { app.addOpenRule(for: url) }
    }

    @objc private func menuOpenWith(_ sender: NSMenuItem) {
        guard let appURL = sender.representedObject as? URL else { return }
        NSWorkspace.shared.open(selectedURLs, withApplicationAt: appURL, configuration: NSWorkspace.OpenConfiguration())
    }

    // MARK: Restoration after reloads

    private func restoreAfterFullReload(_ node: DirectoryNode?) {
        guard let node, let tab else { return }
        // Re-expand rows that were expanded (session restore or kept across reloads).
        for row in node.rows where row.item.isContainer {
            let path = row.item.url.path
            if tab.tree.expandedPaths.contains(path) || tab.pendingExpanded.contains(path) {
                tab.pendingExpanded.remove(path)
                if !outline.isItemExpanded(row) { outline.expandItem(row) }
            }
        }
    }

    /// When the selected items were deleted (trashed, deleted, or moved away), select the item
    /// that took the first one's place, as Finder does, instead of leaving nothing selected.
    private func selectNextAfterRemoval(of removedPaths: Set<String>, at row: Int) {
        guard outline.selectedRowIndexes.isEmpty, tab?.pendingSelection.isEmpty != false,
              removedPaths.allSatisfy({ !FileManager.default.fileExists(atPath: $0) }) else { return }
        let firstFileRow = showsParentRow ? 1 : 0
        guard outline.numberOfRows > firstFileRow else { return }
        let next = min(max(row, firstFileRow), outline.numberOfRows - 1)
        outline.selectRowIndexes(IndexSet(integer: next), byExtendingSelection: false)
        outline.scrollRowToVisible(next)
    }

    private func applyPendingSelection() {
        guard let tab, !tab.pendingSelection.isEmpty else { return }
        let wanted = tab.pendingSelection
        let before = outline.selectedRowIndexes
        select(urls: wanted)
        if outline.selectedRowIndexes != before || !selectedRows.isEmpty {
            tab.pendingSelection = []
        }
        if let url = pendingRename, selectedURLs.contains(where: { $0.path == url.path }) {
            pendingRename = nil
            beginRename()
        }
    }

    private func restoreScrollIfNeeded() {
        guard !didRestoreScroll, let tab, let path = tab.pendingTopVisible else { return }
        for i in 0..<outline.numberOfRows {
            if let row = outline.item(atRow: i) as? RowItem, row.item.url.path == path {
                outline.scroll(NSPoint(x: 0, y: outline.rect(ofRow: i).minY - (outline.headerView?.frame.height ?? 0)))
                didRestoreScroll = true
                tab.pendingTopVisible = nil
                return
            }
        }
    }

    func resetForNavigation() {
        didRestoreScroll = true
        outline.scroll(.zero)
    }
}

// MARK: - FileTreeDelegate

extension FileListViewController: FileTreeDelegate {
    func tree(_ tree: FileTree, didChange node: DirectoryNode, change: DirectoryNode.Change) {
        let isRoot = node === tree.root
        let parent: RowItem? = isRoot ? nil : node.parentRow
        if !isRoot {
            guard let parent, parent.child === node, outline.row(forItem: parent) >= 0 else { return }
        }
        let selected = Set(selectedURLs.map(\.path))
        let anchorRow = outline.selectedRowIndexes.first
        isRestoringSelection = true
        if change.full {
            if isRoot {
                reloadRoot()
            } else {
                outline.reloadItem(parent, reloadChildren: true)
            }
            restoreAfterFullReload(node)
            if !selected.isEmpty { select(urls: selected.map { URL(fileURLWithPath: $0) }) }
        } else {
            outline.beginUpdates()
            let shift = isRoot ? rootOffset : 0
            let removed = change.removed.shifted(by: shift), inserted = change.inserted.shifted(by: shift)
            if !removed.isEmpty { outline.removeItems(at: removed, inParent: parent, withAnimation: []) }
            if !inserted.isEmpty { outline.insertItems(at: inserted, inParent: parent, withAnimation: []) }
            outline.endUpdates()
            for row in change.updated where outline.row(forItem: row) >= 0 {
                outline.reloadItem(row, reloadChildren: false)
            }
        }
        isRestoringSelection = false
        if let anchorRow, !selected.isEmpty { selectNextAfterRemoval(of: selected, at: anchorRow) }
        if isRoot {
            applyPendingSelection()
            restoreScrollIfNeeded()
        }
        syncSelectionToTab()
    }

    func tree(_ tree: FileTree, didUpdate rows: [RowItem]) {
        for row in rows {
            let i = outline.row(forItem: row)
            if i >= 0 {
                outline.reloadData(forRowIndexes: IndexSet(integer: i), columnIndexes: IndexSet(integersIn: 0..<outline.numberOfColumns))
            }
        }
    }
}

// MARK: - Data source & delegate

extension FileListViewController: NSOutlineViewDataSource, NSOutlineViewDelegate {
    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        guard let tab else { return 0 }
        if let row = item as? RowItem { return row.child?.rows.count ?? 0 }
        return tab.tree.root.rows.count + rootOffset
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        if let row = item as? RowItem, let child = row.child { return child.rows[index] }
        if showsParentRow && index == 0 { return parentRow }
        return tab!.tree.root.rows[index - rootOffset]
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        (item as? RowItem)?.item.isContainer ?? false
    }

    func outlineViewItemWillExpand(_ notification: Notification) {
        guard let row = notification.userInfo?["NSObject"] as? RowItem else { return }
        tab?.tree.expand(row)
    }

    func outlineViewItemDidExpand(_ notification: Notification) {
        app.updateWatchedPaths()
        app.scheduleSave()
    }

    func outlineViewItemDidCollapse(_ notification: Notification) {
        guard let row = notification.userInfo?["NSObject"] as? RowItem else { return }
        tab?.tree.collapse(row)
        app.updateWatchedPaths()
        app.scheduleSave()
    }

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        if item is ParentRowItem {
            guard tableColumn?.identifier.rawValue == Column.name.rawValue else { return nil }
            let id = NSUserInterfaceItemIdentifier("name")
            let cell = outlineView.makeView(withIdentifier: id, owner: self) as? NameCellView ?? {
                let c = NameCellView(frame: .zero)
                c.identifier = id
                return c
            }()
            cell.configureParent(tab?.url.deletingLastPathComponent(), style: style)
            return cell
        }
        guard let tableColumn, let row = item as? RowItem, let col = Column(rawValue: tableColumn.identifier.rawValue),
              let tab else { return nil }
        let file = row.item
        if col == .name {
            let id = NSUserInterfaceItemIdentifier("name")
            let cell = outlineView.makeView(withIdentifier: id, owner: self) as? NameCellView ?? {
                let c = NameCellView(frame: .zero)
                c.identifier = id
                return c
            }()
            cell.configure(file, showExtension: app.prefs.showExtensions, cloud: tab.tree.cloudStatus[file.id], style: style)
            if renamingURL != file.url { cell.name.isEditable = false }
            return cell
        }
        let id = NSUserInterfaceItemIdentifier("text")
        let cell = outlineView.makeView(withIdentifier: id, owner: self) as? TextCellView ?? {
            let c = TextCellView(frame: .zero)
            c.identifier = id
            return c
        }()
        switch col {
        case .modified: cell.configure(Format.date(file.modified, relative: style.relativeDates), alignment: .left, style: style, hidden: file.isHidden)
        case .created: cell.configure(Format.date(file.created, relative: style.relativeDates), alignment: .left, style: style, hidden: file.isHidden)
        case .added: cell.configure(Format.date(file.added, relative: style.relativeDates), alignment: .left, style: style, hidden: file.isHidden)
        case .kind: cell.configure(KindResolver.kind(for: file), alignment: .left, style: style, hidden: file.isHidden)
        case .size:
            if file.isDirectory {
                if let size = tab.tree.folderSizes[file.id] {
                    cell.configure(Format.size(size), alignment: .right, style: style, hidden: file.isHidden)
                } else if tab.tree.sizing.contains(file.id) {
                    cell.configure("Calculating…", alignment: .right, style: style, italic: true, hidden: file.isHidden)
                } else {
                    cell.configure("--", alignment: .right, style: style, hidden: file.isHidden)
                }
            } else {
                cell.configure(Format.size(file.size), alignment: .right, style: style, hidden: file.isHidden)
            }
        case .name: break
        }
        return cell
    }

    func outlineView(_ outlineView: NSOutlineView, typeSelectStringFor tableColumn: NSTableColumn?, item: Any) -> String? {
        guard tableColumn?.identifier.rawValue == Column.name.rawValue else { return nil }
        return (item as? RowItem)?.item.name
    }

    func outlineViewSelectionDidChange(_ notification: Notification) {
        guard !isRestoringSelection else { return }
        syncSelectionToTab()
        if MarkdownPreview.shared.isVisible {
            // Follow the selection like Quick Look; anything that isn't Markdown goes to Quick Look.
            if let markdown = selectedMarkdownFile {
                MarkdownPreview.shared.show(markdown)
            } else {
                MarkdownPreview.shared.close()
                if !selectedURLs.isEmpty, !parentRowIsSelected { QLPreviewPanel.shared()?.makeKeyAndOrderFront(nil) }
            }
        } else if QLPreviewPanel.sharedPreviewPanelExists(), let panel = QLPreviewPanel.shared(), panel.isVisible {
            if let markdown = selectedMarkdownFile {
                panel.orderOut(nil)
                MarkdownPreview.shared.show(markdown)
            } else {
                panel.reloadData()
            }
        }
    }

    private func syncSelectionToTab() {
        let items = selectedRows.map(\.item)
        if tab?.selection != items { tab?.selection = items }
    }

    func outlineView(_ outlineView: NSOutlineView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
        guard !isApplyingSort, let d = outlineView.sortDescriptors.first, let key = d.key.flatMap(SortKey.init) else { return }
        app.setSort(key: key, ascending: d.ascending)
    }

    func outlineViewColumnDidResize(_ notification: Notification) {
        guard let col = notification.userInfo?["NSTableColumn"] as? NSTableColumn else { return }
        var widths = UserDefaults.standard.dictionary(forKey: "columnWidths") as? [String: Double] ?? [:]
        widths[col.identifier.rawValue] = Double(col.width)
        UserDefaults.standard.set(widths, forKey: "columnWidths")
    }

    // MARK: Drag source

    func outlineView(_ outlineView: NSOutlineView, pasteboardWriterForItem item: Any) -> (any NSPasteboardWriting)? {
        (item as? RowItem)?.item.url as NSURL?
    }

    // MARK: Drop destination

    func outlineView(_ outlineView: NSOutlineView, validateDrop info: any NSDraggingInfo, proposedItem item: Any?,
                     proposedChildIndex index: Int) -> NSDragOperation {
        let destination: URL
        if item is ParentRowItem, let tab {
            // Dropping on ".." moves items up into the enclosing folder.
            outlineView.setDropItem(item, dropChildIndex: NSOutlineViewDropOnItemIndex)
            destination = tab.url.deletingLastPathComponent()
        } else {
            var target = item as? RowItem
            if let t = target, !t.item.isContainer {
                target = t.parentNode?.parentRow
            }
            outlineView.setDropItem(target, dropChildIndex: NSOutlineViewDropOnItemIndex)
            guard let url = target?.item.url ?? tab?.url else { return [] }
            destination = url
        }
        return Self.dragOperation(dropAction(sources: urls(from: info), destination: destination, info: info))
    }

    func outlineView(_ outlineView: NSOutlineView, acceptDrop info: any NSDraggingInfo, item: Any?, childIndex index: Int) -> Bool {
        let parentURL = item is ParentRowItem ? tab?.url.deletingLastPathComponent() : nil
        guard let destination = parentURL ?? (item as? RowItem)?.item.url ?? tab?.url else { return false }
        let sources = urls(from: info)
        guard let action = dropAction(sources: sources, destination: destination, info: info) else { return false }
        app.operations.drop(sources, to: destination, action: action, window: tab?.window)
        return true
    }

    private func urls(from info: any NSDraggingInfo) -> [URL] {
        (info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
    }

    /// Finder's rules (see `DropPolicy`), limited to what the drag source allows.
    func dropAction(sources: [URL], destination: URL, info: any NSDraggingInfo) -> DropAction? {
        let mask = info.draggingSourceOperationMask
        var allowed: Set<DropAction> = []
        if mask.contains(.move) || mask.contains(.generic) { allowed.insert(.move) }
        if mask.contains(.copy) { allowed.insert(.copy) }
        if mask.contains(.link) { allowed.insert(.alias) }
        return FileDrag.action(sources, to: destination, allowed: allowed)
    }

    static func dragOperation(_ action: DropAction?) -> NSDragOperation {
        switch action {
        case .move?: .move
        case .copy?: .copy
        case .alias?: .link
        case nil: []
        }
    }
}

// MARK: - Rename editing

extension FileListViewController: NSTextFieldDelegate {
    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            renameCancelled = true
            view.window?.makeFirstResponder(outline)
            return true
        }
        return false
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        guard let field = obj.object as? NSTextField, let url = renamingURL else { return }
        renamingURL = nil
        field.isEditable = false
        field.delegate = nil
        let newName = field.stringValue
        if renameCancelled || newName == url.lastPathComponent || newName.isEmpty {
            reloadVisibleCells()
        } else if let newURL = app.operations.rename(url, to: newName) {
            tab?.pendingSelection = [newURL]
        } else {
            reloadVisibleCells()
        }
        renameCancelled = false
        view.window?.makeFirstResponder(outline)
    }
}

// MARK: - Services

extension FileOutlineView: NSServicesMenuRequestor {
    func writeSelection(to pboard: NSPasteboard, types: [NSPasteboard.PasteboardType]) -> Bool {
        guard let urls = controller?.selectedURLs, !urls.isEmpty else { return false }
        pboard.clearContents()
        // File URLs for services that take files; the paths as text for services that take text.
        let items: [NSPasteboardItem] = urls.map { url in
            let item = NSPasteboardItem()
            item.setString(url.absoluteString, forType: .fileURL)
            item.setString(url.path, forType: .string)
            return item
        }
        return pboard.writeObjects(items)
    }
}

// MARK: - Header menu state

extension FileListViewController: NSMenuDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) {
        for item in menu.items {
            if let raw = item.representedObject as? String, let col = Column(rawValue: raw) {
                item.state = app.prefs.visibleColumns.contains(col) ? .on : .off
            } else if item.action == #selector(toggleFoldersFirst(_:)) {
                item.state = app.prefs.sortOrder.foldersFirst ? .on : .off
            }
        }
    }
}

// MARK: - Quick Look panel

extension FileListViewController: QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { selectedURLs.count }

    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        let urls = selectedURLs
        guard index < urls.count else { return nil }
        return urls[index] as NSURL
    }

    func previewPanel(_ panel: QLPreviewPanel!, handle event: NSEvent!) -> Bool {
        if event.type == .keyDown {
            outline.keyDown(with: event)
            return true
        }
        return false
    }
}

/// Outline item for the ".." row. Not a `RowItem`, so selection-based file commands never see it.
final class ParentRowItem: NSObject {}

private extension IndexSet {
    func shifted(by offset: Int) -> IndexSet {
        guard offset != 0 else { return self }
        return IndexSet(map { $0 + offset })
    }
}
