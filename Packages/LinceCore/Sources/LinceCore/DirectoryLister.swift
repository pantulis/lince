import CLinceScan
import Foundation
import Synchronization
import UniformTypeIdentifiers

/// Fast directory listing built on getattrlistbulk(2).
///
/// Listing runs on a dedicated dispatch queue (never the cooperative pool), so a stalled network
/// share cannot starve Swift concurrency. Results stream in batches.
public enum DirectoryLister {
    private static let queue = DispatchQueue(label: "lince.lister", qos: .userInitiated, attributes: .concurrent)

    /// Streams the directory's entries in batches. The first batch arrives as soon as the kernel returns it.
    public static func stream(_ directory: URL, batchSize: Int = 1024) -> AsyncThrowingStream<[FileItem], Error> {
        AsyncThrowingStream { continuation in
            let cancelled = CancelFlag()
            continuation.onTermination = { _ in cancelled.cancel() }
            queue.async {
                do {
                    try scan(directory, batchSize: batchSize, cancelled: cancelled) { batch in
                        continuation.yield(batch)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
        }
    }

    /// Lists the whole directory. Throws `LinceError.timedOut` if it takes longer than `timeout`.
    public static func list(_ directory: URL, timeout: Duration? = nil) async throws -> [FileItem] {
        try await withThrowingTaskGroup(of: [FileItem]?.self) { group in
            group.addTask {
                var all: [FileItem] = []
                for try await batch in stream(directory) { all.append(contentsOf: batch) }
                return all
            }
            if let timeout {
                group.addTask {
                    try await Task.sleep(for: timeout)
                    return nil
                }
            }
            defer { group.cancelAll() }
            guard let first = try await group.next() else { throw LinceError.cancelled }
            guard let items = first else { throw LinceError.timedOut(directory) }
            return items
        }
    }

    /// Synchronous scan. `emit` is called per batch on the calling thread.
    public static func scan(_ directory: URL, batchSize: Int = 1024, cancelled: CancelFlag = CancelFlag(),
                            emit: ([FileItem]) -> Void) throws {
        var err: Int32 = 0
        guard let scanner = directory.withUnsafeFileSystemRepresentation({ path in
            path.flatMap { lince_scanner_open($0, &err) }
        }) else {
            if err == ENOTSUP {
                try fallbackScan(directory, emit: emit)
                return
            }
            throw LinceError.posix(err, directory)
        }
        defer { lince_scanner_close(scanner) }

        let entries = UnsafeMutablePointer<lince_entry>.allocate(capacity: batchSize)
        defer { entries.deallocate() }
        let isPackageDir = PackageDetector()

        while !cancelled.isCancelled {
            let n = lince_scanner_next(scanner, entries, Int32(batchSize), &err)
            if n < 0 {
                if err == ENOTSUP {
                    try fallbackScan(directory, emit: emit)
                    return
                }
                throw LinceError.posix(err, directory)
            }
            if n == 0 { break }
            var batch: [FileItem] = []
            batch.reserveCapacity(Int(n))
            for i in 0..<Int(n) {
                if let item = makeItem(entries[i], in: directory, packages: isPackageDir) {
                    batch.append(item)
                }
            }
            if !batch.isEmpty { emit(batch) }
        }
        if cancelled.isCancelled { throw LinceError.cancelled }
    }

    private static func makeItem(_ e: lince_entry, in directory: URL, packages: PackageDetector) -> FileItem? {
        guard e.error == 0 else { return nil }
        let name = withUnsafeBytes(of: e.name) { raw in
            String(decoding: raw.prefix(while: { $0 != 0 }), as: UTF8.self)
        }
        guard !name.isEmpty, name != ".", name != ".." else { return nil }
        let isDir = e.objtype == 2 // VDIR
        let isLink = e.objtype == 5 // VLNK
        let url = directory.appendingPathComponent(name, isDirectory: isDir)
        let has = { (bit: Int) in (Int(e.valid) & bit) != 0 }
        func date(_ sec: Int64, _ nsec: Int64, _ bit: Int) -> Date? {
            guard has(bit) else { return nil }
            return Date(timeIntervalSince1970: TimeInterval(sec) + TimeInterval(nsec) / 1_000_000_000)
        }
        let fsid = UInt64(UInt32(bitPattern: e.fsid0)) | (UInt64(UInt32(bitPattern: e.fsid1)) << 32)
        let inode = has(LINCE_HAS_FILEID) ? e.fileid : UInt64(truncatingIfNeeded: name.hashValue)
        let hidden = name.hasPrefix(".") || (e.flags & UInt32(UF_HIDDEN)) != 0
        return FileItem(
            id: FileID(fsid: fsid, inode: inode),
            url: url,
            name: name,
            isDirectory: isDir,
            isPackage: isDir && packages.isPackage(name: name, url: url),
            isSymlink: isLink,
            isHidden: hidden,
            size: isDir ? nil : (has(LINCE_HAS_SIZE) ? e.totalsize : nil),
            allocatedSize: has(LINCE_HAS_ALLOCSIZE) ? e.allocsize : nil,
            entryCount: has(LINCE_HAS_ENTRYCOUNT) ? Int(e.entrycount) : nil,
            created: date(e.crtime_sec, e.crtime_nsec, LINCE_HAS_CRTIME),
            modified: date(e.modtime_sec, e.modtime_nsec, LINCE_HAS_MODTIME),
            added: date(e.addedtime_sec, e.addedtime_nsec, LINCE_HAS_ADDEDTIME),
            isAlias: e.is_alias != 0
        )
    }

    /// FileManager-based listing for file systems without getattrlistbulk support.
    static func fallbackScan(_ directory: URL, emit: ([FileItem]) -> Void) throws {
        let urls = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil, options: [])
        var batch: [FileItem] = []
        for url in urls {
            if let item = try? FileItem(url: url) { batch.append(item) }
            if batch.count >= 512 {
                emit(batch)
                batch.removeAll(keepingCapacity: true)
            }
        }
        if !batch.isEmpty { emit(batch) }
    }
}

/// Decides whether a directory is a package (bundle) from its extension, with a cache.
struct PackageDetector {
    private static let cache = Mutex<[String: Bool]>([:])

    func isPackage(name: String, url: URL) -> Bool {
        let ext = (name as NSString).pathExtension.lowercased()
        guard !ext.isEmpty else { return false }
        if let known = Self.cache.withLock({ $0[ext] }) { return known }
        let result: Bool
        if let type = UTType(filenameExtension: ext, conformingTo: .directory) {
            result = type.conforms(to: .package)
        } else {
            result = false
        }
        Self.cache.withLock { $0[ext] = result }
        return result
    }
}

/// A thread-safe cancellation flag usable from C-level loops.
public final class CancelFlag: Sendable {
    private let flag = Atomic<Bool>(false)
    public init() {}
    public func cancel() { flag.store(true, ordering: .relaxed) }
    public var isCancelled: Bool { flag.load(ordering: .relaxed) }
}
