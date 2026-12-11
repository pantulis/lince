import AppKit
import LinceCore
import Observation
import UniformTypeIdentifiers

extension AppRef {
    /// Where the app is now: found by bundle identifier, else at the path it had.
    var url: URL? {
        if let bundleID, let found = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) { return found }
        return FileManager.default.fileExists(atPath: path) ? URL(fileURLWithPath: path) : nil
    }

    var displayName: String {
        if let url { return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "") }
        return ((path as NSString).lastPathComponent as NSString).deletingPathExtension
    }

    init(appURL: URL) {
        self.init(bundleID: Bundle(url: appURL)?.bundleIdentifier, path: appURL.path)
    }
}

/// The "Open with …" items Settings › Open With adds to a context menu.
enum OpenWithRules {
    struct Choice {
        let name: String
        let url: URL
    }

    /// The apps to offer for a selection, in rule order. An app that's gone is left out.
    static func choices(for items: [FileItem], rules: [OpenRule]) -> [Choice] {
        OpenRules.apps(for: items, rules: rules).compactMap { ref in
            ref.url.map { Choice(name: ref.displayName, url: $0) }
        }
    }

    /// Apps macOS says can open this kind of item, the default first.
    static func apps(opening match: Match?) -> [AppRef] {
        let urls: [URL]
        var defaultURL: URL?
        switch match {
        case .type(let id):
            guard let type = UTType(id) else { return [] }
            urls = NSWorkspace.shared.urlsForApplications(toOpen: type)
            defaultURL = NSWorkspace.shared.urlForApplication(toOpen: type)
        case .folders:
            urls = NSWorkspace.shared.urlsForApplications(toOpen: .folder)
            defaultURL = nil
        case .fileExtension(let ext):
            guard let type = UTType(filenameExtension: ext), !type.isDynamic else { return [] }
            urls = NSWorkspace.shared.urlsForApplications(toOpen: type)
            defaultURL = NSWorkspace.shared.urlForApplication(toOpen: type)
        case nil:
            return []
        }
        var ordered = urls
        if let defaultURL, let i = ordered.firstIndex(of: defaultURL) { ordered.insert(ordered.remove(at: i), at: 0) }
        return ordered.map { AppRef(appURL: $0) }
    }

    static func isDefault(_ app: AppRef, for match: Match?) -> Bool {
        guard case .type(let id) = match, let type = UTType(id),
              let url = NSWorkspace.shared.urlForApplication(toOpen: type) else { return false }
        return AppRef(appURL: url).bundleID == app.bundleID && app.bundleID != nil
    }
}

/// The types the picker lists under "All types": scanned once, in the background, from the apps installed.
@Observable
final class InstalledTypes {
    static let shared = InstalledTypes()

    private(set) var entries: [TypeEntry] = []
    private(set) var isScanning = false
    private var scanned = false

    func scanIfNeeded() {
        guard !scanned else { return }
        scanned = true
        isScanning = true
        Task.detached(priority: .utility) {
            let found = InstalledTypeScanner.scan()
            await MainActor.run {
                self.entries = found
                self.isScanning = false
            }
        }
    }
}

// MARK: - "Add Open With Rule for This Item…"

extension AppModel {
    /// "Add Open With Rule for PDF document…": the menu title for the kind of `url`, or nil when a rule for that kind already exists.
    func openRuleTitle(for url: URL) -> String? {
        guard let match = FileTypeCatalog.choices(for: url).first?.match,
              !prefs.openRules.contains(where: { $0.match == match }) else { return nil }
        return "Add Open With Rule for \(TypeDisplay.entry(for: match).name)…"
    }

    /// Adds a rule for the kind of `url` (its own type, or its extension) and shows it in Settings › Open With,
    /// with the app list open for the user to finish it.
    func addOpenRule(for url: URL) {
        guard let match = FileTypeCatalog.choices(for: url).first?.match else { return }
        let rule: OpenRule
        if let open = prefs.openRules.first(where: { $0.match == match && $0.app == nil }) {
            rule = open
        } else {
            rule = OpenRule(match: match)
            prefs.openRules.append(rule)
        }
        OpenWithRequest.appPickRule = rule.id
        UserDefaults.standard.set("openWith", forKey: "settingsPane")
        NSApp.activate(ignoringOtherApps: true)
        if let item = NSApp.mainMenu?.items.first?.submenu?.items.first(where: { $0.title.hasPrefix("Settings") }), let action = item.action {
            NSApp.sendAction(action, to: item.target, from: item)
        } else {
            NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
        }
    }
}

/// The rule whose app list Settings should open as soon as it shows.
enum OpenWithRequest {
    static var appPickRule: UUID?
}
