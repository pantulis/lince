import LinceCore
import SwiftUI
import UniformTypeIdentifiers

/// Favorites (own list, reorderable, drop targets) and Devices & Volumes (eject, free space).
struct SidebarView: View {
    @Environment(AppModel.self) private var app
    @Environment(WindowModel.self) private var window
    @State private var dropTarget: String?

    var body: some View {
        VStack(spacing: 0) {
            list
            Divider().padding(.horizontal, 12)
            // While the window shows the Trash, the row that leads there offers to empty it.
            if isCurrent(TrashMonitor.folder) {
                emptyTrashButton
            } else {
                trashRow
            }
        }
    }

    private var list: some View {
        List {
            Section("Favorites") {
                ForEach(app.favorites.items) { fav in
                    favoriteRow(fav)
                }
                .onMove { app.favorites.move(from: $0, to: $1) }
                .onInsert(of: [.fileURL]) { index, providers in
                    addFavorites(from: providers, at: index)
                }
            }
            Section("Devices & Volumes") {
                ForEach(app.volumes.volumes) { vol in
                    volumeRow(vol)
                }
            }
        }
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
        .alert("Eject failed", isPresented: .init(get: { app.volumes.lastError != nil && app.activeWindow === window },
                                                  set: { if !$0 { app.volumes.lastError = nil } })) {
            Button("OK") { app.volumes.lastError = nil }
        } message: {
            Text(app.volumes.lastError ?? "")
        }
    }

    private var emptyTrashButton: some View {
        Button {
            app.operations.emptyTrash(window: window)
        } label: {
            Label("Empty Trash", systemImage: "trash.slash")
                .frame(maxWidth: .infinity)
        }
        .controlSize(.large)
        .disabled(app.trash.isEmpty && app.trash.isReadable)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .onDrop(of: [.fileURL], delegate: TrashDropDelegate(app: app, window: window) { setDropTarget("trash", $0) })
    }

