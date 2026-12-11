# Changelog

What's new in each version of Lince. Each version's section becomes its release notes on
GitHub and in the update window (see [docs/RELEASING.md](docs/RELEASING.md)).

## [Unreleased]

## [0.5.1] - 2026-12-11

### Fixed

- Lince crashed when you removed a rule in Settings › Open With.

## [0.5.0] - 2026-12-11

### Added

- **Split view.** ⌘\ or the toolbar button shows two folders side by side in a tab, each with its
  own path bar. Drag between them, copy or move with **F5** and **F6**, switch with **⇥**, swap with ⌘U, or right-click a
  folder and choose **Open in Other Pane**.
- **Open with your own apps.** Settings › Open With pairs types of items (picked from the file types macOS and your apps know, or from a sample file) with apps, and the right-click menu then offers **Open with …**, with the app's icon, for matching files and folders. Right-click a file and choose **Add Open With Rule for …** to start a rule for its type.

### Changed

- The favorites bar now sits in the toolbar, next to the back and forward buttons, and the location
  bar is below it, above the file list.

## [0.4.0] - 2026-12-08

### Added

- **Multiple windows.** ⌘N opens a new one and ⇧⌘W closes it. Put two folders side by side and
  drag files between them, with the same move and copy rules as within a window.
- **Move tabs between windows** by dragging them onto another window's tab bar, or with
  **Move Tab to New Window** and **Merge All Windows** in the Window menu. A tab's right-click
  menu also has **Move Tab to Window**, listing your other windows. Pausing over a
  window while dragging a tab brings it to the front.
- **The Trash is at the bottom of the sidebar**, showing whether it's empty. Click it to see
  what's inside, drag items onto it to trash them, or right-click it to empty it. While you're looking in the Trash,
  it becomes an **Empty Trash** button.
- **Put Back** (⌘⌫ or right-click, in the Trash) returns items to where they were.
- Lince now asks before moving items to the Trash, and plays Finder's Trash sound.
- **Open in New Window** for folders in the list, sidebar, favorites bar and location bar.
- Each window keeps its own sidebar, inspector and favorites bar, and Lince reopens all your
  windows where you left them. ⇧⌘T also reopens a closed window.

### Changed

- The tab bar can be hidden while a window has only one tab (View menu or Settings › General).
- **Settings** has a sidebar of sections, like System Settings, instead of tabs across the top.
- Folders opened with the `lince` command, `open -a` or the Dock icon now open in a new window.
- The **“..” row** can be turned off, in Settings › View or View Options (⌘J), and its arrow
  is smaller.

### Fixed

- Dragging a tab moved the window instead of the tab.
- ⌥⌘-dragging from the file list now makes an alias, with the arrow on the pointer. It made a
  copy before.
- Opening an alias to a folder now shows the folder in Lince, not in Finder.
- Aliases and symbolic links show their original's icon with an arrow, in the list and while
  dragging.

## [0.3.0] - 2026-12-07

### Added

- **Lince now runs on macOS 15 Sequoia**, and there is a separate download for **Intel Macs**.
  Releases have one disk image for Apple Silicon and one for Intel, and each updates itself
  from its own feed.

### Changed

- **A smaller Lince for Apple Silicon**: it no longer carries the Intel version of the app and
  the `lince` command, so the download and the installed app are about 20% smaller than 0.2.0.
- On macOS 15 the sidebar and inspector backgrounds are lighter.

## [0.2.0] - 2026-12-05

### Added

- **Drop files on a tab** to move or copy them into that tab's folder. Rest on a tab while
  dragging to switch to it, so you can drop into one of its subfolders.
- **Drop a folder on the empty tab bar** to open it in a new tab.
- **Drag a part of the location bar** to the favorites bar or the sidebar to bookmark that folder,
  or to the tab bar to open it.
- **⌥⌘-drag makes aliases**, as in Finder.
- **Collapsible sidebar**: a sidebar button in the toolbar, or drag the divider all the way left.
  Drag from the window's left edge, or press ⌃⌘S, to bring it back.
- **View Options** (View › Show View Options, ⌘J), a floating panel like Finder's with all the
  list's view settings. New ones: **text size** (10–16 pt), **icon size** (small or large),
  **relative dates** ("Today at 12:21" or the full date) and **icon previews** (thumbnails of
  images and documents). They apply to every folder.
- The About window links to this changelog.

### Changed

- Drag and drop follows Finder's rules everywhere: the file list, sidebar folders and disks,
  the location bar and tabs. Items move within a disk and are copied to another disk; ⌥ copies,
  ⌘ moves. Items on a read-only disk, such as a disk image, are always copied. Copies show a
  "+" on the pointer before you drop.
- **Copy Path** is now **Copy as Pathname** (⌥⌘C), Finder's name for it.
- On the favorites bar, **Rename…** is now **Rename Bookmark…** or **Rename Bookmarks Folder…**,
  to make clear it doesn't rename the file or folder itself.

### Fixed

- Dropping files on the location bar moved them even from another disk, removing the
  originals. It now copies, like the rest of Lince.
- The sidebar and location bar accepted impossible drops, such as a folder into itself.
- The resize pointer could stay on screen after a panel closed under it.
- Hiding a column, such as Date Modified, replaced it with a second Name column.
- Changes in Settings › View, such as columns or filename extensions, didn't show in open tabs
  until they reloaded.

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

[Unreleased]: https://github.com/pantulis/lince/compare/v0.5.1...HEAD
[0.5.1]: https://github.com/pantulis/lince/compare/v0.5.0...v0.5.1
[0.5.0]: https://github.com/pantulis/lince/compare/v0.4.0...v0.5.0
[0.4.0]: https://github.com/pantulis/lince/compare/v0.3.0...v0.4.0
[0.3.0]: https://github.com/pantulis/lince/compare/v0.2.0...v0.3.0
[0.2.0]: https://github.com/pantulis/lince/compare/v0.1.1...v0.2.0
[0.1.1]: https://github.com/pantulis/lince/releases/tag/v0.1.1
[0.1.0]: https://github.com/pantulis/lince/releases/tag/v0.1.0
