import Foundation
import Testing
@testable import LinceCore

@Suite struct TrashBinTests {
    @Test func findsTheUsersTrashFolders() throws {
        let fx = try Fixture()
        let home = try fx.dir("home")
        let trash = try fx.dir("home/.Trash")
        let disk = try fx.dir("disk")
        let own = try fx.dir("disk/.Trashes/501")
        _ = try fx.dir("disk/.Trashes/502")   // another user's
        let bare = try fx.dir("empty-disk")

        let found = TrashBin.directories(home: home, volumes: [disk, bare], uid: 501)
        #expect(found.map(\.path) == [trash.path, own.path])
    }

    @Test func acceptsDragsOfOrdinaryItemsOnly() {
        let trash = URL(fileURLWithPath: "/Users/x/.Trash", isDirectory: true)
        let accepts = { (paths: [String]) in
            TrashBin.accepts(paths.map { URL(fileURLWithPath: $0) }, trashDirectories: [trash],
                             isVolume: { $0.path == "/Volumes/Disk" })
        }
        #expect(accepts(["/Users/x/a.txt", "/Users/x/.Trash-notes"]))
        #expect(!accepts([]))
        #expect(!accepts(["/Users/x/.Trash"]))
        #expect(!accepts(["/Users/x/a.txt", "/Users/x/.Trash/old.txt"]))
        #expect(!accepts(["/Volumes/Disk"]))
    }

    @Test func listsItemsButNotFinderMetadata() throws {
        let fx = try Fixture()
        let trash = try fx.dir("home/.Trash")
        _ = try fx.file("home/.Trash/.DS_Store")
        _ = try fx.file("home/.Trash/.hidden")
        _ = try fx.file("home/.Trash/old.txt")
        _ = try fx.dir("home/.Trash/folder")

        let found = TrashBin.contents(of: [trash])
        #expect(found.items.map(\.lastPathComponent).sorted() == [".hidden", "folder", "old.txt"])
        #expect(found.unreadable.isEmpty)
    }

    /// A disk could carry a "trash" that points at real files: emptying must not reach them.
    @Test func ignoresTrashFoldersThatAreLinks() throws {
        let fx = try Fixture()
        let precious = try fx.dir("precious")
        _ = try fx.file("precious/keep.txt")
        let home = try fx.dir("home")
        let linked = try fx.dir("disk-a/.Trashes")
        let diskB = try fx.dir("disk-b")
        _ = try fx.dir("elsewhere/501")
        let fm = FileManager.default
        try fm.createSymbolicLink(at: home.appendingPathComponent(".Trash"), withDestinationURL: precious)
        try fm.createSymbolicLink(at: linked.appendingPathComponent("501"), withDestinationURL: precious)
        try fm.createSymbolicLink(at: diskB.appendingPathComponent(".Trashes"),
                                  withDestinationURL: fx.root.appendingPathComponent("elsewhere"))

        let volumes = [linked.deletingLastPathComponent(), diskB]
        #expect(TrashBin.directories(home: home, volumes: volumes, uid: 501).isEmpty)
    }

    @Test func emptyingRemovesALinkNotWhatItPointsTo() async throws {
        let fx = try Fixture()
        let trash = try fx.dir("home/.Trash")
        let precious = try fx.dir("precious")
        let keep = try fx.file("precious/keep.txt")
        try FileManager.default.createSymbolicLink(at: trash.appendingPathComponent("link"), withDestinationURL: precious)

        let outcome = await FileOperationEngine.deleteItems(TrashBin.contents(of: [trash]).items, progress: OperationProgress())
        #expect(outcome.errors.isEmpty)
        #expect(TrashBin.contents(of: [trash]).items.isEmpty)
        #expect(FileManager.default.fileExists(atPath: keep.path))
        #expect(FileManager.default.fileExists(atPath: trash.path))
    }
}
