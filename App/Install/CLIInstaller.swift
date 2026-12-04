import AppKit
import Observation

/// A folder the `lince` command can be installed into.
struct BinFolder: Identifiable, Equatable {
    enum Status: Equatable {
        case notInstalled
        case installed(upToDate: Bool)
        /// Some other program named `lince` is there.
        case otherProgram
    }

    var url: URL
    var exists: Bool
    var writable: Bool
    var onPath: Bool
    var status: Status

    var id: String { url.path }
    var displayPath: String { CLIInstaller.abbreviate(url.path) }
    var toolURL: URL { url.appendingPathComponent(CLIInstaller.toolName) }
}

/// Installs the `lince` command (bundled at Lince.app/Contents/Helpers/lince) into a bin folder
/// in the user's home or another folder they can write to. No administrator rights are used.
@Observable
final class CLIInstaller {
    static let toolName = "lince"

    private(set) var folders: [BinFolder] = []
    private(set) var shellPath: [String] = []
    private(set) var shellName = "zsh"
    private(set) var isLoading = true

    var bundledTool: URL { Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/\(Self.toolName)") }
    var hasBundledTool: Bool { FileManager.default.isExecutableFile(atPath: bundledTool.path) }

    /// Folders where Lince's `lince` is currently installed.
    var installedIn: [BinFolder] {
        folders.filter { if case .installed = $0.status { true } else { false } }
    }

    private var extraFolders: [URL] = []

    // MARK: Discovery

    func refresh() async {
        isLoading = true
        let shell = Self.loginShell()
        shellName = URL(fileURLWithPath: shell).lastPathComponent
        shellPath = await Self.loginShellPATH(shell)
        folders = candidateFolders().map(inspect)
        isLoading = false
    }

    /// The popular per-user bin folders, Homebrew's, `/usr/local/bin`, any other user-writable
    /// folder already on the shell's PATH, and folders the user picked.
    private func candidateFolders() -> [URL] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        var urls = [
            home.appendingPathComponent(".local/bin"),
            home.appendingPathComponent("bin"),
            home.appendingPathComponent(".bin"),
            URL(fileURLWithPath: "/opt/homebrew/bin"),
            URL(fileURLWithPath: "/usr/local/bin"),
        ]
        let system = ["/bin", "/sbin", "/usr/bin", "/usr/sbin", "/System", "/Library/Apple", "/Applications"]
        for entry in shellPath where !entry.isEmpty {
            let url = URL(fileURLWithPath: (entry as NSString).expandingTildeInPath).standardizedFileURL
            guard !system.contains(where: { url.path == $0 || url.path.hasPrefix($0 + "/") }),
                  !url.path.contains(".app/"),
                  FileManager.default.isWritableFile(atPath: url.path) else { continue }
            urls.append(url)
        }
        urls.append(contentsOf: extraFolders)
        var seen = Set<String>()
        return urls.filter { url in
            let path = url.standardizedFileURL.path
            guard !seen.contains(path) else { return false }
            seen.insert(path)
            // Show system-wide folders only when they exist.
            let inHome = path.hasPrefix(home.path + "/")
            return inHome || FileManager.default.fileExists(atPath: path) || extraFolders.contains(url)
        }
    }

