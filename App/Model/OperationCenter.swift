import AppKit
import LinceCore
import Observation

enum JobState: Equatable {
    case queued, running, paused, waiting, finished, failed, cancelled

    var isActive: Bool { self == .queued || self == .running || self == .paused || self == .waiting }
}

/// One entry in the operations queue.
@Observable
final class FileJob: Identifiable {
    let id = UUID()
    let title: String
    let symbol: String
    @ObservationIgnored let progress = OperationProgress()
    var state: JobState = .queued
    var snapshot: OperationProgress.Snapshot?
    var bytesPerSecond: Double = 0
    var errors: [ItemError] = []
    var finishedAt: Date?
    var undoTitle: String?

    init(title: String, symbol: String) {
        self.title = title
        self.symbol = symbol
    }

    var secondsLeft: Double? {
        guard let s = snapshot, bytesPerSecond > 1, s.totalBytes > s.doneBytes else { return nil }
        return Double(s.totalBytes - s.doneBytes) / bytesPerSecond
    }
}

/// A conflict waiting for the user, with the continuation the worker is suspended on.
struct ConflictRequest: Identifiable {
    let id: UUID
    let conflict: Conflict
    let jobTitle: String
    let remainingHint: Int
    /// The window the operation was started in or dropped on, which asks the question.
    let windowID: UUID?
    let resume: (ConflictResolution, Bool) -> Void
}

/// The sounds Finder makes when something goes to the Trash, and when the Trash is emptied.
private enum TrashSound {
    private static let moveToTrash = load("move to trash")
    private static let emptyTrash = load("empty trash")

    private static func load(_ name: String) -> NSSound? {
        NSSound(contentsOfFile:
            "/System/Library/Components/CoreAudio.component/Contents/SharedSupport/SystemSounds/finder/\(name).aif",
            byReference: true)
    }

    static func play(emptying: Bool = false) {
        let sound = emptying ? emptyTrash : moveToTrash
        // System Settings › Sound › "Play user interface sound effects".
        guard UserDefaults.standard.object(forKey: "com.apple.sound.uiaudio.enabled") as? Bool ?? true else { return }
        sound?.stop()
        sound?.play()
    }
}

/// Runs file operations: one serial lane per destination volume, lanes in parallel.
@Observable
final class OperationCenter {
    private(set) var jobs: [FileJob] = []
    private(set) var conflicts: [ConflictRequest] = []
    @ObservationIgnored private weak var app: AppModel?
    @ObservationIgnored private var lanes: [String: Task<Void, Never>] = [:]

    init(app: AppModel) {
        self.app = app
    }

    var activeJobs: [FileJob] { jobs.filter { $0.state.isActive } }
    var hasActive: Bool { jobs.contains { $0.state.isActive } }

    var overallFraction: Double {
        let active = activeJobs.compactMap(\.snapshot)
        guard !active.isEmpty else { return 0 }
        return active.map(\.fraction).reduce(0, +) / Double(active.count)
    }

    /// The conflict `window` should be asking about. If its own window is gone, the active one asks.
    func conflict(for window: WindowModel) -> ConflictRequest? {
        conflicts.first { request in
            let owner = app?.windows.first { $0.id == request.windowID && $0.isOpen } ?? app?.activeWindow
            return owner === window
        }
    }

    func clearFinished() {
        jobs.removeAll { !$0.state.isActive }
    }

    // MARK: Public operations

    func transfer(_ urls: [URL], to destination: URL, move: Bool, window: WindowModel? = nil) {
        let sources = urls.filter { $0.standardizedFileURL != destination.standardizedFileURL }
        guard !sources.isEmpty else { return }
        let what = Self.describe(sources)
        let job = FileJob(title: "\(move ? "Moving" : "Copying") \(what) to “\(TabModel.displayName(destination))”",
                          symbol: move ? "arrow.right.doc.on.clipboard" : "doc.on.doc")
        let handler = conflictHandler(for: job, windowID: (window ?? app?.activeWindow)?.id)
        enqueue(job, lane: Self.laneKey(destination)) { [weak self] in
            let outcome = await FileOperationEngine.transfer(sources, to: destination, move: move, progress: job.progress,
                                                             resolve: handler)
            guard let self else { return outcome }
            var dirs = [destination]
            if move { dirs += sources.map { $0.deletingLastPathComponent() } }
            self.app?.refresh(directories: dirs)
            if !outcome.results.isEmpty {
                let results = outcome.results
                let replaced = outcome.replaced
                if move {
                    self.registerUndo("Move") { [weak self] in
                        self?.restore(results.map { ($0.to, $0.from) } + replaced.map { ($0.trashed, $0.original) },
                                      title: "Undoing move")
                    }
                } else {
                    self.registerUndo("Copy") { [weak self] in
                        self?.trash(results.map(\.to), registerUndo: false)
                        if !replaced.isEmpty { self?.restore(replaced.map { ($0.trashed, $0.original) }, title: "Restoring replaced items") }
                    }
                }
                self.app?.selectWhenListed(results.map(\.to), in: destination)
            }
            return outcome
        }
    }

