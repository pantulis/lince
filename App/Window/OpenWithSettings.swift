import AppKit
import LinceCore
import SwiftUI
import UniformTypeIdentifiers

/// Settings › Open With: which apps get an "Open with …" item in the right-click menu, and for which
/// kinds of items. Types and apps are picked from lists; nothing is typed.
struct OpenWithSettings: View {
    @Environment(AppModel.self) private var app
    /// The rule whose type list is open, set when a rule is added.
    @State private var pickingType: UUID?

    var body: some View {
        @Bindable var prefs = app.prefs
        Form {
            Section {
                ForEach($prefs.openRules) { $rule in
                    // Take the id first: reading `rule` inside removeAll reads openRules while it is being changed,
                    // which Swift's exclusive access check aborts on.
                    let id = rule.id
                    RuleRow(rule: $rule, pickingType: $pickingType) {
                        prefs.openRules.removeAll { $0.id == id }
                    }
                }
                HStack {
                    Button {
                        let rule = OpenRule()
                        prefs.openRules.append(rule)
                        pickingType = rule.id
                    } label: {
                        Label("Add Rule", systemImage: "plus")
                    }
                    Text("Pick a type of item, then an app.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("Open with … in the right-click menu")
            } footer: {
                Text("Types come from macOS and the apps you have installed, so there is nothing to type. A type also covers its subtypes: “Images” covers PNG, JPEG and HEIC. With several items selected, an app is offered only if every item matches. These items show below the system's Open With submenu.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .formStyle(.grouped)
        .onAppear { InstalledTypes.shared.scanIfNeeded() }
    }
}

// MARK: - A rule

private struct RuleRow: View {
    @Binding var rule: OpenRule
    @Binding var pickingType: UUID?
    let remove: () -> Void
    @State private var pickingApp = false
    @Environment(AppModel.self) private var app

    var body: some View {
        HStack(spacing: 12) {
            Button { pickingType = rule.id } label: { typeLabel }
                .buttonStyle(.plain)
                .frame(width: 214, alignment: .leading)
                .popover(isPresented: Binding(get: { pickingType == rule.id }, set: { if !$0, pickingType == rule.id { pickingType = nil } }),
                         arrowEdge: .bottom) {
                    TypePicker(selection: $rule.match) { pickingType = nil }
                }
                .accessibilityLabel("Type of item")

            Button { pickingApp = true } label: { appLabel }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity, alignment: .leading)
                .disabled(rule.match == nil)
                .popover(isPresented: $pickingApp, arrowEdge: .bottom) {
                    AppPicker(match: rule.match, selection: $rule.app) { pickingApp = false }
                }
                .accessibilityLabel("App")

            Button(action: remove) {
                Image(systemName: "minus.circle")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .help("Remove this rule")
            .accessibilityLabel("Remove rule")
        }
        .padding(.vertical, 2)
        .onAppear {
            if OpenWithRequest.appPickRule == rule.id {
                OpenWithRequest.appPickRule = nil
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { pickingApp = true }
            }
        }
        #if DEBUG
        // Screenshots: LINCE_OPEN_PICKER=type|app opens that picker of the first rule.
        .onAppear {
            guard app.prefs.openRules.first?.id == rule.id else { return }
            switch ProcessInfo.processInfo.environment["LINCE_OPEN_PICKER"] {
            case "type": DispatchQueue.main.async { pickingType = rule.id }
            case "app": DispatchQueue.main.async { pickingApp = true }
            default: break
            }
        }
        #endif
    }

    private var typeLabel: some View {
        let entry = rule.match.map { TypeDisplay.entry(for: $0) }
        return HStack(spacing: 8) {
            TypeGlyph(entry: entry)
            VStack(alignment: .leading, spacing: 1) {
                Text(entry?.name ?? "Choose a type…")
                    .foregroundStyle(entry == nil ? .secondary : .primary)
                    .lineLimit(1)
                Text(entry?.detail ?? "Nothing picked yet")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 4)
            Image(systemName: "chevron.up.chevron.down")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 8)
        .frame(height: 40)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(pickingType == rule.id ? Color.accentColor : Color.primary.opacity(0.18),
                                                                 lineWidth: pickingType == rule.id ? 2 : 0.5))
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private var appLabel: some View {
        if let ref = rule.app {
            if let url = ref.url {
                HStack(spacing: 8) {
                    Image(nsImage: Self.icon(url)).resizable().frame(width: 24, height: 24)
                    Text(ref.displayName).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            } else {
                HStack(spacing: 8) {
                    RoundedRectangle(cornerRadius: 6).strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [3]))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(ref.displayName).foregroundStyle(.secondary).lineLimit(1)
                        Label("App not found", systemImage: "exclamationmark.triangle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(.orange)
                    }
                    Spacer(minLength: 0)
                    Text("Choose…").font(.system(size: 12)).foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
        } else {
            Text("Choose App…")
                .foregroundStyle(.secondary)
                .padding(.horizontal, 12)
                .frame(height: 26)
                .background(RoundedRectangle(cornerRadius: 7).fill(Color(nsColor: .controlBackgroundColor)))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.primary.opacity(0.18), lineWidth: 0.5))
        }
    }

    private static func icon(_ url: URL) -> NSImage {
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        icon.size = NSSize(width: 24, height: 24)
        return icon
    }
}

// MARK: - Showing a type

enum TypeDisplay {
    /// How a rule's type is shown: a friendly name from the common list, else what macOS calls it.
    static func entry(for match: Match) -> TypeEntry {
        if let common = FileTypeCatalog.common().first(where: { $0.match == match }) { return common }
        switch match {
        case .type(let id):
            if let type = UTType(id), let entry = FileTypeCatalog.entry(for: type, group: .all) { return entry }
            return TypeEntry(match: match, name: id, extensions: [], mimeTypes: [], group: .all)
        case .fileExtension(let ext):
            return TypeEntry(match: match, name: "Files ending in .\(ext)", extensions: [ext], mimeTypes: [], group: .all)
        case .folders:
            return FileTypeCatalog.folders()
        }
    }
}

private struct TypeGlyph: View {
    let entry: TypeEntry?
    var size: CGFloat = 26

    private static let palette: [Color] = [.red, .blue, .green, .orange, .purple, .teal, .indigo, .brown]

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.23, style: .continuous)
            .fill(fill)
            .frame(width: size, height: size)
            .overlay {
                if entry?.match == .folders {
                    Image(systemName: "folder.fill").font(.system(size: size * 0.5)).foregroundStyle(.white)
                } else if let label {
                    Text(label).font(.system(size: size * 0.32, weight: .bold)).foregroundStyle(.white)
                }
            }
            .overlay {
                if entry == nil {
                    RoundedRectangle(cornerRadius: size * 0.23, style: .continuous)
                        .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [3]))
                        .foregroundStyle(.secondary)
                }
            }
            .accessibilityHidden(true)
    }

