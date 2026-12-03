import Foundation

/// Path parsing and Tab completion for the location bar.
public enum PathCompletion {
    public struct Suggestion: Hashable, Sendable {
        public let name: String
        public let url: URL
        public let isDirectory: Bool
    }

    /// Expands "~", "~/x", absolute and relative paths (relative to `base`). Returns a standardized URL.
    public static func resolve(_ text: String, relativeTo base: URL) -> URL {
        var t = text.trimmingCharacters(in: .whitespaces)
        if t.isEmpty { return base }
        if t.hasPrefix("file://"), let u = URL(string: t) { return u.standardizedFileURL }
        t = (t as NSString).expandingTildeInPath
        if t.hasPrefix("/") {
            return URL(fileURLWithPath: t).standardizedFileURL
        }
        return base.appendingPathComponent(t).standardizedFileURL
    }

    /// Splits typed text into (directory to list, partial last component).
    public static func split(_ text: String, relativeTo base: URL) -> (dir: URL, prefix: String) {
        if text.hasSuffix("/") || text.isEmpty {
            return (resolve(text.isEmpty ? "." : text, relativeTo: base), "")
        }
        let expanded = (text as NSString).expandingTildeInPath
        let parent = (expanded as NSString).deletingLastPathComponent
        let last = (expanded as NSString).lastPathComponent
        let dir = parent.isEmpty ? base : resolve(parent.isEmpty ? "." : parent, relativeTo: base)
        return (dir, last)
    }

    /// Suggestions for the last component of `text`. Hidden items appear only when the prefix starts with ".".
    public static func suggestions(for text: String, relativeTo base: URL, limit: Int = 12) -> [Suggestion] {
        let (dir, prefix) = split(text, relativeTo: base)
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: dir.path) else { return [] }
        let showHidden = prefix.hasPrefix(".")
        let matches = names.filter { name in
            (showHidden || !name.hasPrefix(".")) &&
                (prefix.isEmpty || name.range(of: prefix, options: [.anchored, .caseInsensitive, .diacriticInsensitive]) != nil)
        }
        .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        return matches.prefix(limit).map { name in
            let url = dir.appendingPathComponent(name)
            var isDir: ObjCBool = false
            FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir)
            return Suggestion(name: name, url: url, isDirectory: isDir.boolValue)
        }
    }

    /// Tab completion: extends `text` with the longest common prefix of all matches.
    /// A single directory match gets a trailing "/".
    public static func complete(_ text: String, relativeTo base: URL) -> String {
        let matches = suggestions(for: text, relativeTo: base, limit: 500)
        guard !matches.isEmpty else { return text }
        let (_, prefix) = split(text, relativeTo: base)
        let stem = text.hasSuffix("/") || text.isEmpty ? text : String(text.dropLast(prefix.count))
        if matches.count == 1 {
            return stem + matches[0].name + (matches[0].isDirectory ? "/" : "")
        }
        let common = longestCommonPrefix(matches.map(\.name))
        return common.count > prefix.count ? stem + common : text
    }

    static func longestCommonPrefix(_ names: [String]) -> String {
        guard var prefix = names.first else { return "" }
        for name in names.dropFirst() {
            while !name.lowercased().hasPrefix(prefix.lowercased()) && !prefix.isEmpty {
                prefix.removeLast()
            }
        }
        return prefix
    }

    /// Abbreviates a path for display ("/Users/me/src" → "~/src").
    public static func abbreviate(_ url: URL) -> String {
        (url.path as NSString).abbreviatingWithTildeInPath
    }
}