    /// Carries out a drop decided by `DropPolicy`.
    func drop(_ urls: [URL], to destination: URL, action: DropAction, window: WindowModel?) {
        switch action {
        case .move: transfer(urls, to: destination, move: true, window: window)
        case .copy: transfer(urls, to: destination, move: false, window: window)
        case .alias: makeAliases(urls, in: destination)
        }
    }

    /// Creates Finder aliases to `urls` in `folder` ("Name alias").
    func makeAliases(_ urls: [URL], in folder: URL) {
        guard !urls.isEmpty else { return }
        do {
            let created = try Aliases.make(urls, in: folder)
            app?.refresh(directories: [folder])
            registerUndo("Make Alias") { [weak self] in self?.trash(created, registerUndo: false) }
            app?.selectWhenListed(created, in: folder)
        } catch {
            present(error)
        }
    }

    /// `registerUndo` is false when undoing another operation: nothing is asked and no sound
    /// plays. Otherwise the user asked for this, so it's confirmed first.
    /// The question is a sheet on `window` (by default the front one).
    func trash(_ urls: [URL], registerUndo: Bool = true, window: WindowModel? = nil) {
        guard !urls.isEmpty else { return }
        guard registerUndo else {
            performTrash(urls, registerUndo: false)
            return
        }
        let alert = NSAlert()
        alert.messageText = urls.count == 1
            ? "Move “\(urls[0].lastPathComponent)” to the Trash?"
            : "Move \(urls.count) items to the Trash?"
        alert.informativeText = "You can undo this with ⌘Z."
        alert.addButton(withTitle: "Move to Trash")
        alert.addButton(withTitle: "Cancel")
        ask(alert, in: window) { [weak self] in self?.performTrash(urls, registerUndo: true) }
    }

    /// Runs `action` if the first button is chosen. A sheet rather than `runModal()`: a modal
    /// dialog opened as a drag ends is dismissed at once, unseen.
    private func ask(_ alert: NSAlert, in window: WindowModel?, then action: @escaping @MainActor () -> Void) {
        guard let parent = (window ?? app?.activeWindow)?.nsWindow else {
            if alert.runModal() == .alertFirstButtonReturn { action() }
            return
        }
        parent.makeKeyAndOrderFront(nil)
        alert.beginSheetModal(for: parent) { response in
            if response == .alertFirstButtonReturn { action() }
        }
    }

    private func performTrash(_ urls: [URL], registerUndo: Bool) {
        let job = FileJob(title: "Moving \(Self.describe(urls)) to the Trash", symbol: "trash")
        enqueue(job, lane: Self.laneKey(urls[0])) { [weak self] in
            let outcome = await FileOperationEngine.trashItems(urls, progress: job.progress)
            self?.app?.refresh(directories: urls.map { $0.deletingLastPathComponent() })
            if registerUndo, !outcome.results.isEmpty {
                TrashSound.play()
                let pairs = outcome.results.map { (current: $0.to, original: $0.from) }
                self?.registerUndo("Move to Trash") { [weak self] in
                    self?.restore(pairs, title: "Putting back")
                }
            }
            return outcome
        }
    }

    /// Moves trashed items back where they came from.
    func putBack(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        let job = FileJob(title: "Putting back \(Self.describe(urls))", symbol: "arrow.uturn.backward")
        enqueue(job, lane: Self.laneKey(urls[0])) { [weak self] in
            let outcome = await Task.detached { PutBack.putBack(urls) }.value
            self?.app?.refresh(directories: (outcome.results.flatMap { [$0.from, $0.to] }).map { $0.deletingLastPathComponent() })
            let restored = outcome.results.map(\.to)
            if !restored.isEmpty {
                self?.registerUndo("Put Back") { [weak self] in self?.trash(restored, registerUndo: false) }
            }
            return outcome
        }
    }

    /// Permanently deletes everything in the user's trash folders, after asking.
    func emptyTrash(window: WindowModel? = nil) {
        guard let app else { return }
        let directories = app.trash.directories(volumes: app.volumes.volumes)
        let found = TrashBin.contents(of: directories)
        guard !found.items.isEmpty else {
            if !found.unreadable.isEmpty {
                present(LinceError.message("Lince needs Full Disk Access to empty the Trash. You can allow it in System Settings › Privacy & Security."))
            }
            return
        }
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = found.items.count == 1
            ? "Permanently erase the item in the Trash?"
            : "Permanently erase the \(found.items.count) items in the Trash?"
        alert.informativeText = "You can't undo this action."
        alert.addButton(withTitle: "Empty Trash")
        alert.addButton(withTitle: "Cancel")
        alert.buttons[0].hasDestructiveAction = true
        // Only what was counted in the question; anything trashed since stays.
        ask(alert, in: window) { [weak self] in self?.erase(found.items, in: directories) }
    }

