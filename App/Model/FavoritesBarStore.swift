import AppKit
import LinceCore
import Observation

/// One entry on the favorites bar: either a filesystem location (file or folder) or a
/// bookmark folder that groups other entries. Folders can nest.
struct BarNode: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    /// Location entries only.
    var path: String?
    var bookmark: Data?
    /// Non-nil for bookmark folders.
    var children: [BarNode]?
    /// Top-level entries only: shown in the group at the right end of the bar.
    var alignRight: Bool?

    var isRightAligned: Bool { alignRight == true }

    var isFolder: Bool { children != nil }

    /// Resolves through the bookmark so entries survive renames and moves.
    var url: URL? {
        guard let path else { return nil }
        if let bookmark {
            var stale = false
            if let u = try? URL(resolvingBookmarkData: bookmark, options: [.withoutUI], bookmarkDataIsStale: &stale) {
                return u
            }
        }
        return URL(fileURLWithPath: path)
    }

    static func location(_ url: URL) -> BarNode {
        BarNode(name: TabModel.displayName(url), path: url.path,
                bookmark: try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil))
    }

    static func folder(_ name: String) -> BarNode {
        BarNode(name: name, children: [])
    }
}

/// Where a drop or insertion lands on the bar.
enum BarPosition: Equatable {
    case before(UUID)
    case after(UUID)
    case into(UUID)
    case end
}

@Observable
final class FavoritesBarStore {
    private(set) var items: [BarNode]

    init() {
        items = AppStorageFiles.load([BarNode].self, from: "favorites-bar.json") ?? []
    }

    // MARK: Queries

    func node(_ id: UUID) -> BarNode? { Self.find(id, in: items) }

    /// Bookmark folders in tree order with their depth, for "Move To" menus.
    /// `excluding` leaves out that node and everything inside it.
    func folders(excluding id: UUID? = nil) -> [(node: BarNode, depth: Int)] {
        var out: [(BarNode, Int)] = []
        func walk(_ nodes: [BarNode], _ depth: Int) {
            for n in nodes where n.isFolder && n.id != id {
                out.append((n, depth))
                walk(n.children ?? [], depth + 1)
            }
        }
        walk(items, 0)
        return out.map { (node: $0.0, depth: $0.1) }
    }

    // MARK: Mutations

    func add(_ urls: [URL], at position: BarPosition = .end) {
        let nodes = urls.map(BarNode.location)
        guard !nodes.isEmpty else { return }
        insert(nodes, at: position)
        save()
    }

    @discardableResult
    func newFolder(named name: String, at position: BarPosition = .end) -> UUID {
        let folder = BarNode.folder(name)
        insert([folder], at: position)
        save()
        return folder.id
    }

    func rename(_ id: UUID, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        Self.update(id, in: &items) { $0.name = trimmed }
        save()
    }

    /// Moves a top-level entry to the other end of the bar: to the inner edge of the right
    /// group, or the end of the left group, so it lands next to where it was.
    func setAlignRight(_ id: UUID, _ right: Bool) {
        guard let i = items.firstIndex(where: { $0.id == id }), items[i].isRightAligned != right else { return }
        var node = items.remove(at: i)
        node.alignRight = right ? true : nil
        let index = right
            ? (items.firstIndex(where: \.isRightAligned) ?? items.endIndex)
            : (items.lastIndex(where: { !$0.isRightAligned }).map { $0 + 1 } ?? 0)
        items.insert(node, at: index)
        save()
    }

    func isTopLevel(_ id: UUID) -> Bool { items.contains { $0.id == id } }

    func remove(_ id: UUID) {
        _ = Self.remove(id, from: &items)
        save()
    }

    /// Moves an entry. Refuses to put a folder inside itself or one of its descendants.
    func move(_ id: UUID, to position: BarPosition) {
        guard let moving = node(id) else { return }
        let targetID: UUID? = switch position {
        case .before(let t), .after(let t), .into(let t): t
        case .end: nil
        }
        if let targetID {
            if targetID == id { return }
            if moving.isFolder, Self.find(targetID, in: moving.children ?? []) != nil { return }
        }
        guard let removed = Self.remove(id, from: &items) else { return }
        insert([removed], at: position)
        save()
    }

    // MARK: Tree helpers

    private func insert(_ nodes: [BarNode], at position: BarPosition) {
        // Entries take the side of the top-level entry they're dropped beside; anywhere else
        // (inside a folder, or the bar's empty space) they're left-aligned.
        var nodes = nodes
        var side: Bool?
        switch position {
        case .before(let t), .after(let t): side = items.first { $0.id == t }?.alignRight
        case .into, .end: side = nil
        }
        for i in nodes.indices { nodes[i].alignRight = side }
        switch position {
        case .end:
            // The end of the left group: the empty space between the two groups.
            let index = items.firstIndex(where: \.isRightAligned) ?? items.endIndex
            items.insert(contentsOf: nodes, at: index)
        case .into(let folder):
            if !Self.withChildren(of: folder, in: &items, { $0.append(contentsOf: nodes) }) {
                items.append(contentsOf: nodes)
            }
        case .before(let target), .after(let target):
            let offset = position == .before(target) ? 0 : 1
            if !Self.insertBeside(target, offset: offset, nodes, in: &items) {
                items.append(contentsOf: nodes)
            }
        }
    }

    private static func find(_ id: UUID, in nodes: [BarNode]) -> BarNode? {
        for n in nodes {
            if n.id == id { return n }
            if let found = find(id, in: n.children ?? []) { return found }
        }
        return nil
    }

    private static func update(_ id: UUID, in nodes: inout [BarNode], _ body: (inout BarNode) -> Void) {
        for i in nodes.indices {
            if nodes[i].id == id { body(&nodes[i]); return }
            if nodes[i].children != nil { update(id, in: &nodes[i].children!, body) }
        }
    }

    private static func remove(_ id: UUID, from nodes: inout [BarNode]) -> BarNode? {
        if let i = nodes.firstIndex(where: { $0.id == id }) { return nodes.remove(at: i) }
        for i in nodes.indices where nodes[i].children != nil {
            if let r = remove(id, from: &nodes[i].children!) { return r }
        }
        return nil
    }

    private static func withChildren(of folder: UUID, in nodes: inout [BarNode],
                                     _ body: (inout [BarNode]) -> Void) -> Bool {
        for i in nodes.indices where nodes[i].children != nil {
            if nodes[i].id == folder { body(&nodes[i].children!); return true }
            if withChildren(of: folder, in: &nodes[i].children!, body) { return true }
        }
        return false
    }

    private static func insertBeside(_ target: UUID, offset: Int, _ new: [BarNode], in nodes: inout [BarNode]) -> Bool {
        if let i = nodes.firstIndex(where: { $0.id == target }) {
            nodes.insert(contentsOf: new, at: i + offset)
            return true
        }
        for i in nodes.indices where nodes[i].children != nil {
            if insertBeside(target, offset: offset, new, in: &nodes[i].children!) { return true }
        }
        return false
    }

    private func save() { AppStorageFiles.save(items, to: "favorites-bar.json") }
}
