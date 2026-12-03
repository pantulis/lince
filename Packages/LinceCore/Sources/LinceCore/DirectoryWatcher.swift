import CoreServices
import Foundation
import Synchronization

/// Watches a set of directories with FSEvents and reports which directories changed.
///
/// The handler receives the set of *directory paths* whose direct contents may have changed
/// (the parent of every file-level event, or the directory itself for directory-level events).
public final class DirectoryWatcher: @unchecked Sendable {
    public typealias Handler = @Sendable (Set<String>) -> Void

    private let handler: Handler
    private let queue = DispatchQueue(label: "lince.fsevents")
    private var stream: FSEventStreamRef?
    private var watched: Set<String> = []
    private let latency: CFTimeInterval

    public init(latency: CFTimeInterval = 0.1, handler: @escaping Handler) {
        self.latency = latency
        self.handler = handler
    }

    deinit {
        queue.sync { stopLocked() }
    }

    /// Replaces the set of watched directories. Cheap if unchanged.
    public func watch(_ paths: Set<String>) {
        queue.async { [self] in
            guard paths != watched else { return }
            stopLocked()
            watched = paths
            guard !paths.isEmpty else { return }
            startLocked()
        }
    }

    public func stop() {
        queue.async { [self] in
            stopLocked()
            watched = []
        }
    }

    private func startLocked() {
        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil, release: nil, copyDescription: nil
        )
        let flags = UInt32(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes |
            kFSEventStreamCreateFlagNoDefer | kFSEventStreamCreateFlagWatchRoot)
        let callback: FSEventStreamCallback = { _, info, count, pathsPtr, flagsPtr, _ in
            guard let info else { return }
            let watcher = Unmanaged<DirectoryWatcher>.fromOpaque(info).takeUnretainedValue()
            let paths = Unmanaged<CFArray>.fromOpaque(pathsPtr).takeUnretainedValue() as? [String] ?? []
            var dirs: Set<String> = []
            for i in 0..<min(count, paths.count) {
                let path = paths[i]
                let f = flagsPtr[i]
                let isDirEvent = (f & UInt32(kFSEventStreamEventFlagItemIsDir)) != 0
                let mustScan = (f & UInt32(kFSEventStreamEventFlagMustScanSubDirs)) != 0
                let rootChanged = (f & UInt32(kFSEventStreamEventFlagRootChanged)) != 0
                if mustScan || rootChanged {
                    dirs.insert(path)
                }
                if watcher.watched.contains(path), isDirEvent {
                    dirs.insert(path)
                }
                dirs.insert((path as NSString).deletingLastPathComponent)
            }
            let relevant = dirs.filter { watcher.watched.contains($0) }
            if !relevant.isEmpty { watcher.handler(relevant) }
        }
        guard let s = FSEventStreamCreate(
            kCFAllocatorDefault, callback, &context, Array(watched) as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow), latency, FSEventStreamCreateFlags(flags)
        ) else { return }
        FSEventStreamSetDispatchQueue(s, queue)
        FSEventStreamStart(s)
        stream = s
    }

    private func stopLocked() {
        guard let s = stream else { return }
        FSEventStreamStop(s)
        FSEventStreamInvalidate(s)
        FSEventStreamRelease(s)
        stream = nil
    }
}
