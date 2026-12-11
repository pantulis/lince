# Lince — Technical Design (v1)

See [SPEC.md](SPEC.md) for product requirements.

## 1. Overview

```
┌──────────────────────────── Lince.app (SwiftUI App) ─────────────────────────────┐
│  WindowScene ── TabStrip ── Sidebar │ FileListController (AppKit) │ Inspector    │
│                     ▲                         ▲                       ▲          │
│                     └──── @Observable state: AppModel / TabModel ─────┘          │
│                                               │                                  │
│  Commands (menus, shortcuts, context menus) ──┤                                  │
├───────────────────────────────────────────────┼──────────────────────────────────┤
│                     LinceCore (Swift package, no UI)                             │
│  DirectoryLister · DirectoryWatcher · ItemStore · SortEngine · FolderSizer        │
│  FileOperationQueue · UndoJournal · SearchService · VolumeMonitor                 │
│  CloudStatusProvider · SessionStore · Preferences · ItemDecorator protocol        │
└───────────────────────────────────────────────────────────────────────────────────┘
```

- **Swift 6, strict concurrency.** The core services are `actor`s. UI state is `@MainActor @Observable`.
- **Two targets:** the `Lince` app (UI) and the `LinceCore` SwiftPM package (logic and unit tests). The UI never calls file system APIs directly.
- No third-party dependencies in v1.

## 2. Project layout

```
Lince/
├── Lince.xcodeproj
├── App/                      # SwiftUI app, scenes, commands
│   ├── LinceApp.swift
│   ├── Window/               # MainWindow, TabStrip, Toolbar, LocationBar
│   ├── Sidebar/
│   ├── FileList/             # NSOutlineView controller + representable
│   ├── Inspector/            # QLPreviewView wrapper + metadata panel
│   ├── Operations/           # Queue popover, conflict dialog
│   └── Search/
├── Packages/LinceCore/
│   ├── Sources/LinceCore/
│   │   ├── Listing/          # DirectoryLister (getattrlistbulk), FileItem
│   │   ├── Watching/         # FSEvents wrapper
│   │   ├── Sorting/
│   │   ├── Sizing/
│   │   ├── Operations/       # FileOperationQueue, copyfile bridge, UndoJournal
│   │   ├── Search/
│   │   ├── Volumes/
│   │   ├── Cloud/
│   │   ├── Session/
│   │   └── Decorators/       # ItemDecorator extension point (future git badges)
│   └── Tests/LinceCoreTests/
└── docs/
```

## 3. Data model

```swift
struct FileItem: Identifiable, Sendable, Hashable {
    let id: FileID              // (volume fsid, inode/fileID), stable across renames
    var url: URL
    var name: String
    var isDirectory: Bool
    var isPackage: Bool         // .app, .bundle → shown as files
    var isHidden: Bool
    var isSymlink: Bool
    var size: Int64?            // nil for dirs until FolderSizer reports
    var created, modified, added: Date?
    var kindUTI: String?
    var cloud: CloudStatus?     // nil when not on a File Provider domain
    var tags: [String]
}
```

- **Identity** uses `(fsid, fileID)`, so a rename or move inside a folder updates the row in place instead of deleting and re-inserting it. This preserves the selection and keeps diffs small.
- `ItemStore` (one per open directory node) holds the `[FileItem]` for that node and publishes **diffs** (`inserted / removed / updated / moved` index sets) to the UI.

## 4. Directory listing

**`DirectoryLister` (actor)** uses `getattrlistbulk(2)` directly, through a small C shim or the Swift `Darwin` import:

- It requests `ATTR_CMN_NAME | OBJTYPE | FILEID | FSID | CRTIME | MODTIME | ADDEDTIME | FLAGS` and `ATTR_FILE_DATALENGTH` in a single call per buffer (about 256 KB).
- It **streams** batches as an `AsyncThrowingStream<[FileItem], Error>`. The UI shows the first batch immediately.
- `FileItem` does **not** fetch the UTI or kind string during listing. The Kind column is resolved lazily from the extension through `UTType` (cached), and Launch Services is used only for the items visible on screen.
- **Hidden files** are detected from a leading dot or `UF_HIDDEN` in `ATTR_CMN_FLAGS`.
- **Cancellation:** cooperative, checked between buffers. A listing for a tab that navigated away is cancelled.
- **Network shares:** the same code path runs on a dedicated `DispatchQueue`-backed executor, so a stalled `getattrlistbulk` never blocks other listings. A 200 ms timer switches the UI to "Loading…", and a configurable timeout (15 s) shows an error state with Retry.
- **Fallback:** if a filesystem returns `ENOTSUP`, the lister falls back to `FileManager.enumerator(at:includingPropertiesForKeys:)`.

