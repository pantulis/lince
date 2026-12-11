import Foundation

/// Persisted windows: their tabs, history, selection, expansion and scroll position.
public struct SessionState: Codable, Sendable, Equatable {
    public struct Tab: Codable, Sendable, Equatable {
        public var path: String
        public var back: [String]
        public var forward: [String]
        public var selection: [String]
        public var expanded: [String]
        public var topVisible: String?
        /// The second pane of a split tab (the fields above are the left one).
        public var split: Split?

        public init(path: String, back: [String] = [], forward: [String] = [], selection: [String] = [],
                    expanded: [String] = [], topVisible: String? = nil) {
            self.path = path
            self.back = back
            self.forward = forward
            self.selection = selection
            self.expanded = expanded
            self.topVisible = topVisible
        }
    }

    public struct Split: Codable, Sendable, Equatable {
        /// One element: an array so that `Tab` can contain it.
        private var panes: [Tab]
        public var fraction: Double
        /// 0 for the left pane, 1 for the right one.
        public var focused: Int

        public var right: Tab? { panes.first }

        public init(right: Tab, fraction: Double = 0.5, focused: Int = 0) {
            var right = right
            right.split = nil
            panes = [right]
            self.fraction = fraction
            self.focused = focused
        }
    }

    /// One window: its tabs, where it was and which panels it showed. Optional values are
    /// absent in sessions saved by earlier versions; the app then uses the user's last choice.
    public struct Window: Codable, Sendable, Equatable {
        public var tabs: [Tab]
        public var selectedIndex: Int
        public var frame: String?
        public var sidebarVisible: Bool?
        public var inspectorVisible: Bool?
        public var favoritesBarVisible: Bool?
        public var sidebarWidth: Double?
        public var inspectorWidth: Double?

        public init(tabs: [Tab], selectedIndex: Int, frame: String? = nil, sidebarVisible: Bool? = nil,
                    inspectorVisible: Bool? = nil, favoritesBarVisible: Bool? = nil,
                    sidebarWidth: Double? = nil, inspectorWidth: Double? = nil) {
            self.tabs = tabs
            self.selectedIndex = selectedIndex
            self.frame = frame
            self.sidebarVisible = sidebarVisible
            self.inspectorVisible = inspectorVisible
            self.favoritesBarVisible = favoritesBarVisible
            self.sidebarWidth = sidebarWidth
            self.inspectorWidth = inspectorWidth
        }
    }

    /// Front to back.
    public var windows: [Window]

    public init(windows: [Window]) {
        self.windows = windows
    }

    private enum CodingKeys: String, CodingKey {
        case windows
        // Sessions saved up to 0.3.0 held the single window's tabs at the top level.
        case tabs, selectedIndex
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let windows = try c.decodeIfPresent([Window].self, forKey: .windows) {
            self.windows = windows
        } else {
            windows = [Window(tabs: try c.decode([Tab].self, forKey: .tabs),
                              selectedIndex: try c.decodeIfPresent(Int.self, forKey: .selectedIndex) ?? 0)]
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(windows, forKey: .windows)
    }

    /// Falls back to the nearest existing ancestor for paths that no longer exist.
    public static func nearestExisting(_ path: String) -> String {
        var p = path
        while !FileManager.default.fileExists(atPath: p) {
            let parent = (p as NSString).deletingLastPathComponent
            if parent == p || parent.isEmpty { return NSHomeDirectory() }
            p = parent
        }
        return p
    }
}

/// JSON file storage in ~/Library/Application Support/Lince.
public enum AppStorageFiles {
    public static var directory: URL {
        // LINCE_SUPPORT_DIR points Lince at a throwaway data folder (tests, screenshots).
        let override = ProcessInfo.processInfo.environment["LINCE_SUPPORT_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = override ?? base.appendingPathComponent("Lince", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    public static func load<T: Decodable>(_ type: T.Type, from name: String) -> T? {
        let url = directory.appendingPathComponent(name)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    public static func save<T: Encodable>(_ value: T, to name: String) {
        let url = directory.appendingPathComponent(name)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(value) else { return }
        try? data.write(to: url, options: .atomic)
    }
}
