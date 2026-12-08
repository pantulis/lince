import AppKit
import SwiftUI

/// The drop-down panels that show a bookmark folder's contents, cascading to the right for
/// subfolders. Unlike an NSMenu, the rows are drag sources and drop targets, so entries can
/// be reordered inside folders, moved between folders, and dragged back out to the bar.
///
/// Panels close on a click outside them, Escape, or when Lince stops being the active app.
@Observable
final class BarFolderPanels {
    /// Open folders, outermost first.
    private(set) var openIDs: [UUID] = []

    @ObservationIgnored private let app: AppModel
    @ObservationIgnored private unowned let window: WindowModel
    @ObservationIgnored private unowned let ui: BarUI
    @ObservationIgnored private var entries: [Entry] = []
    @ObservationIgnored private var monitors: [Any] = []
    @ObservationIgnored private var resignObserver: NSObjectProtocol?
    @ObservationIgnored private var lastClosed: (id: UUID, at: Date)?
    @ObservationIgnored private var hoverTask: Task<Void, Never>?

    private struct Entry {
        let folder: UUID
        let panel: FolderPanel
        /// Top-left corner, in screen coordinates.
        var topLeft: NSPoint
        /// For submenus: the row they cascade from, so they can flip to the left near the screen edge.
        var besideRow: NSRect?
    }

    init(app: AppModel, window: WindowModel, ui: BarUI) {
        self.app = app
        self.window = window
        self.ui = ui
    }

    var isOpen: Bool { !entries.isEmpty }

    // MARK: Opening

    /// Clicking a bar folder: opens it, or closes it when it's already open.
    func toggleFromBar(_ id: UUID, anchor: NSRect) {
        if openIDs.first == id { closeAll(); return }
        // The click that closed this folder's panel (mouse down outside) shouldn't reopen it on mouse up.
        if let last = lastClosed, last.id == id, Date().timeIntervalSince(last.at) < 1 {
            lastClosed = nil
            return
        }
        openFromBar(id, anchor: anchor)
    }

    func openFromBar(_ id: UUID, anchor: NSRect) {
        guard openIDs.first != id else { return }
        open(id, level: 0, topLeft: NSPoint(x: anchor.minX, y: anchor.minY - 3), besideRow: nil)
    }

    /// Opens subfolder `id` next to `row` (a row of the panel at `level - 1`).
    func openSubfolder(_ id: UUID, level: Int, row: NSRect) {
        if level < openIDs.count, openIDs[level] == id {
            close(from: level + 1)
            return
        }
        open(id, level: level, topLeft: NSPoint(x: row.maxX + 1, y: row.maxY + 6), besideRow: row)
    }

    private func open(_ id: UUID, level: Int, topLeft: NSPoint, besideRow: NSRect?) {
        close(from: level)
        let root = BarFolderListView(folderID: id, level: level, panels: self, ui: ui)
            .environment(app)
            .environment(window)
        let host = NSHostingView(rootView: root)
        host.sizingOptions = []
        let panel = FolderPanel(content: host)
        let entry = Entry(folder: id, panel: panel, topLeft: topLeft, besideRow: besideRow)
        entries.append(entry)
        openIDs.append(id)
        place(entry, size: host.fittingSize)
        panel.orderFront(nil)
        installMonitors()
    }

    // MARK: Closing

    func close(from level: Int) {
        guard level < entries.count else { return }
        for entry in entries[level...] { entry.panel.orderOut(nil) }
        entries.removeSubrange(level...)
        openIDs.removeSubrange(level...)
        if entries.isEmpty { removeMonitors() }
    }

    func closeAll() {
        hoverTask?.cancel()
        close(from: 0)
    }

    // MARK: Rows

