import Foundation
@testable import LinceCore
import Testing

/// Creates a temporary directory fixture, removed at deinit.
final class Fixture {
    let root: URL

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("lince-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    @discardableResult
    func file(_ path: String, size: Int = 10) throws -> URL {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0x41, count: size).write(to: url)
        return url
    }

    @discardableResult
    func dir(_ path: String) throws -> URL {
        let url = root.appendingPathComponent(path, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}

@Suite struct ListingTests {
    @Test func listsFilesFoldersAndHidden() async throws {
        let fx = try Fixture()
        try fx.file("a.txt", size: 5)
        try fx.file(".hidden")
        try fx.dir("Folder")
        try fx.dir("App.app")
        try FileManager.default.createSymbolicLink(at: fx.root.appendingPathComponent("link"),
                                                   withDestinationURL: fx.root.appendingPathComponent("a.txt"))

        let items = try await DirectoryLister.list(fx.root)
        let byName = Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0) })
        #expect(items.count == 5)
        #expect(byName["a.txt"]?.size == 5)
        #expect(byName["a.txt"]?.isDirectory == false)
        #expect(byName[".hidden"]?.isHidden == true)
        #expect(byName["Folder"]?.isContainer == true)
        #expect(byName["App.app"]?.isPackage == true)
        #expect(byName["App.app"]?.isContainer == false)
        #expect(byName["link"]?.isSymlink == true)
        #expect(byName["a.txt"]?.modified != nil)
    }

    @Test func idsAreStableAcrossRename() async throws {
        let fx = try Fixture()
        let a = try fx.file("one.txt")
        let before = try await DirectoryLister.list(fx.root)
        try FileManager.default.moveItem(at: a, to: fx.root.appendingPathComponent("two.txt"))
        let after = try await DirectoryLister.list(fx.root)
        #expect(before.first?.id == after.first?.id)
        #expect(after.first?.name == "two.txt")
    }

    @Test func listsLargeDirectory() async throws {
        let fx = try Fixture()
        for i in 0..<5000 {
            FileManager.default.createFile(atPath: fx.root.appendingPathComponent("f\(i)").path, contents: nil)
        }
        let clock = ContinuousClock()
        var items: [FileItem] = []
        let elapsed = try await clock.measure {
            items = try await DirectoryLister.list(fx.root)
        }
        #expect(items.count == 5000)
        #expect(elapsed < .seconds(2))
    }

    @Test func tellsFinderAliasesFromFilesAndSymlinks() async throws {
        let fx = try Fixture()
        let original = try fx.file("original.txt")
        let folder = try fx.dir("folder")
        _ = try Aliases.make([original, folder], in: fx.root)
        try FileManager.default.createSymbolicLink(at: fx.root.appendingPathComponent("link"), withDestinationURL: original)

        let items = try await DirectoryLister.list(fx.root)
        let aliases = items.filter(\.isAlias).map(\.name).sorted()
        #expect(aliases == ["folder alias", "original.txt alias"])
        #expect(items.first { $0.name == "link" }?.isSymlink == true)
        // The single-item path (search results, refreshes) agrees.
        for item in items {
            #expect(try FileItem(url: item.url).isAlias == item.isAlias, "\(item.name)")
        }
    }

    @Test func findsTheOriginalOfAliasesAndLinks() throws {
        let fx = try Fixture()
        let folder = try fx.dir("folder")
        let file = try fx.file("file.txt")
        let alias = try Aliases.make([folder], in: fx.root)[0]
        let link = fx.root.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
        let same = { (a: URL, b: URL) in a.resolvingSymlinksInPath().path == b.resolvingSymlinksInPath().path }

        #expect(same(Aliases.original(of: alias), folder))
        #expect(same(Aliases.original(of: link), file))
        #expect(Aliases.original(of: file) == file)
        try FileManager.default.removeItem(at: folder)
        #expect(Aliases.original(of: alias) == alias)
    }

    @Test func missingDirectoryThrows() async {
        await #expect(throws: LinceError.self) {
            _ = try await DirectoryLister.list(URL(fileURLWithPath: "/nonexistent-\(UUID())"))
        }
    }
}

@Suite struct SortingTests {
    func item(_ name: String, dir: Bool = false, size: Int64? = nil, modified: TimeInterval = 0) -> FileItem {
        FileItem(id: FileID(fsid: 1, inode: UInt64(abs(name.hashValue))), url: URL(fileURLWithPath: "/x/\(name)"),
                 name: name, isDirectory: dir, isPackage: false, isSymlink: false, isHidden: false,
                 size: dir ? nil : (size ?? 0), allocatedSize: nil, entryCount: nil, created: nil,
                 modified: Date(timeIntervalSince1970: modified), added: nil)
    }

    @Test func naturalNameOrderWithFoldersFirst() {
        let items = [item("file10"), item("file2"), item("Zeta", dir: true), item("alpha"), item("beta", dir: true)]
        let sorted = SortEngine.sorted(items, by: FileSortOrder(key: .name, ascending: true, foldersFirst: true))
        #expect(sorted.map(\.name) == ["beta", "Zeta", "alpha", "file2", "file10"])
    }

    @Test func foldersFirstCanBeDisabled() {
        let items = [item("b", dir: true), item("a")]
        let sorted = SortEngine.sorted(items, by: FileSortOrder(key: .name, ascending: true, foldersFirst: false))
        #expect(sorted.map(\.name) == ["a", "b"])
    }

    @Test func descendingSizeKeepsFoldersFirst() {
        let items = [item("small", size: 1), item("big", size: 100), item("dir", dir: true)]
        let sorted = SortEngine.sorted(items, by: FileSortOrder(key: .size, ascending: false, foldersFirst: true))
        #expect(sorted.map(\.name) == ["dir", "big", "small"])
    }
}

@Suite struct PathCompletionTests {
    @Test func resolvesTildeAndRelative() {
        let base = URL(fileURLWithPath: "/usr")
        #expect(PathCompletion.resolve("~", relativeTo: base).path == NSHomeDirectory())
        #expect(PathCompletion.resolve("bin", relativeTo: base).path == "/usr/bin")
        #expect(PathCompletion.resolve("/tmp/../usr", relativeTo: base).path == "/usr")
    }

    @Test func completesCommonPrefix() throws {
        let fx = try Fixture()
        try fx.dir("Documents")
        try fx.dir("Downloads")
        try fx.file("Desktop.txt")
        #expect(PathCompletion.complete("Doc", relativeTo: fx.root) == "Documents/")
        #expect(PathCompletion.complete("Do", relativeTo: fx.root) == "Do")
        #expect(PathCompletion.complete("Dow", relativeTo: fx.root) == "Downloads/")
        #expect(PathCompletion.suggestions(for: "D", relativeTo: fx.root).count == 3)
    }
}
