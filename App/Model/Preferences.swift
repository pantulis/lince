import Foundation
import LinceCore
import Observation

/// Columns of the file list.
enum Column: String, CaseIterable, Codable, Identifiable {
    case name, modified, created, added, size, kind

    var id: String { rawValue }

    var title: String {
        switch self {
        case .name: "Name"
        case .modified: "Date Modified"
        case .created: "Date Created"
        case .added: "Date Added"
        case .size: "Size"
        case .kind: "Kind"
        }
    }

    var sortKey: SortKey {
        switch self {
        case .name: .name
        case .modified: .modified
        case .created: .created
        case .added: .added
        case .size: .size
        case .kind: .kind
        }
    }

    var defaultWidth: CGFloat {
        switch self {
        case .name: 320
        case .modified, .created, .added: 170
        case .size: 90
        case .kind: 150
        }
    }
}

/// Where ⌘T opens a new tab.
enum NewTabLocation: String, CaseIterable, Identifiable {
    case currentFolder, startFolder
    var id: String { rawValue }
}

/// Icon size in the file list (View Options).
enum ListIconSize: String, CaseIterable, Identifiable {
    case small, large
    var id: String { rawValue }
    var points: Double { self == .small ? 16 : 32 }
    var title: String { self == .small ? "Small" : "Large" }
}

/// Global view settings, edited in View Options (⌘J) and Settings › View. They apply to every
/// folder: there are no per-folder settings, and nothing is written to .DS_Store.
@Observable
final class Preferences {
    private let defaults = UserDefaults.standard

    var showHidden: Bool { didSet { defaults.set(showHidden, forKey: "showHidden") } }
    var showExtensions: Bool { didSet { defaults.set(showExtensions, forKey: "showExtensions") } }
    var calculateFolderSizes: Bool { didSet { defaults.set(calculateFolderSizes, forKey: "calculateFolderSizes") } }
    /// File list text size in points (10–16).
    var listTextSize: Double { didSet { defaults.set(listTextSize, forKey: "listTextSize") } }
    var listIconSize: ListIconSize { didSet { defaults.set(listIconSize.rawValue, forKey: "listIconSize") } }
    /// "Today at 12:21" rather than the full date for today and yesterday.
    var relativeDates: Bool { didSet { defaults.set(relativeDates, forKey: "relativeDates") } }
    /// Thumbnails of images and documents instead of their generic icons.
    var iconPreviews: Bool { didSet { defaults.set(iconPreviews, forKey: "iconPreviews") } }
    /// The ".." row at the top of the list, which opens the enclosing folder.
    var showParentRow: Bool { didSet { defaults.set(showParentRow, forKey: "showParentRow") } }
    var sortOrder: FileSortOrder { didSet { saveCodable(sortOrder, "sortOrder") } }
    var visibleColumns: Set<Column> { didSet { saveCodable(Array(visibleColumns), "visibleColumns") } }
    var inspectorVisible: Bool { didSet { defaults.set(inspectorVisible, forKey: "inspectorVisible") } }
    /// Off: the tab bar is hidden while a window has just one tab.
    var alwaysShowTabBar: Bool { didSet { defaults.set(alwaysShowTabBar, forKey: "alwaysShowTabBar") } }
    var sidebarVisible: Bool { didSet { defaults.set(sidebarVisible, forKey: "sidebarVisible") } }
    var favoritesBarVisible: Bool { didSet { defaults.set(favoritesBarVisible, forKey: "favoritesBarVisible") } }
    var sidebarWidth: Double { didSet { defaults.set(sidebarWidth, forKey: "sidebarWidth") } }
    var inspectorWidth: Double { didSet { defaults.set(inspectorWidth, forKey: "inspectorWidth") } }
    /// Reopen last session's tabs at launch.
    var restoreTabs: Bool { didSet { defaults.set(restoreTabs, forKey: "restoreTabs") } }
    /// Folder for the first tab when nothing is restored, and for new tabs when `newTabLocation` is `.startFolder`.
    var startFolderPath: String? { didSet { defaults.set(startFolderPath, forKey: "startFolderPath") } }
    var newTabLocation: NewTabLocation { didSet { defaults.set(newTabLocation.rawValue, forKey: "newTabLocation") } }
    /// Settings › Open With: which apps get an "Open with …" item in the right-click menu, and for what.
    var openRules: [OpenRule] { didSet { saveCodable(openRules, "openRules") } }
    /// Show the Full Disk Access reminder at launch when access is missing.
    var remindFullDiskAccess: Bool { didSet { defaults.set(!remindFullDiskAccess, forKey: "fdaPromptDismissed") } }

    /// The start folder, falling back to Home when unset or gone.
    var startFolder: URL {
        if let startFolderPath, FileManager.default.fileExists(atPath: startFolderPath) {
            return URL(fileURLWithPath: startFolderPath, isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser
    }

    init() {
        defaults.register(defaults: [
            "showHidden": false, "showExtensions": true, "calculateFolderSizes": true,
            "listTextSize": 13.0, "relativeDates": true, "iconPreviews": true, "showParentRow": true,
            "inspectorVisible": true, "sidebarVisible": true, "favoritesBarVisible": true, "restoreTabs": true, "alwaysShowTabBar": true, "sidebarWidth": 220.0, "inspectorWidth": 300.0,
        ])
        showHidden = defaults.bool(forKey: "showHidden")
        showExtensions = defaults.bool(forKey: "showExtensions")
        calculateFolderSizes = defaults.bool(forKey: "calculateFolderSizes")
        listTextSize = min(16, max(10, defaults.double(forKey: "listTextSize")))
        listIconSize = ListIconSize(rawValue: defaults.string(forKey: "listIconSize") ?? "") ?? .small
        relativeDates = defaults.bool(forKey: "relativeDates")
        iconPreviews = defaults.bool(forKey: "iconPreviews")
        showParentRow = defaults.bool(forKey: "showParentRow")
        inspectorVisible = defaults.bool(forKey: "inspectorVisible")
        alwaysShowTabBar = defaults.bool(forKey: "alwaysShowTabBar")
        sidebarVisible = defaults.bool(forKey: "sidebarVisible")
        favoritesBarVisible = defaults.bool(forKey: "favoritesBarVisible")
        sidebarWidth = defaults.double(forKey: "sidebarWidth")
        inspectorWidth = defaults.double(forKey: "inspectorWidth")
        restoreTabs = defaults.bool(forKey: "restoreTabs")
        startFolderPath = defaults.string(forKey: "startFolderPath")
        newTabLocation = NewTabLocation(rawValue: defaults.string(forKey: "newTabLocation") ?? "") ?? .currentFolder
        remindFullDiskAccess = !defaults.bool(forKey: "fdaPromptDismissed")
        openRules = Self.loadCodable([OpenRule].self, "openRules", defaults) ?? []
        sortOrder = Self.loadCodable(FileSortOrder.self, "sortOrder", defaults) ?? FileSortOrder()
        let cols = Self.loadCodable([Column].self, "visibleColumns", defaults) ?? [.name, .modified, .size, .kind]
        visibleColumns = Set(cols).union([.name])
    }

    private func saveCodable<T: Encodable>(_ value: T, _ key: String) {
        if let data = try? JSONEncoder().encode(value) { defaults.set(data, forKey: key) }
    }

    private static func loadCodable<T: Decodable>(_ type: T.Type, _ key: String, _ defaults: UserDefaults) -> T? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }
}
