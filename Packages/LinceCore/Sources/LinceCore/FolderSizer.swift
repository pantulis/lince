import CLinceScan
import Foundation

/// Computes recursive folder sizes in the background, with a cache keyed by (FileID, modification date).
public actor FolderSizer {
    private struct Key: Hashable {
        let id: FileID
        let modified: Date?
    }

    private var cache: [Key: Int64] = [:]
    private static let queue = DispatchQueue(label: "lince.sizer", qos: .utility, attributes: .concurrent)

    public init() {}

    public func cached(_ item: FileItem) -> Int64? {
        cache[Key(id: item.id, modified: item.modified)]
    }

    /// Drops every cached size (e.g. after a file operation touched an unknown subtree).
    public func invalidateAll() {
        cache.removeAll()
    }

    /// Computes the logical size of a directory tree. Returns nil if cancelled.
    /// `progress` is called with partial totals (on a background thread).
    public func size(of item: FileItem, progress: (@Sendable (Int64) -> Void)? = nil) async -> Int64? {
        let key = Key(id: item.id, modified: item.modified)
        if let hit = cache[key] { return hit }
        let flag = CancelFlag()
        let url = item.url
        let total: Int64? = await withTaskCancellationHandler {
            await withCheckedContinuation { (cont: CheckedContinuation<Int64?, Never>) in
                Self.queue.async {
                    cont.resume(returning: Self.walk(url, cancelled: flag, progress: progress))
                }
            }
        } onCancel: {
            flag.cancel()
        }
        if let total { cache[key] = total }
        return total
    }

    /// Synchronous recursive walk using getattrlistbulk. Does not follow symlinks or cross into packages' symlinks.
    static func walk(_ root: URL, cancelled: CancelFlag, progress: (@Sendable (Int64) -> Void)?) -> Int64? {
        var total: Int64 = 0
        var stack: [URL] = [root]
        var lastReport = Date()
        while let dir = stack.popLast() {
            if cancelled.isCancelled { return nil }
            do {
                try DirectoryLister.scan(dir, batchSize: 1024, cancelled: cancelled) { batch in
                    for item in batch {
                        if item.isDirectory {
                            stack.append(item.url)
                        } else {
                            total += item.size ?? 0
                        }
                    }
                }
            } catch {
                if cancelled.isCancelled { return nil }
                continue // unreadable subfolder: skip, like Finder
            }
            if let progress, Date().timeIntervalSince(lastReport) > 0.25 {
                progress(total)
                lastReport = Date()
            }
        }
        return total
    }
}
