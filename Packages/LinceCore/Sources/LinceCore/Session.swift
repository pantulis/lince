import Foundation

/// Persisted window state: tabs, history, selection, expansion and scroll position.
public struct SessionState: Codable, Sendable, Equatable {
    public struct Tab: Codable, Sendable, Equatable {
        public var path: String
        public var back: [String]
        public var forward: [String]
        public var selection: [String]
        public var expanded: [String]
        public var topVisible: String?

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

    public var tabs: [Tab]
    public var selectedIndex: Int

    public init(tabs: [Tab], selectedIndex: Int) {
        self.tabs = tabs
        self.selectedIndex = selectedIndex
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
