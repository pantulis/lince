import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Browser-style favorites bar under the toolbar. Entries are filesystem locations or bookmark
/// folders (which open as menus and can nest). Files and folders dropped on it become entries;
/// entries can be dragged to reorder them or into folders.
struct FavoritesBarView: View {
    @Environment(AppModel.self) private var app
    @State private var indicator: BarPosition?
    @State private var widths: [UUID: CGFloat] = [:]
    @State private var frames: [UUID: CGRect] = [:]
    @State private var prompt: NamePrompt?
    @State private var promptText = ""
    @State private var pendingDelete: BarNode?

    static let dragPrefix = "lince-bar-item:"

    var body: some View {
        let store = app.favoritesBar
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 2) {
                ForEach(store.items) { node in
                    item(node)
                }
                if store.items.isEmpty {
                    Text("Drag folders or files here to add them")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .padding(.leading, 6)
                }
                Spacer(minLength: 40)
                    .overlay(alignment: .leading) {
                        if indicator == .end, !store.items.isEmpty { InsertionMark() }
                    }
            }
            .padding(.horizontal, 8)
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        }
        .frame(height: 28)
        .contentShape(Rectangle())
        .onDrop(of: [.fileURL, .plainText], delegate: BarDropDelegate(target: nil, isFolder: false, width: 0,
                                                                       store: store, indicator: $indicator))
        .contextMenu {
            Button("New Folder…") { askName("New Folder", "") { store.newFolder(named: $0) } }
            if let url = app.activeTab?.url {
                Button("Add Current Folder") { store.add([url]) }
            }
        }
        .alert(prompt?.title ?? "", isPresented: Binding(get: { prompt != nil }, set: { if !$0 { prompt = nil } })) {
            TextField("Name", text: $promptText)
            Button(prompt?.confirm ?? "OK") {
                let text = promptText.trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty { prompt?.action(text) }
                prompt = nil
            }
            Button("Cancel", role: .cancel) { prompt = nil }
        }
        .confirmationDialog("Delete “\(pendingDelete?.name ?? "")” and everything in it?",
                            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } })) {
            Button("Delete Folder", role: .destructive) {
                if let node = pendingDelete { store.remove(node.id) }
                pendingDelete = nil
            }
        } message: {
            Text("Only the favorites are removed. Files on disk are not touched.")
        }
    }

    // MARK: Items

    private func item(_ node: BarNode) -> some View {
        let store = app.favoritesBar
        let missing = !node.isFolder && !exists(node)
        return Button {
            if node.isFolder {
                showFolderMenu(node)
            } else {
                app.openBarLocation(node, inNewTab: NSEvent.modifierFlags.contains(.command))
            }
        } label: {
            HStack(spacing: 4) {
                Image(nsImage: icon(for: node))
                    .resizable()
                    .frame(width: 16, height: 16)
                Text(node.name)
                    .font(.system(size: 12))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: 160)
                if node.isFolder {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: 5)
                .fill(indicator == .into(node.id) ? Color.accentColor.opacity(0.35) : Color.primary.opacity(0.0001)))
            .contentShape(Rectangle())
            .opacity(missing ? 0.45 : 1)
        }
        .buttonStyle(BarButtonStyle())
        .help(node.isFolder ? node.name : (node.url?.path ?? node.name) + (missing ? " (not found)" : ""))
        .accessibilityLabel(node.isFolder ? "\(node.name), folder" : node.name)
        .overlay(alignment: .leading) { if indicator == .before(node.id) { InsertionMark().offset(x: -2) } }
        .overlay(alignment: .trailing) { if indicator == .after(node.id) { InsertionMark().offset(x: 2) } }
        .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { frame in
            widths[node.id] = frame.width
            frames[node.id] = frame
        }
        .onDrag { NSItemProvider(object: (Self.dragPrefix + node.id.uuidString) as NSString) }
        .onDrop(of: [.fileURL, .plainText], delegate: BarDropDelegate(target: node.id, isFolder: node.isFolder,
                                                                       width: widths[node.id] ?? 80,
                                                                       store: store, indicator: $indicator))
        .contextMenu { contextMenu(for: node) }
    }

    @ViewBuilder
    private func contextMenu(for node: BarNode) -> some View {
        let store = app.favoritesBar
        if node.isFolder {
            Button("Open All in Tabs") { app.openAllInTabs(node) }
                .disabled(BarMenuBuilder.directLocations(node).isEmpty)
            Button("New Folder Inside…") {
                askName("New Folder", "") { store.newFolder(named: $0, at: .into(node.id)) }
            }
        } else if let url = node.url {
            Button("Open") { app.openBarLocation(node, inNewTab: false) }
            Button("Open in New Tab") { app.openBarLocation(node, inNewTab: true) }
            Button("Show in Enclosing Folder") { app.revealInLince(url) }
        }
        Divider()
        Button("Rename…") { askName("Rename", node.name, confirm: "Rename") { store.rename(node.id, to: $0) } }
        moveToMenu(node)
        Button("New Folder…") { askName("New Folder", "") { store.newFolder(named: $0, at: .after(node.id)) } }
        Divider()
        Button(node.isFolder ? "Delete Folder" : "Remove from Favorites Bar") {
            if node.isFolder, !(node.children ?? []).isEmpty { pendingDelete = node } else { store.remove(node.id) }
        }
    }

    private func moveToMenu(_ node: BarNode) -> some View {
        let store = app.favoritesBar
        let folders = store.folders(excluding: node.id)
        return Menu("Move To") {
            Button("Favorites Bar") { store.move(node.id, to: .end) }
            if !folders.isEmpty { Divider() }
            ForEach(folders, id: \.node.id) { entry in
                Button(String(repeating: "    ", count: entry.depth) + entry.node.name) {
                    store.move(node.id, to: .into(entry.node.id))
                }
            }
        }
    }

    // MARK: Folder menu

    private func showFolderMenu(_ node: BarNode) {
        guard let window = NSApp.keyWindow ?? NSApp.mainWindow, let view = window.contentView,
              let frame = frames[node.id] else { return }
        let menu = BarMenuBuilder(app: app) { title, initial, action in
            askName(title, initial, action: action)
        }.menu(for: node)
        let y = view.isFlipped ? frame.maxY + 2 : view.bounds.height - frame.maxY - 2
        menu.popUp(positioning: nil, at: NSPoint(x: frame.minX, y: y), in: view)
    }

    // MARK: Helpers

    private func askName(_ title: String, _ initial: String, confirm: String = "Create",
                         action: @escaping (String) -> Void) {
        promptText = initial
        prompt = NamePrompt(title: title, confirm: confirm, action: action)
    }

    private func exists(_ node: BarNode) -> Bool {
        guard let url = node.url else { return false }
        return FileManager.default.fileExists(atPath: url.path)
    }

    private func icon(for node: BarNode) -> NSImage {
        BarMenuBuilder.icon(for: node)
    }
}

