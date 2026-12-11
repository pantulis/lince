import SwiftUI
import UniformTypeIdentifiers

/// Custom tab strip in the title bar row (traffic lights sit to its left).
struct TabStripView: View {
    @Environment(AppModel.self) private var app
    @Environment(WindowModel.self) private var window
    @State private var hovered: UUID?
    /// Tab being dragged over: a tab drag shows an insertion line, a file drag highlights the tab.
    @State private var dropTarget: UUID?
    @State private var fileDropTarget: UUID?
    @State private var spring = SpringLoader()

    static let dragPrefix = "lince-tab:"

    private var pointerOverTab: Bool { window.tabs.contains { $0.id == hovered } }

    var body: some View {
        if app.prefs.alwaysShowTabBar || window.tabs.count > 1 {
            strip
                // The bar can go away with the pointer still on a tab.
                .onDisappear { window.nsWindow?.isMovable = true }
        } else {
            titleRow
        }
    }

    /// In place of a hidden tab bar: room for the traffic lights, the folder's name, and a
    /// place to move the window by. Drops work as on the tab bar.
    private var titleRow: some View {
        Text(window.activeGroup?.title ?? "Lince")
            .font(.system(size: 13, weight: .semibold))
            .lineLimit(1)
            .truncationMode(.middle)
            .allowsHitTesting(false)
            .padding(.horizontal, 84)
            .frame(maxWidth: .infinity)
            .frame(height: 28)
            .background(WindowDragArea())
            .onDrop(of: [.fileURL, .plainText], delegate: StripDropDelegate(app: app, window: window))
    }

    private var strip: some View {
        HStack(spacing: 4) {
            Color.clear.frame(width: 76).background(WindowDragArea()) // traffic lights
            ForEach(window.tabs) { group in
                tabButton(group)
            }
            Button {
                window.newTabFromCurrent()
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 12, weight: .medium))
                    .frame(width: 26, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .help("New Tab (⌘T)")
            .accessibilityLabel("New tab")
            // Only empty space moves the window: behind a tab, it would take the tab's drag.
            Color.clear
                .frame(minWidth: 20, maxWidth: .infinity)
                .background(WindowDragArea())
                .layoutPriority(-1)
        }
        .padding(.horizontal, 8)
        .frame(height: 40)
        // The strip is in the title bar, where macOS moves the window on any drag, before the tab
        // sees it. So the window is immovable while the pointer is on a tab, and only then.
        .onChange(of: pointerOverTab) { window.nsWindow?.isMovable = !pointerOverTab }
        // Dropped on the strip itself (not on a tab): folders open in new tabs, a tab moves to the end.
        .onDrop(of: [.fileURL, .plainText], delegate: StripDropDelegate(app: app, window: window))
    }

    /// A window in a menu: the folder it's showing, and how many tabs it has if more than one.
    private static func menuTitle(_ window: WindowModel) -> String {
        guard let url = window.activeTab?.url else { return "Window" }
        let path = PathTitle.full(url)
        return window.tabs.count > 1 ? "\(path) (\(window.tabs.count) tabs)" : path
    }

    private func tabButton(_ group: WindowTab) -> some View {
        let tab = group.focused
        let selected = group.id == window.activeGroup?.id
        return HStack(spacing: 6) {
            if group.isSplit {
                Image(systemName: "rectangle.split.2x1")
                    .font(.system(size: 11))
                    .accessibilityLabel("Split tab")
            } else {
                Image(nsImage: IconCache.shared.icon(forPath: tab.url.path))
                    .resizable()
                    .frame(width: 14, height: 14)
            }
            Text(group.title)
                .font(.system(size: 12, weight: selected ? .semibold : .regular))
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 0)
            if hovered == group.id || selected, window.tabs.count > 1 {
                Button {
                    window.closeTab(group)
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                        .frame(width: 16, height: 16)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .accessibilityLabel("Close tab \(group.title)")
            }
        }
        .padding(.leading, 10)
        .padding(.trailing, 6)
        .frame(minWidth: 90, idealWidth: 190, maxWidth: 220, minHeight: 28, maxHeight: 28)
        .background {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(selected ? Color(nsColor: .controlBackgroundColor) : (hovered == group.id ? Color.primary.opacity(0.06) : .clear))
                .shadow(color: .black.opacity(selected ? 0.08 : 0), radius: 1, y: 0.5)
        }
        .overlay {
            if fileDropTarget == group.id {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.accentColor.opacity(0.25))
                    .strokeBorder(Color.accentColor, lineWidth: 1.5)
            }
        }
        .overlay(alignment: .leading) {
            if dropTarget == group.id {
                Rectangle().fill(Color.accentColor).frame(width: 2)
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: 8))
        .onTapGesture { window.selectedTabID = group.id }
        .onHover { hovered = $0 ? group.id : (hovered == group.id ? nil : hovered) }
        .help(PathTitle.full(tab.url))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .onDrag {
            TabDragRaiser.shared.start(app)
            return NSItemProvider(object: (Self.dragPrefix + group.id.uuidString) as NSString)
        }
        .onDrop(of: [.fileURL, .plainText], delegate: TabDropDelegate(
            group: group, app: app, window: window, spring: spring,
            onTabTarget: { targeted in
                if targeted { if dropTarget != group.id { dropTarget = group.id } } else if dropTarget == group.id { dropTarget = nil }
            },
            onFileTarget: { targeted in
                if targeted { if fileDropTarget != group.id { fileDropTarget = group.id } } else if fileDropTarget == group.id { fileDropTarget = nil }
            }))
        .contextMenu {
            Button("New Tab") { window.newTabFromCurrent() }
            Button("Close Tab") { window.closeTab(group) }
            Button("Close Other Tabs") {
                for other in window.tabs where other.id != group.id { window.closeTab(other) }
            }
            .disabled(window.tabs.count < 2)
            Button("Move Tab to New Window") { app.moveTabToNewWindow(group) }
                .disabled(window.tabs.count < 2)
            let others = app.windows.filter { $0 !== window && $0.isOpen }
            Menu("Move Tab to Window") {
                ForEach(others) { other in
                    Button(Self.menuTitle(other)) { app.moveTab(group.id, to: other, before: nil) }
                }
            }
            .disabled(others.isEmpty)
            Divider()
            Button("Copy as Pathname") { app.copyPaths([tab.url]) }
        }
    }
}