    private func inspect(_ url: URL) -> BinFolder {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        let exists = fm.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
        let writable = exists ? fm.isWritableFile(atPath: url.path) : Self.canCreate(url)
        let onPath = shellPath.contains { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath).standardizedFileURL.path == url.standardizedFileURL.path }
        return BinFolder(url: url, exists: exists, writable: writable, onPath: onPath, status: status(of: url.appendingPathComponent(Self.toolName)))
    }

    private func status(of tool: URL) -> BinFolder.Status {
        guard let installed = try? Data(contentsOf: tool) else { return .notInstalled }
        if let bundled = try? Data(contentsOf: bundledTool), installed == bundled { return .installed(upToDate: true) }
        // Older builds of our tool carry the bundle identifier; anything else isn't ours.
        if installed.range(of: Data("dev.lince.Lince".utf8)) != nil { return .installed(upToDate: false) }
        return .otherProgram
    }

    private static func canCreate(_ url: URL) -> Bool {
        var parent = url.deletingLastPathComponent()
        while !FileManager.default.fileExists(atPath: parent.path), parent.path != "/" {
            parent = parent.deletingLastPathComponent()
        }
        return FileManager.default.isWritableFile(atPath: parent.path)
    }

    func addFolder(_ url: URL) async {
        if !extraFolders.contains(url) { extraFolders.append(url) }
        await refresh()
    }

    // MARK: Install / uninstall

    enum InstallError: LocalizedError {
        case missingTool, notWritable(String)
        var errorDescription: String? {
            switch self {
            case .missingTool: "This copy of Lince doesn't include the command-line tool."
            case .notWritable(let path): "You don't have permission to write to \(path)."
            }
        }
    }

    func install(into folder: BinFolder) throws {
        guard hasBundledTool else { throw InstallError.missingTool }
        guard folder.writable else { throw InstallError.notWritable(folder.displayPath) }
        let fm = FileManager.default
        try fm.createDirectory(at: folder.url, withIntermediateDirectories: true)
        let dest = folder.toolURL
        let temp = folder.url.appendingPathComponent(".\(Self.toolName).installing")
        try? fm.removeItem(at: temp)
        try fm.copyItem(at: bundledTool, to: temp)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: temp.path)
        // Replace atomically so a running `lince` never sees a half-written file.
        if fm.fileExists(atPath: dest.path) || (try? dest.checkResourceIsReachable()) == true {
            _ = try fm.replaceItemAt(dest, withItemAt: temp)
        } else {
            try fm.moveItem(at: temp, to: dest)
        }
    }

    func uninstall(from folder: BinFolder) throws {
        guard case .installed = folder.status else { return }
        try FileManager.default.removeItem(at: folder.toolURL)
    }

    // MARK: Shell

    /// The line to add to the shell's startup file so `folder` is on PATH.
    func pathLine(for folder: BinFolder) -> (file: String, line: String) {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let dir = folder.url.path.hasPrefix(home + "/")
            ? "$HOME" + folder.url.path.dropFirst(home.count)
            : folder.url.path
        switch shellName {
        case "fish": return ("~/.config/fish/config.fish", "fish_add_path \(dir)")
        case "bash": return ("~/.bash_profile", "export PATH=\"\(dir):$PATH\"")
        default: return ("~/.zshrc", "export PATH=\"\(dir):$PATH\"")
        }
    }

    static func loginShell() -> String {
        if let pw = getpwuid(getuid()), let shell = pw.pointee.pw_shell { return String(cString: shell) }
        return ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
    }

    /// PATH as the user's interactive login shell sets it. Apps launched from the Finder get a
    /// minimal PATH, so ask the shell. Gives up after a few seconds.
    static func loginShellPATH(_ shell: String) async -> [String] {
        await Task.detached {
            let marker = "__LINCE_PATH__"
            let process = Process()
            process.executableURL = URL(fileURLWithPath: shell)
            process.arguments = ["-l", "-i", "-c", "printf '\(marker)%s\(marker)' \"$PATH\""]
            let out = Pipe()
            process.standardOutput = out
            process.standardError = FileHandle.nullDevice
            process.standardInput = FileHandle.nullDevice
            do { try process.run() } catch { return [] }
            let killer = DispatchWorkItem { if process.isRunning { process.terminate() } }
            DispatchQueue.global().asyncAfter(deadline: .now() + 4, execute: killer)
            let data = out.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            killer.cancel()
            let text = String(decoding: data, as: UTF8.self)
            let parts = text.components(separatedBy: marker)
            guard parts.count >= 3 else { return [] }
            let separator: Character = shell.hasSuffix("fish") ? " " : ":"
            return parts[1].split(separator: separator).map(String.init)
        }.value
    }

    static func abbreviate(_ path: String) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return path == home ? "~" : path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
    }
}
