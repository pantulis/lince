# Lince — Product Specification (v1)

> *Lince* (Spanish: lynx) — a fast, sharp-eyed file manager for macOS.

## 1. Vision

Lince is a **"Better Finder"**: it looks and behaves like Finder, so there is nothing new to learn, and it fixes Finder's long-standing pain points: slow listing, awkward navigation, poor sorting, opaque file operations, and weak search.

It runs **alongside** Finder as a standalone app. It does not try to replace the Desktop or intercept system "Reveal in Finder" actions.

### Non-goals (v1)
- Becoming the system default folder handler.
- Mac App Store distribution.
- Developer integration (see §9 Future).
- Icon, column and gallery view modes.

## 2. Platform & distribution

| Item | Decision |
|---|---|
| Minimum OS | macOS 15 Sequoia (Apple Silicon and Intel, one download each) |
| Distribution | Personal / Developer ID, notarized |
| Sandbox | **No.** The app needs full file system access |
| Permissions | The user grants Full Disk Access, with in-app guidance on first launch |

## 3. Window & tabs

- **Any number of windows** (⌘N, close with ⇧⌘W), each with a **custom tab strip** (not native NSWindow tabbing).
- A tab moves to another window by dragging it onto that window's tab strip. **Move Tab to New Window** and **Merge All Windows** are in the Window menu. Dragging a tab out of every window to make a new one is not supported yet.
- Files drag between windows with the same rules as within one. A name conflict is asked about in the window the items were dropped on.
- Folders opened from outside (the `lince` command, `open -a`, the Dock icon) open in a new window.
- Tabs: new (⌘T), close (⌘W), reopen closed tab or window (⇧⌘T), next/previous (⌃Tab / ⌃⇧Tab, ⇧⌘] / ⇧⌘[), reorder by dragging, open a folder in a new tab (⌘-double-click or ⌘-click in the sidebar).
- Each tab has its own **back/forward history** (⌘[ / ⌘]).
- **Session restore:** on relaunch, Lince restores every window (position and panels) and every tab with its path, history, selection, scroll position and expanded outline rows. If a path no longer exists, the tab falls back to the nearest existing ancestor.
- **Split view:** a tab can show two folders side by side (⌘\ or the toolbar button). Each pane has its own history, selection and filter, its own location bar and a status line. The toolbar, sidebar, inspector and menus act on the focused pane. ⇥ switches panes, F5 and F6 copy or move the selection to the other one, ⌘U swaps them, ⌥⌘U shows the focused folder in both, and ⌘W closes the focused pane. Narrow panes leave out columns that don't fit.
- Layout: a toolbar (back and forward, favorites bar, filter, view toggles) over sidebar | file list (one or two panes, each under its location bar) | inspector. The sidebar, inspector and favorites bar can each be hidden. Each window has its own layout and panel widths; a new window copies the front one.

## 4. Navigation

- **Editable location bar.** ⌘L (and ⇧⌘G) focuses it. It accepts absolute paths, `~`, and paths relative to the current folder, with **Tab completion** and a dropdown of suggestions. Return navigates. If the path is a file, Lince navigates to its parent and selects the file.
- **Clickable breadcrumb** when the bar isn't being edited. Each segment can be clicked, and ⌘-click opens it in a new tab. Segments are drop targets for drag and drop.
- Go to the enclosing folder (⌘↑) and open the selection (⌘↓ / Return per Finder semantics, see §8).
- Go menu: Home, Desktop, Documents, Downloads, Applications, iCloud Drive, Computer, plus Recent Folders.

## 5. File list (List view with outline)

The only view mode in v1.

- Expandable disclosure rows (→ / ← expand and collapse; ⌥ expands recursively).
- Columns: Name, Date Modified, Date Created, Date Added, Size, Kind, Tags (read-only display), iCloud status. Columns can be shown/hidden, reordered and resized.
- **Sorting:** click a column header. **Folders are listed first** (optional, on by default). Name sorting is "natural" (`file2` before `file10`), using Finder-compatible localized comparison.
- **Hidden files:** toggle with ⇧⌘. (the same shortcut as Finder).
- **File extensions:** a global show/hide setting.
- **Folder sizes:** calculated in the background, shown progressively with a spinner until done, and cached. Calculation is cancelled when the user navigates away.
- **View settings are global only.** Sort order, columns, text and icon size, relative dates, icon previews, the “..” row and the hidden-files toggle apply to every folder. They're set in **View › Show View Options (⌘J)**, a floating panel like Finder's, or in Settings › View. No per-folder settings, and **no `.DS_Store` files are ever written**.
- **Type-to-select:** typing a name selects the first matching item (Finder behavior).
- Live updates: external changes (files created, renamed or deleted) appear within about 300 ms without losing the selection or scroll position.
- Drag and drop: within Lince, to and from Finder and other apps, and onto sidebar items and breadcrumb segments. ⌥ forces copy and ⌘ forces move (Finder semantics).
- **Open with your own apps.** Settings › Open With pairs kinds of items with apps. Each rule is a type (picked from a list of the file types macOS and the installed apps know, or from a sample file; or files ending in an extension macOS has no type for; or folders) and an app (apps macOS says can open that type, or any app). A matching selection gets **Open with <app>** items in the context menu, right after Open With for files and with the Open items for folders, in the order of the rules and once per app. A type covers its subtypes, and with several items selected an app is offered only if every item matches. Nothing is typed, and Finder extensions can't be used: they run only inside Finder.
- Context menu: Open, Open With ▸, Get Info / Inspector, Rename, Duplicate, Compress, Copy, Paste, Move to Trash, Copy as Pathname, Show in Finder, Quick Look, Tags ▸ (apply), Services ▸.

## 6. Locations

