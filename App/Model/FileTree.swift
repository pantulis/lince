import AppKit
import LinceCore
import Observation

enum LoadState: Equatable {
    case idle
    case loading
    case loaded
    case failed(String)
}

/// One row of the outline. Identity is stable across reloads (keyed by FileID) so selection and
/// expansion survive live updates.
final class RowItem: NSObject {
    var item: FileItem
    /// Present while the row is expanded (or was expanded and is cached).
    var child: DirectoryNode?
    weak var parentNode: DirectoryNode?

    init(item: FileItem, parentNode: DirectoryNode?) {
        self.item = item
        self.parentNode = parentNode
    }
}

/// A listed directory: the root of a tab or an expanded folder.
final class DirectoryNode {
    let url: URL
    weak var parentRow: RowItem?
    var raw: [FileItem] = []
    private(set) var rows: [RowItem] = []
    private var rowByID: [FileID: RowItem] = [:]
    var state: LoadState = .idle
    var loadTask: Task<Void, Never>?
    var sizeTask: Task<Void, Never>?
    var generation = 0
    let isLocalVolume: Bool
    let isCloud: Bool

    init(url: URL, parentRow: RowItem?) {
        self.url = url
        self.parentRow = parentRow
        let v = try? url.resourceValues(forKeys: [.volumeIsLocalKey])
        isLocalVolume = v?.volumeIsLocal ?? true
        isCloud = CloudStatusProvider.isCloudDirectory(url)
    }

    func cancel() {
        loadTask?.cancel()
        sizeTask?.cancel()
        for row in rows { row.child?.cancel() }
    }

    struct Change {
        var full = false
        var removed = IndexSet()
        var inserted = IndexSet()
        var updated: [RowItem] = []
    }

    /// Replaces rows with `items` (already filtered and sorted), reusing RowItems by FileID.
    func setRows(_ items: [FileItem]) -> Change {
        var change = Change()
        let oldRows = rows
        var newRows: [RowItem] = []
        newRows.reserveCapacity(items.count)
        var newByID: [FileID: RowItem] = [:]
        newByID.reserveCapacity(items.count)
        for item in items {
            if let existing = rowByID[item.id] {
                if existing.item.differsVisibly(from: item) || existing.item.url != item.url {
                    change.updated.append(existing)
                    if existing.item.url != item.url { existing.child = nil } // renamed folder: drop cached child
                }
                existing.item = item
                newRows.append(existing)
                newByID[item.id] = existing
            } else {
                let row = RowItem(item: item, parentNode: self)
                newRows.append(row)
                newByID[item.id] = row
            }
        }
        // Cancel children of removed rows.
        for row in oldRows where newByID[row.item.id] == nil { row.child?.cancel() }

        if oldRows.isEmpty || newRows.isEmpty {
            change.full = true
        } else {
            let retainedOld = oldRows.filter { newByID[$0.item.id] != nil }.map(\.item.id)
            let retainedNew = newRows.filter { rowByID[$0.item.id] != nil }.map(\.item.id)
            if retainedOld != retainedNew {
                change.full = true // relative order changed (resort / rename moved an item)
            } else {
                for (i, row) in oldRows.enumerated() where newByID[row.item.id] == nil { change.removed.insert(i) }
                for (i, row) in newRows.enumerated() where rowByID[row.item.id] == nil { change.inserted.insert(i) }
                if change.removed.count + change.inserted.count > 2000 { change.full = true }
            }
        }
        rows = newRows
        rowByID = newByID
        return change
    }

    func row(for id: FileID) -> RowItem? { rowByID[id] }

    func row(named name: String) -> RowItem? { rows.first { $0.item.name == name } }
}

@MainActor
protocol FileTreeDelegate: AnyObject {
    func tree(_ tree: FileTree, didChange node: DirectoryNode, change: DirectoryNode.Change)
    func tree(_ tree: FileTree, didUpdate rows: [RowItem])
}

