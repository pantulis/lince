import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Browser-style favorites bar, in the toolbar row. Entries are filesystem locations or bookmark
/// folders, which open as drop-down panels and can nest. Files and folders dropped on the bar
/// become entries. Entries can be dragged to reorder them, into folders, and back out again.
/// Folders spring open while something is dragged over them.
struct FavoritesBarView: View {
    @Environment(AppModel.self) private var app
    @Environment(WindowModel.self) private var window
    @State private var ui = BarUI()
    @State private var widths: [UUID: CGFloat] = [:]
    @State private var frames: [UUID: CGRect] = [:]
    @State private var barWidth: CGFloat = 0

    static let dragPrefix = "lince-bar-item:"

    var body: some View {
        @Bindable var ui = ui
        let store = app.favoritesBar
        let left = store.items.filter { !$0.isRightAligned }
        let right = store.items.filter(\.isRightAligned)
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 2) {
                ForEach(left) { node in
                    item(node)
                }
                if store.items.isEmpty {
                    Text("Drag folders or files here to add them")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .padding(.leading, 6)
                }
                // The gap between the left and right groups; drops here go to the end of the left group.
                Spacer(minLength: 40)
                    .overlay(alignment: .leading) {
                        if ui.indicator == .end, !store.items.isEmpty { InsertionMark(axis: .horizontal) }
                    }
                ForEach(right) { node in
                    item(node)
                }
            }
            .padding(.horizontal, 8)
            // Fill the bar so right-aligned entries sit at its right edge; scroll when they don't fit.
            .frame(minWidth: barWidth, alignment: .leading)
        }
        .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { barWidth = $0 }
        .frame(height: 28)
        .contentShape(Rectangle())
        .background(WindowReader { ui.hostWindow = $0 })
        .onAppear {
            if ui.panels == nil { ui.panels = BarFolderPanels(app: app, window: window, ui: ui) }
        }
        .onDisappear { ui.panels?.closeAll() }
        #if DEBUG
        .onReceive(NotificationCenter.default.publisher(for: .debugOpenBarFolder)) { note in
            guard app.activeWindow === window, let i = note.userInfo?["index"] as? Int else { return }
            if note.userInfo?["sub"] as? Bool == true {
                ui.panels?.debugOpenRow(i)
            } else if store.items.indices.contains(i) {
                openPanel(store.items[i], toggle: false)
            }
        }
        #endif
        .onDrop(of: [.fileURL, .plainText],
                delegate: BarDropDelegate(target: nil, container: .end, isFolder: false, length: 0,
                                          axis: .horizontal, store: store, ui: ui))
        .contextMenu {
            Button("New Folder…") { ui.askName("New Folder", "") { store.newFolder(named: $0) } }
            if let url = window.activeTab?.url {
                Button("Add Current Folder") { store.add([url]) }
            }
        }
        .alert(ui.prompt?.title ?? "", isPresented: Binding(get: { ui.prompt != nil }, set: { if !$0 { ui.prompt = nil } })) {
            TextField("Name", text: $ui.promptText)
            Button(ui.prompt?.confirm ?? "OK") {
                let text = ui.promptText.trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty { ui.prompt?.action(text) }
                ui.prompt = nil
            }
            Button("Cancel", role: .cancel) { ui.prompt = nil }
        }
        .confirmationDialog("Delete “\(ui.pendingDelete?.name ?? "")” and everything in it?",
                            isPresented: Binding(get: { ui.pendingDelete != nil }, set: { if !$0 { ui.pendingDelete = nil } })) {
            Button("Delete Folder", role: .destructive) {
                if let node = ui.pendingDelete { store.remove(node.id) }
                ui.pendingDelete = nil
            }
        } message: {
            Text("Only the favorites are removed. Files on disk are not touched.")
        }
    }

    // MARK: Items

    private func item(_ node: BarNode) -> some View {
        let store = app.favoritesBar
        let missing = !node.isFolder && !BarNodes.exists(node)
        let isOpen = ui.panels?.openIDs.first == node.id
        let highlighted = ui.indicator == .into(node.id) || isOpen
        return Button {
            if node.isFolder {
                openPanel(node, toggle: true)
            } else {
                ui.panels?.closeAll()
                window.openBarLocation(node, inNewTab: NSEvent.modifierFlags.contains(.command))
            }
        } label: {
            HStack(spacing: 4) {
                Image(nsImage: BarNodes.icon(for: node))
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
                .fill(highlighted ? Color.accentColor.opacity(0.35) : Color.primary.opacity(0.0001)))
            .contentShape(Rectangle())
            .opacity(missing ? 0.45 : 1)
            .fixedSize()
        }
        .buttonStyle(BarButtonStyle())
        .help(node.isFolder ? node.name : (node.url?.path ?? node.name) + (missing ? " (not found)" : ""))
        .accessibilityLabel(node.isFolder ? "\(node.name), folder" : node.name)
        .overlay(alignment: .leading) { if ui.indicator == .before(node.id) { InsertionMark(axis: .horizontal).offset(x: -2) } }
        .overlay(alignment: .trailing) { if ui.indicator == .after(node.id) { InsertionMark(axis: .horizontal).offset(x: 2) } }
        .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { frame in
            widths[node.id] = frame.width
            frames[node.id] = frame
        }
        .onHover { inside in
            // Like a menu bar: once a folder is open, hovering another folder switches to it.
            if inside, node.isFolder, let panels = ui.panels, panels.isOpen, !isOpen { openPanel(node, toggle: false) }
        }
        .onDrag { NSItemProvider(object: (Self.dragPrefix + node.id.uuidString) as NSString) }
        .onDrop(of: [.fileURL, .plainText],
                delegate: BarDropDelegate(target: node.id, container: .end, isFolder: node.isFolder,
                                          length: widths[node.id] ?? 80, axis: .horizontal, store: store, ui: ui,
                                          onSpring: node.isFolder ? { openPanel(node, toggle: false) } : nil))
        .contextMenu { BarItemMenu(node: node, app: app, window: window, ui: ui) }
    }

    private func openPanel(_ node: BarNode, toggle: Bool) {
        guard let window = ui.hostWindow, let frame = frames[node.id], let panels = ui.panels else { return }
        let anchor = BarFolderPanels.screenRect(frame, in: window)
        if toggle { panels.toggleFromBar(node.id, anchor: anchor) } else { panels.openFromBar(node.id, anchor: anchor) }
    }
}

