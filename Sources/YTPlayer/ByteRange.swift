enum ByteRange {
    /// The next chunk to fetch from `offset`; `end` is the inclusive last byte wanted (nil: to the end of the resource), `total` the resource size if known. Nil once nothing is left.
    static func next(offset: Int64, end: Int64?, total: Int64?, chunk: Int64 = 1 << 20) -> ClosedRange<Int64>? {
        var last = offset + chunk - 1
        if let end { last = min(last, end) }
        if let total { last = min(last, total - 1) }
        return offset <= last ? offset...last : nil
    }

    /// The resource size from `bytes 0-1023/21700000`; nil for `bytes */100`, garbage or no header.
    static func total(contentRange: String?) -> Int64? {
        contentRange?.wholeMatch(of: /bytes \d+-\d+\/(\d+)/).flatMap { Int64($0.1) }
    }
}