/// The listing state behind one tab's outline view.
@Observable
final class FileTree {
    private(set) var root: DirectoryNode
    private(set) var rootState: LoadState = .idle
    private(set) var itemCount = 0
    private(set) var folderSizes: [FileID: Int64] = [:]
    private(set) var sizing: Set<FileID> = []
    private(set) var cloudStatus: [FileID: CloudStatus] = [:]

    @ObservationIgnored weak var delegate: FileTreeDelegate?
    @ObservationIgnored let prefs: Preferences
    @ObservationIgnored let sizer: FolderSizer
    /// Paths of expanded folders (persisted with the session).
    @ObservationIgnored var expandedPaths: Set<String> = []
    @ObservationIgnored var onLoaded: ((DirectoryNode) -> Void)?

    var filter: String = "" {
        didSet { if filter != oldValue { resort(root) } }
    }

    init(url: URL, prefs: Preferences, sizer: FolderSizer) {
        self.prefs = prefs
        self.sizer = sizer
        root = DirectoryNode(url: url, parentRow: nil)
    }

    func setRoot(_ url: URL) {
        root.cancel()
        root = DirectoryNode(url: url, parentRow: nil)
        rootState = .idle
        itemCount = 0
        expandedPaths = []
        folderSizes = [:]
        sizing = []
        cloudStatus = [:]
        filter = ""
        load(root)
    }

    /// Every directory currently listed (root + expanded), for the file system watcher.
    var loadedNodes: [DirectoryNode] {
        var out: [DirectoryNode] = []
        func walk(_ n: DirectoryNode) {
            out.append(n)
            for row in n.rows { if let c = row.child, expandedPaths.contains(c.url.path) { walk(c) } }
        }
        walk(root)
        return out
    }

    func node(forPath path: String) -> DirectoryNode? {
        loadedNodes.first { $0.url.path == path }
    }

    // MARK: Loading

    func load(_ node: DirectoryNode) {
        node.loadTask?.cancel()
        node.generation += 1
        let gen = node.generation
        let firstLoad = node.rows.isEmpty
        if firstLoad {
            node.state = .loading
            if node === root { rootState = .loading }
        }
        let url = node.url

        // A stalled share must never leave the UI hanging: give up after 15 s on first load.
        let watchdog = Task { [weak self, weak node] in
            try? await Task.sleep(for: .seconds(15))
            guard !Task.isCancelled, let self, let node, node.generation == gen, firstLoad else { return }
            node.loadTask?.cancel()
            self.fail(node, message: LinceError.timedOut(url).localizedDescription)
        }

        node.loadTask = Task { [weak self, weak node] in
            defer { watchdog.cancel() }
            var all: [FileItem] = []
            var appliedPartial = false
            do {
                for try await batch in DirectoryLister.stream(url) {
                    all.append(contentsOf: batch)
                    // Huge folder: show the first rows right away, then the full listing.
                    if !appliedPartial, firstLoad, all.count >= 1024, let self, let node, node.generation == gen {
                        appliedPartial = true
                        node.raw = all
                        await self.apply(node, generation: gen)
                    }
                }
            } catch {
                guard let self, let node, node.generation == gen, !Task.isCancelled else { return }
                let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                self.fail(node, message: message)
                return
            }
            guard let self, let node, node.generation == gen, !Task.isCancelled else { return }
            node.raw = all
            await self.apply(node, generation: gen)
        }
    }

    private func fail(_ node: DirectoryNode, message: String) {
        node.generation += 1
        node.state = .failed(message)
        node.raw = []
        if node === root {
            rootState = .failed(message)
            itemCount = 0
        }
        let change = node.setRows([])
        delegate?.tree(self, didChange: node, change: change)
    }

    /// Re-filters and re-sorts a node from its raw listing (no I/O).
    func resort(_ node: DirectoryNode) {
        guard node.state == .loaded || !node.raw.isEmpty else { return }
        node.generation += 1
        let gen = node.generation
        Task { await apply(node, generation: gen) }
    }

    func resortAll() {
        for node in loadedNodes { resort(node) }
    }

