import Foundation

/// Walks an MP4 file's top-level boxes as its bytes arrive and keeps for good every box but `mdat`, plus each `mdat` header: all AVPlayer reads before it is ready. Pieces may come in any order; the walk advances over contiguous bytes only. See ADR-0008.
struct BoxScan {
    enum State: Equatable { case scanning, done, failed }
    /// Measured on a real 3-hour stream: 1.96 MiB in 1,094 runs; 12 hours is about 8 MiB in 4,400.
    static let maxPinned: Int64 = 16 << 20
    static let maxRuns = 1 << 16
    /// The loader's download stays within 8 chunks of the walk, so only a read far ahead gets past this; such a piece is not held (the buffers would pile up unseen), and is walked when it arrives again.
    static let maxAhead: Int64 = 16 << 20

    let total: Int64
    private(set) var state = State.scanning
    private(set) var pinnedBytes: Int64 = 0
    /// Every byte before it has been walked.
    private(set) var frontier: Int64 = 0
    /// Pieces past the frontier, held until the bytes before them arrive.
    private var waiting: [Int64: Data] = [:]
    private var boxStart: Int64 = 0
    /// The current box's header while it is incomplete.
    private var header = Data()
    /// Set once the header is read.
    private var boxEnd: Int64?
    private var keepEnd: Int64 = 0
    private var runs: [(start: Int64, bytes: Data)] = []

    init(total: Int64) { self.total = total }

    /// `data` holds the file's bytes from `offset`; pieces must tile the file, as the loader's aligned chunks do. A piece already walked is ignored.
    mutating func feed(_ data: Data, at offset: Int64) {
        guard state == .scanning, !data.isEmpty, offset >= frontier, offset - frontier <= Self.maxAhead, offset <= total - Int64(data.count) else { return }
        waiting[offset] = data
        while state == .scanning, let next = waiting.removeValue(forKey: frontier) { walk(next) }
        if state != .scanning { waiting = [:] }
    }

    /// The kept bytes from `offset` to `end` (inclusive; nil: to the end of the file), stopping where the kept run does; nil when `offset` is not kept.
    func pinned(from offset: Int64, through end: Int64?) -> Data? {
        var (lo, hi) = (0, runs.count)
        while lo < hi {
            let mid = (lo + hi) / 2
            if runs[mid].start <= offset { lo = mid + 1 } else { hi = mid }
        }
        guard lo > 0, let part = ByteRange.slice(offset: offset, end: end, chunkStart: runs[lo - 1].start, length: runs[lo - 1].bytes.count) else { return nil }
        return runs[lo - 1].bytes.subdata(in: part)
    }

    private mutating func walk(_ data: Data) {
        var i = data.startIndex
        while state == .scanning {
            if boxEnd == frontier {
                boxStart = frontier
                boxEnd = nil
            }
            if frontier == total {
                state = header.isEmpty ? .done : .failed
                return
            }
            guard i < data.endIndex else { return }
            let n: Int
            if let end = boxEnd {
                n = Int(min(Int64(data.endIndex - i), (frontier < keepEnd ? keepEnd : end) - frontier))
                if frontier < keepEnd { pin(data[i..<i + n], at: frontier) }
            } else {
                n = min(data.endIndex - i, (header.count < 8 ? 8 : 16) - header.count)
                header.append(data[i..<i + n])
            }
            i += n
            frontier += Int64(n)
            if boxEnd == nil, header.count >= 8 { readHeader() }
        }
    }

    /// Size 1: a 64-bit size follows the type; size 0: the box runs to the end of the file.
    private mutating func readHeader() {
        let size32 = number(header[0..<4])
        guard size32 != 1 || header.count == 16 else { return }
        var size = Int64(size32)
        if size32 == 0 { size = total - boxStart }
        if size32 == 1 {
            let large = number(header[8..<16])
            guard large <= UInt64(Int64.max) else {
                state = .failed
                return
            }
            size = Int64(large)
        }
        let keep = header[4..<8].elementsEqual("mdat".utf8) ? Int64(header.count) : size
        guard size >= Int64(header.count), size <= total - boxStart, keep <= Self.maxPinned - pinnedBytes else {
            state = .failed
            return
        }
        boxEnd = boxStart + size
        keepEnd = boxStart + keep
        pin(header, at: boxStart)
        header = Data()
    }

    private mutating func pin(_ bytes: Data, at offset: Int64) {
        pinnedBytes += Int64(bytes.count)
        if let last = runs.last, last.start + Int64(last.bytes.count) == offset {
            runs[runs.count - 1].bytes.append(bytes)
        } else if runs.count < Self.maxRuns {
            // Copied into its own buffer: a slice would keep its whole 1 MiB chunk alive.
            var copy = Data()
            copy.append(bytes)
            runs.append((offset, copy))
        } else {
            state = .failed
        }
    }

    private func number(_ bytes: Data) -> UInt64 { bytes.reduce(0) { $0 << 8 | UInt64($1) } }
}