| Location | v1 support |
|---|---|
| Local disks (APFS/HFS+) | Full |
| External/USB volumes | Listed in the sidebar with Eject. Normal browsing |
| **iCloud Drive / File Provider** (Dropbox, Google Drive, OneDrive…) | **Full:** status badges (in cloud / downloading / downloaded / uploading / error), Download Now, Remove Download (evict). Listing never triggers a download |
| **Mounted network shares** (SMB/NFS) | Browsing never blocks the UI: listing is asynchronous, can be cancelled, and has a timeout. No "Connect to Server" UI in v1 |
| Archives as folders | Not in v1 |

## 7. Sidebar

- **Favorites.** Lince keeps its own list. Defaults: Home, Desktop, Documents, Downloads, Applications, iCloud Drive. Add a folder by dragging it in or with ⌃⌘T. Reorder and remove items. Favorites are drop targets.
- **Devices & Volumes.** Mounted disks and shares, each with an eject button and a free-space indicator. The list updates live when volumes are mounted or unmounted.
- No tags section and no Recents section in v1.

## 8. Keyboard

**Finder's shortcuts exactly**, including:

| Action | Shortcut |
|---|---|
| Open selection | ⌘↓ / ⌘O |
| Enclosing folder | ⌘↑ |
| Rename | Return |
| Move to Trash | ⌘⌫ |
| Delete immediately | ⌥⌘⌫ (with confirmation) |
| Duplicate | ⌘D |
| New folder | ⇧⌘N |
| Quick Look | Space |
| Get Info / toggle inspector | ⌘I / ⇧⌘I* |
| Go to folder | ⇧⌘G (also ⌘L) |
| Copy / Paste / Move here | ⌘C / ⌘V / ⌥⌘V |
| Show hidden files | ⇧⌘. |
| Back / Forward | ⌘[ / ⌘] |
| Home / Desktop / Downloads / Applications | ⇧⌘H / ⇧⌘D / ⌥⌘L / ⇧⌘A |
| Find | ⌘F |

\*Finder uses ⇧⌘P for the preview pane. Lince maps that to the inspector toggle too.

Plus **type-to-select**. **Custom user-defined shortcuts** come later, but the command layer is designed for them now (see DESIGN.md §8).

## 9. File operations

- **A visible operations queue:** a toolbar indicator plus a popover listing the active and queued copy, move, trash and duplicate jobs, with progress, speed and ETA, and pause, resume and cancel for each job.
- Operations run concurrently across different volumes and serially on the same volume (configurable later).
- **Name conflicts:** a Finder-like dialog with **Replace / Skip / Keep Both / Merge** (Merge is for folders) and an **"Apply to all"** checkbox. A conflict pauses only the job that hit it.
- **Multi-level undo** (⌘Z / ⇧⌘Z) for rename, move, copy, new folder, duplicate and trash. Undoing a trash puts the item back. Permanent delete can't be undone (the confirmation dialog says so).
- Trash goes through the system, so Finder's **Put Back** keeps working.
- The sidebar ends with the **Trash**, with empty and full icons. Items dragged onto it are moved to the Trash. While a window shows the Trash, its row is replaced by an **Empty Trash** button. Clicking it shows `~/.Trash`; **Empty Trash…** in its context menu permanently deletes, after confirmation, what's in it and in the user's trash folders on local disks.
- In a trash folder, **Put Back** (⌘⌫, File menu, context menu) returns items using the locations macOS records in the folder's `.DS_Store`. It never replaces an existing item, and recreates a missing folder.
- Moving to the Trash is confirmed first, and plays Finder's Trash sound (unless interface sound effects are off).
- Errors (permissions, disk full, file in use) are reported per item, with Retry / Skip. One error never aborts the whole job silently.
- APFS clone copies are used whenever the source and destination volumes allow it.

## 10. Search

- **Filter as you type** (⌘F with the scope set to "This folder"): instantly filters the visible list by name, using a fuzzy or substring match.
- **Spotlight search** (scope "This folder and subfolders" or "This Mac"): results stream into a results list that has the same columns plus a "Where" column. You can sort the results, open them, reveal them and drag them.
- Esc clears the search and returns to the folder.

## 11. Preview / Inspector pane

- **Embedded Quick Look** preview of the selection, so anything Quick Look can show, Lince can show.
- **Metadata panel:** name, kind, size (with folder sizes calculated), created/modified/added/last opened dates, location (path, click to copy), dimensions/duration, EXIF (camera, lens, exposure, GPS), Where From, tags, permissions/owner, and iCloud status.
- Multiple selection: a summary of the item count and total size.
- Space opens a full Quick Look panel (QLPreviewPanel), same as Finder.

## 12. Performance targets

| Scenario | Target |
|---|---|
| Open a folder with 1,000 items | First rows < 50 ms, complete < 150 ms |
| Open a folder with 100,000 items | First rows < 100 ms, complete < 2 s, UI stays responsive throughout |
| Slow or unreachable network share | UI never blocks. "Loading…" appears after 200 ms and the load can be cancelled |
| Scrolling | 120 fps on ProMotion displays, with no hitches from thumbnail or icon loading |
| External change shown in the list | < 300 ms |
| Cold launch to an interactive window | < 500 ms |

## 13. Future (post-v1)

- **Dev integration:** Open in Terminal or an editor, Copy Path variants, git status badges and an integrated terminal pane.
- Icon/grid, column and gallery view modes.
- Archives browsed as folders.
- Connect to Server (SMB/NFS/SFTP).
- Batch rename (regex/pattern with a live preview).
- Tags in the sidebar, Recents and smart folders.
- Per-folder view settings.
- User-defined keyboard shortcuts and a command palette.
- Default folder handler and a global hotkey.