    private func erase(_ items: [URL], in directories: [URL]) {
        let job = FileJob(title: "Emptying the Trash", symbol: "trash.slash")
        enqueue(job, lane: Self.laneKey(items[0])) { [weak self] in
            let outcome = await FileOperationEngine.deleteItems(items, progress: job.progress)
            self?.app?.refresh(directories: directories)
            if !outcome.results.isEmpty { TrashSound.play(emptying: true) }
            return outcome
        }
    }

    func deleteImmediately(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = urls.count == 1
            ? "Are you sure you want to delete “\(urls[0].lastPathComponent)” immediately?"
            : "Are you sure you want to delete \(urls.count) items immediately?"
        alert.informativeText = "You can't undo this action."
        alert.addButton(withTitle: "Delete")
        alert.addButton(withTitle: "Cancel")
        alert.buttons[0].hasDestructiveAction = true
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let job = FileJob(title: "Deleting \(Self.describe(urls))", symbol: "xmark.bin")
        enqueue(job, lane: Self.laneKey(urls[0])) { [weak self] in
            let outcome = await FileOperationEngine.deleteItems(urls, progress: job.progress)
            self?.app?.refresh(directories: urls.map { $0.deletingLastPathComponent() })
            return outcome
        }
    }

    func duplicate(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        let job = FileJob(title: "Duplicating \(Self.describe(urls))", symbol: "plus.square.on.square")
        enqueue(job, lane: Self.laneKey(urls[0])) { [weak self] in
            let outcome = await FileOperationEngine.duplicate(urls, progress: job.progress)
            guard let self else { return outcome }
            let dirs = urls.map { $0.deletingLastPathComponent() }
            self.app?.refresh(directories: dirs)
            let created = outcome.results.map(\.to)
            if !created.isEmpty {
                self.registerUndo("Duplicate") { [weak self] in self?.trash(created, registerUndo: false) }
                self.app?.selectWhenListed(created, in: dirs[0])
            }
            return outcome
        }
    }

    /// Creates "untitled folder" and starts renaming it.
    func newFolder(in parent: URL, window: WindowModel? = nil) {
        do {
            let url = try FileOperationEngine.createFolder(in: parent)
            registerUndo("New Folder") { [weak self] in self?.trash([url], registerUndo: false) }
            app?.refresh(directories: [parent])
            if let tab = (window ?? app?.activeWindow)?.activeTab, tab.url == parent {
                tab.listController?.selectAndRename(url)
            }
        } catch {
            present(error)
        }
    }

    @discardableResult
    func rename(_ url: URL, to newName: String) -> URL? {
        guard newName != url.lastPathComponent else { return url }
        do {
            let newURL = try FileOperationEngine.rename(url, to: newName)
            let oldName = url.lastPathComponent
            registerUndo("Rename") { [weak self] in
                self?.rename(newURL, to: oldName)
            }
            app?.refresh(directories: [url.deletingLastPathComponent()])
            return newURL
        } catch {
            present(error)
            return nil
        }
    }

    func compress(_ urls: [URL]) {
        guard let first = urls.first else { return }
        let dir = first.deletingLastPathComponent()
        let base = urls.count == 1 ? first.lastPathComponent : "Archive"
        let target = FileOperationEngine.uniqueURL(for: dir.appendingPathComponent("\(base).zip"), style: .number)
        let job = FileJob(title: "Compressing \(Self.describe(urls))", symbol: "archivebox")
        enqueue(job, lane: Self.laneKey(dir)) { [weak self] in
            var outcome = OperationOutcome()
            let status: Int32 = await Task.detached {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
                if urls.count == 1 {
                    p.arguments = ["-c", "-k", "--sequesterRsrc", "--keepParent", first.path, target.path]
                } else {
                    // Stage multiple items in a temporary folder named like the archive.
                    let stage = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                        .appendingPathComponent("Archive")
                    try? FileManager.default.createDirectory(at: stage, withIntermediateDirectories: true)
                    for u in urls { try? FileManager.default.copyItem(at: u, to: stage.appendingPathComponent(u.lastPathComponent)) }
                    p.arguments = ["-c", "-k", "--sequesterRsrc", "--keepParent", stage.path, target.path]
                }
                do {
                    try p.run()
                    p.waitUntilExit()
                    return p.terminationStatus
                } catch {
                    return -1
                }
            }.value
            if status == 0 {
                outcome.results = [(first, target)]
                self?.app?.selectWhenListed([target], in: dir)
            } else {
                outcome.errors = [ItemError(url: first, message: "Compression failed.")]
            }
            self?.app?.refresh(directories: [dir])
            return outcome
        }
    }

