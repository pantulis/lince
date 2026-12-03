import Foundation

/// Reads iCloud Drive / File Provider status. Only reads metadata: never triggers a download.
public enum CloudStatusProvider {
    /// Whether this directory lives in a ubiquitous (iCloud / File Provider) container.
    public static func isCloudDirectory(_ url: URL) -> Bool {
        if let v = try? url.resourceValues(forKeys: [.isUbiquitousItemKey]), v.isUbiquitousItem == true {
            return true
        }
        // File Provider domains (Dropbox, Google Drive, OneDrive…) live under ~/Library/CloudStorage.
        return url.path.contains("/Library/CloudStorage/") || url.path.contains("/Library/Mobile Documents/")
    }

    public static func status(for url: URL) -> CloudStatus? {
        let keys: Set<URLResourceKey> = [
            .isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey, .ubiquitousItemIsDownloadingKey,
            .ubiquitousItemIsUploadingKey, .ubiquitousItemDownloadingErrorKey, .ubiquitousItemUploadingErrorKey,
            .ubiquitousItemIsUploadedKey,
        ]
        guard let v = try? url.resourceValues(forKeys: keys), v.isUbiquitousItem == true else { return nil }
        if let e = v.ubiquitousItemDownloadingError ?? v.ubiquitousItemUploadingError {
            return .error(e.localizedDescription)
        }
        if v.ubiquitousItemIsDownloading == true { return .downloading(nil) }
        if v.ubiquitousItemIsUploading == true { return .uploading }
        switch v.ubiquitousItemDownloadingStatus {
        case .current?, .downloaded?: return .current
        case .notDownloaded?: return .notDownloaded
        default: return .current
        }
    }

    /// Batch status lookup for a directory's items (call off the main thread).
    public static func statuses(for items: [FileItem]) -> [FileID: CloudStatus] {
        var result: [FileID: CloudStatus] = [:]
        for item in items {
            if let s = status(for: item.url) { result[item.id] = s }
        }
        return result
    }

    public static func download(_ url: URL) throws {
        try FileManager.default.startDownloadingUbiquitousItem(at: url)
    }

    public static func evict(_ url: URL) throws {
        try FileManager.default.evictUbiquitousItem(at: url)
    }
}
