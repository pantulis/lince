import AppKit
import SwiftUI

/// Sheet for Lince › Install Command Line Tool…: pick a bin folder and install `lince` there.
struct CLIInstallView: View {
    @Environment(AppModel.self) private var app
    @Environment(WindowModel.self) private var window
    @State private var installer = CLIInstaller()
    @State private var selection: BinFolder.ID?
    @State private var message: (text: String, isError: Bool)?
    @State private var confirmReplace = false

    private var selected: BinFolder? { installer.folders.first { $0.id == selection } }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            if installer.isLoading {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Looking at your shell's PATH…").foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 220)
            } else {
                folderList
                pathHint
            }
            if let message {
                Label(message.text, systemImage: message.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                    .foregroundStyle(message.isError ? .orange : .green)
                    .textSelection(.enabled)
            }
            buttons
        }
        .padding(20)
        .frame(width: 560)
        .task {
            await installer.refresh()
            selectDefault()
        }
        .confirmationDialog("Replace the existing “lince” in \(selected?.displayPath ?? "")?",
                            isPresented: $confirmReplace) {
            Button("Replace", role: .destructive) { install(force: true) }
        } message: {
            Text("A different program with that name is already installed there. It will be overwritten.")
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Install the lince Command").font(.title2.bold())
            Text("Open folders in Lince from Terminal. Each folder opens in a new tab; a file opens its folder with the file selected.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 16) {
                ForEach(["lince .", "lince ~/src", "lince notes.txt"], id: \.self) { example in
                    Text(example).font(.system(.callout, design: .monospaced))
                }
            }
            .padding(.top, 2)
        }
    }

    private var folderList: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Install into:").font(.headline)
            List(selection: $selection) {
                ForEach(installer.folders) { folder in
                    FolderRow(folder: folder)
                        .tag(folder.id)
                        .selectionDisabled(!folder.writable)
                }
            }
            .listStyle(.bordered(alternatesRowBackgrounds: false))
            .frame(height: 210)
            Button("Choose Another Folder…", action: chooseFolder)
                .buttonStyle(.link)
        }
    }

    @ViewBuilder
    private var pathHint: some View {
        if let folder = selected, !folder.onPath {
            let hint = installer.pathLine(for: folder)
            VStack(alignment: .leading, spacing: 6) {
                Text("\(folder.displayPath) isn't on your PATH yet. Add this line to \(hint.file), then open a new terminal window:")
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Text(hint.line)
                        .font(.system(.callout, design: .monospaced))
                        .textSelection(.enabled)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.06)))
                    Button("Copy") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(hint.line, forType: .string)
                    }
                }
            }
        }
    }

    private var buttons: some View {
        HStack {
            if let folder = selected, case .installed = folder.status {
                Button("Uninstall") { uninstall(folder) }
            }
            Spacer()
            Button("Done") { window.showCLIInstaller = false }
                .keyboardShortcut(.cancelAction)
            Button(installTitle) { install(force: false) }
                .keyboardShortcut(.defaultAction)
                .disabled(selected?.writable != true || !installer.hasBundledTool || installer.isLoading)
        }
    }

    private var installTitle: String {
        switch selected?.status {
        case .installed(upToDate: true)?: "Reinstall"
        case .installed(upToDate: false)?: "Update"
        default: "Install"
        }
    }

    // MARK: Actions

    /// Prefer where it's already installed, then the first writable folder on PATH, then ~/.local/bin.
    private func selectDefault() {
        let folders = installer.folders
        selection = (installer.installedIn.first
            ?? folders.first { $0.writable && $0.onPath && $0.url.path.hasPrefix(NSHomeDirectory()) }
            ?? folders.first { $0.writable && $0.onPath }
            ?? folders.first { $0.writable })?.id
        if !installer.hasBundledTool {
            message = ("This build of Lince doesn't include the command-line tool.", true)
        }
    }

    private func install(force: Bool) {
        guard let folder = selected else { return }
        if folder.status == .otherProgram && !force {
            confirmReplace = true
            return
        }
        do {
            try installer.install(into: folder)
            let next = folder.onPath ? "Try “lince .” in a new terminal window." : "Add the folder to your PATH as shown, then try “lince .”."
            message = ("Installed \(folder.displayPath)/lince. \(next)", false)
        } catch {
            message = (error.localizedDescription, true)
        }
        Task { await installer.refresh() }
    }

    private func uninstall(_ folder: BinFolder) {
        do {
            try installer.uninstall(from: folder)
            message = ("Removed \(folder.displayPath)/lince.", false)
        } catch {
            message = (error.localizedDescription, true)
        }
        Task { await installer.refresh() }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Choose"
        panel.message = "Choose a folder to install the lince command into"
        panel.directoryURL = FileManager.default.homeDirectoryForCurrentUser
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task {
            await installer.addFolder(url.standardizedFileURL)
            selection = url.standardizedFileURL.path
        }
    }
}

private struct FolderRow: View {
    let folder: BinFolder

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: folder.exists ? "folder" : "folder.badge.plus")
                .foregroundStyle(.secondary)
                .frame(width: 18)
            Text(folder.displayPath).font(.system(.body, design: .monospaced))
            Spacer()
            badges
        }
        .opacity(folder.writable ? 1 : 0.5)
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var badges: some View {
        HStack(spacing: 6) {
            switch folder.status {
            case .installed(let upToDate):
                Badge(upToDate ? "Installed" : "Outdated", color: upToDate ? .green : .orange)
            case .otherProgram:
                Badge("Other lince", color: .orange)
            case .notInstalled:
                EmptyView()
            }
            if !folder.writable {
                Badge("Needs admin", color: .secondary)
            } else if !folder.exists {
                Badge("Will be created", color: .secondary)
            }
            Badge(folder.onPath ? "On PATH" : "Not on PATH", color: folder.onPath ? .blue : .secondary)
        }
    }
}

private struct Badge: View {
    let text: String
    let color: Color
    init(_ text: String, color: Color) { self.text = text; self.color = color }

    var body: some View {
        Text(text)
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().strokeBorder(color.opacity(0.5)))
    }
}
