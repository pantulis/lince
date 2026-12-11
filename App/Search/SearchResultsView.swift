import LinceCore
import SwiftUI

/// Spotlight results: same columns plus "Where"; double-click opens, ⌘-double-click reveals.
struct SearchResultsView: View {
    @Environment(AppModel.self) private var app
    let tab: TabModel
    let search: SpotlightSearch
    @State private var selection = Set<FileID>()
    @State private var sortOrder = [KeyPathComparator(\FileItem.name, comparator: .localizedStandard)]

    var body: some View {
        Table(sorted, selection: $selection, sortOrder: $sortOrder) {
            TableColumn("Name", value: \.name, comparator: .localizedStandard) { item in
                HStack(spacing: 6) {
                    Image(nsImage: IconCache.shared.typeIcon(for: item)).resizable().frame(width: 16, height: 16)
                    Text(item.name).lineLimit(1)
                }
            }
            .width(min: 140, ideal: 210)
            TableColumn("Where", value: \.parentPath) { item in
                Text(PathTitle.full(item.url.deletingLastPathComponent()))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.head)
            }
            .width(min: 100, ideal: 200)
            TableColumn("Date Modified", value: \.modifiedSortKey) { item in
                Text(Format.date(item.modified)).foregroundStyle(.secondary)
            }
            .width(min: 90, ideal: 140)
            TableColumn("Size", value: \.sizeSortKey) { item in
                Text(item.isContainer ? "--" : Format.size(item.size))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .width(min: 50, ideal: 70)
        }
        .contextMenu(forSelectionType: FileID.self) { ids in
            let urls = urls(for: ids)
            Button("Open") { urls.forEach(open) }
            ForEach(OpenWithRules.choices(for: search.results.filter { ids.contains($0.id) }, rules: app.prefs.openRules), id: \.url) { choice in
                Button {
                    NSWorkspace.shared.open(Array(urls), withApplicationAt: choice.url, configuration: NSWorkspace.OpenConfiguration())
                } label: {
                    Label { Text("Open with \(choice.name)") } icon: { Image(nsImage: Self.menuIcon(choice.url)) }
                }
            }
            if urls.count == 1, let url = urls.first, let title = app.openRuleTitle(for: url) { Button(title) { app.addOpenRule(for: url) } }
            Button("Show in Enclosing Folder") { if let u = urls.first { tab.navigate(to: u) } }
            Button("Copy as Pathname") { app.copyPaths(urls) }
            Divider()
            if TrashMonitor.areTrashed(Array(urls)) {
                Button("Put Back") { app.operations.putBack(Array(urls)) }
            } else {
                Button("Move to Trash") { app.operations.trash(urls) }
            }
        } primaryAction: { ids in
            let urls = urls(for: ids)
            if NSEvent.modifierFlags.contains(.command), let u = urls.first {
                tab.navigate(to: u)
            } else {
                urls.forEach(open)
            }
        }
        .onChange(of: selection) {
            tab.selection = search.results.filter { selection.contains($0.id) }
        }
        .overlay {
            if search.results.isEmpty && !search.isGathering {
                ContentUnavailableView.search(text: search.text)
            }
        }
    }

    private static func menuIcon(_ appURL: URL) -> NSImage {
        let icon = NSWorkspace.shared.icon(forFile: appURL.path)
        icon.size = NSSize(width: 16, height: 16)
        return icon
    }

    private var sorted: [FileItem] { search.results.sorted(using: sortOrder) }

    private func urls(for ids: Set<FileID>) -> [URL] {
        search.results.filter { ids.contains($0.id) }.map(\.url)
    }

    private func open(_ url: URL) {
        var isDir: ObjCBool = false
        FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir)
        if isDir.boolValue && !NSWorkspace.shared.isFilePackage(atPath: url.path) {
            tab.navigate(to: url)
        } else {
            NSWorkspace.shared.open(url)
        }
    }
}

extension FileItem {
    var modifiedSortKey: Date { modified ?? .distantPast }
    var sizeSortKey: Int64 { size ?? -1 }
    var parentPath: String { url.deletingLastPathComponent().path }
}
