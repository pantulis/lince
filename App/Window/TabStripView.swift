import SwiftUI
import UniformTypeIdentifiers

/// Custom tab strip in the title bar row (traffic lights sit to its left).
struct TabStripView: View {
    @Environment(AppModel.self) private var app
    @State private var hovered: UUID?
    @State private var dropTarget: UUID?

    var body: some View {
        HStack(spacing: 4) {
            Color.clear.frame(width: 76) // traffic lights
            ForEach(app.tabs) { tab in
                tabButton(tab)
            }
            Button {
                app.newTabFromCurrent()
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 12, weight: .medium))
                    .frame(width: 26, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .help("New Tab (⌘T)")
            .accessibilityLabel("New tab")
            Spacer(minLength: 20)
        }
        .padding(.horizontal, 8)
        .frame(height: 40)
        .background(WindowDragArea())
    }

    private func tabButton(_ tab: TabModel) -> some View {
        let selected = tab.id == app.activeTab?.id
        return HStack(spacing: 6) {
            Image(nsImage: IconCache.shared.icon(forPath: tab.url.path))
                .resizable()
                .frame(width: 14, height: 14)
            Text(tab.title)
                .font(.system(size: 12, weight: selected ? .semibold : .regular))
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 0)
            if hovered == tab.id || selected, app.tabs.count > 1 {
                Button {
                    app.closeTab(tab)
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                        .frame(width: 16, height: 16)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .accessibilityLabel("Close tab \(tab.title)")
            }
        }
        .padding(.leading, 10)
        .padding(.trailing, 6)
        .frame(minWidth: 90, idealWidth: 190, maxWidth: 220, minHeight: 28, maxHeight: 28)
        .background {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(selected ? Color(nsColor: .controlBackgroundColor) : (hovered == tab.id ? Color.primary.opacity(0.06) : .clear))
                .shadow(color: .black.opacity(selected ? 0.08 : 0), radius: 1, y: 0.5)
        }
        .overlay(alignment: .leading) {
            if dropTarget == tab.id {
                Rectangle().fill(Color.accentColor).frame(width: 2)
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: 8))
        .onTapGesture { app.selectedTabID = tab.id }
        .onHover { hovered = $0 ? tab.id : (hovered == tab.id ? nil : hovered) }
        .help(PathTitle.full(tab.url))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .draggable(tab.id.uuidString)
        .dropDestination(for: String.self) { items, _ in
            if let s = items.first, let id = UUID(uuidString: s), id != tab.id {
                app.moveTab(id, before: tab.id)
                return true
            }
            return false
        } isTargeted: { dropTarget = $0 ? tab.id : (dropTarget == tab.id ? nil : dropTarget) }
        .contextMenu {
            Button("New Tab") { app.newTabFromCurrent() }
            Button("Close Tab") { app.closeTab(tab) }
            Button("Close Other Tabs") {
                for other in app.tabs where other.id != tab.id { app.closeTab(other) }
            }
            .disabled(app.tabs.count < 2)
            Divider()
            Button("Copy Path") { app.copyPaths([tab.url]) }
        }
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