    private var label: String? {
        guard let entry else { return nil }
        if let ext = entry.extensions.first { return String(ext.uppercased().prefix(3)) }
        return String(entry.name.prefix(3)).uppercased()
    }

    private var fill: Color {
        guard let entry else { return Color.primary.opacity(0.06) }
        if entry.match == .folders { return .blue }
        var hash = 0
        for scalar in entry.name.unicodeScalars { hash = (hash &* 31 &+ Int(scalar.value)) & 0xFFFF }
        return Self.palette[hash % Self.palette.count].opacity(0.85)
    }
}

// MARK: - Type picker

private struct TypePicker: View {
    @Environment(AppModel.self) private var app
    @Binding var selection: Match?
    let done: () -> Void

    @State private var query = ""
    @State private var here: [TypeEntry] = []
    @State private var items: [FileItem] = []
    @State private var sample: URL?
    @State private var choices: [TypeChoice] = []
    @FocusState private var searchFocused: Bool

    var body: some View {
        Group {
            if let sample {
                FileChoices(sample: sample, choices: choices, items: items, back: { self.sample = nil }) { match in
                    selection = match
                    done()
                }
            } else {
                list
            }
        }
        .frame(width: 380, height: 520)
        .task {
            // The items in the folders open now, for "In your open folders" and for the counts.
            items = app.allTabs.flatMap { $0.tree.root.raw }
            here = FileTypeCatalog.present(in: items)
            InstalledTypes.shared.scanIfNeeded()
        }
    }

