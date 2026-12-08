import AppKit
import LinceCore
import Observation

/// Whether the Trash has anything in it, for the sidebar's icon.
@Observable
final class TrashMonitor {
    private(set) var isEmpty = true
    /// False when macOS won't let Lince look (no Full Disk Access).
    private(set) var isReadable = true

    @ObservationIgnored private var watcher: DirectoryWatcher?
    @ObservationIgnored private var observers: [(NotificationCenter, any NSObjectProtocol)] = []
    @ObservationIgnored private var task: Task<Void, Never>?

    /// The home folder whose trash is shown, and which volumes are looked at too.
    /// In Debug builds, LINCE_TRASH_HOME points everything at a pretend home, so that emptying
    /// can be tried without touching the real Trash.
    private static var location: (home: URL, includesVolumes: Bool) {
        #if DEBUG
        if let path = ProcessInfo.processInfo.environment["LINCE_TRASH_HOME"] {
            return (URL(fileURLWithPath: path, isDirectory: true), false)
        }
        #endif
        return (FileManager.default.homeDirectoryForCurrentUser, true)
    }

    /// The folder "open the Trash" shows.
    static var folder: URL { location.home.appendingPathComponent(".Trash", isDirectory: true) }

    /// Whether every one of `urls` sits directly in a trash folder, so it can be put back.
    static func areTrashed(_ urls: [URL]) -> Bool {
        !urls.isEmpty && urls.allSatisfy { isTrash($0.deletingLastPathComponent()) }
    }

    static func isTrash(_ folder: URL) -> Bool { PutBack.isTrash(folder, home: location.home) }

    /// Network volumes are left out: looking at them can hang.
    func directories(volumes: [Volume]) -> [URL] {
        let location = Self.location
        return TrashBin.directories(home: location.home,
                                    volumes: location.includesVolumes ? volumes.filter { !$0.isNetwork }.map(\.url) : [])
    }

    func start() {
        guard watcher == nil else { return }
        watcher = DirectoryWatcher { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        // Another app may have trashed something where there was no trash folder to watch yet.
        let sources: [(NotificationCenter, Notification.Name)] = [
            (.default, NSApplication.didBecomeActiveNotification),
            (NSWorkspace.shared.notificationCenter, NSWorkspace.didMountNotification),
            (NSWorkspace.shared.notificationCenter, NSWorkspace.didUnmountNotification),
        ]
        for (center, name) in sources {
            observers.append((center, center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            }))
        }
        refresh()
    }

    func refresh() {
        guard watcher != nil else { return }
        let directories = directories(volumes: AppModel.shared.volumes.volumes)
        watcher?.watch(Set(directories.map(\.path)))
        task?.cancel()
        task = Task {
            let found = await Task.detached { TrashBin.contents(of: directories) }.value
            guard !Task.isCancelled else { return }
            isEmpty = found.items.isEmpty
            isReadable = found.unreadable.isEmpty
        }
    }
}