    /// The pointer rests on a row: open the row's subfolder, or close deeper panels.
    /// Waits a moment first, so moving the pointer diagonally toward an open submenu doesn't
    /// switch submenus on the rows it crosses.
    func hover(_ node: BarNode, level: Int, rowRect: CGRect) {
        hoverTask?.cancel()
        hoverTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(160))
            guard !Task.isCancelled else { return }
            self?.activate(node, level: level, rowRect: rowRect)
        }
    }

    /// A click on a row: act now.
    func activate(_ node: BarNode, level: Int, rowRect: CGRect) {
        hoverTask?.cancel()
        guard level < entries.count else { return }
        if node.isFolder {
            guard let row = screenRect(rowRect, level: level) else { return }
            openSubfolder(node.id, level: level + 1, row: row)
        } else {
            close(from: level + 1)
        }
    }

    func springOpen(_ node: BarNode, level: Int, rowRect: CGRect) {
        guard node.isFolder, let row = screenRect(rowRect, level: level) else { return }
        if level + 1 < openIDs.count, openIDs[level + 1] == node.id { return }
        openSubfolder(node.id, level: level + 1, row: row)
    }

    func isShowing(_ id: UUID, at level: Int) -> Bool {
        level < openIDs.count && openIDs[level] == id
    }

    #if DEBUG
    /// Opens the subfolder at row `index` of the innermost panel (screenshot scripts).
    func debugOpenRow(_ index: Int) {
        guard let last = entries.last, let folder = app.favoritesBar.node(last.folder),
              let children = folder.children, children.indices.contains(index), children[index].isFolder else { return }
        let f = last.panel.frame
        let row = NSRect(x: f.minX + 5, y: f.maxY - 5 - CGFloat(index + 1) * BarFolderListView.rowHeight,
                         width: f.width - 10, height: BarFolderListView.rowHeight)
        openSubfolder(children[index].id, level: entries.count, row: row)
    }
    #endif

    // MARK: Layout

    /// The panel at `level` reports its content size.
    func resize(_ level: Int, to size: CGSize) {
        guard level < entries.count, size.width > 0, size.height > 0 else { return }
        place(entries[level], size: size)
    }

    private func place(_ entry: Entry, size: CGSize) {
        var frame = NSRect(x: entry.topLeft.x, y: entry.topLeft.y - size.height, width: size.width, height: size.height)
        let screen = NSScreen.screens.first { $0.frame.contains(entry.topLeft) } ?? NSScreen.main
        if let visible = screen?.visibleFrame {
            if frame.maxX > visible.maxX {
                frame.origin.x = entry.besideRow.map { $0.minX - size.width - 1 } ?? (visible.maxX - size.width)
            }
            frame.origin.x = max(frame.origin.x, visible.minX)
            if frame.minY < visible.minY { frame.origin.y = visible.minY }
        }
        if entry.panel.frame != frame {
            entry.panel.setFrame(frame, display: true)
            entry.panel.invalidateShadow()
        }
    }

    /// Converts a SwiftUI global rect inside the panel at `level` to screen coordinates.
    private func screenRect(_ rect: CGRect, level: Int) -> NSRect? {
        guard level < entries.count else { return nil }
        return Self.screenRect(rect, in: entries[level].panel)
    }

    /// Converts a rect in a window's SwiftUI global space (top-left origin) to screen coordinates.
    static func screenRect(_ rect: CGRect, in window: NSWindow) -> NSRect {
        guard let content = window.contentView else { return rect }
        let y = content.isFlipped ? rect.minY : content.bounds.height - rect.maxY
        let inWindow = content.convert(NSRect(x: rect.minX, y: y, width: rect.width, height: rect.height), to: nil)
        return window.convertToScreen(inWindow)
    }

    // MARK: Event monitors

    private func installMonitors() {
        guard monitors.isEmpty else { return }
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        if let local = NSEvent.addLocalMonitorForEvents(matching: clicks, handler: { [weak self] event in
            guard let self else { return event }
            if !self.entries.contains(where: { $0.panel === event.window }) {
                if let first = self.openIDs.first { self.lastClosed = (first, Date()) }
                self.closeAll()
            }
            return event
        }) { monitors.append(local) }
        if let keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] event in
            guard let self, event.keyCode == 53 else { return event }   // Escape
            self.closeAll()
            return nil
        }) { monitors.append(keys) }
        if let global = NSEvent.addGlobalMonitorForEvents(matching: clicks, handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.closeAll() }
        }) { monitors.append(global) }
        resignObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.closeAll() }
        }
    }

    private func removeMonitors() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
        if let resignObserver { NotificationCenter.default.removeObserver(resignObserver) }
        resignObserver = nil
    }
}

/// A borderless panel that never takes focus, so the main window stays key while it's open.
final class FolderPanel: NSPanel {
    init(content: NSView) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 240, height: 100),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isFloatingPanel = true
        level = .popUpMenu
        hasShadow = true
        isOpaque = false
        backgroundColor = .clear
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        collectionBehavior = [.transient, .ignoresCycle, .fullScreenAuxiliary]
        contentView = content
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

// MARK: - Panel content

struct BarFolderListView: View {
    @Environment(AppModel.self) private var app
    @Environment(WindowModel.self) private var window
    let folderID: UUID
    let level: Int
    let panels: BarFolderPanels
    let ui: BarUI
    @State private var listHeight: CGFloat = 0

    static let rowHeight: CGFloat = 22
    static let width: CGFloat = 250

    private var maxListHeight: CGFloat {
        ((NSScreen.main?.visibleFrame.height ?? 800) - 120).clamped(to: 120...900)
    }

