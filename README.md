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
