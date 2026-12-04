import LinceCore
import SwiftUI
import UniformTypeIdentifiers

/// Favorites (own list, reorderable, drop targets) and Devices & Volumes (eject, free space).
struct SidebarView: View {
    @Environment(AppModel.self) private var app
    @State private var dropTarget: String?

    var body: some View {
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
        .alert("Eject failed", isPresented: .init(get: { app.volumes.lastError != nil },
                                                  set: { if !$0 { app.volumes.lastError = nil } })) {
            Button("OK") { app.volumes.lastError = nil }
        } message: {
            Text(app.volumes.lastError ?? "")
        }
    }

    private func isCurrent(_ url: URL) -> Bool {
        app.activeTab?.url.standardizedFileURL == url.standardizedFileURL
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
        .dropDestination(for: URL.self) { urls, _ in
            drop(urls, on: url)
        } isTargeted: { dropTarget = $0 ? fav.id.uuidString : (dropTarget == fav.id.uuidString ? nil : dropTarget) }
        .contextMenu {
            Button("Open in New Tab") { app.newTab(at: url, after: app.activeTab) }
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
        .dropDestination(for: URL.self) { urls, _ in
            drop(urls, on: vol.url)
        } isTargeted: { dropTarget = $0 ? vol.id : (dropTarget == vol.id ? nil : dropTarget) }
        .contextMenu {
            Button("Open in New Tab") { app.newTab(at: vol.url, after: app.activeTab) }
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
            app.newTab(at: url, after: app.activeTab)
        } else {
            app.go(to: url)
        }
    }

    private func drop(_ urls: [URL], on destination: URL) -> Bool {
        guard !urls.isEmpty else { return false }
        let flags = NSEvent.modifierFlags
        let sameVolume = OperationCenter.laneKey(urls[0]) == OperationCenter.laneKey(destination)
        let move = flags.contains(.command) || (!flags.contains(.option) && sameVolume)
        app.operations.transfer(urls, to: destination, move: move)
        return true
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