    var body: some View {
        let store = app.favoritesBar
        let folder = store.node(folderID)
        let children = folder?.children ?? []
        VStack(spacing: 0) {
            ScrollView(.vertical) {
                VStack(spacing: 0) {
                    ForEach(children) { child in
                        BarFolderRow(node: child, folderID: folderID, level: level, panels: panels, ui: ui)
                    }
                    if children.isEmpty {
                        Text("Empty — drop items here")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, minHeight: Self.rowHeight, alignment: .leading)
                            .padding(.horizontal, 8)
                    }
                }
                .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { listHeight = $0 }
            }
            .scrollIndicators(.automatic)
            .frame(height: min(max(listHeight, Self.rowHeight), maxListHeight))

            Divider().padding(.vertical, 4)

            PanelActionRow(title: "Open All in Tabs",
                           enabled: folder.map { !BarNodes.directLocations($0).isEmpty } ?? false) {
                panels.closeAll()
                if let folder { window.openAllInTabs(folder) }
            }
            PanelActionRow(title: "New Folder Inside…", enabled: folder != nil) {
                ui.askName("New Folder", "") { store.newFolder(named: $0, at: .into(folderID)) }
            }
        }
        .padding(5)
        .frame(width: Self.width)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Color.primary.opacity(0.12)))
        .onDrop(of: [.fileURL, .plainText],
                delegate: BarDropDelegate(target: nil, container: .into(folderID), isFolder: false, length: 0,
                                          axis: .vertical, store: store, ui: ui))
        .fixedSize()
        .onGeometryChange(for: CGSize.self, of: { $0.size }) { panels.resize(level, to: $0) }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onChange(of: folder == nil) { _, gone in
            if gone { panels.close(from: level) }
        }
    }
}

private struct BarFolderRow: View {
    @Environment(AppModel.self) private var app
    @Environment(WindowModel.self) private var window
    let node: BarNode
    let folderID: UUID
    let level: Int
    let panels: BarFolderPanels
    let ui: BarUI
    @State private var hovering = false
    @State private var frame: CGRect = .zero

    var body: some View {
        let store = app.favoritesBar
        let missing = !node.isFolder && !BarNodes.exists(node)
        let highlighted = hovering || ui.indicator == .into(node.id) || panels.isShowing(node.id, at: level + 1)
        HStack(spacing: 6) {
            Image(nsImage: BarNodes.icon(for: node))
                .resizable()
                .frame(width: 16, height: 16)
            Text(node.name)
                .font(.system(size: 13))
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 4)
            if node.isFolder {
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(highlighted ? .white : .secondary)
            }
        }
        .foregroundStyle(highlighted ? .white : .primary)
        .opacity(missing ? 0.5 : 1)
        .padding(.horizontal, 8)
        .frame(height: BarFolderListView.rowHeight)
        .background(RoundedRectangle(cornerRadius: 4).fill(highlighted ? Color.accentColor : .clear))
        .overlay(alignment: .top) {
            if ui.indicator == .before(node.id) { InsertionMark(axis: .vertical).offset(y: -1) }
        }
        .overlay(alignment: .bottom) {
            if ui.indicator == .after(node.id) { InsertionMark(axis: .vertical).offset(y: 1) }
        }
        .contentShape(Rectangle())
        .help(node.isFolder ? node.name : (node.url?.path ?? node.name) + (missing ? " (not found)" : ""))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(node.isFolder ? "\(node.name), folder" : node.name)
        .accessibilityAddTraits(.isButton)
        .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { frame = $0 }
        .onHover { inside in
            hovering = inside
            if inside { panels.hover(node, level: level, rowRect: frame) }
        }
        .onTapGesture {
            if node.isFolder {
                panels.activate(node, level: level, rowRect: frame)
            } else {
                panels.closeAll()
                window.openBarLocation(node, inNewTab: NSEvent.modifierFlags.contains(.command))
            }
        }
        .onDrag { NSItemProvider(object: (FavoritesBarView.dragPrefix + node.id.uuidString) as NSString) }
        .onDrop(of: [.fileURL, .plainText],
                delegate: BarDropDelegate(target: node.id, container: .into(folderID), isFolder: node.isFolder,
                                          length: BarFolderListView.rowHeight, axis: .vertical, store: store, ui: ui,
                                          onSpring: node.isFolder ? { panels.springOpen(node, level: level, rowRect: frame) } : nil))
        .contextMenu { BarItemMenu(node: node, app: app, window: window, ui: ui) }
    }
}

private struct PanelActionRow: View {
    let title: String
    let enabled: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        let lit = hovering && enabled
        Text(title)
            .font(.system(size: 13))
            .foregroundStyle(lit ? .white : enabled ? .primary : .secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 8)
            .frame(height: BarFolderListView.rowHeight)
            .background(RoundedRectangle(cornerRadius: 4).fill(lit ? Color.accentColor : .clear))
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
            .onTapGesture { if enabled { action() } }
            .accessibilityAddTraits(.isButton)
    }
}

private extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self { min(max(self, range.lowerBound), range.upperBound) }
}