### Cloud / File Provider
`CloudStatusProvider` decides whether a URL lives in a File Provider domain by checking `URLResourceValues.isUbiquitousItem` once per directory. For those directories only, it fetches the `ubiquitousItemDownloadingStatus`, `isDownloading`, `isUploading` and `ubiquitousItemDownloadingError` keys **in a batch, for visible rows only**.

- It never reads file contents, so dataless files stay dataless. The `getattrlistbulk` metadata calls do not materialize files.
- Download uses `FileManager.startDownloadingUbiquitousItem(at:)`. Evict uses `evictUbiquitousItem(at:)`.
- Third-party providers (Dropbox and others) expose the same keys through `NSFileProviderManager`-backed URLs, so they are handled the same way.

## 5. Watching for changes

**`DirectoryWatcher`** wraps `FSEventStreamCreate` with `kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagNoDefer`:

- One stream per **set of visible directories** (the current folder plus every expanded outline node, across all tabs). The stream is rebuilt, debounced, whenever that set changes.
- Latency is 0.1 s. Events are coalesced per directory over a 100 ms window.
- For each affected directory, the watcher **re-lists only that directory** (not the subtree) and diffs the result against the `ItemStore` by `FileID`. This is cheap and avoids trusting FSEvents' coalesced flags.
- `kFSEventStreamEventFlagMustScanSubDirs` and root-changed flags trigger a full re-list.
- Network volumes often don't deliver FSEvents. The fallback is polling the visible directories every 3 s while the window is key.

## 6. Sorting

- `SortEngine` sorts off the main actor. A comparator chain applies **folders first** (when enabled), then the active column, then a stable tiebreak by name.
- Name comparison uses `localizedStandardCompare`, which gives natural number ordering and matches Finder.
- Incremental changes are placed into the already-sorted array by binary insertion, so there is no full re-sort per FSEvent.
- Sort settings are **global** (`Preferences`), and changing them re-sorts every open `ItemStore`.

## 7. UI layer

### Window & tabs

