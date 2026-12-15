enum ByteRange {
    static let chunkSize: Int64 = 1 << 20
    /// The largest resource size accepted from a server's `Content-Range`.
    static let maxTotal: Int64 = 4 << 30

    /// The aligned chunk (`size` bytes, clamped to the resource once `total` is known) that holds `offset`; nil past the end.
    static func chunk(containing offset: Int64, total: Int64?, size: Int64 = chunkSize) -> ClosedRange<Int64>? {
        guard offset >= 0, total.map({ offset < $0 }) ?? true else { return nil }
        let first = offset / size * size
        let (last, overflowed) = first.addingReportingOverflow(size - 1)
        return first...min(overflowed ? .max : last, (total ?? .max) - 1)
    }

    /// The first `limit` chunks of a resource of `total` bytes, lowest first; never a list as long as `total` allows.
    static func chunks(total: Int64, size: Int64 = chunkSize, limit: Int) -> [ClosedRange<Int64>] {
        stride(from: 0, to: total, by: Int(size)).prefix(limit).compactMap { chunk(containing: $0, total: total, size: size) }
    }

    /// The part of a chunk's `length` bytes, which start at `chunkStart`, that serves a read from `offset` to `end` (inclusive; nil: to the end of the resource). Nil when it holds none of them.
    static func slice(offset: Int64, end: Int64?, chunkStart: Int64, length: Int) -> Range<Int>? {
        guard offset >= chunkStart, offset - chunkStart < Int64(length) else { return nil }
        let lo = Int(offset - chunkStart)
        let hi = end.map { $0 - chunkStart < Int64(length) ? Int($0 - chunkStart) + 1 : length } ?? length
        return lo < hi ? lo..<hi : nil
    }

    /// The resource size from `bytes 0-1023/21700000`; nil for `bytes */100`, garbage, no header, or a size outside 1...`maxTotal`.
    static func total(contentRange: String?) -> Int64? {
        contentRange?.wholeMatch(of: /bytes \d+-\d+\/(\d+)/).flatMap { Int64($0.1) }.flatMap { (1...maxTotal).contains($0) ? $0 : nil }
    }
}
