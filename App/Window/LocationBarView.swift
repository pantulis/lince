import LinceCore
import SwiftUI

/// Breadcrumb at rest; an editable path field with Tab completion on ⌘L / ⇧⌘G.
/// It sits above the file list; in a split tab, each pane has one.
struct LocationBarView: View {
    @Environment(AppModel.self) private var app
    @Environment(WindowModel.self) private var window
    let tab: TabModel

    @State private var editing = false
    @State private var text = ""
    @State private var suggestions: [PathCompletion.Suggestion] = []
    @State private var highlighted = 0
    @State private var dropTarget: URL?
    @FocusState private var fieldFocused: Bool

    var body: some View {
        ZStack(alignment: .topLeading) {
            HStack(spacing: 2) {
                if editing {
                    editor
                } else {
                    breadcrumb
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background(Capsule().fill(Color(nsColor: .controlBackgroundColor)))
            .overlay(Capsule().strokeBorder(editing ? Color.accentColor : Color.primary.opacity(0.12), lineWidth: editing ? 1.5 : 0.5))
        }
        .frame(maxWidth: .infinity)
        .overlay(alignment: .topLeading) {
            if editing && !suggestions.isEmpty {
                suggestionList
                    .offset(y: 34)
            }
        }
        .zIndex(10)
        // ⌘L goes to the bar of the folder in use, not to every pane's.
        .onChange(of: window.editLocationToken) { if window.activeTab === tab { startEditing() } }
    }

    private var inPane: Bool { tab.group?.isSplit == true }

    // MARK: Breadcrumb

    private var breadcrumb: some View {
        HStack(spacing: 0) {
            let crumbs = Breadcrumb.segments(for: tab.url)
            // When it doesn't fit, leave out leading folders rather than squeeze every name.
            ViewThatFits(in: .horizontal) {
                ForEach(crumbs.indices, id: \.self) { first in
                    trail(crumbs, from: first)
                }
            }
            .layoutPriority(1)
            // Clicking empty space starts editing.
            Color.clear
                .frame(maxWidth: .infinity, minHeight: 24)
                .contentShape(Rectangle())
                .onTapGesture { startEditing() }
            if window.activeTab === tab {
                Text("⌘L")
                    .fixedSize()
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(RoundedRectangle(cornerRadius: 4).fill(Color.primary.opacity(0.06)))
                    .onTapGesture { startEditing() }
            }
        }
    }

    /// The crumbs from `first` on, with the ones before it in a "…" menu.
    private func trail(_ crumbs: [Breadcrumb.Segment], from first: Int) -> some View {
        HStack(spacing: 0) {
            if first > 0 {
                Menu {
                    ForEach(Array(crumbs.prefix(first).enumerated()), id: \.offset) { _, crumb in
                        Button(crumb.title) { go(to: crumb.url) }
                    }
                } label: {
                    Text("…")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .padding(.horizontal, 3)
                .accessibilityLabel("Enclosing folders")
            }
            ForEach(Array(crumbs.enumerated()).dropFirst(first), id: \.offset) { index, crumb in
                if index > 0 {
                    Image(systemName: "chevron.compact.right")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 1)
                }
                Button {
                    go(to: crumb.url)
                } label: {
                    HStack(spacing: 4) {
                        if index == 0 {
                            Image(nsImage: IconCache.shared.icon(forPath: crumb.url.path))
                                .resizable().frame(width: 14, height: 14)
                        }
                        Text(crumb.title)
                            .fontWeight(index == crumbs.count - 1 ? .semibold : .regular)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 5)
                    .padding(.vertical, 3)
                    .background(RoundedRectangle(cornerRadius: 5).fill(dropTarget == crumb.url ? Color.accentColor : .clear))
                    .foregroundStyle(dropTarget == crumb.url ? Color.white : (index == crumbs.count - 1 ? Color.primary : Color.secondary))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(PathTitle.full(crumb.url))
                .contextMenu {
                    Button("Open in New Tab") { window.newTab(at: crumb.url, after: tab) }
                    Button("Open in New Window") { app.newWindow([crumb.url]) }
                    Button("Copy as Pathname") { app.copyPaths([crumb.url]) }
                }
                // Drag a crumb like Finder's path bar: to the favorites bar or sidebar to bookmark it,
                // to the empty tab bar to open it in a new tab, or onto a folder or tab to file it there
                // (Finder's move/copy rules apply, and dropping it into itself is refused).
                .onDrag { NSItemProvider(object: crumb.url as NSURL) }
                .onDrop(of: [.fileURL], delegate: FolderDropDelegate(destination: crumb.url, operations: app.operations, window: window) { targeted in
                    if targeted {
                        if dropTarget != crumb.url { dropTarget = crumb.url }
                    } else if dropTarget == crumb.url {
                        dropTarget = nil
                    }
                })
            }
        }
    }

    private func go(to url: URL) {
        if NSEvent.modifierFlags.contains(.command) {
            window.newTab(at: url, after: tab)
        } else {
            tab.navigate(to: url)
            if inPane { window.focus(tab) }
        }
    }

    // MARK: Editor

    private var editor: some View {
        HStack(spacing: 6) {
            Image(systemName: "folder")
                .foregroundStyle(.secondary)
            TextField("Path", text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5, design: .monospaced))
                .focused($fieldFocused)
                .onSubmit { commit() }
                .onKeyPress(.tab) {
                    text = PathCompletion.complete(text, relativeTo: tab.url)
                    return .handled
                }
                .onKeyPress(.downArrow) {
                    if !suggestions.isEmpty { highlighted = min(highlighted + 1, suggestions.count - 1) }
                    return .handled
                }
                .onKeyPress(.upArrow) {
                    highlighted = max(highlighted - 1, 0)
                    return .handled
                }
                .onKeyPress(.escape) {
                    stopEditing()
                    return .handled
                }
                .onChange(of: text) { refreshSuggestions() }
                // Clicking the other pane must leave the keyboard there.
                .onChange(of: fieldFocused) { if !fieldFocused { stopEditing(refocusList: !inPane) } }
                .accessibilityLabel("Path")
            Text("Tab")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 5)
                .background(RoundedRectangle(cornerRadius: 4).fill(Color.primary.opacity(0.06)))
        }
    }

    private var suggestionList: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(suggestions.enumerated()), id: \.element) { index, s in
                Button {
                    highlighted = index
                    accept(s)
                } label: {
                    HStack(spacing: 8) {
                        Image(nsImage: IconCache.shared.icon(forPath: s.url.path))
                            .resizable().frame(width: 16, height: 16)
                        Text(s.name + (s.isDirectory ? "/" : ""))
                            .font(.system(size: 12.5, design: .monospaced))
                        Spacer()
                    }
                    .padding(.horizontal, 8)
                    .frame(height: 26)
                    .background(RoundedRectangle(cornerRadius: 6).fill(index == highlighted ? Color.accentColor : .clear))
                    .foregroundStyle(index == highlighted ? Color.white : Color.primary)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(6)
        .frame(maxWidth: 420, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(.regularMaterial))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.primary.opacity(0.1)))
        .shadow(color: .black.opacity(0.15), radius: 12, y: 6)
    }

    // MARK: Behavior

    private func startEditing() {
        tab.group?.focus(tab)
        text = PathCompletion.abbreviate(tab.url) + (tab.url.path == "/" ? "" : "/")
        suggestions = []
        highlighted = 0
        editing = true
        DispatchQueue.main.async { fieldFocused = true }
    }

    private func stopEditing(refocusList: Bool = true) {
        editing = false
        suggestions = []
        fieldFocused = false
        if refocusList { tab.listController?.focus() }
    }

    private func refreshSuggestions() {
        guard editing else { return }
        suggestions = PathCompletion.suggestions(for: text, relativeTo: tab.url, limit: 10)
        highlighted = 0
    }

    private func accept(_ s: PathCompletion.Suggestion) {
        let (_, prefix) = PathCompletion.split(text, relativeTo: tab.url)
        let stem = text.hasSuffix("/") ? text : String(text.dropLast(prefix.count))
        text = stem + s.name + (s.isDirectory ? "/" : "")
        if !s.isDirectory { commit() }
    }

    private func commit() {
        // Return with a highlighted suggestion that extends what was typed: take it.
        if !suggestions.isEmpty, highlighted > 0 {
            accept(suggestions[highlighted])
            if suggestions.isEmpty { return }
        }
        let url = PathCompletion.resolve(text, relativeTo: tab.url)
        if FileManager.default.fileExists(atPath: url.path) {
            tab.navigate(to: url)
            stopEditing()
        } else {
            NSSound.beep()
        }
    }
}