/// While a tab is dragged, a window it pauses over comes to the front, so that a tab bar hidden
/// behind the window the drag started in can be reached.
///
/// It follows the pointer rather than relying on drop targets: any visible part of a window
/// counts, including the parts that don't accept tabs.
private final class TabDragRaiser {
    static let shared = TabDragRaiser()

    private var timer: Timer?
    private weak var hovered: NSWindow?
    private var since = Date.distantPast

    func start(_ app: AppModel) {
        stop()
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.check(app) }
        }
        // Common modes: the default one doesn't run during a drag.
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func stop() {
        timer?.invalidate()
        timer = nil
        hovered = nil
    }

    private func check(_ app: AppModel) {
        guard NSEvent.pressedMouseButtons & 1 != 0 else {
            stop()
            return
        }
        let point = NSEvent.mouseLocation
        let mains = app.windows.compactMap(\.nsWindow)
        // Front to back, so a covered part of a window doesn't count.
        let under = NSApp.orderedWindows.first { window in
            window.isVisible && window.frame.contains(point) && mains.contains { $0 === window }
        }
        if under !== hovered {
            hovered = under
            since = Date()
        } else if let under, Date().timeIntervalSince(since) >= 0.35,
                  NSApp.orderedWindows.first(where: { window in mains.contains { $0 === window } }) !== under {
            under.orderFront(nil)
        }
    }
}

/// The tab id in a tab drag (a tab dragged within the strip), if that's what is being dragged.
@MainActor
private func draggedTabID() -> UUID? {
    guard let text = NSPasteboard(name: .drag).string(forType: .string),
          text.hasPrefix(TabStripView.dragPrefix) else { return nil }
    return UUID(uuidString: String(text.dropFirst(TabStripView.dragPrefix.count)))
}

/// A tab as a drop target. Files go into the tab's folder (Finder's move/copy/alias rules), and
/// resting on the tab during the drag switches to it, so you can drop into a subfolder.
/// A dragged tab, from this window or another one, is moved before this one.
private struct TabDropDelegate: DropDelegate {
    let group: WindowTab
    let app: AppModel
    let window: WindowModel
    let spring: SpringLoader
    let onTabTarget: (Bool) -> Void
    let onFileTarget: (Bool) -> Void

    func validateDrop(info: DropInfo) -> Bool {
        info.hasItemsConforming(to: [.fileURL]) || info.hasItemsConforming(to: [.plainText])
    }

    func dropEntered(info: DropInfo) { _ = dropUpdated(info: info) }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        if let id = draggedTabID() {
            onTabTarget(id != group.id)
            return DropProposal(operation: id != group.id ? .move : .forbidden)
        }
        let urls = FileDrag.urls()
        guard !urls.isEmpty else { return DropProposal(operation: .forbidden) }
        if window.activeGroup?.id != group.id {
            let group = group, window = window
            spring.arm(group.id) { window.selectedTabID = group.id }
        }
        let action = FileDrag.action(urls, to: group.focused.url)
        onFileTarget(action != nil)
        return FileDrag.proposal(action)
    }

    func dropExited(info: DropInfo) {
        spring.cancel(group.id)
        onTabTarget(false)
        onFileTarget(false)
    }

    func performDrop(info: DropInfo) -> Bool {
        dropExited(info: info)
        if let id = draggedTabID() {
            guard id != group.id else { return false }
            app.moveTab(id, to: window, before: group.id)
            return true
        }
        let urls = FileDrag.urls()
        guard let action = FileDrag.action(urls, to: group.focused.url) else { return false }
        app.operations.drop(urls, to: group.focused.url, action: action, window: window)
        return true
    }
}

/// The tab strip outside the tabs: dropped folders open in new tabs (a file opens its folder with
/// the file selected), and a dragged tab moves to the end.
private struct StripDropDelegate: DropDelegate {
    let app: AppModel
    let window: WindowModel

    func validateDrop(info: DropInfo) -> Bool {
        info.hasItemsConforming(to: [.fileURL]) || info.hasItemsConforming(to: [.plainText])
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        if draggedTabID() != nil { return DropProposal(operation: .move) }
        return DropProposal(operation: FileDrag.urls().isEmpty ? .forbidden : .copy)
    }

    func performDrop(info: DropInfo) -> Bool {
        if let id = draggedTabID() {
            app.moveTab(id, to: window, before: nil)
            return true
        }
        let urls = FileDrag.urls()
        guard !urls.isEmpty else { return false }
        window.openTabs(urls)
        return true
    }
}

enum PathTitle {
    static func full(_ url: URL) -> String { (url.path as NSString).abbreviatingWithTildeInPath }
}

/// Lets the user drag the window by empty title bar space (the title bar is hidden).
struct WindowDragArea: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { DragView() }
    func updateNSView(_ nsView: NSView, context: Context) {}

    final class DragView: NSView {
        override var mouseDownCanMoveWindow: Bool { true }

        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 {
                window?.performZoom(nil)
            } else {
                window?.performDrag(with: event)
            }
        }
    }
}