    /// Pinned under the list: opens the Trash, and empties it from its context menu.
    private var trashRow: some View {
        let url = TrashMonitor.folder
        let trash = app.trash
        return Button {
            open(url)
        } label: {
            HStack(spacing: 6) {
                if let image = NSImage(named: trash.isEmpty ? NSImage.trashEmptyName : NSImage.trashFullName) {
                    Image(nsImage: image).resizable().scaledToFit().frame(width: 22, height: 22)
                }
                Text("Trash")
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 6)
                .fill(Color.accentColor.opacity(dropTarget == "trash" ? 0.35 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .accessibilityLabel(trash.isEmpty ? "Trash, empty" : "Trash, contains items")
        .onDrop(of: [.fileURL], delegate: TrashDropDelegate(app: app, window: window) { setDropTarget("trash", $0) })
        .contextMenu {
            Button("Open") { window.go(to: url) }
            Button("Open in New Tab") { window.newTab(at: url, after: window.activeTab) }
            Button("Open in New Window") { app.newWindow([url]) }
            Divider()
            Button("Empty Trash…") { app.operations.emptyTrash(window: window) }
                .disabled(trash.isEmpty && trash.isReadable)
        }
    }

    private func isCurrent(_ url: URL) -> Bool {
        window.activeTab?.url.standardizedFileURL == url.standardizedFileURL
    }

    private func favoriteRow(_ fav: Favorite) -> some View {
        let url = fav.url
        return Button {
            open(url)
        } label: {
            Label {
                Text(fav.name).lineLimit(1)
            } icon: {
                Image(systemName: fav.symbol).foregroundStyle(Color.accentColor)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fontWeight(isCurrent(url) ? .semibold : .regular)
        .listRowBackground(rowBackground(id: fav.id.uuidString, current: isCurrent(url)))
        .onDrop(of: [.fileURL], delegate: FolderDropDelegate(destination: url, operations: app.operations, window: window) {
            setDropTarget(fav.id.uuidString, $0)
        })
        .contextMenu {
            Button("Open in New Tab") { window.newTab(at: url, after: window.activeTab) }
            Button("Open in New Window") { app.newWindow([url]) }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            Divider()
            Button("Remove from Sidebar") { app.favorites.remove(fav) }
        }
        .help(PathTitle.full(url))
    }

    private func volumeRow(_ vol: Volume) -> some View {
        Button {
            open(vol.url)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: vol.symbol).foregroundStyle(.secondary).frame(width: 18)
                Text(vol.name).lineLimit(1)
                Spacer(minLength: 4)
                if let used = vol.usedFraction, let available = vol.available, let total = vol.total {
                    UsagePie(fraction: used)
                        .frame(width: 12, height: 12)
                        .help("\(Format.size(available)) free of \(Format.size(total))")
                        .accessibilityLabel("\(Format.size(available)) free of \(Format.size(total))")
                }
                if vol.isEjectable {
                    Button {
                        app.volumes.eject(vol)
                    } label: {
                        Image(systemName: "eject.fill").font(.system(size: 10))
                    }
                    .buttonStyle(.borderless)
                    .help("Eject “\(vol.name)”")
                    .accessibilityLabel("Eject \(vol.name)")
                }
            }
            .padding(.vertical, 2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(rowBackground(id: vol.id, current: isCurrent(vol.url)))
        .onDrop(of: [.fileURL], delegate: FolderDropDelegate(destination: vol.url, operations: app.operations, window: window) {
            setDropTarget(vol.id, $0)
        })
        .contextMenu {
            Button("Open in New Tab") { window.newTab(at: vol.url, after: window.activeTab) }
            Button("Open in New Window") { app.newWindow([vol.url]) }
            if vol.isEjectable { Button("Eject “\(vol.name)”") { app.volumes.eject(vol) } }
        }
    }

    @ViewBuilder
    private func rowBackground(id: String, current: Bool) -> some View {
        if dropTarget == id {
            RoundedRectangle(cornerRadius: 6).fill(Color.accentColor.opacity(0.35)).padding(.horizontal, 8)
        } else if current {
            RoundedRectangle(cornerRadius: 6).fill(Color.accentColor.opacity(0.16)).padding(.horizontal, 8)
        } else {
            Color.clear
        }
    }

    private func open(_ url: URL) {
        if NSEvent.modifierFlags.contains(.command) {
            window.newTab(at: url, after: window.activeTab)
        } else {
            window.go(to: url)
        }
    }

    private func setDropTarget(_ id: String, _ targeted: Bool) {
        if targeted {
            if dropTarget != id { dropTarget = id }
        } else if dropTarget == id {
            dropTarget = nil
        }
    }

    private func addFavorites(from providers: [NSItemProvider], at index: Int) {
        for provider in providers {
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                Task { @MainActor in
                    var isDir: ObjCBool = false
                    if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
                        AppModel.shared.favorites.add(url, at: index)
                    }
                }
            }
        }
    }
}

/// Files dragged onto the Trash are moved there, after the usual question.
private struct TrashDropDelegate: DropDelegate {
    let app: AppModel
    let window: WindowModel
    let onTarget: (Bool) -> Void

    private var accepted: [URL]? {
        let urls = FileDrag.urls()
        let trashes = app.trash.directories(volumes: app.volumes.volumes) + [TrashMonitor.folder]
        return TrashBin.accepts(urls, trashDirectories: trashes) ? urls : nil
    }

    func validateDrop(info: DropInfo) -> Bool { info.hasItemsConforming(to: [.fileURL]) }

    func dropEntered(info: DropInfo) { _ = dropUpdated(info: info) }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        let accepted = accepted
        onTarget(accepted != nil)
        return DropProposal(operation: accepted == nil ? .forbidden : .move)
    }

    func dropExited(info: DropInfo) { onTarget(false) }

    func performDrop(info: DropInfo) -> Bool {
        onTarget(false)
        guard let urls = accepted else { return false }
        // After the drag has ended.
        DispatchQueue.main.async {
            NSApp.activate()
            app.operations.trash(urls, window: window)
        }
        return true
    }
}

/// Small pie showing how full a volume is; turns orange above 90%.
struct UsagePie: View {
    let fraction: Double

    var body: some View {
        let f = min(max(fraction, 0), 1)
        let color: Color = f > 0.9 ? .orange : .secondary
        ZStack {
            Circle().stroke(color.opacity(0.6), lineWidth: 1)
            PieSlice(fraction: f).fill(color)
        }
    }
}

private nonisolated struct PieSlice: Shape {
    let fraction: Double

    func path(in rect: CGRect) -> Path {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let radius = min(rect.width, rect.height) / 2
        var p = Path()
        guard fraction > 0 else { return p }
        p.move(to: center)
        p.addArc(center: center, radius: radius, startAngle: .degrees(-90),
                 endAngle: .degrees(-90 + 360 * fraction), clockwise: false)
        p.closeSubpath()
        return p
    }
}
