import AppKit
import LinceCore
import SwiftUI

/// Lince › Settings… (⌘,)
struct SettingsView: View {
    var body: some View {
        TabView {
            Tab("General", systemImage: "gearshape") { GeneralSettings() }
            Tab("View", systemImage: "eye") { ViewSettings() }
            Tab("Command Line", systemImage: "terminal") { CommandLineSettings() }
            Tab("Privacy", systemImage: "hand.raised") { PrivacySettings() }
        }
        .frame(width: 500)
        .scenePadding()
    }
}

// MARK: - General

private struct GeneralSettings: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var prefs = app.prefs
        Form {
            Section {
                LabeledContent("Start folder:") {
                    HStack(spacing: 6) {
                        Image(nsImage: icon(for: prefs.startFolder))
                            .resizable()
                            .frame(width: 16, height: 16)
                        Text(prefs.startFolderPath == nil ? "Home" : CLIInstaller.abbreviate(prefs.startFolder.path))
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(prefs.startFolder.path)
                        Button("Choose…", action: chooseStartFolder)
                            .padding(.leading, 4)
                        if prefs.startFolderPath != nil {
                            Button("Use Home") { prefs.startFolderPath = nil }
                        }
                    }
                }
                Picker("New tabs open:", selection: $prefs.newTabLocation) {
                    Text("The current folder").tag(NewTabLocation.currentFolder)
                    Text("The start folder").tag(NewTabLocation.startFolder)
                }
                .pickerStyle(.radioGroup)
                Toggle("Reopen tabs from last time when Lince starts", isOn: $prefs.restoreTabs)
            }
            Section {
                Toggle("Show favorites bar", isOn: $prefs.favoritesBarVisible)
                Toggle("Show sidebar", isOn: $prefs.sidebarVisible)
                Toggle("Show inspector", isOn: $prefs.inspectorVisible)
            }
            UpdateSettings()
        }
        .formStyle(.grouped)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func icon(for url: URL) -> NSImage {
        let image = NSWorkspace.shared.icon(forFile: url.path)
        image.size = NSSize(width: 16, height: 16)
        return image
    }

    private func chooseStartFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = "Choose"
        panel.message = "Choose the folder new windows and tabs start in"
        panel.directoryURL = app.prefs.startFolder
        guard panel.runModal() == .OK, let url = panel.url else { return }
        app.prefs.startFolderPath = url.standardizedFileURL.path
    }
}

private struct UpdateSettings: View {
    @Bindable private var updater = Updater.shared

    var body: some View {
        Section {
            Toggle("Check for updates automatically", isOn: $updater.automaticallyChecks)
            Toggle("Download and install updates automatically", isOn: $updater.automaticallyDownloads)
                .disabled(!updater.automaticallyChecks)
            HStack {
                Spacer()
                Button("Check Now") { updater.checkForUpdates() }
                    .disabled(!updater.canCheckForUpdates)
            }
        } footer: {
            if !updater.isRunning {
                Text("Updates are off in development builds.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .disabled(!updater.isRunning)
    }
}

// MARK: - View

private struct ViewSettings: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var prefs = app.prefs
        Form {
            Section {
                Toggle("Show hidden files", isOn: $prefs.showHidden)
                Toggle("Show filename extensions", isOn: $prefs.showExtensions)
                Toggle("Keep folders on top when sorting", isOn: $prefs.sortOrder.foldersFirst)
                Toggle("Calculate folder sizes", isOn: $prefs.calculateFolderSizes)
            } footer: {
                Text("These apply to every folder. Lince never writes .DS_Store files.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Section("Columns") {
                ForEach(Column.allCases.filter { $0 != .name }) { column in
                    Toggle(column.title, isOn: Binding(
                        get: { prefs.visibleColumns.contains(column) },
                        set: { on in
                            if on { prefs.visibleColumns.insert(column) } else { prefs.visibleColumns.remove(column) }
                        }))
                }
            }
        }
        .formStyle(.grouped)
        .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Command Line

private struct CommandLineSettings: View {
    @Environment(AppModel.self) private var app
    @State private var installer = CLIInstaller()

    var body: some View {
        Form {
            Section {
                if installer.isLoading {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Checking…").foregroundStyle(.secondary)
                    }
                } else if installer.installedIn.isEmpty {
                    Label("The lince command isn't installed.", systemImage: "xmark.circle")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(installer.installedIn) { folder in
                        LabeledContent {
                            statusText(folder)
                        } label: {
                            Text(folder.displayPath + "/lince").font(.system(.body, design: .monospaced))
                        }
                    }
                }
                HStack {
                    Spacer()
                    Button(installer.installedIn.isEmpty ? "Install…" : "Manage…", action: openInstaller)
                        .disabled(installer.isLoading)
                }
            } header: {
                Text("Open folders in Lince from Terminal")
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    Text("lince .     lince ~/src     lince notes.txt")
                        .font(.system(.footnote, design: .monospaced))
                    Text("Each folder opens in a new tab. A file opens its folder with the file selected.")
                        .font(.footnote)
                }
                .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .fixedSize(horizontal: false, vertical: true)
        .task { await installer.refresh() }
        .onChange(of: app.showCLIInstaller) { _, showing in
            if !showing { Task { await installer.refresh() } }
        }
    }

    /// The installer is a sheet on the main window: bring that window forward and show it.
    private func openInstaller() {
        app.showCLIInstaller = true
        app.openMainWindow?()
        NSApp.activate()
        NSApp.windows.first { $0.identifier?.rawValue.hasPrefix("main") == true }?.makeKeyAndOrderFront(nil)
    }

    @ViewBuilder
    private func statusText(_ folder: BinFolder) -> some View {
        if case .installed(let upToDate) = folder.status {
            HStack(spacing: 6) {
                Text(upToDate ? "Up to date" : "Outdated").foregroundStyle(upToDate ? .green : .orange)
                if !folder.onPath { Text("· not on PATH").foregroundStyle(.secondary) }
            }
        }
    }
}

// MARK: - Privacy

private struct PrivacySettings: View {
    @Environment(AppModel.self) private var app
    @State private var hasAccess = AppModel.hasFullDiskAccess

    var body: some View {
        @Bindable var prefs = app.prefs
        Form {
            Section {
                LabeledContent("Full Disk Access:") {
                    HStack(spacing: 10) {
                        Label(hasAccess ? "Allowed" : "Not allowed",
                              systemImage: hasAccess ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(hasAccess ? .green : .orange)
                        Button("Open System Settings…") {
                            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
                        }
                    }
                }
                Toggle("Remind me at launch when Full Disk Access is missing", isOn: $prefs.remindFullDiskAccess)
                    .disabled(hasAccess)
            } footer: {
                Text("With Full Disk Access, Lince can browse every folder like Finder does, including protected places such as Mail, Safari and other apps' data.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .formStyle(.grouped)
        .fixedSize(horizontal: false, vertical: true)
        // Pick up a change made in System Settings when the user comes back.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            hasAccess = AppModel.hasFullDiskAccess
        }
    }
}
