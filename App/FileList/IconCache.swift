import AppKit
import QuickLookThumbnailing
import LinceCore
import UniformTypeIdentifiers

/// Icon lookup: by type (cheap, cached) for ordinary files and folders, by path (async) for items
/// that can carry their own icon: packages (apps), special folders, volumes, and aliases and
/// links, whose icon is the original's with an arrow on it.
final class IconCache {
    static let shared = IconCache()

    private var byType: [String: NSImage] = [:]
    private let byPath = NSCache<NSString, NSImage>()
    private var pending: Set<String> = []
    private let thumbnails = NSCache<NSString, NSImage>()
    /// Thumbnail requests in flight, and files that have no thumbnail (so they aren't asked again).
    private var pendingThumbnails: Set<String> = []
    private var noThumbnail: Set<String> = []
    private let queue = DispatchQueue(label: "lince.icons", qos: .userInitiated, attributes: .concurrent)
    private let specialFolders: Set<String>

    private init() {
        byPath.countLimit = 2000
        thumbnails.countLimit = 1000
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
                let url = item.url
                let isLink = item.isAlias || item.isSymlink
                queue.async { [weak self] in
                    let image = isLink ? AliasIcon.image(for: url) : NSWorkspace.shared.icon(forFile: path)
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

    /// A Quick Look thumbnail for an image, document or other previewable file, if one is cached.
    /// Otherwise starts making it (off the main thread) and returns nil; `update` gets it when
    /// it's ready. Folders, packages and links keep their icons, and so do files Quick Look has
    /// no real thumbnail for.
    func thumbnail(for item: FileItem, pointSize: CGFloat, scale: CGFloat,
                   update: @escaping @MainActor (NSImage) -> Void) -> NSImage? {
        guard !item.isContainer, !item.isPackage, !item.isSymlink, !item.isAlias else { return nil }
        let stamp = item.modified?.timeIntervalSinceReferenceDate ?? 0
        let key = "\(item.url.path)|\(stamp)|\(Int(pointSize * scale))"
        if let cached = thumbnails.object(forKey: key as NSString) { return cached }
        guard !noThumbnail.contains(key), !pendingThumbnails.contains(key) else { return nil }
        pendingThumbnails.insert(key)
        let request = QLThumbnailGenerator.Request(fileAt: item.url, size: CGSize(width: pointSize, height: pointSize),
                                                   scale: scale, representationTypes: .thumbnail)
        QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { [weak self] representation, _ in
            let image = representation?.nsImage
            Task { @MainActor in
                guard let self else { return }
                self.pendingThumbnails.remove(key)
                if let image {
                    self.thumbnails.setObject(image, forKey: key as NSString)
                    update(image)
                } else {
                    self.noThumbnail.insert(key)
                }
            }
        }
        return nil
    }

    private func needsPathIcon(_ item: FileItem) -> Bool {
        item.isAlias || item.isSymlink || item.isPackage || (item.isContainer && specialFolders.contains(item.url.path)) ||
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
