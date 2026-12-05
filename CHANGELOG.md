# Changelog

What's new in each version of Lince. Each version's section becomes its release notes on
GitHub and in the update window (see [docs/RELEASING.md](docs/RELEASING.md)).

## [Unreleased]

### Added

- **Drop files on a tab** to move or copy them into that tab's folder. Rest on a tab while
  dragging to switch to it, so you can drop into one of its subfolders.
- **Drop a folder on the empty tab bar** to open it in a new tab.
- **Drag a part of the location bar** to the favorites bar or the sidebar to bookmark that folder,
  or to the tab bar to open it.
- **⌥⌘-drag makes aliases**, as in Finder.
- **Collapsible sidebar**: a sidebar button in the toolbar, or drag the divider all the way left.
  Drag from the window's left edge, or press ⌃⌘S, to bring it back.
- The About window links to this changelog.

### Changed

- Drag and drop follows Finder's rules everywhere: the file list, sidebar folders and disks,
  the location bar and tabs. Items move within a disk and are copied to another disk; ⌥ copies,
  ⌘ moves. Items on a read-only disk, such as a disk image, are always copied. Copies show a
  "+" on the pointer before you drop.

### Fixed

- Dropping files on the location bar moved them even from another disk, removing the
  originals. It now copies, like the rest of Lince.
- The sidebar and location bar accepted impossible drops, such as a folder into itself.
- The resize pointer could stay on screen after a panel closed under it.

## [0.1.1] - 2026-12-05

No changes to the app. This is the first release built by GitHub Actions from the public source
code, with a [build provenance attestation](README.md#verify-your-download): you can check that
your download was built from this repository with
`gh attestation verify Lince-0.1.1.dmg --repo pantulis/lince`.

## [0.1.0] - 2026-12-05

The first release.

- **Tabs** with their own back and forward history, restored when Lince reopens.
- **Location bar**: click any part of the path, or press ⌘L to type one, with Tab completion.
- **Favorites bar** with folders that open as menus, and **Open All in Tabs**.
- **Sidebar** with favorite folders and your disks, their free space and an eject button.
- **File list** that expands folders in place, calculates folder sizes in the background and
  lists very large folders quickly, plus a ".." row for the enclosing folder.
- **Inspector** with a preview, metadata, photo details and iCloud status.
- **Filter as you type** (⌘F), or search the folder or the whole Mac with Spotlight.
- **Markdown preview** on Space, with tables, checklists, code and formulas.
- File operations that run in the background, ask what to do about name conflicts, and can be
  undone. Finder's keyboard shortcuts.
- The **`lince` command-line tool** opens folders in Lince from Terminal.
- **Automatic updates**, signed and notarized by Apple.

[Unreleased]: https://github.com/pantulis/lince/compare/v0.1.1...HEAD
[0.1.1]: https://github.com/pantulis/lince/releases/tag/v0.1.1
[0.1.0]: https://github.com/pantulis/lince/releases/tag/v0.1.0