// MARK: - Shared state

/// State shared by the bar and its folder panels: the drop indicator, spring-loading, and the
/// name prompt and delete confirmation (shown from the main window).
@Observable
final class BarUI {
    var indicator: BarPosition?
    var prompt: NamePrompt?
    var promptText = ""
    var pendingDelete: BarNode?
    var panels: BarFolderPanels?
    @ObservationIgnored weak var hostWindow: NSWindow?
    @ObservationIgnored private var springTask: Task<Void, Never>?
    @ObservationIgnored private var springTarget: UUID?

    func askName(_ title: String, _ initial: String, confirm: String = "Create",
                 action: @escaping (String) -> Void) {
        panels?.closeAll()
        promptText = initial
        prompt = NamePrompt(title: title, confirm: confirm, action: action)
    }

    func confirmDelete(_ node: BarNode) {
        panels?.closeAll()
        pendingDelete = node
    }

    /// Runs `action` once a drag has rested on folder `id` for a moment.
    func springLoad(_ id: UUID, _ action: @escaping () -> Void) {
        guard springTarget != id else { return }
        cancelSpring()
        springTarget = id
        springTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled, self?.springTarget == id else { return }
            self?.springTarget = nil
            action()
        }
    }

    func cancelSpring(_ id: UUID? = nil) {
        if let id, id != springTarget { return }
        springTask?.cancel()
        springTask = nil
        springTarget = nil
    }
}

struct NamePrompt {
    var title: String
    var confirm: String
    var action: (String) -> Void
}

// MARK: - Context menu

/// The context menu for an entry, on the bar or in a folder panel.
struct BarItemMenu: View {
    let node: BarNode
    let app: AppModel
    let window: WindowModel
    let ui: BarUI

    var body: some View {
        let store = app.favoritesBar
        if node.isFolder {
            Button("Open All in Tabs") { ui.panels?.closeAll(); window.openAllInTabs(node) }
                .disabled(BarNodes.directLocations(node).isEmpty)
            Button("New Folder Inside…") {
                ui.askName("New Folder", "") { store.newFolder(named: $0, at: .into(node.id)) }
            }
        } else if let url = node.url {
            Button("Open") { ui.panels?.closeAll(); window.openBarLocation(node, inNewTab: false) }
            Button("Open in New Tab") { ui.panels?.closeAll(); window.openBarLocation(node, inNewTab: true) }
            Button("Open in New Window") { ui.panels?.closeAll(); app.newWindow([url]) }
            Button("Show in Enclosing Folder") { ui.panels?.closeAll(); window.revealInLince(url) }
        }
        if store.isTopLevel(node.id) {
            Button(node.isRightAligned ? "Align Left" : "Align Right") {
                store.setAlignRight(node.id, !node.isRightAligned)
            }
        }
        Divider()
        // Only the name on the bar changes; the file or folder it points to keeps its name.
        let renameTitle = node.isFolder ? "Rename Bookmarks Folder" : "Rename Bookmark"
        Button(renameTitle + "…") { ui.askName(renameTitle, node.name, confirm: "Rename") { store.rename(node.id, to: $0) } }
        moveToMenu
        Button("New Folder…") { ui.askName("New Folder", "") { store.newFolder(named: $0, at: .after(node.id)) } }
        Divider()
        Button(node.isFolder ? "Delete Folder" : "Remove from Favorites Bar") {
            if node.isFolder, !(node.children ?? []).isEmpty { ui.confirmDelete(node) } else { store.remove(node.id) }
        }
    }

