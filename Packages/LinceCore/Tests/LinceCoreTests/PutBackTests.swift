import Foundation
import Testing
@testable import LinceCore

/// A minimal `.DS_Store` with one B-tree leaf holding text records.
private func dsStore(_ records: [(name: String, id: String, value: String)]) -> Data {
    func number(_ n: Int) -> [UInt8] { withUnsafeBytes(of: UInt32(n).bigEndian) { Array($0) } }
    func text(_ s: String) -> [UInt8] { number(s.utf16.count) + Array(s.data(using: .utf16BigEndian)!) }
    var leaf = number(0) + number(records.count)
    for r in records { leaf += text(r.name) + Array(r.id.utf8) + Array("ustr".utf8) + text(r.value) }
    let rootAt = 32, superAt = 2048, leafAt = 4096
    var root = number(3) + number(0)
    root += number(rootAt | 11) + number(superAt | 5) + number(leafAt | 12)
    root += [UInt8](repeating: 0, count: 253 * 4)
    root += number(1) + [4] + Array("DSDB".utf8) + number(1)
    var file = [UInt8](repeating: 0, count: leafAt + 4 + max(leaf.count, 4096))
    func put(_ bytes: [UInt8], at offset: Int) { file.replaceSubrange(offset..<(offset + bytes.count), with: bytes) }
    put(number(1) + Array("Bud1".utf8) + number(rootAt) + number(root.count) + number(rootAt), at: 0)
    put(root, at: rootAt + 4)
    put(number(2) + number(0) + number(records.count) + number(1) + number(4096), at: superAt + 4)
    put(leaf, at: leafAt + 4)
    return Data(file)
}

@Suite struct PutBackTests {
    /// A disk with a trash folder holding `items`, and records for them.
    private func disk(_ fx: Fixture, items: [String], records: [(String, String, String)]) throws -> URL {
        let trash = try fx.dir("disk/.Trashes/501")
        for item in items { _ = try fx.file("disk/.Trashes/501/\(item)") }
        try dsStore(records).write(to: trash.appendingPathComponent(".DS_Store"))
        return trash
    }

    @Test func movesItemsBackUnderTheirOriginalNames() throws {
        let fx = try Fixture()
        let trash = try disk(fx, items: ["notes 12.00.txt"], records: [
            ("notes 12.00.txt", "ptbL", "Work/Old/"), ("notes 12.00.txt", "ptbN", "notes.txt"),
        ])
        let outcome = PutBack.putBack([trash.appendingPathComponent("notes 12.00.txt")])
        #expect(outcome.errors.isEmpty)
        // The folder it was in is gone, so it's recreated.
        #expect(FileManager.default.fileExists(atPath: fx.root.appendingPathComponent("disk/Work/Old/notes.txt").path))
    }

    @Test func neverReplacesAnExistingItem() throws {
        let fx = try Fixture()
        let trash = try disk(fx, items: ["a.txt"], records: [("a.txt", "ptbL", "Work/")])
        let kept = try fx.file("disk/Work/a.txt", size: 99)
        let outcome = PutBack.putBack([trash.appendingPathComponent("a.txt")])
        #expect(outcome.results.first?.to.lastPathComponent == "a 2.txt")
        #expect(try Data(contentsOf: kept).count == 99)
    }

    @Test func leavesItemsWithoutAUsableRecord() throws {
        let fx = try Fixture()
        let trash = try disk(fx, items: ["unknown.txt", "escape.txt"], records: [("escape.txt", "ptbL", "../outside/")])
        let outcome = PutBack.putBack(["unknown.txt", "escape.txt"].map { trash.appendingPathComponent($0) })
        #expect(outcome.results.isEmpty)
        #expect(outcome.errors.count == 2)
    }

    @Test func survivesDamagedFiles() {
        let good = dsStore([("a", "ptbL", "x/")])
        #expect(DSStore.textRecords(in: good)["a"]?["ptbL"] == "x/")
        #expect(DSStore.textRecords(in: Data()).isEmpty)
        for length in stride(from: 0, to: good.count, by: 97) {
            _ = DSStore.textRecords(in: good.prefix(length))
        }
        for offset in stride(from: 0, to: 4200, by: 13) {
            var bad = good
            bad[offset] = 0xff
            _ = DSStore.textRecords(in: bad)
        }
    }

    @Test func recognizesTrashFolders() {
        let home = URL(fileURLWithPath: "/Users/x")
        let isTrash = { PutBack.isTrash(URL(fileURLWithPath: $0), home: home, uid: 501) }
        #expect(isTrash("/Users/x/.Trash"))
        #expect(isTrash("/Volumes/Disk/.Trashes/501"))
        #expect(!isTrash("/Users/x/.Trash/folder"))
        #expect(!isTrash("/Volumes/Disk/.Trashes/502"))
    }
}
