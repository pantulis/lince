import AppKit
import SwiftUI

@main
struct LinceApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    private let app = AppModel.shared

    var body: some Scene {
        WindowGroup("Lince", id: "main", for: UUID.self) { $windowID in
            MainWindowScene(windowID: $windowID)
                .environment(app)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1180, height: 760)
        // Lince restores its own windows, and opens files sent to it itself.
        .restorationBehavior(.disabled)
        .handlesExternalEvents(matching: [])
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
        // Launched to open a folder, macOS shows no window by itself.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            AppModel.shared.showLaunchWindowIfNeeded()
        }
        #if DEBUG
        DebugSnapshot.scheduleIfRequested()
        #endif
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// A click on the Dock icon with no window open brings one back.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        guard AppModel.shared.activeWindow == nil else { return true }
        AppModel.shared.ensureWindow()
        return false
    }

    /// Folders and files sent by the `lince` command, `open -a Lince`, or dropped on the Dock icon.
    func application(_ application: NSApplication, open urls: [URL]) {
        AppModel.shared.open(urls.filter(\.isFileURL))
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        AppModel.shared.saveSession()
        AppModel.shared.isTerminating = true
        return .terminateNow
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
        // Screenshots: LINCE_APPEARANCE=light|dark, whatever the system uses.
        if let appearance = env["LINCE_APPEARANCE"] {
            NSApp.appearance = NSAppearance(named: appearance == "dark" ? .darkAqua : .aqua)
        }
        guard let path = env["LINCE_SNAPSHOT"] else { return }
        let delay = Double(env["LINCE_SNAPSHOT_DELAY"] ?? "3") ?? 3
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            if let script = env["LINCE_SCRIPT"] { run(script) }
            DispatchQueue.main.asyncAfter(deadline: .now() + (Double(env["LINCE_SNAPSHOT_AFTER"] ?? "1.5") ?? 1.5)) {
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
            case "newTab": if parts.count > 1 { app.activeWindow?.newTab(at: URL(fileURLWithPath: parts[1]), select: false) }
            case "newWindow": if parts.count > 1 { app.newWindow([URL(fileURLWithPath: parts[1])]) }
            case "moveTabToNewWindow": if let group = app.activeWindow?.activeGroup { app.moveTabToNewWindow(group) }
            case "split": app.activeWindow?.toggleSplit()
            case "focusList": app.activeList?.focus()
            case "otherPane": app.activeWindow?.focusOtherPane()
            case "swap": app.activeWindow?.swapPanes()
            case "openOther": if parts.count > 1 { app.activeWindow?.openInOtherPane(URL(fileURLWithPath: parts[1])) }
            case "copyOther": app.transferToOtherPane(move: false)
            case "mergeWindows": app.mergeAllWindows()
            case "closeWindow": app.activeWindow?.close()
            case "reopen": app.reopenClosed()
            case "dockReopen": _ = NSApp.delegate?.applicationShouldHandleReopen?(NSApp, hasVisibleWindows: false)
            case "sidebar": if parts.count > 1 { app.activeWindow?.setSidebarVisible(parts[1] == "1") }
            case "drop":
                // drop=file|folder: as if the file were dropped on the window showing that folder.
                if parts.count > 1 {
                    let p = parts[1].split(separator: "|").map { URL(fileURLWithPath: String($0)).standardizedFileURL }
                    let target = app.windows.first { $0.activeTab?.url.standardizedFileURL == p.last }
                    if p.count == 2 { app.operations.drop([p[0]], to: p[1], action: .copy, window: target) }
                }
            case "printWindows":
                let list = app.windows.map { w in "[" + w.tabs.map(\.title).joined(separator: ", ") + (w.isOpen ? "" : " closed") + "]" }
                FileHandle.standardError.write(Data("WINDOWS: \(list.joined(separator: " "))\n".utf8))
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
            case "cliInstaller": app.showCLIInstaller()
            case "settings":
                UserDefaults.standard.set(parts.count > 1 ? parts[1] : "openWith", forKey: "settingsPane")
                NSApp.activate(ignoringOtherApps: true)
                if let item = NSApp.mainMenu?.items.first?.submenu?.items.first(where: { $0.title.hasPrefix("Settings") }), let action = item.action {
                    NSApp.sendAction(action, to: item.target, from: item)
                } else {
                    NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
                }
            case "printMenu":
                let selected = app.activeList?.selectedRows.map(\.item.name).joined(separator: ", ") ?? ""
                let titles = app.activeList?.contextMenu().items.map { $0.isSeparatorItem ? "-" : $0.title } ?? []
                FileHandle.standardError.write(Data("MENU [\(selected)]: \(titles.joined(separator: " | "))\n".utf8))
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
        for (i, w) in AppModel.shared.windows.enumerated() {
            let selection = w.activeTab?.selection.map(\.name).joined(separator: " ") ?? ""
            FileHandle.standardError.write(Data("WINDOWS after \(i): \(w.tabs.map(\.title)) open=\(w.isOpen) sheet=\(w.nsWindow?.attachedSheet != nil) listFocus=\(w.listHasFocus) pane=\(w.activeGroup?.focusedIndex ?? 0) selected=[\(selection)]\n".utf8))
        }
        // Other main windows go to -window1.png and so on.
        for (i, other) in AppModel.shared.windows.dropFirst().enumerated() {
            guard let view = other.nsWindow?.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
            view.cacheDisplay(in: view.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?
                .write(to: URL(fileURLWithPath: path.replacingOccurrences(of: ".png", with: "-window\(i + 1).png")))
        }
        // The Markdown preview, if it's open, goes to -preview.png.
        if let panel = NSApp.windows.first(where: { $0 is MarkdownPreviewPanel && $0.isVisible }),
           let view = panel.contentView?.superview, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            view.cacheDisplay(in: view.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?
                .write(to: URL(fileURLWithPath: path.replacingOccurrences(of: ".png", with: "-preview.png")))
        }
        for (i, w) in NSApp.windows.enumerated() {
            FileHandle.standardError.write(Data("WINDOW \(i): \(type(of: w)) \"\(w.title)\" visible=\(w.isVisible) \(Int(w.frame.width))x\(Int(w.frame.height))\n".utf8))
        }
        // Any other visible window (Settings, popovers) goes to -extraN.png.
        for (i, w) in NSApp.windows.enumerated()
        where w.isVisible && !(w is MarkdownPreviewPanel) && AppModel.shared.windows.allSatisfy({ $0.nsWindow !== w }) {
            guard let view = w.contentView?.superview ?? w.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
            view.cacheDisplay(in: view.bounds, to: rep)
            FileHandle.standardError.write(Data("EXTRA \(i): \(type(of: w)) \"\(w.title)\" \(Int(w.frame.width))x\(Int(w.frame.height)) id=\(w.windowNumber)\n".utf8))
            try? rep.representation(using: .png, properties: [:])?
                .write(to: URL(fileURLWithPath: path.replacingOccurrences(of: ".png", with: "-extra\(i).png")))
            // LINCE_WINDOW_CAPTURE=1: also a real window capture (rounded, with its shadow) to -windowN.png.
            if ProcessInfo.processInfo.environment["LINCE_WINDOW_CAPTURE"] != nil, w.styleMask.contains(.titled) {
                let task = Process()
                task.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                task.arguments = ["-x", "-l", String(w.windowNumber), path.replacingOccurrences(of: ".png", with: "-window-extra\(i).png")]
                do { try task.run(); task.waitUntilExit(); FileHandle.standardError.write(Data("SCREENCAPTURE status \(task.terminationStatus)\n".utf8)) } catch { FileHandle.standardError.write(Data("SCREENCAPTURE \(error)\n".utf8)) }
            }
        }
        guard let window = AppModel.shared.activeWindow?.nsWindow ?? NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }),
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
            // Where it sits over the main window, from the window's top left, in points.
            let origin = CGPoint(x: panel.frame.minX - window.frame.minX, y: window.frame.maxY - panel.frame.maxY)
            FileHandle.standardError.write(Data("PANEL \(i) \(Int(origin.x)) \(Int(origin.y))\n".utf8))
            try? prep.representation(using: .png, properties: [:])?
                .write(to: URL(fileURLWithPath: path.replacingOccurrences(of: ".png", with: "-panel\(i).png")))
        }
    }
}
#endif
