import Foundation

/// Reads the text records of a `.DS_Store` file, which is where macOS notes where each trashed
/// item came from. Read-only, and tolerant of damaged files: whatever can't be read is skipped.
///
/// The file is a "buddy allocator" holding a B-tree of (file name, record id, value).
enum DSStore {
    /// `[file name: [record id: text]]` for the records whose value is text.
    static func textRecords(in data: Data) -> [String: [String: String]] {
        var reader = Reader(bytes: [UInt8](data))
        reader.read()
        return reader.records
    }

    private struct Reader {
        let bytes: [UInt8]
        var records: [String: [String: String]] = [:]
        private var blocks: [UInt32] = []
        private var visited: Set<Int> = []
        private var position = 0

        init(bytes: [UInt8]) { self.bytes = bytes }

        mutating func read() {
            position = 4
            guard tag() == "Bud1", let rootOffset = number() else { return }
            // Offsets in the file are counted from its fifth byte.
            position = Int(rootOffset) + 4
            guard let count = number(), count <= 65_536, number() != nil else { return }
            // The table of block addresses is padded to a multiple of 256 entries.
            for _ in 0..<((Int(count) + 255) / 256 * 256) {
                guard let address = number() else { return }
                if blocks.count < Int(count) { blocks.append(address) }
            }
            guard let directories = number() else { return }
            var tree: UInt32?
            for _ in 0..<min(directories, 16) {
                guard position < bytes.count else { return }
                let length = Int(bytes[position])
                position += 1
                guard let name = take(length), let block = number() else { return }
                if name.elementsEqual("DSDB".utf8) { tree = block }
            }
            guard let tree, seek(block: Int(tree)), let rootNode = number() else { return }
            node(Int(rootNode), depth: 0)
        }

        private mutating func node(_ block: Int, depth: Int) {
            guard depth < 32, visited.insert(block).inserted, seek(block: block),
                  let rightmost = number(), let count = number() else { return }
            for _ in 0..<count {
                if rightmost != 0 {
                    guard let child = number() else { return }
                    let resume = position
                    node(Int(child), depth: depth + 1)
                    position = resume
                }
                guard record() else { return }
            }
            if rightmost != 0 { node(Int(rightmost), depth: depth + 1) }
        }

        private mutating func record() -> Bool {
            guard let name = text(), let id = tag(), let type = tag() else { return false }
            switch type {
            case "ustr":
                guard let value = text() else { return false }
                records[name, default: [:]][id] = value
                return true
            case "bool": return take(1) != nil
            case "long", "shor", "type": return take(4) != nil
            case "comp", "dutc": return take(8) != nil
            case "blob":
                guard let length = number() else { return false }
                return take(Int(length)) != nil
            default: return false
            }
        }

        private mutating func seek(block: Int) -> Bool {
            guard blocks.indices.contains(block) else { return false }
            // The low five bits of an address are the block's size.
            position = Int(blocks[block] & ~0x1f) + 4
            return position < bytes.count
        }

        private mutating func take(_ count: Int) -> ArraySlice<UInt8>? {
            guard count >= 0, count <= bytes.count - position else { return nil }
            defer { position += count }
            return bytes[position..<(position + count)]
        }

        private mutating func number() -> UInt32? {
            take(4).map { $0.reduce(0) { $0 << 8 | UInt32($1) } }
        }

        private mutating func tag() -> String? {
            take(4).map { String(decoding: $0, as: UTF8.self) }
        }

        /// A length in UTF-16 units, then the big-endian units.
        private mutating func text() -> String? {
            guard let length = number(), let raw = take(Int(length) * 2) else { return nil }
            return String(bytes: raw, encoding: .utf16BigEndian)
        }
    }
}