    private func apply(_ node: DirectoryNode, generation gen: Int) async {
        let raw = node.raw
        let order = prefs.sortOrder
        let showHidden = prefs.showHidden
        let filter = node === root ? filter.trimmingCharacters(in: .whitespaces) : ""
        let sizes = folderSizes
        let items = await Task.detached(priority: .userInitiated) {
            var visible = showHidden ? raw : raw.filter { !$0.isHidden }
            if !filter.isEmpty {
                visible = visible.filter {
                    $0.name.range(of: filter, options: [.caseInsensitive, .diacriticInsensitive]) != nil
                }
            }
            return SortEngine.sorted(visible, by: order, folderSizes: sizes)
        }.value
        guard node.generation == gen else { return }
        node.state = .loaded
        let change = node.setRows(items)
        if node === root {
            rootState = .loaded
            itemCount = items.count
        }
        delegate?.tree(self, didChange: node, change: change)
        onLoaded?(node)
        startSizing(node)
        startCloudStatus(node)
    }

    // MARK: Expansion

    func expand(_ row: RowItem) {
        guard row.item.isContainer else { return }
        expandedPaths.insert(row.item.url.path)
        if row.child == nil || row.child?.url != row.item.url {
            row.child = DirectoryNode(url: row.item.url, parentRow: row)
        }
        if let child = row.child, child.state != .loaded || child.raw.isEmpty {
            load(child)
        }
    }

    func collapse(_ row: RowItem) {
        let path = row.item.url.path
        expandedPaths = expandedPaths.filter { $0 != path && !$0.hasPrefix(path + "/") }
        row.child?.cancel()
        row.child = nil
    }

    // MARK: Refresh

    /// Re-lists the given directories if they are shown in this tree.
    func refresh(paths: Set<String>) {
        for node in loadedNodes where paths.contains(node.url.path) {
            load(node)
        }
    }

    func refreshAll() {
        for node in loadedNodes { load(node) }
    }

    // MARK: Folder sizes

    private func startSizing(_ node: DirectoryNode) {
        node.sizeTask?.cancel()
        guard prefs.calculateFolderSizes, prefs.visibleColumns.contains(.size) || prefs.sortOrder.key == .size else { return }
        let folders = node.rows.filter { $0.item.isDirectory }.map(\.item)
        guard !folders.isEmpty else { return }
        let sizer = self.sizer
        node.sizeTask = Task { [weak self, weak node] in
            for folder in folders {
                guard !Task.isCancelled, let self, let node else { return }
                if let cached = await sizer.cached(folder) {
                    self.setSize(cached, for: folder.id, in: node)
                    continue
                }
                self.sizing.insert(folder.id)
                if let row = node.row(for: folder.id) { self.delegate?.tree(self, didUpdate: [row]) }
                let size = await sizer.size(of: folder)
                guard !Task.isCancelled else {
                    self.sizing.remove(folder.id)
                    return
                }
                self.sizing.remove(folder.id)
                if let size { self.setSize(size, for: folder.id, in: node) }
            }
        }
    }

    private func setSize(_ size: Int64, for id: FileID, in node: DirectoryNode) {
        guard folderSizes[id] != size else { return }
        folderSizes[id] = size
        if let row = node.row(for: id) { delegate?.tree(self, didUpdate: [row]) }
    }

    func invalidateSizes() {
        folderSizes = [:]
        Task { await sizer.invalidateAll() }
    }

    // MARK: Cloud status

    private func startCloudStatus(_ node: DirectoryNode) {
        guard node.isCloud else { return }
        let items = node.rows.map(\.item)
        Task { [weak self, weak node] in
            let statuses = await Task.detached(priority: .utility) { CloudStatusProvider.statuses(for: items) }.value
            guard let self, let node else { return }
            var changed: [RowItem] = []
            for item in items {
                let new = statuses[item.id]
                if self.cloudStatus[item.id] != new {
                    self.cloudStatus[item.id] = new
                    if let row = node.row(for: item.id) { changed.append(row) }
                }
            }
            if !changed.isEmpty { self.delegate?.tree(self, didUpdate: changed) }
        }
    }
}
