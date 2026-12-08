import Foundation

/// What dropping files on a folder does. Shared by every drop target in Lince so they all behave
/// like Finder.
public enum DropAction: Sendable, Hashable, CaseIterable {
    case move, copy, alias
}

public enum DropPolicy {
    /// Finder's rules:
    /// - ⌥⌘ makes aliases, ⌥ copies and ⌘ moves.
    /// - Without keys, items move when they're all on the destination's volume and are copied otherwise,
    ///   so dragging from another disk never removes the originals. Items on a read-only volume
    ///   (a disk image, say) are always copied.
    /// - If the drag source doesn't allow the chosen action, copy, then move, are tried instead.
    ///
    /// Returns nil when the drop makes no sense: no items, a folder dropped into itself or one of its
    /// subfolders, or (except for aliases) items dropped into the folder they're already in.
    public static func action(
        sources: [URL],
        destination: URL,
        option: Bool,
        command: Bool,
        allowed: Set<DropAction> = Set(DropAction.allCases),
        volume: (URL) -> String = DropPolicy.volumeKey,
        isReadOnly: (URL) -> Bool = DropPolicy.isOnReadOnlyVolume
    ) -> DropAction? {
        guard !sources.isEmpty else { return nil }
        let dest = canonical(destination)
        for source in sources {
            let s = canonical(source)
            if dest == s || dest.hasPrefix(s.hasSuffix("/") ? s : s + "/") { return nil }
        }

        var wanted: DropAction
        if option && command {
            wanted = .alias
        } else if option {
            wanted = .copy
        } else if command {
            wanted = .move
        } else {
            let destVolume = volume(destination)
            wanted = sources.allSatisfy({ volume($0) == destVolume }) ? .move : .copy
        }
        if wanted == .move, sources.contains(where: isReadOnly) { wanted = .copy }

        if wanted != .alias {
            let alreadyThere = sources.allSatisfy { canonical($0.deletingLastPathComponent()) == dest }
            if alreadyThere { return nil }
        }

        if allowed.contains(wanted) { return wanted }
        if wanted != .copy, allowed.contains(.copy) { return .copy }
        if wanted == .copy, allowed.contains(.move), !sources.contains(where: isReadOnly) { return .move }
        return nil
    }

    /// The mount point of the volume holding `url` (or of its nearest existing ancestor).
    public static func volumeKey(_ url: URL) -> String {
        var u = url
        while true {
            if let v = try? u.resourceValues(forKeys: [.volumeURLKey]), let vol = v.volume { return vol.path }
            let parent = u.deletingLastPathComponent()
            if parent == u { return "/" }
            u = parent
        }
    }

    public static func isOnReadOnlyVolume(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.volumeIsReadOnlyKey]).volumeIsReadOnly) ?? false
    }

    static func canonical(_ url: URL) -> String {
        url.standardizedFileURL.resolvingSymlinksInPath().path
    }
}

/// Finder aliases.
public enum Aliases {
    /// Creates an alias to each item in `folder`, named like Finder: "Name alias", "Name alias 2", ….
    /// Returns the aliases created; stops at the first error.
    public static func make(_ urls: [URL], in folder: URL) throws -> [URL] {
        var created: [URL] = []
        for url in urls {
            let data = try url.bookmarkData(options: .suitableForBookmarkFile,
                                            includingResourceValuesForKeys: nil, relativeTo: nil)
            let alias = uniqueName(for: url.lastPathComponent + " alias", in: folder)
            try URL.writeBookmarkData(data, to: alias)
            created.append(alias)
        }
        return created
    }

    /// What opening `url` should open: an alias's or symbolic link's original, or else `url`
    /// itself. An alias whose original is gone also gives `url`, so macOS can say so.
    public static func original(of url: URL, options: URL.BookmarkResolutionOptions = []) -> URL {
        let values = try? url.resourceValues(forKeys: [.isAliasFileKey, .isSymbolicLinkKey])
        if values?.isSymbolicLink == true { return url.resolvingSymlinksInPath() }
        guard values?.isAliasFile == true, let original = try? URL(resolvingAliasFileAt: url, options: options),
              FileManager.default.fileExists(atPath: original.path) else { return url }
        return original
    }

    static func uniqueName(for name: String, in folder: URL) -> URL {
        var candidate = folder.appendingPathComponent(name)
        var n = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = folder.appendingPathComponent("\(name) \(n)")
            n += 1
        }
        return candidate
    }
}