    private var all: [TypeEntry] {
        FileTypeCatalog.merged(here, FileTypeCatalog.common(), InstalledTypes.shared.entries)
    }

    private var results: [TypeEntry] { FileTypeCatalog.search(query, in: all) }

    private var list: some View {
        VStack(spacing: 0) {
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search types, extensions or MIME types", text: $query)
                    .textFieldStyle(.plain)
                    .focused($searchFocused)
                    .onSubmit { if let first = results.first { pick(first) } }
                    .accessibilityLabel("Search types")
            }
            .padding(.horizontal, 9)
            .frame(height: 28)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.accentColor.opacity(searchFocused ? 1 : 0.0), lineWidth: 1.5))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
            .padding(10)
            .onAppear { searchFocused = true }

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0, pinnedViews: []) {
                    ForEach(sections, id: \.title) { section in
                        if !section.title.isEmpty {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text(section.title).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                                if let note = section.note {
                                    Text(note).font(.system(size: 11)).foregroundStyle(.tertiary)
                                }
                            }
                            .padding(.horizontal, 14)
                            .padding(.top, 10)
                            .padding(.bottom, 4)
                        }
                        ForEach(section.entries) { entry in
                            TypeRow(entry: entry, selected: selection == entry.match) { pick(entry) }
                        }
                    }
                    if results.isEmpty {
                        Text(InstalledTypes.shared.isScanning ? "Looking at installed apps…" : "No matching types")
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity)
                            .padding(.top, 30)
                    }
                }
                .padding(.horizontal, 6)
                .padding(.bottom, 6)
            }

            Divider()
            HStack(spacing: 10) {
                Button { chooseFile() } label: { Label("Choose a File…", systemImage: "doc") }
                Text("Use any file as an example and Lince works out its type.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(10)
        }
    }

    private struct Section {
        let title: String
        let note: String?
        let entries: [TypeEntry]
    }

    /// With nothing typed: the three groups. Searching: one flat list.
    private var sections: [Section] {
        let shown = results
        guard query.trimmingCharacters(in: .whitespaces).isEmpty else { return [Section(title: "", note: nil, entries: shown)] }
        var sections: [Section] = []
        let heres = shown.filter { $0.group == .here }
        if !heres.isEmpty { sections.append(Section(title: "IN YOUR OPEN FOLDERS", note: nil, entries: heres)) }
        sections.append(Section(title: "COMMON", note: nil, entries: shown.filter { $0.group == .common }))
        let rest = shown.filter { $0.group == .all }
        let note = InstalledTypes.shared.isScanning ? "looking at installed apps…" : "from macOS and your apps · \(rest.count.formatted())"
        sections.append(Section(title: "ALL TYPES", note: note, entries: rest))
        return sections
    }

    private func pick(_ entry: TypeEntry) {
        selection = entry.match
        done()
    }

    private func chooseFile() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        panel.message = "Choose a file of the kind you want a rule for"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        choices = FileTypeCatalog.choices(for: url)
        sample = url
    }
}

