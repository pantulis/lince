import AppKit
import LinceCore
import Observation

struct Favorite: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var path: String
    var bookmark: Data?

    /// Resolves through the bookmark so favorites survive renames and moves.
    var url: URL {
        if let bookmark {
            var stale = false
            if let u = try? URL(resolvingBookmarkData: bookmark, options: [.withoutUI], bookmarkDataIsStale: &stale) {
                return u
            }
        }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    var symbol: String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        switch url.path {
        case home: return "house"
        case home + "/Desktop": return "menubar.dock.rectangle"
        case home + "/Documents": return "doc"
        case home + "/Downloads": return "arrow.down.circle"
        case "/Applications": return "square.grid.3x3"
        case AppModel.iCloudDriveURL.path: return "icloud"
        default: return "folder"
        }
    }

    static func make(_ url: URL, name: String? = nil) -> Favorite {
        Favorite(name: name ?? TabModel.displayName(url), path: url.path,
                 bookmark: try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil))
    }
}

@Observable
final class FavoritesStore {
    private(set) var items: [Favorite]

    init() {
        if let saved = AppStorageFiles.load([Favorite].self, from: "favorites.json") {
            items = saved
        } else {
            let home = FileManager.default.homeDirectoryForCurrentUser
            var defaults = [
                Favorite.make(home),
                Favorite.make(home.appendingPathComponent("Desktop")),
                Favorite.make(home.appendingPathComponent("Documents")),
                Favorite.make(home.appendingPathComponent("Downloads")),
                Favorite.make(URL(fileURLWithPath: "/Applications")),
            ]
            if FileManager.default.fileExists(atPath: AppModel.iCloudDriveURL.path) {
                defaults.append(Favorite.make(AppModel.iCloudDriveURL, name: "iCloud Drive"))
            }
            items = defaults
        }
    }

    func add(_ url: URL, at index: Int? = nil) {
        guard !items.contains(where: { $0.url.standardizedFileURL == url.standardizedFileURL }) else { return }
        let fav = Favorite.make(url)
        if let index, index <= items.count { items.insert(fav, at: index) } else { items.append(fav) }
        save()
    }

    func remove(_ fav: Favorite) {
        items.removeAll { $0.id == fav.id }
        save()
    }

    func move(from source: IndexSet, to destination: Int) {
        items.move(fromOffsets: source, toOffset: destination)
        save()
    }

    private func save() { AppStorageFiles.save(items, to: "favorites.json") }
}
