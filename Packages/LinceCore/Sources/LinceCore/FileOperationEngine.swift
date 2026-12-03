import Darwin
import Foundation
import Synchronization

// MARK: - Public types

public enum ConflictResolution: Sendable, Equatable {
    case replace, skip, keepBoth, merge, stop
}

public struct Conflict: Sendable, Identifiable {
    public let id = UUID()
    public let source: URL
    public let existing: URL
    /// Both are directories: Merge is offered.
    public let bothDirectories: Bool
    public let sourceSize: Int64?
    public let existingSize: Int64?
    public let sourceModified: Date?
    public let existingModified: Date?
}

public struct ItemError: Sendable, Identifiable {
    public let id = UUID()
    public let url: URL
    public let message: String

    public init(url: URL, message: String) {
        self.url = url
        self.message = message
    }
}

/// What an operation did, so it can be undone.
public struct OperationOutcome: Sendable {
    /// (original location, new location) for every top-level item copied, moved, duplicated or created.
    public var results: [(from: URL, to: URL)] = []
    /// Existing items that were moved to the Trash because the user chose Replace.
    public var replaced: [(original: URL, trashed: URL)] = []
    public var errors: [ItemError] = []
    public var cancelled = false
    public init() {}
}

/// Live progress shared between the worker thread and the UI. All members are thread-safe.
public final class OperationProgress: Sendable {
    private struct State {
        var totalBytes: Int64 = 0
        var completedBytes: Int64 = 0
        var currentFileBytes: Int64 = 0
        var totalItems = 0
        var completedItems = 0
        var currentName = ""
        var paused = false
        var cancelled = false
        var errors: [ItemError] = []
    }

    private let state = Mutex(State())
    private let pauseCondition = NSCondition()

    public init() {}

    public struct Snapshot: Sendable {
        public let totalBytes: Int64
        public let doneBytes: Int64
        public let totalItems: Int
        public let completedItems: Int
        public let currentName: String
        public let paused: Bool
        public let cancelled: Bool

        public var fraction: Double {
            if totalBytes > 0 { return min(1, Double(doneBytes) / Double(totalBytes)) }
            if totalItems > 0 { return min(1, Double(completedItems) / Double(totalItems)) }
            return 0
        }
    }

    public var snapshot: Snapshot {
        state.withLock { s in
            Snapshot(totalBytes: s.totalBytes, doneBytes: s.completedBytes + s.currentFileBytes,
                     totalItems: s.totalItems, completedItems: s.completedItems, currentName: s.currentName,
                     paused: s.paused, cancelled: s.cancelled)
        }
    }

    public var isCancelled: Bool { state.withLock { $0.cancelled } }

    func setTotals(bytes: Int64, items: Int) {
        state.withLock {
            $0.totalBytes = bytes
            $0.totalItems = items
        }
    }

    func startFile(_ name: String) {
        state.withLock {
            $0.currentName = name
            $0.currentFileBytes = 0
        }
    }

    func fileProgress(_ bytes: Int64) { state.withLock { $0.currentFileBytes = bytes } }

    func finishFile(bytes: Int64) {
        state.withLock {
            $0.completedBytes += bytes
            $0.currentFileBytes = 0
        }
    }

    func finishItem() { state.withLock { $0.completedItems += 1 } }

    func record(_ error: ItemError) { state.withLock { $0.errors.append(error) } }

    func takeErrors() -> [ItemError] {
        state.withLock {
            let e = $0.errors
            $0.errors = []
            return e
        }
    }

    public func pause() { state.withLock { $0.paused = true } }

    public func resume() {
        state.withLock { $0.paused = false }
        pauseCondition.lock()
        pauseCondition.broadcast()
        pauseCondition.unlock()
    }

    public func cancel() {
        state.withLock { $0.cancelled = true }
        resume()
    }

