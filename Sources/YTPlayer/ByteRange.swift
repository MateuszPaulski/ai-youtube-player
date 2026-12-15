enum ByteRange {
    static let chunkSize: Int64 = 1 << 20

    /// The aligned chunk (`size` bytes, clamped to the resource once `total` is known) that holds `offset`; nil past the end.
    static func chunk(containing offset: Int64, total: Int64?, size: Int64 = chunkSize) -> ClosedRange<Int64>? {
        guard offset >= 0, total.map({ offset < $0 }) ?? true else { return nil }
        let first = offset / size * size
        return first...min(first + size - 1, (total ?? .max) - 1)
    }

    /// Every chunk of a resource of `total` bytes, lowest first.
    static func chunks(total: Int64, size: Int64 = chunkSize) -> [ClosedRange<Int64>] {
        stride(from: 0, to: total, by: Int(size)).compactMap { chunk(containing: $0, total: total, size: size) }
    }

    /// The part of a chunk's `length` bytes, which start at `chunkStart`, that serves a read from `offset` to `end` (inclusive; nil: to the end of the resource). Nil when it holds none of them.
    static func slice(offset: Int64, end: Int64?, chunkStart: Int64, length: Int) -> Range<Int>? {
        let lo = Int(offset - chunkStart)
        let hi = min(length, end.map { Int($0 - chunkStart) + 1 } ?? length)
        return 0 <= lo && lo < hi ? lo..<hi : nil
    }

    /// The resource size from `bytes 0-1023/21700000`; nil for `bytes */100`, garbage or no header.
    static func total(contentRange: String?) -> Int64? {
        contentRange?.wholeMatch(of: /bytes \d+-\d+\/(\d+)/).flatMap { Int64($0.1) }
    }
}
