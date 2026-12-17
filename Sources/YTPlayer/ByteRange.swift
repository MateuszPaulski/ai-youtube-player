enum ByteRange {
    static let chunkSize: Int64 = 1 << 20
    /// Audio kept in memory: 128 MiB is about 2 hours. A track within it is kept whole; a longer one keeps its box headers and the chunks nearest the last read (ADR-0008).
    static let memoryBudget: Int64 = 128 << 20
    /// The longest track the player takes: 1 GiB is about 18 hours at 128 kbit/s; YouTube's longest videos (12 hours) are about 700 MB.
    static let maxTotal: Int64 = 1 << 30

    /// A parsed `Content-Range` header: bytes `first...last` of `total`.
    struct Reply: Equatable {
        let first: Int64
        let last: Int64
        let total: Int64
    }

    static func isTooLong(total: Int64) -> Bool { total > maxTotal }

    /// The aligned chunk (`chunkSize` bytes, clamped to the resource once `total` is known) that holds `offset`; nil past the end.
    static func chunk(containing offset: Int64, total: Int64?) -> ClosedRange<Int64>? {
        guard offset >= 0, total.map({ offset < $0 }) ?? true else { return nil }
        let first = offset / chunkSize * chunkSize
        let (last, overflowed) = first.addingReportingOverflow(chunkSize - 1)
        return first...min(overflowed ? .max : last, (total ?? .max) - 1)
    }

    /// Every chunk of a resource of `total` bytes, lowest first, and never more than `maxTotal` bytes' worth.
    static func chunks(total: Int64) -> [ClosedRange<Int64>] {
        stride(from: 0, to: min(total, maxTotal), by: Int(chunkSize)).compactMap { chunk(containing: $0, total: total) }
    }

    /// The part of a chunk's `length` bytes, which start at `chunkStart`, that serves a read from `offset` to `end` (inclusive; nil: to the end of the resource). Nil when it holds none of them.
    static func slice(offset: Int64, end: Int64?, chunkStart: Int64, length: Int) -> Range<Int>? {
        guard offset >= chunkStart, offset - chunkStart < Int64(length) else { return nil }
        let lo = Int(offset - chunkStart)
        let hi = end.map { $0 - chunkStart < Int64(length) ? Int($0 - chunkStart) + 1 : length } ?? length
        return lo < hi ? lo..<hi : nil
    }

    /// The cached chunks to drop, farthest from the chunk holding `anchor` first, until the rest fit in `budget` bytes. Of two as far, the one before `anchor` goes first: playback moves forward.
    static func evictions(sizes: [Int64: Int64], budget: Int64, anchor: Int64) -> [Int64] {
        let center = anchor / chunkSize * chunkSize
        var excess = sizes.values.reduce(0, +) - budget
        var drops: [Int64] = []
        for start in sizes.keys.sorted(by: { abs($0 - center) != abs($1 - center) ? abs($0 - center) > abs($1 - center) : $0 < $1 }) where excess > 0 {
            drops.append(start)
            excess -= sizes[start] ?? 0
        }
        return drops
    }

    /// `bytes 0-1023/21700000`; nil for `bytes */100`, garbage, no header, or numbers that don't fit (`first <= last < total`).
    static func parse(contentRange: String?) -> Reply? {
        guard let match = contentRange?.wholeMatch(of: /bytes (\d+)-(\d+)\/(\d+)/),
              let first = Int64(match.1), let last = Int64(match.2), let total = Int64(match.3), first <= last, last < total else { return nil }
        return Reply(first: first, last: last, total: total)
    }
}
