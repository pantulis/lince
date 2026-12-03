import AppKit
import LinceCore
import UniformTypeIdentifiers

/// Icon lookup: by type (cheap, cached) for ordinary files and folders, by path (async) for items
/// that can carry their own icon: packages (apps), special folders and volumes.
final class IconCache {
    static let shared = IconCache()

    private var byType: [String: NSImage] = [:]
    private let byPath = NSCache<NSString, NSImage>()
    private var pending: Set<String> = []
    private let queue = DispatchQueue(label: "lince.icons", qos: .userInitiated, attributes: .concurrent)
    private let specialFolders: Set<String>

    private init() {
        byPath.countLimit = 2000
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        var special: Set<String> = [home.path, "/Applications", "/System", "/Library", "/Users", "/Volumes"]
        for name in ["Desktop", "Documents", "Downloads", "Movies", "Music", "Pictures", "Public", "Library", "Applications"] {
            special.insert(home.appendingPathComponent(name).path)
        }
        special.insert(AppModel.iCloudDriveURL.path)
        specialFolders = special
    }

    /// Returns an icon now; if a better per-path icon is loading, `update` is called when it arrives.
    func icon(for item: FileItem, update: @escaping @MainActor (NSImage) -> Void) -> NSImage {
        let path = item.url.path
        if needsPathIcon(item) {
            if let cached = byPath.object(forKey: path as NSString) { return cached }
            if !pending.contains(path) {
                pending.insert(path)
                queue.async { [weak self] in
                    let image = NSWorkspace.shared.icon(forFile: path)
                    Task { @MainActor in
                        self?.byPath.setObject(image, forKey: path as NSString)
                        self?.pending.remove(path)
                        update(image)
                    }
                }
            }
        }
        return typeIcon(for: item)
    }

    private func needsPathIcon(_ item: FileItem) -> Bool {
        item.isPackage || (item.isContainer && specialFolders.contains(item.url.path)) ||
            item.url.path.hasPrefix("/Volumes/") && item.url.pathComponents.count == 3
    }

    func typeIcon(for item: FileItem) -> NSImage {
        let key: String
        let type: UTType
        if item.isSymlink {
            key = "symlink"
            type = .symbolicLink
        } else if item.isContainer {
            key = "folder"
            type = .folder
        } else {
            let t = KindResolver.type(for: item) ?? .data
            key = t.identifier
            type = t
        }
        if let cached = byType[key] { return cached }
        let image = NSWorkspace.shared.icon(for: type)
        byType[key] = image
        return image
    }

    func icon(forPath path: String) -> NSImage {
        if let cached = byPath.object(forKey: path as NSString) { return cached }
        let image = NSWorkspace.shared.icon(forFile: path)
        byPath.setObject(image, forKey: path as NSString)
        return image
    }
}