    // MARK: Undo support

    private func restore(_ pairs: [(URL, URL)], title: String) {
        guard !pairs.isEmpty else { return }
        let job = FileJob(title: title, symbol: "arrow.uturn.backward")
        let typed = pairs.map { (current: $0.0, original: $0.1) }
        enqueue(job, lane: Self.laneKey(pairs[0].1)) { [weak self] in
            let outcome = await FileOperationEngine.restore(typed, progress: job.progress)
            self?.app?.refresh(directories: pairs.flatMap { [$0.0.deletingLastPathComponent(), $0.1.deletingLastPathComponent()] })
            return outcome
        }
    }

    private func registerUndo(_ name: String, _ action: @escaping @MainActor () -> Void) {
        guard let um = app?.undoManager else { return }
        um.registerUndo(withTarget: self) { _ in
            MainActor.assumeIsolated { action() }
        }
        um.setActionName(name)
    }

    // MARK: Engine plumbing

    private func enqueue(_ job: FileJob, lane: String, work: @escaping @MainActor () async -> OperationOutcome) {
        jobs.insert(job, at: 0)
        trimHistory()
        let previous = lanes[lane]
        lanes[lane] = Task { [weak self] in
            await previous?.value
            guard let self else { return }
            if job.progress.isCancelled {
                job.state = .cancelled
                return
            }
            job.state = .running
            let monitor = Task { await self.monitor(job) }
            let outcome = await work()
            monitor.cancel()
            job.snapshot = job.progress.snapshot
            job.errors = outcome.errors
            job.finishedAt = Date()
            job.state = outcome.cancelled ? .cancelled : (outcome.errors.isEmpty ? .finished : .failed)
            if self.app?.prefs.calculateFolderSizes == true { await self.app?.sizer.invalidateAll() }
        }
    }

    private func monitor(_ job: FileJob) async {
        var lastBytes: Int64 = 0
        var lastTime = ContinuousClock.now
        while !Task.isCancelled {
            let snap = job.progress.snapshot
            job.snapshot = snap
            let now = ContinuousClock.now
            let dt = (now - lastTime) / .seconds(1)
            if dt >= 0.5 {
                let rate = Double(snap.doneBytes - lastBytes) / dt
                job.bytesPerSecond = job.bytesPerSecond == 0 ? rate : job.bytesPerSecond * 0.7 + rate * 0.3
                lastBytes = snap.doneBytes
                lastTime = now
            }
            if job.state == .running || job.state == .paused {
                job.state = snap.paused ? .paused : .running
            }
            try? await Task.sleep(for: .milliseconds(200))
        }
    }

    private func conflictHandler(for job: FileJob, windowID: UUID?) -> FileOperationEngine.ConflictHandler {
        { [weak self] conflict in
            await withCheckedContinuation { (cont: CheckedContinuation<(ConflictResolution, applyToAll: Bool), Never>) in
                Task { @MainActor in
                    guard let self else {
                        cont.resume(returning: (.skip, false))
                        return
                    }
                    job.state = .waiting
                    let id = UUID()
                    let request = ConflictRequest(id: id, conflict: conflict, jobTitle: job.title, remainingHint: 0,
                                                  windowID: windowID) { [weak self] r, all in
                        self?.conflicts.removeAll { $0.id == id }
                        job.state = .running
                        cont.resume(returning: (r, all))
                    }
                    self.conflicts.append(request)
                    NSApp.requestUserAttention(.informationalRequest)
                }
            }
        }
    }

    func pause(_ job: FileJob) {
        job.progress.pause()
        job.state = .paused
    }

    func resume(_ job: FileJob) {
        job.progress.resume()
        job.state = .running
    }

    func cancel(_ job: FileJob) {
        job.progress.cancel()
        if job.state == .queued { job.state = .cancelled }
    }

    func pauseAll() { activeJobs.forEach(pause) }

    private func trimHistory() {
        let finished = jobs.filter { !$0.state.isActive }
        if finished.count > 10 {
            let drop = Set(finished.suffix(finished.count - 10).map(\.id))
            jobs.removeAll { drop.contains($0.id) }
        }
    }

    func present(_ error: Error) {
        let alert = NSAlert()
        alert.messageText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        alert.runModal()
    }

    // MARK: Helpers

    static func describe(_ urls: [URL]) -> String {
        urls.count == 1 ? "“\(urls[0].lastPathComponent)”" : "\(urls.count) items"
    }

    static func laneKey(_ url: URL) -> String { DropPolicy.volumeKey(url) }
}