/// Builds breadcrumb segments, starting at iCloud Drive, the home folder or the volume.
enum Breadcrumb {
    struct Segment {
        let title: String
        let url: URL
    }

    static func segments(for url: URL) -> [Segment] {
        let path = url.standardizedFileURL.path
        let icloud = AppModel.iCloudDriveURL.path
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        var base: (title: String, path: String)
        if path == icloud || path.hasPrefix(icloud + "/") {
            base = ("iCloud Drive", icloud)
        } else if path == home || path.hasPrefix(home + "/") {
            base = (FileManager.default.displayName(atPath: home), home)
        } else if path.hasPrefix("/Volumes/"), url.pathComponents.count >= 3 {
            let vol = "/Volumes/" + url.pathComponents[2]
            base = (FileManager.default.displayName(atPath: vol), vol)
        } else {
            base = (TabModel.displayName(URL(fileURLWithPath: "/")), "/")
        }
        var segments = [Segment(title: base.title, url: URL(fileURLWithPath: base.path, isDirectory: true))]
        let rest = String(path.dropFirst(base.path.count)).split(separator: "/")
        var current = URL(fileURLWithPath: base.path, isDirectory: true)
        for comp in rest {
            current.appendPathComponent(String(comp), isDirectory: true)
            segments.append(Segment(title: FileManager.default.displayName(atPath: current.path), url: current))
        }
        return segments
    }
}
