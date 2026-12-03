import Foundation
import Synchronization
import UniformTypeIdentifiers

/// Resolves the human-readable "Kind" of a file from its extension, cached and thread-safe.
public enum KindResolver {
    private static let cache = Mutex<[String: String]>([:])

    public static func kind(for item: FileItem) -> String {
        if item.isSymlink { return "Alias" }
        if item.isContainer { return "Folder" }
        let ext = item.pathExtension.lowercased()
        let key = (item.isDirectory ? "d:" : "f:") + ext
        if let k = cache.withLock({ $0[key] }) { return k }
        let type: UTType?
        if ext.isEmpty {
            type = item.isDirectory ? .folder : .data
        } else {
            type = UTType(filenameExtension: ext, conformingTo: item.isDirectory ? .directory : .data)
        }
        var result = type?.localizedDescription ?? "Document"
        if ext.isEmpty && !item.isDirectory { result = "Document" }
        if type?.isDynamic == true { result = ext.isEmpty ? "Document" : "\(ext.uppercased()) file" }
        cache.withLock { $0[key] = result }
        return result
    }

    public static func type(for item: FileItem) -> UTType? {
        if item.isContainer { return .folder }
        let ext = item.pathExtension
        guard !ext.isEmpty else { return .data }
        return UTType(filenameExtension: ext, conformingTo: item.isDirectory ? .directory : .data)
    }
}
