import Foundation
import LinceCore
import Observation

/// Live Spotlight (NSMetadataQuery) search by file name, scoped to a folder or the whole Mac.
@Observable
final class SpotlightSearch {
    let text: String
    let scope: URL?
    private(set) var results: [FileItem] = []
    private(set) var isGathering = true

    @ObservationIgnored private let query = NSMetadataQuery()
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private let maxResults = 2000

    init(text: String, scope: URL?) {
        self.text = text
        self.scope = scope
        let escaped = text.replacingOccurrences(of: "*", with: "\\*")
        query.predicate = NSPredicate(format: "%K LIKE[cd] %@", NSMetadataItemFSNameKey, "*\(escaped)*")
        query.searchScopes = scope.map { [$0] } ?? [NSMetadataQueryLocalComputerScope]
        query.notificationBatchingInterval = 0.25
        query.operationQueue = .main
    }

    func start() {
        let nc = NotificationCenter.default
        for name in [Notification.Name.NSMetadataQueryGatheringProgress, .NSMetadataQueryDidUpdate, .NSMetadataQueryDidFinishGathering] {
            observers.append(nc.addObserver(forName: name, object: query, queue: .main) { [weak self] note in
                let finished = note.name == .NSMetadataQueryDidFinishGathering
                MainActor.assumeIsolated {
                    if finished { self?.isGathering = false }
                    self?.collect()
                }
            })
        }
        query.start()
    }

    func stop() {
        query.stop()
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
    }

    private func collect() {
        query.disableUpdates()
        defer { query.enableUpdates() }
        let count = min(query.resultCount, maxResults)
        var paths: [String] = []
        paths.reserveCapacity(count)
        for i in 0..<count {
            if let item = query.result(at: i) as? NSMetadataItem,
               let path = item.value(forAttribute: NSMetadataItemPathKey) as? String {
                paths.append(path)
            }
        }
        let found = paths
        Task {
            let items = await Task.detached(priority: .userInitiated) {
                found.compactMap { try? FileItem(url: URL(fileURLWithPath: $0)) }
            }.value
            self.results = items
        }
    }
}
