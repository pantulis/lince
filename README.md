# Lince

*Lince* (Spanish: lynx) is a fast, native macOS file manager: a "Better Finder".
See [docs/SPEC.md](docs/SPEC.md) and [docs/DESIGN.md](docs/DESIGN.md).

## Requirements

- macOS 26 Tahoe or later
- Xcode 26+ and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`)

## Build & run

```sh
xcodegen generate            # creates Lince.xcodeproj from project.yml
open Lince.xcodeproj         # then ⌘R
# or from the command line:
xcodebuild -project Lince.xcodeproj -scheme Lince -derivedDataPath build/DerivedData build
open build/DerivedData/Build/Products/Debug/Lince.app
```

For full access to protected folders, grant Lince **Full Disk Access** in
System Settings › Privacy & Security.

## Command-line tool

Lince ships a `lince` command inside the app (`Lince.app/Contents/Helpers/lince`).
Install it from **Lince › Install Command Line Tool…**, choosing `~/.local/bin`, `~/bin`,
Homebrew's bin folder, any writable folder on your PATH, or another folder. No admin rights needed.

```sh
lince                # open the current folder
lince ~/src a b      # each folder in a new tab
lince notes.txt      # open its folder with the file selected
lince -b .           # don't bring Lince to the front
```

The tool finds Lince by bundle ID, so it keeps working if you move the app. Source: `Tools/lince-cli`.

## Tests

```sh
cd Packages/LinceCore
swift test                                              # unit tests
LINCE_BENCH=1 swift test -c release --filter Benchmark  # 100k-file listing benchmark
```

## Layout

```
App/                    SwiftUI shell + AppKit file list
  Model/                AppModel, TabModel, FileTree, OperationCenter, Preferences, …
  FileList/             NSOutlineView controller, cells, icon cache
  Window/               Main window, tab strip, toolbar, location bar
  Sidebar/ Inspector/ Search/ Operations/
Packages/LinceCore/     UI-free core (Swift package)
  CLinceScan/           getattrlistbulk(2) scanner in C
  LinceCore/            Lister, watcher (FSEvents), sorting, folder sizes,
                        file operation engine (copyfile + clones), iCloud status, session
```

## Debug snapshot hook (Debug builds only)

`LINCE_SNAPSHOT=/tmp/out.png LINCE_SNAPSHOT_QUIT=1 LINCE_OPEN=~/src LINCE_SCRIPT="expand=0,select=1" Lince.app/Contents/MacOS/Lince`
renders the window to a PNG without needing Screen Recording permission.

Set `LINCE_SUPPORT_DIR=/some/folder` to use a throwaway data folder (favorites, favorites bar, session) instead of `~/Library/Application Support/Lince`.

## Markdown preview

Space on a Markdown file (`.md`, `.markdown`, …) opens Lince's own read-only preview instead of
Quick Look. It follows the selection, reloads when the file changes, and Space or Esc closes it.
Rendering uses [swift-markdown-engine](https://github.com/nodes-app/swift-markdown-engine).

## License

Lince is MIT licensed — see [LICENSE](LICENSE).

### Third-party licenses

The app includes these components, under their own licenses. Their full texts ship in the app
(**Lince › About Lince › Acknowledgements**) and in [`App/Acknowledgements`](App/Acknowledgements).

| Component | License | Used for |
|---|---|---|
| [swift-markdown-engine](https://github.com/nodes-app/swift-markdown-engine) | Apache 2.0 | Markdown preview |
| [highlight.js](https://highlightjs.org) (bundled by swift-markdown-engine) | BSD 3-Clause | Code highlighting in the preview |
| [SwiftMath](https://github.com/mgriebling/SwiftMath) | MIT | LaTeX formulas in the preview |
| iosMath (part of SwiftMath) | MIT | Math typesetting |
| XITS, Asana, Euler, Fira, Garamond, KpMath, Lete Sans, Libertinus and Noto Sans Math fonts (bundled by SwiftMath) | SIL Open Font License 1.1 | Formula fonts |
| Latin Modern Math and TeX Gyre Termes Math fonts (bundled by SwiftMath) | GUST Font License | Formula fonts |

When a dependency is added or updated, update `App/Acknowledgements` and `AcknowledgementsView.swift`.