struct NamePrompt {
    var title: String
    var confirm: String
    var action: (String) -> Void
}

private struct InsertionMark: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 1)
            .fill(Color.accentColor)
            .frame(width: 2, height: 18)
    }
}

private struct BarButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(RoundedRectangle(cornerRadius: 5)
                .fill(Color.primary.opacity(configuration.isPressed ? 0.14 : 0)))
            .modifier(HoverHighlight())
    }
}

private struct HoverHighlight: ViewModifier {
    @State private var hovering = false
    func body(content: Content) -> some View {
        content
            .background(RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(hovering ? 0.07 : 0)))
            .onHover { hovering = $0 }
    }
}

// MARK: - Drop handling

/// Drops on an entry land before or after it (by horizontal half); on a folder, the middle
/// of the button drops into the folder. Drops on empty bar space append to the end.
struct BarDropDelegate: DropDelegate {
    let target: UUID?
    let isFolder: Bool
    let width: CGFloat
    let store: FavoritesBarStore
    @Binding var indicator: BarPosition?

    private func position(_ info: DropInfo) -> BarPosition {
        guard let target else { return .end }
        let x = info.location.x
        if isFolder {
            if x < width * 0.25 { return .before(target) }
            if x > width * 0.75 { return .after(target) }
            return .into(target)
        }
        return x < width / 2 ? .before(target) : .after(target)
    }

    func validateDrop(info: DropInfo) -> Bool {
        info.hasItemsConforming(to: [.fileURL]) || info.hasItemsConforming(to: [.plainText])
    }

