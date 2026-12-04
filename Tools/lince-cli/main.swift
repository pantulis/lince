// lince — open folders in Lince from the terminal.
//
//   lince              open the current folder
//   lince .            same
//   lince ~/src a b    open each folder in its own tab
//   lince notes.txt    open the file's folder with the file selected
//
// The tool finds Lince by bundle identifier, so it keeps working wherever Lince.app lives.

import AppKit

let bundleIdentifier = "dev.lince.Lince"
let version = "0.1.0"

let usage = """
    Usage: lince [options] [path ...]

    Opens each folder in a new Lince tab. A file opens its folder with the file selected.
    With no path, opens the current folder.

    Options:
      -b, --background   don't bring Lince to the front
      -h, --help         show this help
      -v, --version      show the version
    """

func fail(_ message: String, code: Int32 = 1) -> Never {
    FileHandle.standardError.write(Data("lince: \(message)\n".utf8))
    exit(code)
}

var activate = true
var paths: [String] = []
var optionsEnded = false

for arg in CommandLine.arguments.dropFirst() {
    if optionsEnded || !arg.hasPrefix("-") || arg == "-" {
        paths.append(arg)
        continue
    }
    switch arg {
    case "--": optionsEnded = true
    case "-b", "--background": activate = false
    case "-h", "--help":
        print(usage)
        exit(0)
    case "-v", "--version":
        print("lince \(version) (\(bundleIdentifier))")
        exit(0)
    default:
        fail("unknown option '\(arg)'\n\n\(usage)", code: 64)
    }
}

if paths.isEmpty { paths = ["."] }

let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
var urls: [URL] = []
var missing = false
for path in paths {
    let expanded = (path as NSString).expandingTildeInPath
    let url = URL(fileURLWithPath: expanded, relativeTo: cwd).standardizedFileURL
    if FileManager.default.fileExists(atPath: url.path) {
        urls.append(url)
    } else {
        FileHandle.standardError.write(Data("lince: no such file or folder: \(path)\n".utf8))
        missing = true
    }
}

guard !urls.isEmpty else { exit(1) }

guard NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier) != nil else {
    fail("can't find Lince.app. Open it once so macOS registers it, then try again.")
}

// Hand the paths to /usr/bin/open. NSWorkspace's open API returns before LaunchServices has
// delivered the request, and a command-line tool that exits right away loses it; `open` waits
// for delivery to finish.
let open = Process()
open.executableURL = URL(fileURLWithPath: "/usr/bin/open")
open.arguments = ["-b", bundleIdentifier] + (activate ? [] : ["-g"]) + urls.map(\.path)
do {
    try open.run()
    open.waitUntilExit()
} catch {
    fail("couldn't open Lince: \(error.localizedDescription)")
}
guard open.terminationStatus == 0 else { fail("couldn't open Lince (open exited with \(open.terminationStatus))") }

exit(missing ? 1 : 0)
