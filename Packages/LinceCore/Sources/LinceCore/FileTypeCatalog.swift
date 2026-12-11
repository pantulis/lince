import Foundation
import UniformTypeIdentifiers

/// One choice in the type picker.
public struct TypeEntry: Hashable, Sendable, Identifiable {
    public enum Group: Int, Sendable, Comparable {
        case here, common, all
        public static func < (a: Group, b: Group) -> Bool { a.rawValue < b.rawValue }
    }

    public var match: Match
    public var name: String
    /// Extensions without the dot, most usual first.
    public var extensions: [String]
    public var mimeTypes: [String]
    public var group: Group
    /// How many of the items in view it matches ("here" entries).
    public var count: Int?

    public var id: Match { match }

    public init(match: Match, name: String, extensions: [String], mimeTypes: [String], group: Group, count: Int? = nil) {
        self.match = match
        self.name = name
        self.extensions = extensions
        self.mimeTypes = mimeTypes
        self.group = group
        self.count = count
    }

    /// The identifier, or what the rule stands for.
    public var detail: String {
        switch match {
        case .type(let id): return ([id] + extensions.prefix(1).map { ".\($0)" }).joined(separator: " · ")
        case .fileExtension(let ext): return "macOS has no type for .\(ext)"
        case .folders: return "Every folder, not packages"
        }
    }
}

/// How a sample file can be matched: the options of "Choose a File…".
public struct TypeChoice: Hashable, Sendable, Identifiable {
    public var match: Match
    public var title: String
    public var detail: String
    public var id: Match { match }
}

/// The file types a rule can be made for. macOS has no call that lists every registered type, so the
/// list is put together from what Lince can see: common types, the types in the folders in view, and
/// the types declared by installed apps (see `InstalledTypeScanner`).
public enum FileTypeCatalog {
    // MARK: Building entries

    public static func entry(for type: UTType, group: TypeEntry.Group, name: String? = nil) -> TypeEntry? {
        guard !type.isDynamic else { return nil }
        var exts = type.tags[.filenameExtension] ?? []
        if let preferred = type.preferredFilenameExtension {
            exts.removeAll { $0 == preferred }
            exts.insert(preferred, at: 0)
        }
        return TypeEntry(match: .type(type.identifier),
                         name: name ?? type.localizedDescription ?? type.identifier,
                         extensions: exts.map { $0.lowercased() },
                         mimeTypes: type.tags[.mimeType] ?? [],
                         group: group)
    }

    public static func folders() -> TypeEntry {
        TypeEntry(match: .folders, name: "Folders", extensions: [], mimeTypes: [], group: .common)
    }

    private static let commonTypes: [(UTType?, String)] = [
        (.pdf, "PDF document"), (.image, "Images"), (.movie, "Video"), (.audio, "Audio"),
        (.plainText, "Plain text"), (UTType("net.daringfireball.markdown"), "Markdown document"),
        (.sourceCode, "Source code"), (.json, "JSON"), (.html, "HTML document"), (.rtf, "Rich text"),
        (.archive, "Archives"), (.diskImage, "Disk images"), (.spreadsheet, "Spreadsheets"),
        (.presentation, "Presentations"), (.application, "Applications"),
    ]

    /// Folders, then the usual suspects.
    public static func common() -> [TypeEntry] {
        [folders()] + commonTypes.compactMap { type, name in
            type.flatMap { entry(for: $0, group: .common, name: name) }
        }
    }

