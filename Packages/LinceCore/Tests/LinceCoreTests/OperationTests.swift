import Foundation
@testable import LinceCore
import Testing

@Suite struct OperationTests {
    let noConflicts: FileOperationEngine.ConflictHandler = { _ in (.skip, false) }

    @Test func copiesTreeWithProgress() async throws {
        let fx = try Fixture()
        try fx.file("src/a.txt", size: 1000)
        try fx.file("src/sub/b.txt", size: 2000)
        let dest = try fx.dir("dest")
        let progress = OperationProgress()
        let outcome = await FileOperationEngine.transfer([fx.root.appendingPathComponent("src")], to: dest, move: false,
                                                         progress: progress, resolve: noConflicts)
        #expect(outcome.errors.isEmpty)
        #expect(FileManager.default.fileExists(atPath: dest.appendingPathComponent("src/sub/b.txt").path))
        #expect(FileManager.default.fileExists(atPath: fx.root.appendingPathComponent("src/a.txt").path))
        #expect(progress.snapshot.totalBytes == 3000)
        #expect(progress.snapshot.fraction == 1)
    }

    @Test func moveRemovesSource() async throws {
        let fx = try Fixture()
        let a = try fx.file("a.txt")
        let dest = try fx.dir("dest")
        let outcome = await FileOperationEngine.transfer([a], to: dest, move: true, progress: OperationProgress(),
                                                         resolve: noConflicts)
        #expect(outcome.results.count == 1)
        #expect(!FileManager.default.fileExists(atPath: a.path))
        #expect(FileManager.default.fileExists(atPath: dest.appendingPathComponent("a.txt").path))
    }

    @Test func conflictKeepBothAndSkip() async throws {
        let fx = try Fixture()
        let a = try fx.file("a.txt", size: 3)
        let dest = try fx.dir("dest")
        try fx.file("dest/a.txt", size: 9)

        let keep = await FileOperationEngine.transfer([a], to: dest, move: false, progress: OperationProgress()) { c in
            #expect(c.existingSize == 9)
            return (.keepBoth, false)
        }
        #expect(keep.results.first?.to.lastPathComponent == "a 2.txt")

        let skip = await FileOperationEngine.transfer([a], to: dest, move: false, progress: OperationProgress()) { _ in
            (.skip, false)
        }
        #expect(skip.results.isEmpty)
    }

    @Test func applyToAllAsksOnce() async throws {
        let fx = try Fixture()
        let a = try fx.file("a.txt")
        let b = try fx.file("b.txt")
        let dest = try fx.dir("dest")
        try fx.file("dest/a.txt")
        try fx.file("dest/b.txt")
        let asked = Counter()
        _ = await FileOperationEngine.transfer([a, b], to: dest, move: false, progress: OperationProgress()) { _ in
            await asked.increment()
            return (.keepBoth, true)
        }
        #expect(await asked.value == 1)
        #expect(FileManager.default.fileExists(atPath: dest.appendingPathComponent("b 2.txt").path))
    }

    @Test func mergeFolders() async throws {
        let fx = try Fixture()
        try fx.file("src/Shared/one.txt")
        try fx.file("dest/Shared/two.txt")
        let dest = fx.root.appendingPathComponent("dest")
        _ = await FileOperationEngine.transfer([fx.root.appendingPathComponent("src/Shared")], to: dest, move: false,
                                               progress: OperationProgress()) { c in
            #expect(c.bothDirectories)
            return (.merge, false)
        }
        #expect(FileManager.default.fileExists(atPath: dest.appendingPathComponent("Shared/one.txt").path))
        #expect(FileManager.default.fileExists(atPath: dest.appendingPathComponent("Shared/two.txt").path))
    }

    @Test func refusesCopyIntoItself() async throws {
        let fx = try Fixture()
        let src = try fx.dir("src")
        let inner = try fx.dir("src/inner")
        let outcome = await FileOperationEngine.transfer([src], to: inner, move: true, progress: OperationProgress(),
                                                         resolve: noConflicts)
        #expect(outcome.errors.count == 1)
    }

    @Test func duplicateNaming() async throws {
        let fx = try Fixture()
        let a = try fx.file("report.pdf")
        let first = await FileOperationEngine.duplicate([a], progress: OperationProgress())
        let second = await FileOperationEngine.duplicate([a], progress: OperationProgress())
        #expect(first.results.first?.to.lastPathComponent == "report copy.pdf")
        #expect(second.results.first?.to.lastPathComponent == "report copy 2.pdf")
    }

    @Test func renameValidation() throws {
        let fx = try Fixture()
        let a = try fx.file("a.txt")
        try fx.file("b.txt")
        #expect(throws: LinceError.self) { try FileOperationEngine.rename(a, to: "b.txt") }
        #expect(throws: LinceError.self) { try FileOperationEngine.rename(a, to: "x/y") }
        let renamed = try FileOperationEngine.rename(a, to: "c.txt")
        #expect(renamed.lastPathComponent == "c.txt")
    }

    @Test func undoMoveViaRestore() async throws {
        let fx = try Fixture()
        let a = try fx.file("a.txt")
        let dest = try fx.dir("dest")
        let moved = await FileOperationEngine.transfer([a], to: dest, move: true, progress: OperationProgress(),
                                                       resolve: noConflicts)
        let pairs = moved.results.map { (current: $0.to, original: $0.from) }
        let restored = await FileOperationEngine.restore(pairs, progress: OperationProgress())
        #expect(restored.errors.isEmpty)
        #expect(FileManager.default.fileExists(atPath: a.path))
    }

    @Test func folderSizer() async throws {
        let fx = try Fixture()
        try fx.file("d/a", size: 100)
        try fx.file("d/e/b", size: 50)
        let item = try FileItem(url: fx.root.appendingPathComponent("d"))
        let size = await FolderSizer().size(of: item)
        #expect(size == 150)
    }
}

actor Counter {
    var value = 0
    func increment() { value += 1 }
}