    func dropEntered(info: DropInfo) { indicator = position(info) }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        indicator = position(info)
        return DropProposal(operation: info.hasItemsConforming(to: [.fileURL]) ? .copy : .move)
    }

    func dropExited(info: DropInfo) {
        if indicator == position(info) || target == nil { indicator = nil }
    }

    func performDrop(info: DropInfo) -> Bool {
        let pos = position(info)
        indicator = nil
        let store = store
        let fileProviders = info.itemProviders(for: [.fileURL])
        if !fileProviders.isEmpty {
            Task {
                var urls: [URL] = []
                for provider in fileProviders {
                    let url: URL? = await withCheckedContinuation { cont in
                        _ = provider.loadObject(ofClass: URL.self) { url, _ in cont.resume(returning: url) }
                    }
                    if let url { urls.append(url) }
                }
                store.add(urls, at: pos)
            }
            return true
        }
        guard let provider = info.itemProviders(for: [.plainText]).first else { return false }
        Task {
            let text: String? = await withCheckedContinuation { cont in
                _ = provider.loadObject(ofClass: String.self) { s, _ in cont.resume(returning: s) }
            }
            guard let text, text.hasPrefix(FavoritesBarView.dragPrefix),
                  let id = UUID(uuidString: String(text.dropFirst(FavoritesBarView.dragPrefix.count))) else { return }
            store.move(id, to: pos)
        }
        return true
    }
}

// MARK: - Folder menus (AppKit)

/// Builds the drop-down NSMenu for a bookmark folder, with nested submenus for subfolders.
struct BarMenuBuilder {
    let app: AppModel
    let askName: (String, String, @escaping (String) -> Void) -> Void

    func menu(for folder: BarNode) -> NSMenu {
        let menu = NSMenu(title: folder.name)
        menu.autoenablesItems = false
        let children = folder.children ?? []
        for child in children {
            let item = ClosureMenuItem.make(title: child.name) { [app] in
                if !child.isFolder { app.openBarLocation(child, inNewTab: NSEvent.modifierFlags.contains(.command)) }
            }
            item.image = Self.icon(for: child)
            if child.isFolder {
                item.submenu = self.menu(for: child)
            } else {
                item.toolTip = child.url?.path
            }
            menu.addItem(item)
        }
        if children.isEmpty {
            let empty = NSMenuItem(title: "Empty", action: nil, keyEquivalent: "")
            empty.isEnabled = false
            menu.addItem(empty)
        }
        menu.addItem(.separator())
        let openAll = ClosureMenuItem.make(title: "Open All in Tabs") { [app] in app.openAllInTabs(folder) }
        openAll.isEnabled = !Self.directLocations(folder).isEmpty
        menu.addItem(openAll)
        let store = app.favoritesBar
        menu.addItem(ClosureMenuItem.make(title: "New Folder Inside…") {
            askName("New Folder", "") { store.newFolder(named: $0, at: .into(folder.id)) }
        })
        return menu
    }

    /// Folder locations directly inside a bookmark folder (not nested ones).
    static func directLocations(_ folder: BarNode) -> [URL] {
        (folder.children ?? []).compactMap { node in
            guard !node.isFolder, let url = node.url else { return nil }
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue,
                  !NSWorkspace.shared.isFilePackage(atPath: url.path) else { return nil }
            return url
        }
    }

    static func icon(for node: BarNode) -> NSImage {
        let image: NSImage
        if node.isFolder {
            image = NSImage(systemSymbolName: "folder", accessibilityDescription: nil) ?? NSImage()
            image.isTemplate = true
        } else if let url = node.url, FileManager.default.fileExists(atPath: url.path) {
            image = NSWorkspace.shared.icon(forFile: url.path)
        } else {
            image = NSImage(systemSymbolName: "questionmark.folder", accessibilityDescription: "Not found") ?? NSImage()
        }
        image.size = NSSize(width: 16, height: 16)
        return image
    }
}

/// Builds menu items that run a closure. The target is kept alive by `representedObject`,
/// since `NSMenuItem.target` is weak.
enum ClosureMenuItem {
    static func make(title: String, handler: @escaping () -> Void) -> NSMenuItem {
        let action = MenuAction(handler)
        let item = NSMenuItem(title: title, action: #selector(MenuAction.fire), keyEquivalent: "")
        item.target = action
        item.representedObject = action
        return item
    }
}

final class MenuAction: NSObject {
    private let handler: () -> Void
    init(_ handler: @escaping () -> Void) { self.handler = handler }
    @objc func fire() { handler() }
}