- A `WindowTab` is one entry in the strip and holds one or two `TabModel`s (folder browsers). "The active tab" in commands and panels means the focused browser.
- A SwiftUI `WindowGroup` keyed by the window model's id. SwiftUI's own restoration and external-event handling are off: Lince restores windows from its session and opens files sent to it itself (including the first window when launched to open a folder, which macOS doesn't create).
- `AppModel` holds what's app-wide (preferences, bookmarks, operations, undo, the folder watcher) and `[WindowModel]`, front to back. `WindowModel` holds `[TabModel]`, the selected tab, layout and focus.
- Views read their `WindowModel` from the environment, never "the active window": a drag over a background window doesn't make it key. Menu commands use `AppModel.activeWindow`.
- The last window to close keeps its model, so the Dock icon brings it back.
- The `TabStrip` is a custom SwiftUI view with drag-to-reorder and middle-click to close. Its styling uses Liquid Glass (`.glassEffect`).
- Each `TabModel` owns its history stack, its current `DirectoryNode` tree (root plus expanded children), its selection and its scroll anchor.

### File list
- **`FileListViewController`** is an AppKit `NSViewController` hosting a view-based `NSOutlineView`. It is wrapped with `NSViewControllerRepresentable`.
  - Rationale: SwiftUI `List`/`Table` can't yet handle 100k rows, incremental diffs, type-to-select, rich drag and drop, and disclosure expansion all at once.
- The data source is backed by `DirectoryNode` objects. Each node maps to an `ItemStore`. Expanding a row creates a child node and starts its listing.
- Diffs are applied with `beginUpdates` / `insertItems` / `removeItems` / `moveItem` / `reloadItem` inside `endUpdates`, so the selection and scroll position are preserved.
- **Cell content:** icons come from `NSWorkspace.icon(forFile:)` on a background queue, cached in an `NSCache` keyed by `(UTI, size)`. Special folders and app bundles are cached per path. Cells show a generic placeholder until the icon loads.
- Type-to-select uses `outlineView(_:typeSelectStringFor:row:)` (built in).
- Drag and drop: `NSFilePromiseProvider` for out-of-app drags and `NSPasteboard` file URLs. The ⌥/⌘ modifier semantics are implemented in `validateDrop`.
- Columns are stored in `Preferences`. The header context menu toggles which columns are visible.

### Location bar
- A SwiftUI view that switches between a breadcrumb (`HStack` of segment buttons, which are drop targets) and an editable `TextField` when ⌘L is pressed.
- Completion: an async listing of the parent directory of the text typed so far, filtered by prefix. Tab accepts the common prefix.

### Sidebar
- A SwiftUI `List` with two sections. Favorites are stored by **bookmark data** (`URL.bookmarkData()`), so they survive renames and moves.
- `VolumeMonitor` combines `NSWorkspace.didMount/didUnmount/didRenameVolumeNotification` with `FileManager.mountedVolumeURLs` and `volumeAvailableCapacityForImportantUsage`. Eject uses `NSWorkspace.unmountAndEjectDevice(at:)`.

### Inspector
- Quick Look: `QLPreviewView` (an AppKit view in a representable), set as `previewItem` and debounced by 80 ms as the selection changes.
- Metadata: one `URLResourceValues` fetch plus `MDItem` (`kMDItemWhereFroms`, pixel dimensions, duration, `kMDItemLastUsedDate`), plus `CGImageSourceCopyPropertiesAtIndex` for EXIF. All of it is fetched asynchronously.
- The full-screen Quick Look panel (Space) uses `QLPreviewPanel` with the file list controller as its data source and delegate.

## 8. Commands & keyboard

- A `Command` enum (an `id`, a title and a default `KeyEquivalent`) is the **single source of truth**. SwiftUI `.commands { }` menus, context menus and toolbar items are all generated from it.
- This makes user-remapped shortcuts and a command palette (both future features) a data change rather than a refactor.
- Commands dispatch to the focused tab through `@FocusedValue(\.activeTab)`.

## 9. File operations

**`FileOperationQueue` (actor)**

```swift
enum FileOperation { case copy([URL], to: URL), move([URL], to: URL), trash([URL]),
                          delete([URL]), duplicate([URL]), newFolder(in: URL, name: String),
                          rename(URL, to: String) }
final class Job: Identifiable, @unchecked Sendable { state, progress: Progress, conflicts: AsyncStream<Conflict> }
```

- **Planning phase:** walk the sources, count bytes and files (this feeds `Progress`), and detect conflicts up front where that's cheap.
- **Copy:** `copyfile(3)` with `COPYFILE_ALL | COPYFILE_RECURSIVE | COPYFILE_CLONE` and a status callback that reports bytes and checks for pause or cancel (`COPYFILE_QUIT`). Clones are used automatically on the same APFS volume.
- **Move:** use `rename(2)` on the same volume. Across volumes, copy and then delete the source only after every file copied successfully.
- **Trash:** `FileManager.trashItem(at:resultingItemURL:)`. It keeps the resulting URL for undo, and Finder's Put Back keeps working.
- **Pause and resume:** honored at file boundaries and inside the `copyfile` callback (by blocking on a continuation).
- **Scheduling:** one serial lane per destination volume, and lanes run concurrently.
- **Conflicts:** the job pauses and yields a `Conflict` to the UI. The conflict dialog returns a `Resolution` (`replace / skip / keepBoth / merge`, plus `applyToAll`). "Keep Both" uses Finder's naming ("name 2").
- **Errors:** collected per item, and the UI offers Retry / Skip / Stop.

### Undo
- `UndoJournal` records the **inverse operation** for each completed job (move → move back, copy → trash the copies, trash → move back from the trash URL, rename → rename back, newFolder → trash it). It hooks into the window's `UndoManager`, so ⌘Z works from the menu.
- Before an undo runs, the journal checks that the inverse is still valid: the item exists and hasn't changed since. If not, it shows an explanation instead of failing silently.

## 10. Search

- **Filter:** an in-memory predicate over the `ItemStore`. It is applied in the data source rather than by re-listing, so filtering is instant.
- **Spotlight:** `NSMetadataQuery` with `searchScopes = [currentURL]` (or `NSMetadataQueryLocalComputerScope`), predicate `kMDItemFSName LIKE[cd] "*term*"`, and live updates. Results map to `FileItem`s and render in the same `FileListViewController` with a "Where" column.

## 11. Folder sizes

- **`FolderSizer` (actor)** has a low-priority task per folder row that's visible on screen. It enumerates the folder with `getattrlistbulk`, summing `ATTR_FILE_ALLOCSIZE`, and counts hard links once.
- Results are cached by `(FileID, modified date)`. Navigating away cancels the work, and FSEvents invalidate cached entries along the changed path.
- Partial totals stream to the UI ("1.2 GB…"), and the final value replaces them.

## 12. Persistence

| Data | Store |
|---|---|
| Preferences (sort, columns, hidden files, extensions, folders first) | `UserDefaults` via a typed `Preferences` wrapper |
| Favorites | JSON (bookmark data plus a display name) in Application Support |
| Session (tabs, history, selection, expanded nodes, scroll) | JSON in Application Support, written with a debounce and on termination |
| Folder size cache | In memory only (v1) |

Lince never writes `.DS_Store` or any other file into the directories you browse.

## 13. Extension point: item decorators (for future dev integration)

```swift
protocol ItemDecorator: Sendable {
    var id: String { get }
    func applies(to directory: URL) async -> Bool
    func decorations(for items: [FileItem], in directory: URL) async -> [FileID: Decoration]
}
```

`CloudStatusProvider` is the first decorator. Future git status badges and other extra columns plug in the same way, and `FileListViewController` renders a decoration slot that's generic over these providers.

## 14. Permissions & first run

- On first launch, Lince tests access to `~/Library/Mail` (a TCC-protected location). If access is denied, a sheet explains Full Disk Access and offers to open System Settings (`x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles`).
- Without Full Disk Access, protected folders show a "No permission" empty state instead of an error.

## 15. Testing

- **LinceCore unit tests** (Swift Testing) use temporary directory fixtures for: the lister (including 100k-file fixtures, hidden files and symlinks), sorting, the diff engine, conflict resolution, the inverse operations for undo, and session encode/decode.
- **Performance tests** use `XCTMetric` (clock, CPU) for listing 1k / 100k items and for applying diffs.
- **UI smoke tests** (XCUITest) cover: navigate, expand, rename, copy with a conflict, undo, and search.
- Manual test matrix: APFS, an exFAT USB stick, an SMB share, iCloud Drive with evicted files, and a Dropbox File Provider.

## 16. Milestones

1. **M0 Skeleton:** the Xcode project, the LinceCore package, a single window, and the sidebar with Favorites.
2. **M1 Listing:** the `getattrlistbulk` lister, the outline view, sorting, hidden files, and icons.
3. **M2 Navigation:** tabs, history, location bar with completion, and session restore.
4. **M3 Live updates:** FSEvents watching, the diff engine, and folder sizes.
5. **M4 Operations:** the queue, the conflict dialog, trash, and undo.
6. **M5 Inspector & search:** Quick Look, metadata, filtering and Spotlight.
7. **M6 Locations:** volumes and eject, iCloud/File Provider status and actions, and network share resilience.
8. **M7 Polish:** performance pass, the Full Disk Access flow, and notarization.

## 17. Risks / open questions

- **SwiftUI ↔ AppKit focus and first-responder handling** between the representable outline view and SwiftUI chrome. Mitigation: prototype this in M0.
- **`getattrlistbulk` from Swift.** Buffer parsing is fiddly, so it may need a small C target in the package.
- **FSEvents on network volumes** is unreliable, so polling is the fallback, and it has a battery cost.
- **Custom tab strip vs. Liquid Glass toolbar integration** on Tahoe. This needs visual iteration.