private struct TypeRow: View {
    let entry: TypeEntry
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                TypeGlyph(entry: entry, size: 22)
                Text(entry.name).lineLimit(1)
                Spacer(minLength: 6)
                Text(trailing)
                    .font(.system(size: 11.5))
                    .foregroundStyle(selected ? Color.white.opacity(0.8) : Color.secondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 8)
            .frame(height: 32)
            .foregroundStyle(selected ? Color.white : Color.primary)
            .background(RoundedRectangle(cornerRadius: 7)
                .fill(selected ? Color.accentColor : (hovering ? Color.primary.opacity(0.07) : .clear)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }

    private var trailing: String {
        var parts: [String] = []
        if let ext = entry.extensions.first, entry.match != .folders { parts.append(".\(ext)") }
        if entry.match == .folders { parts.append("not packages") }
        if let count = entry.count { parts.append(count == 1 ? "1 item" : "\(count) items") }
        return parts.joined(separator: " · ")
    }
}

// MARK: - Choose a file

/// How wide a rule made from a sample file should be, with how many of the items in view each choice matches.
private struct FileChoices: View {
    let sample: URL
    let choices: [TypeChoice]
    let items: [FileItem]
    let back: () -> Void
    let use: (Match) -> Void
    @State private var picked: Match?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: sample.path)).resizable().frame(width: 36, height: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text(sample.lastPathComponent).font(.headline).lineLimit(1).truncationMode(.middle)
                    Text("Which items should the rule match?").font(.callout).foregroundStyle(.secondary)
                }
            }
            if choices.isEmpty {
                Text("macOS has no type for this file, and it has no extension, so there is nothing to match on.")
                    .foregroundStyle(.secondary)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(choices.enumerated()), id: \.element.id) { index, choice in
                        if index > 0 { Divider() }
                        row(choice)
                    }
                }
                .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .controlBackgroundColor)))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.primary.opacity(0.1)))
                Text("Counts are for the items in the folders you have open.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            HStack {
                Button("Back", action: back)
                Spacer()
                Button("Use This") { if let match = picked ?? choices.first?.match { use(match) } }
                    .keyboardShortcut(.defaultAction)
                    .disabled(choices.isEmpty)
            }
        }
        .padding(20)
        .onAppear { picked = choices.first?.match }
    }

    private func row(_ choice: TypeChoice) -> some View {
        let on = (picked ?? choices.first?.match) == choice.match
        let count = items.filter { choice.match.matches($0) }.count
        return Button { picked = choice.match } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: on ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(on ? Color.accentColor : .secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(choice.title).fontWeight(.semibold)
                    Text(choice.detail).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 6)
                Text(count == 1 ? "1 item" : "\(count) items").font(.callout).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - App picker

private struct AppPicker: View {
    let match: Match?
    @Binding var selection: AppRef?
    let done: () -> Void

    var body: some View {
        let apps = OpenWithRules.apps(opening: match)
        VStack(alignment: .leading, spacing: 0) {
            Text(apps.isEmpty ? "NO APPS REGISTERED FOR THIS TYPE" : "APPS THAT CAN OPEN IT")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 14)
                .padding(.top, 10)
                .padding(.bottom, 4)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(apps, id: \.path) { ref in
                        AppRow(ref: ref, note: OpenWithRules.isDefault(ref, for: match) ? "macOS default" : nil,
                               selected: selection?.bundleID != nil ? selection?.bundleID == ref.bundleID : selection?.path == ref.path) {
                            selection = ref
                            done()
                        }
                    }
                }
                .padding(.horizontal, 6)
            }
            .frame(maxHeight: 280)
            Divider().padding(.vertical, 6)
            Button {
                if let url = Self.chooseApp() {
                    selection = AppRef(appURL: url)
                    done()
                }
            } label: {
                HStack(spacing: 9) {
                    Image(systemName: "plus")
                        .frame(width: 24, height: 24)
                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [3])).foregroundStyle(.secondary))
                    Text("Other App…")
                    Spacer()
                }
                .padding(.horizontal, 8)
                .frame(height: 34)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 6)
            .padding(.bottom, 6)
        }
        .frame(width: 320)
    }

    private static func chooseApp() -> URL? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        panel.message = "Choose the app to open these items with"
        return panel.runModal() == .OK ? panel.url : nil
    }
}

private struct AppRow: View {
    let ref: AppRef
    let note: String?
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                if let url = ref.url {
                    Image(nsImage: Self.icon(url)).resizable().frame(width: 24, height: 24)
                }
                Text(ref.displayName).lineLimit(1)
                Spacer()
                if let note {
                    Text(note).font(.system(size: 11.5)).foregroundStyle(selected ? Color.white.opacity(0.8) : Color.secondary)
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 34)
            .foregroundStyle(selected ? Color.white : Color.primary)
            .background(RoundedRectangle(cornerRadius: 7)
                .fill(selected ? Color.accentColor : (hovering ? Color.primary.opacity(0.07) : .clear)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }

    private static func icon(_ url: URL) -> NSImage {
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        icon.size = NSSize(width: 24, height: 24)
        return icon
    }
}
