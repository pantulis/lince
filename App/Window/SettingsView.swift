import AppKit
import LinceCore
import SwiftUI

/// Lince › Settings… (⌘,): a sidebar of panes, like System Settings.
struct SettingsView: View {
    @AppStorage("settingsPane") private var pane = Pane.general

    enum Pane: String, CaseIterable, Identifiable {
        case general, view, openWith, commandLine, privacy

        var id: String { rawValue }

        var title: String {
            switch self {
            case .general: "General"
            case .view: "View"
            case .openWith: "Open With"
            case .commandLine: "Command Line"
            case .privacy: "Privacy"
            }
        }

        var symbol: String {
            switch self {
            case .general: "gearshape"
            case .view: "eye"
            case .openWith: "arrow.up.forward.app"
            case .commandLine: "terminal"
            case .privacy: "hand.raised"
            }
        }
    }

    var body: some View {
        NavigationSplitView {
            List(Pane.allCases, selection: Binding<Pane?>(get: { pane }, set: { pane = $0 ?? pane })) { pane in
                Label(pane.title, systemImage: pane.symbol).tag(pane)
            }
            .navigationSplitViewColumnWidth(190)
            .toolbar(removing: .sidebarToggle)
        } detail: {
            Group {
                switch pane {
                case .general: GeneralSettings()
                case .view: ViewSettings()
                case .openWith: OpenWithSettings()
                case .commandLine: CommandLineSettings()
                case .privacy: PrivacySettings()
                }
            }
            .navigationTitle(pane.title)
        }
        .frame(width: 720, height: 520)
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
                Toggle("Reopen windows and tabs from last time when Lince starts", isOn: $prefs.restoreTabs)
            }
            Section {
                Toggle("Show favorites bar", isOn: Binding(get: { prefs.favoritesBarVisible },
                                                          set: { app.setLayout(\.favoritesBarVisible, \.favoritesBarVisible, $0) }))
                Toggle("Show sidebar", isOn: Binding(get: { prefs.sidebarVisible },
                                                     set: { app.setLayout(\.sidebarVisible, \.sidebarVisible, $0) }))
                Toggle("Show inspector", isOn: Binding(get: { prefs.inspectorVisible },
                                                       set: { app.setLayout(\.inspectorVisible, \.inspectorVisible, $0) }))
                Toggle(isOn: $prefs.alwaysShowTabBar) {
                    Text("Always show the tab bar")
                    Text("When off, it appears once a window has two or more tabs.")
                }
            }
            UpdateSettings()
        }
        .formStyle(.grouped)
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
    var body: some View { ViewOptionsForm() }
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
        .task { await installer.refresh() }
        .onChange(of: app.activeWindow?.showCLIInstaller ?? false) { _, showing in
            if !showing { Task { await installer.refresh() } }
        }
    }

    /// The installer is a sheet on a main window: bring one forward and show it.
    private func openInstaller() {
        app.showCLIInstaller()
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
        // Pick up a change made in System Settings when the user comes back.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            hasAccess = AppModel.hasFullDiskAccess
        }
    }
}
