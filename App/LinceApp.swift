import AppKit
import SwiftUI

@main
struct LinceApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    private let app = AppModel.shared

    var body: some Scene {
        Window("Lince", id: "main") {
            MainWindowView()
                .environment(app)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1180, height: 760)
        .commands { LinceCommands(app: app) }

        Window("About Lince", id: "about") {
            AboutView()
        }
        .windowResizability(.contentSize)
        .windowStyle(.hiddenTitleBar)
        .restorationBehavior(.disabled)
        .commandsRemoved()

        Window("View Options", id: "viewOptions") {
            ViewOptionsPanel()
                .environment(app)
        }
        .windowResizability(.contentSize)
        .windowLevel(.floating)
        .defaultPosition(.topTrailing)
        .restorationBehavior(.disabled)
        .commandsRemoved()

        Window("Acknowledgements", id: "acknowledgements") {
            AcknowledgementsView()
        }
        .defaultSize(width: 860, height: 620)
        .restorationBehavior(.disabled)
        .commandsRemoved()

        Settings {
            SettingsView()
                .environment(app)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSWindow.allowsAutomaticWindowTabbing = false
        NSApp.registerServicesMenuSendTypes(FileOutlineView.serviceSendTypes, returnTypes: [])
        _ = Updater.shared   // starts Sparkle's scheduled checks (Release builds)
        #if DEBUG
        DebugSnapshot.scheduleIfRequested()
        #endif
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// Folders and files sent by the `lince` command, `open -a Lince`, or dropped on the Dock icon.
    func application(_ application: NSApplication, open urls: [URL]) {
        AppModel.shared.open(urls.filter(\.isFileURL))
    }

    func applicationWillTerminate(_ notification: Notification) {
        AppModel.shared.saveSession()
    }
}

#if DEBUG
/// Development aid: `LINCE_SNAPSHOT=/path/out.png` renders the main window to a PNG after launch
/// (and `LINCE_SNAPSHOT_QUIT=1` quits afterwards). `LINCE_OPEN=/path` opens that folder first.
extension Notification.Name {
    static let debugOpenBarFolder = Notification.Name("LinceDebugOpenBarFolder")
    static let debugOpenWindow = Notification.Name("LinceDebugOpenWindow")
}

enum DebugSnapshot {
    static func scheduleIfRequested() {
        let env = ProcessInfo.processInfo.environment
        if let open = env["LINCE_OPEN"] {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                AppModel.shared.go(to: URL(fileURLWithPath: open))
            }
        }
        guard let path = env["LINCE_SNAPSHOT"] else { return }
        let delay = Double(env["LINCE_SNAPSHOT_DELAY"] ?? "3") ?? 3
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            if let script = env["LINCE_SCRIPT"] { run(script) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                capture(to: path)
                if env["LINCE_SNAPSHOT_QUIT"] != nil { NSApp.terminate(nil) }
            }
        }
    }

    /// Tiny scripted interactions for screenshots: comma-separated commands.
    static func run(_ script: String) {
        let app = AppModel.shared
        for cmd in script.split(separator: ",").map({ $0.trimmingCharacters(in: .whitespaces) }) {
            let parts = cmd.split(separator: "=", maxSplits: 1).map(String.init)
            switch parts[0] {
            case "selectFirst": app.activeList?.outline.selectRowIndexes([0], byExtendingSelection: false)
            case "select": if parts.count > 1, let i = Int(parts[1]) { app.activeList?.outline.selectRowIndexes([i], byExtendingSelection: false) }
            case "expand": if parts.count > 1, let i = Int(parts[1]), let item = app.activeList?.outline.item(atRow: i) { app.activeList?.outline.expandItem(item) }
            case "hidden": app.toggleHidden()
            case "filter": if parts.count > 1 { app.activeTab?.searchText = parts[1] }
            case "spotlight": if parts.count > 1 { app.activeTab?.searchText = parts[1]; app.activeTab?.searchScope = .subfolders }
            case "newTab": if parts.count > 1 { app.newTab(at: URL(fileURLWithPath: parts[1]), select: false) }
            case "editLocation": app.editLocation()
            case "inspector": app.showInspector()
            case "column": if parts.count > 1, let col = Column(rawValue: parts[1]) { app.toggleColumn(col) }
            case "textSize": if parts.count > 1, let size = Double(parts[1]) { app.setListTextSize(size) }
            case "iconSize": if parts.count > 1, let size = ListIconSize(rawValue: parts[1]) { app.setListIconSize(size) }
            case "relativeDates": if parts.count > 1 { app.setRelativeDates(parts[1] == "1") }
            case "previews": if parts.count > 1 { app.setIconPreviews(parts[1] == "1") }
            case "printColumns":
                let titles = app.activeList?.outline.tableColumns.map(\.title) ?? []
                FileHandle.standardError.write(Data("COLUMNS: \(titles.joined(separator: " | "))\n".utf8))
            case "preview":
                if let url = app.activeList?.selectedURLs.first, MarkdownPreview.isMarkdown(url) { MarkdownPreview.shared.show(url) }
            case "cliInstaller": app.showCLIInstaller = true
            case "window": if parts.count > 1 { NotificationCenter.default.post(name: .debugOpenWindow, object: parts[1]) }
            case "barFolder", "barSubfolder":
                // barFolder=N opens the Nth bar entry's panel; barSubfolder=N opens row N of the last panel.
                if parts.count > 1, let i = Int(parts[1]) {
                    NotificationCenter.default.post(name: .debugOpenBarFolder, object: nil,
                                                    userInfo: ["index": i, "sub": parts[0] == "barSubfolder"])
                }
            case "transfer":
                if parts.count > 1 {
                    let p = parts[1].split(separator: "|").map { URL(fileURLWithPath: String($0)) }
                    if p.count == 2 { app.operations.transfer([p[0]], to: p[1], move: false) }
                }
            default: break
            }
        }
    }

    static func capture(to path: String) {
        guard let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }),
              let view = window.contentView?.superview ?? window.contentView else { return }
        let bounds = view.bounds
        guard let rep = view.bitmapImageRepForCachingDisplay(in: bounds) else { return }
        view.cacheDisplay(in: bounds, to: rep)
        if let data = rep.representation(using: .png, properties: [:]) {
            try? data.write(to: URL(fileURLWithPath: path))
        }
        if let sheet = window.attachedSheet, let sv = sheet.contentView,
           let srep = sv.bitmapImageRepForCachingDisplay(in: sv.bounds) {
            sv.cacheDisplay(in: sv.bounds, to: srep)
            try? srep.representation(using: .png, properties: [:])?
                .write(to: URL(fileURLWithPath: path.replacingOccurrences(of: ".png", with: "-sheet.png")))
        }
        for (i, panel) in NSApp.windows.filter({ $0 is FolderPanel && $0.isVisible }).enumerated() {
            guard let pv = panel.contentView, let prep = pv.bitmapImageRepForCachingDisplay(in: pv.bounds) else { continue }
            pv.cacheDisplay(in: pv.bounds, to: prep)
            try? prep.representation(using: .png, properties: [:])?
                .write(to: URL(fileURLWithPath: path.replacingOccurrences(of: ".png", with: "-panel\(i).png")))
        }
    }
}
#endif
