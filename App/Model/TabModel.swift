import AppKit
import LinceCore
import Observation

enum SearchScope: String, CaseIterable, Identifiable {
    case filter, subfolders, mac
    var id: String { rawValue }

    var title: String {
        switch self {
        case .filter: "This Folder"
        case .subfolders: "Subfolders"
        case .mac: "This Mac"
        }
    }
}

/// One folder browser: a location, its history, its listing and its selection. A tab shows one,
/// or two side by side (see `WindowTab`).
@Observable
final class TabModel: Identifiable {
    let id = UUID()
    private(set) var url: URL
    private(set) var back: [URL] = []
    private(set) var forward: [URL] = []
    let tree: FileTree

    /// Selected items in the list (drives the inspector and status bar).
    var selection: [FileItem] = []

    var searchText = "" {
        didSet { updateSearch() }
    }

    var searchScope: SearchScope = .filter {
        didSet { updateSearch() }
    }

    private(set) var spotlight: SpotlightSearch?

    /// URLs to select once the next listing arrives (e.g. the folder we came up from).
    @ObservationIgnored var pendingSelection: [URL] = []
    @ObservationIgnored var pendingExpanded: Set<String> = []
    @ObservationIgnored var pendingTopVisible: String?
    @ObservationIgnored weak var listController: FileListViewController?
    /// The window and the tab it is shown in.
    weak var window: WindowModel?
    weak var group: WindowTab?
    @ObservationIgnored var onNavigate: ((TabModel) -> Void)?

    init(url: URL, prefs: Preferences, sizer: FolderSizer) {
        self.url = url
        tree = FileTree(url: url, prefs: prefs, sizer: sizer)
    }

    var title: String { Self.displayName(url) }

    var isSearching: Bool { spotlight != nil }

    static func displayName(_ url: URL) -> String {
        if url.standardizedFileURL.path == TrashMonitor.folder.standardizedFileURL.path { return "Trash" }
        if url.path == "/" {
            return (try? url.resourceValues(forKeys: [.volumeLocalizedNameKey]).volumeLocalizedName) ?? "Macintosh HD"
        }
        return FileManager.default.displayName(atPath: url.path)
    }

    func start() {
        tree.setRoot(url)
    }

    func navigate(to newURL: URL, select: [URL] = [], recordHistory: Bool = true) {
        let target = newURL.standardizedFileURL
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: target.path, isDirectory: &isDir) else { return }
        if !isDir.boolValue {
            // A file: go to its folder and select it.
            navigate(to: target.deletingLastPathComponent(), select: [target], recordHistory: recordHistory)
            return
        }
        if target == url {
            if !select.isEmpty { listController?.select(urls: select) }
            return
        }
        if recordHistory {
            back.append(url)
            if back.count > 100 { back.removeFirst() }
            forward.removeAll()
        }
        url = target
        pendingSelection = select
        selection = []
        clearSearch()
        tree.setRoot(target)
        onNavigate?(self)
    }

    var canGoBack: Bool { !back.isEmpty }
    var canGoForward: Bool { !forward.isEmpty }
    var canGoUp: Bool { url.path != "/" }

    func goBack() {
        guard let prev = back.popLast() else { return }
        forward.append(url)
        let from = url
        navigate(to: prev, select: from.deletingLastPathComponent() == prev ? [from] : [], recordHistory: false)
    }

    func goForward() {
        guard let next = forward.popLast() else { return }
        back.append(url)
        navigate(to: next, recordHistory: false)
    }

    func goUp() {
        guard canGoUp else { return }
        let from = url
        navigate(to: url.deletingLastPathComponent(), select: [from])
    }

    func restoreHistory(back: [URL], forward: [URL]) {
        self.back = back
        self.forward = forward
    }

    /// Remembers the list's selection, expansion and scroll position for the next list made for
    /// this tab (it moved to another window, or its window closed).
    func keepListState() {
        guard let listController else { return }
        pendingSelection = selection.map(\.url)
        pendingExpanded = tree.expandedPaths
        pendingTopVisible = listController.topVisiblePath
    }

    /// Stops the tab's work once it's closed.
    func shutDown() {
        tree.root.cancel()
        clearSearch()
    }

    // MARK: Search

    func clearSearch() {
        if !searchText.isEmpty { searchText = "" }
        searchScope = .filter
        spotlight?.stop()
        spotlight = nil
        tree.filter = ""
    }

    private func updateSearch() {
        let text = searchText.trimmingCharacters(in: .whitespaces)
        switch searchScope {
        case .filter:
            spotlight?.stop()
            spotlight = nil
            tree.filter = text
        case .subfolders, .mac:
            tree.filter = ""
            spotlight?.stop()
            if text.isEmpty {
                spotlight = nil
            } else {
                let s = SpotlightSearch(text: text, scope: searchScope == .mac ? nil : url)
                spotlight = s
                s.start()
            }
        }
    }

    // MARK: Session

    var sessionState: SessionState.Tab {
        SessionState.Tab(
            path: url.path,
            back: back.map(\.path),
            forward: forward.map(\.path),
            // Without a list yet, keep what it is going to restore.
            selection: listController == nil && selection.isEmpty ? pendingSelection.map(\.path) : selection.map(\.url.path),
            expanded: Array(tree.expandedPaths.union(pendingExpanded)),
            topVisible: listController?.topVisiblePath ?? pendingTopVisible
        )
    }
}