    /// Blocks the calling (worker) thread while paused.
    func waitIfPaused() {
        pauseCondition.lock()
        while state.withLock({ $0.paused && !$0.cancelled }) {
            pauseCondition.wait(until: Date().addingTimeInterval(0.5))
        }
        pauseCondition.unlock()
    }
}

// MARK: - Engine

public enum FileOperationEngine {
    public typealias ConflictHandler = @Sendable (Conflict) async -> (ConflictResolution, applyToAll: Bool)

    static let fileQueue = DispatchQueue(label: "lince.fileops", qos: .userInitiated, attributes: .concurrent)

    /// Runs blocking file system work off the cooperative thread pool.
    static func blocking<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { cont in
            fileQueue.async {
                do { cont.resume(returning: try work()) } catch { cont.resume(throwing: error) }
            }
        }
    }

    // MARK: Copy / move

    /// Copies or moves `sources` into the directory `destination`.
    public static func transfer(_ sources: [URL], to destination: URL, move: Bool,
                                progress: OperationProgress, resolve: ConflictHandler) async -> OperationOutcome {
        var outcome = OperationOutcome()
        let destVolume = volumeID(destination)

        // Plan: count bytes for anything that will really be copied.
        let plan: (Int64, Int) = (try? await blocking {
            var bytes: Int64 = 0
            for src in sources {
                if move, volumeID(src) == destVolume { continue }
                bytes += treeSize(src, cancelled: CancelFlag())
            }
            return (bytes, sources.count)
        }) ?? (0, sources.count)
        progress.setTotals(bytes: plan.0, items: plan.1)

        var sticky: ConflictResolution?
        var stickyDirs: ConflictResolution?

        for src in sources {
            if progress.isCancelled {
                outcome.cancelled = true
                break
            }
            var target = destination.appendingPathComponent(src.lastPathComponent)
            let srcStd = src.standardizedFileURL.path
            let tgtStd = target.standardizedFileURL.path

            if srcStd == tgtStd {
                if move { progress.finishItem(); continue } // moving onto itself: nothing to do
                target = uniqueURL(for: target, style: .copy) // copy into the same folder = duplicate
            } else if move || isDirectory(src), destination.standardizedFileURL.path.hasPrefix(srcStd + "/") {
                outcome.errors.append(ItemError(url: src, message: "“\(src.lastPathComponent)” can't be copied or moved into itself."))
                progress.finishItem()
                continue
            }

            var merge = false
            if exists(target) && target.standardizedFileURL.path != srcStd {
                let bothDirs = isDirectory(src) && isDirectory(target)
                var resolution = bothDirs ? stickyDirs : sticky
                if resolution == nil {
                    let conflict = makeConflict(src, target, bothDirs: bothDirs)
                    let (r, all) = await resolve(conflict)
                    resolution = r
                    if all {
                        if bothDirs { stickyDirs = r } else { sticky = r }
                    }
                }
                switch resolution ?? .skip {
                case .stop:
                    outcome.cancelled = true
                    progress.cancel()
                case .skip:
                    progress.finishItem()
                    continue
                case .keepBoth:
                    target = uniqueURL(for: target, style: .number)
                case .replace:
                    do {
                        let trashed = try trash(target)
                        outcome.replaced.append((original: target, trashed: trashed))
                    } catch {
                        outcome.errors.append(ItemError(url: target, message: error.localizedDescription))
                        progress.finishItem()
                        continue
                    }
                case .merge:
                    merge = bothDirs
                    if !bothDirs {
                        if let trashed = try? trash(target) { outcome.replaced.append((target, trashed)) }
                    }
                }
                if outcome.cancelled { break }
            }

            do {
                let finalTarget = target
                if merge {
                    try await mergeDirectory(src, into: finalTarget, move: move, progress: progress, outcome: &outcome,
                                             resolve: resolve)
                    if move { try? FileManager.default.removeItem(at: src) }
                } else if move, volumeID(src) == destVolume {
                    try await blocking { try FileManager.default.moveItem(at: src, to: finalTarget) }
                } else {
                    try await blocking { try copyItem(src, to: finalTarget, progress: progress) }
                    if move {
                        let errs = progress.takeErrors()
                        if errs.isEmpty {
                            try await blocking { try FileManager.default.removeItem(at: src) }
                        } else {
                            outcome.errors.append(contentsOf: errs)
                        }
                    }
                }
                outcome.results.append((from: src, to: finalTarget))
            } catch {
                if progress.isCancelled {
                    outcome.cancelled = true
                    try? FileManager.default.removeItem(at: target) // partial copy
                    break
                }
                outcome.errors.append(ItemError(url: src, message: error.localizedDescription))
            }
            outcome.errors.append(contentsOf: progress.takeErrors())
            progress.finishItem()
        }
        return outcome
    }

    private static func mergeDirectory(_ src: URL, into dst: URL, move: Bool, progress: OperationProgress,
                                       outcome: inout OperationOutcome, resolve: ConflictHandler) async throws {
        let children = try FileManager.default.contentsOfDirectory(at: src, includingPropertiesForKeys: nil)
        for child in children {
            if progress.isCancelled { throw LinceError.cancelled }
            let target = dst.appendingPathComponent(child.lastPathComponent)
            if exists(target) {
                if isDirectory(child) && isDirectory(target) {
                    try await mergeDirectory(child, into: target, move: move, progress: progress, outcome: &outcome,
                                             resolve: resolve)
                    continue
                }
                let (r, _) = await resolve(makeConflict(child, target, bothDirs: false))
                switch r {
                case .skip: continue
                case .stop: progress.cancel(); throw LinceError.cancelled
                case .keepBoth:
                    let t = uniqueURL(for: target, style: .number)
                    try await blocking { try copyItem(child, to: t, progress: progress) }
                    continue
                case .replace, .merge:
                    if let trashed = try? trash(target) { outcome.replaced.append((target, trashed)) }
                }
            }
            try await blocking { try copyItem(child, to: target, progress: progress) }
        }
    }

    // MARK: Trash / delete / create / rename

    public static func trashItems(_ urls: [URL], progress: OperationProgress) async -> OperationOutcome {
        var outcome = OperationOutcome()
        progress.setTotals(bytes: 0, items: urls.count)
        for url in urls {
            if progress.isCancelled { outcome.cancelled = true; break }
            progress.startFile(url.lastPathComponent)
            do {
                let trashed = try await blocking { try trash(url) }
                outcome.results.append((from: url, to: trashed))
            } catch {
                outcome.errors.append(ItemError(url: url, message: error.localizedDescription))
            }
            progress.finishItem()
        }
        return outcome
    }

    public static func deleteItems(_ urls: [URL], progress: OperationProgress) async -> OperationOutcome {
        var outcome = OperationOutcome()
        progress.setTotals(bytes: 0, items: urls.count)
        for url in urls {
            if progress.isCancelled { outcome.cancelled = true; break }
            progress.startFile(url.lastPathComponent)
            do {
                try await blocking { try FileManager.default.removeItem(at: url) }
                outcome.results.append((from: url, to: url))
            } catch {
                outcome.errors.append(ItemError(url: url, message: error.localizedDescription))
            }
            progress.finishItem()
        }
        return outcome
    }

    public static func duplicate(_ urls: [URL], progress: OperationProgress) async -> OperationOutcome {
        var outcome = OperationOutcome()
        let bytes = (try? await blocking { urls.reduce(Int64(0)) { $0 + treeSize($1, cancelled: CancelFlag()) } }) ?? 0
        progress.setTotals(bytes: bytes, items: urls.count)
        for url in urls {
            if progress.isCancelled { outcome.cancelled = true; break }
            let target = uniqueURL(for: url, style: .copy)
            do {
                try await blocking { try copyItem(url, to: target, progress: progress) }
                outcome.results.append((from: url, to: target))
            } catch {
                outcome.errors.append(ItemError(url: url, message: error.localizedDescription))
            }
            outcome.errors.append(contentsOf: progress.takeErrors())
            progress.finishItem()
        }
        return outcome
    }

    public static func createFolder(in parent: URL, name: String = "untitled folder") throws -> URL {
        let target = uniqueURL(for: parent.appendingPathComponent(name), style: .number)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: false)
        return target
    }

    public static func validate(name: String) throws {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || name == "." || name == ".." || name.contains("/") || name.contains("\0") {
            throw LinceError.invalidName(name)
        }
        if name.utf8.count > 255 { throw LinceError.invalidName(name) }
    }

    /// Renames in place. Returns the new URL.
    public static func rename(_ url: URL, to newName: String) throws -> URL {
        try validate(name: newName)
        let target = url.deletingLastPathComponent().appendingPathComponent(newName)
        if target.path == url.path { return url }
        // Case-only renames on case-insensitive volumes are fine: the item "exists" as itself.
        if exists(target), target.path.lowercased() != url.path.lowercased() {
            throw LinceError.alreadyExists(target)
        }
        try FileManager.default.moveItem(at: url, to: target)
        return target
    }

    /// Moves items back to explicit locations (used by undo of move/trash).
    public static func restore(_ pairs: [(current: URL, original: URL)], progress: OperationProgress) async -> OperationOutcome {
        var outcome = OperationOutcome()
        progress.setTotals(bytes: 0, items: pairs.count)
        for pair in pairs {
            do {
                if exists(pair.original) { throw LinceError.alreadyExists(pair.original) }
                guard exists(pair.current) else {
                    throw LinceError.message("“\(pair.current.lastPathComponent)” is no longer where Lince left it.")
                }
                try FileManager.default.createDirectory(at: pair.original.deletingLastPathComponent(),
                                                        withIntermediateDirectories: true)
                try await blocking { try FileManager.default.moveItem(at: pair.current, to: pair.original) }
                outcome.results.append((from: pair.current, to: pair.original))
            } catch {
                outcome.errors.append(ItemError(url: pair.current, message: error.localizedDescription))
            }
            progress.finishItem()
        }
        return outcome
    }

    // MARK: Helpers

    public enum UniqueStyle: Sendable { case number, copy }

    /// "name 2.ext", "name 3.ext"… or "name copy.ext", "name copy 2.ext"…
    public static func uniqueURL(for url: URL, style: UniqueStyle) -> URL {
        let dir = url.deletingLastPathComponent()
        let name = url.lastPathComponent
        let isDir = isDirectory(url)
        let ext = isDir && !(name as NSString).pathExtension.isEmpty && !isPackageName(name) ? "" : (name as NSString).pathExtension
        let base = ext.isEmpty ? name : (name as NSString).deletingPathExtension
        func make(_ stem: String) -> URL {
            dir.appendingPathComponent(ext.isEmpty ? stem : "\(stem).\(ext)")
        }
        switch style {
        case .number:
            if !exists(url) { return url }
            var n = 2
            while exists(make("\(base) \(n)")) { n += 1 }
            return make("\(base) \(n)")
        case .copy:
            var candidate = make("\(base) copy")
            var n = 2
            while exists(candidate) {
                candidate = make("\(base) copy \(n)")
                n += 1
            }
            return candidate
        }
    }

    private static func isPackageName(_ name: String) -> Bool {
        PackageDetector().isPackage(name: name, url: URL(fileURLWithPath: name))
    }

    static func trash(_ url: URL) throws -> URL {
        var resulting: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &resulting)
        return (resulting as URL?) ?? url
    }

    static func exists(_ url: URL) -> Bool {
        var st = stat()
        return lstat(url.path, &st) == 0
    }

    static func isDirectory(_ url: URL) -> Bool {
        var st = stat()
        return lstat(url.path, &st) == 0 && (st.st_mode & S_IFMT) == S_IFDIR
    }

    static func volumeID(_ url: URL) -> Int32? {
        var st = stat()
        var u = url
        while stat(u.path, &st) != 0 {
            let parent = u.deletingLastPathComponent()
            if parent.path == u.path { return nil }
            u = parent
        }
        return st.st_dev
    }

    static func treeSize(_ url: URL, cancelled: CancelFlag) -> Int64 {
        var st = stat()
        guard lstat(url.path, &st) == 0 else { return 0 }
        if (st.st_mode & S_IFMT) != S_IFDIR { return Int64(st.st_size) }
        return FolderSizer.walk(url, cancelled: cancelled, progress: nil) ?? 0
    }

    private static func makeConflict(_ src: URL, _ dst: URL, bothDirs: Bool) -> Conflict {
        let s = try? FileItem(url: src)
        let d = try? FileItem(url: dst)
        return Conflict(source: src, existing: dst, bothDirectories: bothDirs,
                        sourceSize: s?.size, existingSize: d?.size,
                        sourceModified: s?.modified, existingModified: d?.modified)
    }

    // MARK: copyfile(3)

    private final class CopyContext {
        let progress: OperationProgress
        init(_ p: OperationProgress) { progress = p }
    }

    /// Recursive copy with APFS cloning when possible, progress, pause and cancel.
    static func copyItem(_ src: URL, to dst: URL, progress: OperationProgress) throws {
        guard let state = copyfile_state_alloc() else { throw LinceError.message("Out of memory") }
        defer { copyfile_state_free(state) }
        let ctx = CopyContext(progress)
        let unmanaged = Unmanaged.passRetained(ctx)
        defer { unmanaged.release() }

        let callback: copyfile_callback_t = { what, stage, state, srcPath, _, ctxPtr in
            guard let ctxPtr else { return COPYFILE_CONTINUE }
            let progress = Unmanaged<CopyContext>.fromOpaque(ctxPtr).takeUnretainedValue().progress
            progress.waitIfPaused()
            if progress.isCancelled { return COPYFILE_QUIT }
            let path = srcPath.map { String(cString: $0) } ?? ""
            switch what {
            case COPYFILE_RECURSE_FILE:
                if stage == COPYFILE_START {
                    progress.startFile((path as NSString).lastPathComponent)
                } else if stage == COPYFILE_FINISH {
                    var st = stat()
                    let size = lstat(path, &st) == 0 ? Int64(st.st_size) : 0
                    progress.finishFile(bytes: size)
                } else if stage == COPYFILE_ERR {
                    progress.record(ItemError(url: URL(fileURLWithPath: path), message: String(cString: strerror(errno))))
                    return COPYFILE_SKIP
                }
            case COPYFILE_RECURSE_DIR, COPYFILE_RECURSE_DIR_CLEANUP, COPYFILE_RECURSE_ERROR:
                if stage == COPYFILE_ERR {
                    progress.record(ItemError(url: URL(fileURLWithPath: path), message: String(cString: strerror(errno))))
                    return COPYFILE_SKIP
                }
            case COPYFILE_COPY_DATA:
                if stage == COPYFILE_PROGRESS, let state {
                    var copied: off_t = 0
                    copyfile_state_get(state, UInt32(COPYFILE_STATE_COPIED), &copied)
                    progress.fileProgress(Int64(copied))
                }
            default:
                break
            }
            return COPYFILE_CONTINUE
        }
        copyfile_state_set(state, UInt32(COPYFILE_STATE_STATUS_CB), unsafeBitCast(callback, to: UnsafeRawPointer.self))
        copyfile_state_set(state, UInt32(COPYFILE_STATE_STATUS_CTX), unmanaged.toOpaque())

        let flags = copyfile_flags_t(COPYFILE_ALL | COPYFILE_RECURSIVE | COPYFILE_CLONE | COPYFILE_NOFOLLOW_SRC | COPYFILE_EXCL)
        let rc = copyfile(src.path, dst.path, state, flags)
        if rc != 0 {
            let code = errno
            if progress.isCancelled || code == ECANCELED { throw LinceError.cancelled }
            throw LinceError.posix(code, src)
        }
    }
}
