import Foundation
@testable import LinceCore
import Testing

/// Opt-in benchmark: `LINCE_BENCH=1 swift test --filter Benchmark`.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["LINCE_BENCH"] != nil))
struct Benchmark {
    @Test func list100k() async throws {
        let fx = try Fixture()
        for i in 0..<100_000 {
            FileManager.default.createFile(atPath: fx.root.appendingPathComponent("file \(i).txt").path, contents: nil)
        }
        let clock = ContinuousClock()
        var firstBatch: Duration?
        var items: [FileItem] = []
        let start = clock.now
        for try await batch in DirectoryLister.stream(fx.root) {
            if firstBatch == nil { firstBatch = clock.now - start }
            items.append(contentsOf: batch)
        }
        let listed = clock.now - start
        let sortStart = clock.now
        let sorted = SortEngine.sorted(items, by: FileSortOrder())
        let sortTime = clock.now - sortStart
        print("BENCH first batch: \(firstBatch!), full listing: \(listed), sort: \(sortTime), count: \(sorted.count)")
        #expect(sorted.count == 100_000)
    }
}
