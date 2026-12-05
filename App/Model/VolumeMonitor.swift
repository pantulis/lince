import AppKit
import Observation

struct Volume: Identifiable, Hashable {
    var id: String { url.path }
    let url: URL
    let name: String
    let total: Int64?
    let available: Int64?
    let isEjectable: Bool
    let isNetwork: Bool
    let isInternal: Bool

    var symbol: String {
        if isNetwork { return "network" }
        if isInternal { return "internaldrive" }
        return "externaldrive"
    }

    var usedFraction: Double? {
        guard let total, let available, total > 0 else { return nil }
        return Double(total - available) / Double(total)
    }
}

/// Mounted volumes, kept current with NSWorkspace mount/unmount notifications.
@Observable
final class VolumeMonitor {
    private(set) var volumes: [Volume] = []
    var lastError: String?

    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    init() {
        refresh()
        let nc = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification, NSWorkspace.didRenameVolumeNotification] {
            observers.append(nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            })
        }
    }

    func refresh() {
        let keys: [URLResourceKey] = [.volumeLocalizedNameKey, .volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey,
                                      .volumeIsEjectableKey, .volumeIsRemovableKey, .volumeIsLocalKey, .volumeIsInternalKey,
                                      .volumeIsBrowsableKey, .volumeIsRootFileSystemKey]
        let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) ?? []
        volumes = urls.compactMap { url in
            guard let v = try? url.resourceValues(forKeys: Set(keys)), v.volumeIsBrowsable != false else { return nil }
            let isRoot = v.volumeIsRootFileSystem == true
            return Volume(
                url: url,
                name: v.volumeLocalizedName ?? url.lastPathComponent,
                total: v.volumeTotalCapacity.map(Int64.init),
                available: v.volumeAvailableCapacityForImportantUsage,
                isEjectable: !isRoot && (v.volumeIsEjectable == true || v.volumeIsRemovable == true || v.volumeIsLocal == false),
                isNetwork: v.volumeIsLocal == false,
                isInternal: v.volumeIsInternal == true || isRoot
            )
        }
        .sorted { ($0.isInternal ? 0 : 1, $0.name) < ($1.isInternal ? 0 : 1, $1.name) }
        #if DEBUG
        // Screenshots: LINCE_VOLUMES="Macintosh HD|Demo" lists only those volumes.
        if let only = ProcessInfo.processInfo.environment["LINCE_VOLUMES"]?.split(separator: "|").map(String.init) {
            volumes = volumes.filter { only.contains($0.name) }
        }
        #endif
    }

    func eject(_ volume: Volume) {
        lastError = nil
        let url = volume.url
        Task.detached {
            do {
                try NSWorkspace.shared.unmountAndEjectDevice(at: url)
            } catch {
                let message = "“\(volume.name)” couldn't be ejected: \(error.localizedDescription)"
                await MainActor.run { AppModel.shared.volumes.lastError = message }
            }
            await MainActor.run { AppModel.shared.volumes.refresh() }
        }
    }

    nonisolated static func availableCapacity(for url: URL) -> Int64? {
        (try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage
    }
}
