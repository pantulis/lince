import Foundation

/// Where the user's trashed items are, for showing and emptying the Trash.
public enum TrashBin {
    /// The user's trash folders that exist: `~/.Trash`, and `.Trashes/<uid>` on each volume.
    ///
    /// Emptying deletes what's inside these, so a folder that is really a symbolic link (or sits in
    /// one) is left out: it could point anywhere.
    public static func directories(home: URL, volumes: [URL], uid: uid_t = getuid()) -> [URL] {
        var result: [URL] = []
        let main = home.appendingPathComponent(".Trash", isDirectory: true)
        if isRealDirectory(main) { result.append(main) }
        for volume in volumes {
            let shared = volume.appendingPathComponent(".Trashes", isDirectory: true)
            let own = shared.appendingPathComponent(String(uid), isDirectory: true)
            if isRealDirectory(shared), isRealDirectory(own) { result.append(own) }
        }
        return result
    }

    /// The items in those folders. `unreadable` lists folders that couldn't be read (without Full
    /// Disk Access, for example).
    public static func contents(of directories: [URL]) -> (items: [URL], unreadable: [URL]) {
        var items: [URL] = []
        var unreadable: [URL] = []
        for directory in directories {
            do {
                let names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
                items += names.filter { $0 != ".DS_Store" }.map { directory.appendingPathComponent($0) }
            } catch {
                unreadable.append(directory)
            }
        }
        return (items, unreadable)
    }

    /// Whether dragging `urls` to the Trash makes sense: there is something to move, none of it is
    /// a whole volume, and none of it is the Trash or already in it.
    public static func accepts(_ urls: [URL], trashDirectories: [URL],
                               isVolume: (URL) -> Bool = { (try? $0.resourceValues(forKeys: [.isVolumeKey]).isVolume) == true }) -> Bool {
        guard !urls.isEmpty else { return false }
        let trashes = trashDirectories.map { $0.standardizedFileURL.path }
        return !urls.contains { url in
            let path = url.standardizedFileURL.path
            return isVolume(url) || trashes.contains { path == $0 || path.hasPrefix($0 + "/") }
        }
    }

    private static func isRealDirectory(_ url: URL) -> Bool {
        var info = stat()
        return lstat(url.path, &info) == 0 && info.st_mode & S_IFMT == S_IFDIR
    }
}
