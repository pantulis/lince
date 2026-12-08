import Foundation

/// Finder's "Put Back": moving a trashed item to where it was.
public enum PutBack {
    /// Whether `url` is one of the user's trash folders.
    public static func isTrash(_ url: URL, home: URL, uid: uid_t = getuid()) -> Bool {
        let url = url.standardizedFileURL
        if url.path == home.appendingPathComponent(".Trash").standardizedFileURL.path { return true }
        return url.lastPathComponent == String(uid) && url.deletingLastPathComponent().lastPathComponent == ".Trashes"
    }

    /// Where the items in a trash folder came from, by their name in the Trash.
    public static func origins(inTrash trash: URL) -> [String: URL] {
        guard let data = try? Data(contentsOf: trash.appendingPathComponent(".DS_Store")) else { return [:] }
        // Recorded relative to the volume the Trash is on.
        let parent = trash.deletingLastPathComponent()
        let volume = parent.lastPathComponent == ".Trashes" ? parent.deletingLastPathComponent()
            : URL(fileURLWithPath: "/", isDirectory: true)
        var origins: [String: URL] = [:]
        for (name, records) in DSStore.textRecords(in: data) {
            guard let folder = records["ptbL"] else { continue }
            let original = records["ptbN"] ?? name
            let parts = folder.split(separator: "/").map(String.init)
            // A disk's records must not be able to point outside it.
            guard !parts.contains(".."), !original.contains("/"), original != "..", original != ".", !original.isEmpty
            else { continue }
            let directory = parts.reduce(volume) { $0.appendingPathComponent($1, isDirectory: true) }
            origins[name] = directory.appendingPathComponent(original)
        }
        return origins
    }

    /// Moves each item back where it was, recreating its folder if that's gone. Nothing is ever
    /// replaced: if the name is taken, the item gets a number ("report 2.txt").
    public static func putBack(_ items: [URL]) -> OperationOutcome {
        var outcome = OperationOutcome()
        var cache: [URL: [String: URL]] = [:]
        for item in items {
            let trash = item.deletingLastPathComponent()
            let origins = cache[trash] ?? origins(inTrash: trash)
            cache[trash] = origins
            guard let original = origins[item.lastPathComponent] else {
                outcome.errors.append(ItemError(url: item, message: "There is no record of where it came from."))
                continue
            }
            do {
                try FileManager.default.createDirectory(at: original.deletingLastPathComponent(),
                                                        withIntermediateDirectories: true)
                let target = FileOperationEngine.uniqueURL(for: original, style: .number)
                try FileManager.default.moveItem(at: item, to: target)
                outcome.results.append((from: item, to: target))
            } catch {
                outcome.errors.append(ItemError(url: item, message: error.localizedDescription))
            }
        }
        return outcome
    }
}