    private var moveToMenu: some View {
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
}

// MARK: - Small views

struct InsertionMark: View {
    enum Axis { case horizontal, vertical }
    let axis: Axis

    var body: some View {
        RoundedRectangle(cornerRadius: 1)
            .fill(Color.accentColor)
            .frame(width: axis == .horizontal ? 2 : nil, height: axis == .horizontal ? 18 : 2)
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

/// Reports the window a SwiftUI view lives in.
struct WindowReader: NSViewRepresentable {
    let onWindow: (NSWindow?) -> Void

    func makeNSView(context: Context) -> ReaderView {
        let view = ReaderView()
        view.onWindow = onWindow
        return view
    }

    func updateNSView(_ view: ReaderView, context: Context) {}

    final class ReaderView: NSView {
        var onWindow: ((NSWindow?) -> Void)?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            onWindow?(window)
        }
    }
}

// MARK: - Drop handling

/// Drops on an entry land before or after it (by halves along the axis); on a folder, the
/// middle half drops into the folder, and resting there springs the folder open. Drops on
/// empty space go to `container` (the end of the bar, or the end of a folder).
struct BarDropDelegate: DropDelegate {
    let target: UUID?
    let container: BarPosition
    let isFolder: Bool
    let length: CGFloat
    let axis: InsertionMark.Axis
    let store: FavoritesBarStore
    let ui: BarUI
    var onSpring: (() -> Void)?

    private func position(_ info: DropInfo) -> BarPosition {
        guard let target else { return container }
        let p = axis == .horizontal ? info.location.x : info.location.y
        if isFolder {
            if p < length * 0.25 { return .before(target) }
            if p > length * 0.75 { return .after(target) }
            return .into(target)
        }
        return p < length / 2 ? .before(target) : .after(target)
    }

    /// Files, or an entry being dragged from a bar. Other text, such as a tab, doesn't belong here.
    func validateDrop(info: DropInfo) -> Bool {
        let text = NSPasteboard(name: .drag).string(forType: .string)
        let ok = info.hasItemsConforming(to: [.fileURL]) || text?.hasPrefix(FavoritesBarView.dragPrefix) == true
        return ok
    }

    func dropEntered(info: DropInfo) { update(info) }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        update(info)
        return DropProposal(operation: info.hasItemsConforming(to: [.fileURL]) ? .copy : .move)
    }

    private func update(_ info: DropInfo) {
        let pos = position(info)
        if ui.indicator != pos {
            ui.indicator = pos
        }
        if case .into(let id) = pos, target == id, let onSpring {
            ui.springLoad(id, onSpring)
        } else if let target {
            ui.cancelSpring(target)
        }
    }

    func dropExited(info: DropInfo) {
        if let target {
            ui.cancelSpring(target)
            switch ui.indicator {
            case .before(target)?, .after(target)?, .into(target)?: ui.indicator = nil
            default: break
            }
        } else if ui.indicator == container {
            ui.indicator = nil
        }
    }

    private var name: String { target.flatMap { store.node($0)?.name } ?? "(empty space)" }

    func performDrop(info: DropInfo) -> Bool {
        let pos = position(info)
        ui.indicator = nil
        ui.cancelSpring()
        // Read the drag pasteboard directly: it's available synchronously during the drop,
        // whereas loading through the item providers never completed for drags within Lince.
        let pasteboard = NSPasteboard(name: .drag)
        if let text = pasteboard.string(forType: .string), text.hasPrefix(FavoritesBarView.dragPrefix) {
            guard let id = UUID(uuidString: String(text.dropFirst(FavoritesBarView.dragPrefix.count))) else { return false }
            store.move(id, to: pos)
            return true
        }
        let urls = (pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        guard !urls.isEmpty else { return false }
        store.add(urls, at: pos)
        return true
    }
}

// MARK: - Helpers

enum BarNodes {
    static func exists(_ node: BarNode) -> Bool {
        guard let url = node.url else { return false }
        return FileManager.default.fileExists(atPath: url.path)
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
