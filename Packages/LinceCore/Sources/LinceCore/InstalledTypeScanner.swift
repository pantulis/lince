import Foundation
import UniformTypeIdentifiers

/// Reads the file types that installed apps declare in their Info.plist (`UTExportedTypeDeclarations`,
/// `UTImportedTypeDeclarations` and the types in `CFBundleDocumentTypes`). Together with the types macOS
/// ships with, this is what the type picker lists under "All types".
public enum InstalledTypeScanner {
    public static let defaultFolders: [URL] = [
        URL(fileURLWithPath: "/Applications"),
        URL(fileURLWithPath: "/System/Applications"),
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications"),
    ]

    /// Every type found in the apps directly inside `folders` (and one folder level down, for
    /// `/Applications/Utilities` and vendor folders). Slow: call it off the main thread.
    public static func scan(folders: [URL] = defaultFolders) -> [TypeEntry] {
        var found: [TypeEntry] = []
        for app in appBundles(in: folders) {
            found += entries(inBundle: app)
        }
        return FileTypeCatalog.merged(found)
            .map { var e = $0; e.group = .all; return e }
    }

    static func appBundles(in folders: [URL]) -> [URL] {
        let fm = FileManager.default
        var apps: [URL] = []
        for folder in folders {
            guard let items = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey]) else { continue }
            for item in items {
                if item.pathExtension == "app" {
                    apps.append(item)
                } else if (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true,
                          let inner = try? fm.contentsOfDirectory(at: item, includingPropertiesForKeys: nil) {
                    apps += inner.filter { $0.pathExtension == "app" }
                }
            }
        }
        return apps
    }

    /// The types one app declares or says it opens.
    public static func entries(inBundle app: URL) -> [TypeEntry] {
        let plist = app.appendingPathComponent("Contents/Info.plist")
        guard let data = try? Data(contentsOf: plist),
              let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { return [] }
        return entries(fromInfo: info)
    }

    public static func entries(fromInfo info: [String: Any]) -> [TypeEntry] {
        var result: [TypeEntry] = []
        var identifiers = Set<String>()

        for key in ["UTExportedTypeDeclarations", "UTImportedTypeDeclarations"] {
            for declaration in info[key] as? [[String: Any]] ?? [] {
                guard let id = declaration["UTTypeIdentifier"] as? String, !id.hasPrefix("dyn.") else { continue }
                identifiers.insert(id)
                if let type = UTType(id), !type.isDynamic, type.isDeclared,
                   let entry = FileTypeCatalog.entry(for: type, group: .all) {
                    result.append(entry)
                } else {
                    // Not (yet) known to the system: use what the app says.
                    let tags = declaration["UTTypeTagSpecification"] as? [String: Any] ?? [:]
                    result.append(TypeEntry(
                        match: .type(id),
                        name: declaration["UTTypeDescription"] as? String ?? id,
                        extensions: strings(tags["public.filename-extension"]).map { $0.lowercased() },
                        mimeTypes: strings(tags["public.mime-type"]),
                        group: .all))
                }
            }
        }
        for document in info["CFBundleDocumentTypes"] as? [[String: Any]] ?? [] {
            for id in document["LSItemContentTypes"] as? [String] ?? [] where !identifiers.contains(id) {
                identifiers.insert(id)
                if let type = UTType(id), !type.isDynamic, let entry = FileTypeCatalog.entry(for: type, group: .all) {
                    result.append(entry)
                }
            }
        }
        return result
    }

    private static func strings(_ value: Any?) -> [String] {
        if let s = value as? String { return [s] }
        return value as? [String] ?? []
    }
}
