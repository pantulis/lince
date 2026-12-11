# Lince

[![Release](https://github.com/pantulis/lince/actions/workflows/release.yml/badge.svg)](https://github.com/pantulis/lince/actions/workflows/release.yml)
[![Build provenance: attested](https://img.shields.io/badge/build%20provenance-attested-2ea44f?logo=github)](https://github.com/pantulis/lince/attestations)

*Lince* (Spanish: lynx) is a fast, native macOS file manager: a "Better Finder".
See [docs/SPEC.md](docs/SPEC.md) and [docs/DESIGN.md](docs/DESIGN.md).

## A quick tour

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/overview-dark.png">
  <img alt="The Lince window: tabs at the top, then back and forward buttons with the favorites bar, the sidebar on the left, a breadcrumb location bar over a file list with an expanded folder, and the inspector with an image preview on the right" src="docs/screenshots/overview-light.png">
</picture>

One window, from top to bottom:

- **Tabs and windows.** ⌘T opens a tab, ⌘N a window, and ⌘W closes a tab. Drag files or tabs between windows. Each tab keeps its own back/forward history (⌘[ / ⌘]), and Lince reopens your windows and tabs where you left them.
- **Favorites bar.** Your own shortcuts to folders and files. More on it below.
- **Open with your apps.** In Settings › Open With, pick a type of item (PDFs, images, folders…) and an app, and an **Open with …** item appears in the right-click menu for matching selections.
- **Sidebar.** Favorite folders, plus your disks with their free space and an eject button. At the bottom is the Trash: drag items onto it, open it to put them back, or empty it.
- **Location bar.** Click any part of the path to go there, or press ⌘L to type a path, with Tab completion.
- **File list.** Click the arrow next to a folder, or press →, to expand it in place. Folder sizes are calculated in the background. ⇧⌘. shows hidden files.
- **Inspector.** A preview and the details of the selection. ⌘I shows it and ⇧⌘P shows or hides it.

The keyboard shortcuts are the same as Finder's, so Return renames, ⌘⌫ moves to the Trash and Space opens Quick Look.
Press ⌘J for View Options: sorting, columns, text and icon size, relative dates and icon previews, for every folder.

Drag and drop follows Finder's rules too, wherever you drop: the file list, a sidebar folder or disk, a part of
the location bar, the other pane, or a tab. Items move within a disk and are copied to another disk; hold ⌥ to copy, ⌘ to move
or ⌥⌘ to make aliases. Rest on a tab while dragging to switch to it, and drop a folder on the empty tab bar to
open it in a new tab.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/split-dark.png">
  <img alt="A split tab: the Documents folder on the left, focused and with two files selected, and Downloads on the right, each with its own location bar and status line" src="docs/screenshots/split-light.png">
</picture>

**Split view.** Press ⌘\ or use the toolbar button to see two folders side by side in a tab. Each pane has its own location bar, history and filter; the toolbar, sidebar and inspector act on the focused one. ⇥ switches panes, F5 copies and F6 moves the selection to the other pane (with **fn** on most Mac keyboards), ⌘U swaps them, and ⌘W closes the focused one. Or just drag between them.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/favorites-bar-dark.png">
  <img alt="A folder on the favorites bar opened as a menu, listing a PDF and two folders, with Open All in Tabs and New Folder Inside…" src="docs/screenshots/favorites-bar-light.png">
</picture>

**Favorites bar.** Entries on the bar open a folder or file in one click. Group entries into folders on the bar: a folder opens as a menu, and **Open All in Tabs** opens everything in it at once.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/open-with-dark.png">
  <img alt="Settings, Open With: four rules pairing PDF documents with Preview and Safari, Markdown documents with TextEdit and Folders with Terminal" src="docs/screenshots/open-with-light.png">
</picture>

**Open with your own apps.** In Settings › Open With, add a rule: pick a kind of item from the list of types macOS and your apps know (or **Choose a File…** to use a sample), then the app that should open it. Matching files and folders then get **Open with …** items in the right-click menu, with the app's icon. Right-click a file and choose **Add Open With Rule for …** to start a rule for its type, with the app list already open. Nothing to type, and no Finder extensions needed.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/filter-dark.png">
  <img alt="The Downloads folder filtered by &quot;pdf&quot;, showing two PDF files and the search scope buttons" src="docs/screenshots/filter-light.png">
</picture>

**Filter and search.** Press ⌘F and type to filter the current folder as you type. Switch the scope to search the folder and its subfolders, or the whole Mac, with Spotlight. Esc returns to the folder.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/markdown-preview-dark.png">
  <img alt="A README.md file shown in Lince's Markdown preview, with headings, a code block, a table, a checklist and a formula" src="docs/screenshots/markdown-preview-light.png">
</picture>

**Markdown preview.** Press Space on a Markdown file to read it rendered, with tables, checklists, code and formulas. See [Markdown preview](#markdown-preview) below.

## Download

Get the latest disk image from [Releases](https://github.com/pantulis/lince/releases/latest):
`Lince-<version>-apple-silicon.dmg` for Apple Silicon Macs or `Lince-<version>-intel.dmg` for
Intel Macs (macOS 15 or later). Open it and drag Lince to Applications. Lince checks for updates itself (Lince › Check for Updates…).

### Verify your download

Release builds are made by a [GitHub Actions workflow](.github/workflows/release.yml) from the
tagged source, not on a developer's Mac. The workflow publishes a signed
[build provenance attestation](https://docs.github.com/actions/security-for-github-actions/using-artifact-attestations)
for each disk image. To check that a download was built from this repository, install the
[GitHub CLI](https://cli.github.com) and run:

```sh
gh attestation verify ~/Downloads/Lince-0.3.0-apple-silicon.dmg --repo pantulis/lince
```

It fails for any file that wasn't built by this repository's release workflow; add
`--format json` to see the workflow run and the commit the disk image was built from. The
[Attestations](https://github.com/pantulis/lince/attestations) page lists every attested
file. (0.1.0 was built before the workflow existed and has no attestation.)

The app and disk image are also signed with the developer's Developer ID and notarized by Apple:

```sh
spctl -a -t open --context context:primary-signature -vv ~/Downloads/Lince-0.3.0-apple-silicon.dmg
# source=Notarized Developer ID, origin=Developer ID Application: Juan Lupion (33FY7WN3VV)
```

You can also build Lince yourself, as below. See [docs/RELEASING.md](docs/RELEASING.md) for
how releases are made.

## Requirements

- macOS 15 Sequoia or later to run Lince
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