    /// The types of the items in view, most numerous first, with how many of each. A type macOS doesn't
    /// know is offered as its extension.
    public static func present(in items: [FileItem]) -> [TypeEntry] {
        var counts: [Match: Int] = [:]
        var entries: [Match: TypeEntry] = [:]
        for item in items where !item.isContainer && !item.pathExtension.isEmpty {
            let ext = item.pathExtension.lowercased()
            let type = KindResolver.type(for: item)
            let entry: TypeEntry?
            if let type, !type.isDynamic, type != .data {
                entry = Self.entry(for: type, group: .here)
            } else {
                entry = TypeEntry(match: .fileExtension(ext), name: "Files ending in .\(ext)", extensions: [ext],
                                  mimeTypes: [], group: .here)
            }
            guard let entry else { continue }
            counts[entry.match, default: 0] += 1
            entries[entry.match] = entry
        }
        return entries.values
            .map { var e = $0; e.count = counts[e.match]; return e }
            .sorted { ($0.count ?? 0, $1.name) > ($1.count ?? 0, $0.name) }
    }

    // MARK: Searching

    /// Entries whose name, identifier, extension or MIME type contains the query. Typing a MIME type or a
    /// dotted extension works too. With no match, a query that looks like an extension offers that.
    public static func search(_ query: String, in entries: [TypeEntry]) -> [TypeEntry] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return entries }
        let bare = q.hasPrefix(".") ? String(q.dropFirst()) : q
        var hits = entries.filter { entry in
            if entry.name.lowercased().contains(q) { return true }
            if case .type(let id) = entry.match, id.lowercased().contains(q) { return true }
            if entry.extensions.contains(where: { $0 == bare || $0.hasPrefix(bare) }) { return true }
            return entry.mimeTypes.contains { $0.lowercased().contains(q) }
        }
        if q.contains("/"), let type = UTType(mimeType: q), let entry = entry(for: type, group: .all),
           !hits.contains(where: { $0.match == entry.match }) {
            hits.insert(entry, at: 0)
        }
        if hits.isEmpty, bare.range(of: #"^[a-z0-9_+-]{1,16}$"#, options: .regularExpression) != nil {
            hits = [TypeEntry(match: .fileExtension(bare), name: "Files ending in .\(bare)", extensions: [bare],
                              mimeTypes: [], group: .all)]
        }
        return hits
    }

    /// Several sources in one list: no entry twice (the first source wins), ordered by group, then name.
    public static func merged(_ lists: [TypeEntry]...) -> [TypeEntry] {
        var seen = Set<Match>()
        var result: [TypeEntry] = []
        for entry in lists.joined() where seen.insert(entry.match).inserted { result.append(entry) }
        return result.sorted { ($0.group, $0.name.lowercased()) < ($1.group, $1.name.lowercased()) }
    }

    // MARK: Choose a file

    /// The ways a sample file can be matched: its own type, the wider types it is built on, and its extension.
    /// Types too wide to be useful (`public.data` and friends) are left out.
    public static func choices(for url: URL) -> [TypeChoice] {
        let values = try? url.resourceValues(forKeys: [.contentTypeKey, .isDirectoryKey, .isPackageKey])
        if values?.isDirectory == true, values?.isPackage != true {
            return [TypeChoice(match: .folders, title: "All folders", detail: "Every folder, not packages")]
        }
        let ext = url.pathExtension.lowercased()
        var choices: [TypeChoice] = []
        if let type = values?.contentType ?? UTType(filenameExtension: ext), !type.isDynamic {
            let wide: Set<UTType> = [.item, .data, .content, .directory]
            let chain = ([type] + type.supertypes.sorted { $0.supertypes.count > $1.supertypes.count })
                .filter { !wide.contains($0) && !$0.isDynamic }
            for (i, t) in chain.enumerated() {
                let name = t.localizedDescription ?? t.identifier
                choices.append(TypeChoice(
                    match: .type(t.identifier),
                    title: i == 0 ? "All \(name) files" : "All \(name.lowercased())",
                    detail: i == 0 ? "The type \(t.identifier) and anything built on it. Recommended."
                                   : "The wider type \(t.identifier)."))
            }
        }
        if !ext.isEmpty {
            choices.append(TypeChoice(match: .fileExtension(ext), title: "Only files ending in .\(ext)",
                                      detail: "Matches the file name, whatever macOS thinks the type is."))
        }
        return choices
    }
}
