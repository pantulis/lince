import Foundation

public enum SortKey: String, Codable, Sendable, CaseIterable {
    case name, modified, created, added, size, kind
}

public struct FileSortOrder: Codable, Sendable, Equatable {
    public var key: SortKey
    public var ascending: Bool
    public var foldersFirst: Bool

    public init(key: SortKey = .name, ascending: Bool = true, foldersFirst: Bool = true) {
        self.key = key
        self.ascending = ascending
        self.foldersFirst = foldersFirst
    }
}

public enum SortEngine {
    /// Finder-compatible natural name comparison ("file2" < "file10", case-insensitive, localized).
    @inline(__always)
    public static func compareNames(_ a: String, _ b: String) -> ComparisonResult {
        a.localizedStandardCompare(b)
    }

    /// Sorts items. `folderSizes` supplies computed directory sizes for size sorting.
    public static func sorted(_ items: [FileItem], by order: FileSortOrder,
                              folderSizes: [FileID: Int64] = [:]) -> [FileItem] {
        // Precompute keys once: comparisons are the hot path for 100k-item folders.
        struct Keyed {
            let item: FileItem
            let kind: String
            let size: Int64
        }
        let keyed = items.map { item in
            Keyed(item: item,
                  kind: order.key == .kind ? KindResolver.kind(for: item) : "",
                  size: item.size ?? folderSizes[item.id] ?? -1)
        }
        let sortedKeyed = keyed.sorted { l, r in
            if order.foldersFirst, l.item.isContainer != r.item.isContainer {
                return l.item.isContainer
            }
            let result: ComparisonResult
            switch order.key {
            case .name:
                result = compareNames(l.item.name, r.item.name)
            case .modified:
                result = compareOptional(l.item.modified, r.item.modified)
            case .created:
                result = compareOptional(l.item.created, r.item.created)
            case .added:
                result = compareOptional(l.item.added, r.item.added)
            case .size:
                result = l.size == r.size ? .orderedSame : (l.size < r.size ? .orderedAscending : .orderedDescending)
            case .kind:
                result = compareNames(l.kind, r.kind)
            }
            if result == .orderedSame {
                // Stable tiebreak by name, always ascending.
                return compareNames(l.item.name, r.item.name) == .orderedAscending
            }
            return order.ascending ? result == .orderedAscending : result == .orderedDescending
        }
        return sortedKeyed.map(\.item)
    }

    private static func compareOptional<T: Comparable>(_ a: T?, _ b: T?) -> ComparisonResult {
        switch (a, b) {
        case (nil, nil): .orderedSame
        case (nil, _): .orderedAscending
        case (_, nil): .orderedDescending
        case let (a?, b?): a == b ? .orderedSame : (a < b ? .orderedAscending : .orderedDescending)
        }
    }
}
