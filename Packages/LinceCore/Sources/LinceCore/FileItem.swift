import Foundation
import UniformTypeIdentifiers

/// Stable identity of a file system object: (volume, inode). Survives renames and moves within a volume.
public struct FileID: Hashable, Sendable, Codable, CustomStringConvertible {
    public let fsid: UInt64
    public let inode: UInt64

    public init(fsid: UInt64, inode: UInt64) {
        self.fsid = fsid
        self.inode = inode
    }

    public var description: String { "\(fsid):\(inode)" }
}

/// iCloud Drive / File Provider state of an item.
public enum CloudStatus: Sendable, Hashable {
    case current
    case notDownloaded
    case downloading(Double?)
    case uploading
    case error(String)

    public var label: String {
        switch self {
        case .current: "Downloaded"
        case .notDownloaded: "In iCloud (not downloaded)"
        case .downloading(let p): p.map { "Downloading… \(Int($0))%" } ?? "Downloading…"
        case .uploading: "Uploading…"
        case .error(let m): "Sync error: \(m)"
        }
    }
}

public struct FileItem: Identifiable, Hashable, Sendable {
    public var id: FileID
    public var url: URL
    public var name: String
    public var isDirectory: Bool
    public var isPackage: Bool
    public var isSymlink: Bool
    /// A Finder alias (a symbolic link isn't one).
    public var isAlias: Bool
    public var isHidden: Bool
    /// Logical size for files. `nil` for directories.
    public var size: Int64?
    public var allocatedSize: Int64?
    /// Number of entries for directories (when the file system reports it).
    public var entryCount: Int?
    public var created: Date?
    public var modified: Date?
    public var added: Date?

    public init(id: FileID, url: URL, name: String, isDirectory: Bool, isPackage: Bool, isSymlink: Bool,
                isHidden: Bool, size: Int64?, allocatedSize: Int64?, entryCount: Int?,
                created: Date?, modified: Date?, added: Date?, isAlias: Bool = false) {
        self.id = id
        self.url = url
        self.name = name
        self.isDirectory = isDirectory
        self.isPackage = isPackage
        self.isSymlink = isSymlink
        self.isAlias = isAlias
        self.isHidden = isHidden
        self.size = size
        self.allocatedSize = allocatedSize
        self.entryCount = entryCount
        self.created = created
        self.modified = modified
        self.added = added
    }

    /// A directory the user can browse into (packages such as .app behave as files).
    public var isContainer: Bool { isDirectory && !isPackage }

    public var pathExtension: String { (name as NSString).pathExtension }

    /// Name without extension (used when extensions are hidden).
    public var displayName: String {
        let ext = pathExtension
        guard !ext.isEmpty, !isContainer, !name.hasPrefix(".") || name.dropFirst().contains(".") else { return name }
        return (name as NSString).deletingPathExtension
    }

    /// True when the content differs in a way the list should redraw.
    public func differsVisibly(from other: FileItem) -> Bool {
        name != other.name || size != other.size || modified != other.modified ||
            isHidden != other.isHidden || isAlias != other.isAlias || entryCount != other.entryCount || added != other.added
    }

    /// Builds an item for a single URL (search results, refreshes). Does not follow symlinks.
    public init(url: URL) throws {
        var st = stat()
        guard lstat(url.path, &st) == 0 else {
            throw LinceError.posix(errno, url)
        }
        let keys: Set<URLResourceKey> = [.isPackageKey, .isHiddenKey, .totalFileSizeKey, .totalFileAllocatedSizeKey,
                                         .creationDateKey, .contentModificationDateKey, .addedToDirectoryDateKey,
                                         .isAliasFileKey]
        let values = try? url.resourceValues(forKeys: keys)
        let mode = st.st_mode & S_IFMT
        let isDir = mode == S_IFDIR
        self.id = FileID(fsid: UInt64(UInt32(bitPattern: st.st_dev)), inode: UInt64(st.st_ino))
        self.url = url
        self.name = url.lastPathComponent
        self.isDirectory = isDir
        self.isSymlink = mode == S_IFLNK
        // The resource value is also true for symbolic links.
        self.isAlias = mode == S_IFREG && (values?.isAliasFile ?? false)
        self.isPackage = isDir && (values?.isPackage ?? false)
        self.isHidden = name.hasPrefix(".") || (st.st_flags & UInt32(UF_HIDDEN)) != 0
        self.size = isDir ? nil : Int64(values?.totalFileSize ?? Int(st.st_size))
        self.allocatedSize = values?.totalFileAllocatedSize.map(Int64.init)
        self.entryCount = nil
        self.created = values?.creationDate
        self.modified = values?.contentModificationDate
        self.added = values?.addedToDirectoryDate
    }
}

public enum LinceError: Error, LocalizedError, Sendable {
    case posix(Int32, URL)
    case timedOut(URL)
    case cancelled
    case invalidName(String)
    case alreadyExists(URL)
    case message(String)

    public var errorDescription: String? {
        switch self {
        case .posix(let code, let url):
            if code == EACCES || code == EPERM {
                return "You don't have permission to see the contents of “\(url.lastPathComponent)”."
            }
            return "“\(url.lastPathComponent)”: \(String(cString: strerror(code)))"
        case .timedOut(let url): return "“\(url.lastPathComponent)” is not responding."
        case .cancelled: return "Cancelled."
        case .invalidName(let n): return "“\(n)” is not a valid name."
        case .alreadyExists(let url): return "An item named “\(url.lastPathComponent)” already exists."
        case .message(let m): return m
        }
    }

    public var isPermissionError: Bool {
        if case .posix(let c, _) = self { return c == EACCES || c == EPERM }
        return false
    }
}
