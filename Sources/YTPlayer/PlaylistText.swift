import Foundation

/// Playlists as the text file that is exported and imported. A file read back is untrusted.
enum PlaylistText {
    static let maxBytes = 1 << 20
    static let maxLineBytes = 2048
    static let allFileName = "AI YouTube Player playlists.txt"
    /// UTF-16 units of the decomposed name, which leaves room for ".txt" within what a file system takes.
    private static let maxFileNameUnits = 200

    enum Refusal: String, Error {
        case size, encoding, read

        var message: String {
            switch self {
            case .size: "The file is larger than 1 MB."
            case .encoding: "The file is not UTF-8 text."
            case .read: "The file could not be read."
            }
        }
    }

    struct Section: Equatable { var name: PlaylistName; var requests: [VideoRequest] }
    struct Parsed: Equatable { var sections: [Section]; var linesSkipped: Int }

    static func export(_ playlists: [Playlist]) -> String {
        playlists.map { playlist in
            (["# \(playlist.name.text)"] + playlist.rows.map { link($0.request) }).map { $0 + "\n" }.joined()
        }.joined(separator: "\n")
    }

    static func fileName(for name: PlaylistName) -> String {
        var scalars = name.text.unicodeScalars.map { $0 == "/" || $0 == ":" ? "-" : $0 }
        if scalars.first == "." { scalars[0] = "-" }
        var base = String(String.UnicodeScalarView(scalars))
        while base.decomposedStringWithCanonicalMapping.utf16.count > maxFileNameUnits { base.removeLast() }
        // One character can be longer than the limit, which leaves nothing to see before ".txt".
        return (PlaylistName(base) == nil ? "Playlist" : base) + ".txt"
    }

    /// `fileName` names the playlist for links outside any named one.
    static func parse(_ data: Data, fileName: String) -> Result<Parsed, Refusal> {
        guard data.count <= maxBytes else { return .failure(.size) }
        guard String(data: data, encoding: .utf8) != nil else { return .failure(.encoding) }
        var bytes = data[...]
        if bytes.starts(with: [0xEF, 0xBB, 0xBF]) { bytes = bytes.dropFirst(3) }

        var parsed = Parsed(sections: [], linesSkipped: 0)
        var named: Int?, unnamed: Int?
        for var line in bytes.split(separator: 0x0A) {
            if line.last == 0x0D { line = line.dropLast() }
            let text = String(decoding: line, as: UTF8.self)
            let content = text.unicodeScalars.drop { $0.properties.isWhitespace }
            if content.isEmpty { continue }
            if content.first == "#" {
                var rest = content.dropFirst()
                // Cleaning a space would take a combining mark that follows it, and with it the start of an exported name.
                if rest.first == " " { rest = rest.dropFirst() }
                if let name = PlaylistName(String(rest)) {
                    named = parsed.sections.count
                    parsed.sections.append(Section(name: name, requests: []))
                } else {
                    named = nil
                }
            } else if line.count <= maxLineBytes, let request = YouTubeURL.parseURL(text) {
                if let index = named ?? unnamed {
                    parsed.sections[index].requests.append(request)
                } else {
                    unnamed = parsed.sections.count
                    let name = PlaylistName((fileName as NSString).deletingPathExtension) ?? PlaylistName("Imported")!
                    parsed.sections.append(Section(name: name, requests: [request]))
                }
            } else {
                parsed.linesSkipped += 1
            }
        }
        return .success(parsed)
    }

    private static func link(_ request: VideoRequest) -> String {
        "https://www.youtube.com/watch?v=\(request.id)" + (request.start == 0 ? "" : "&t=\(request.start)")
    }
}

struct ImportReport: Equatable {
    var playlists = 0, rows = 0, renamed = 0, linesSkipped = 0, rowsSkipped = 0, overLimit = 0

    var title: String {
        switch playlists {
        case 0: "No playlists were imported"
        case 1: "Imported 1 playlist"
        default: "Imported \(playlists) playlists"
        }
    }

    var details: String {
        let problems = [
            ("Renamed because the name was taken", renamed),
            ("Lines skipped", linesSkipped),
            ("Videos skipped (repeated, or over 100 in a playlist)", rowsSkipped),
            ("Playlists not created (the limit is 50)", overLimit),
        ]
        return (["Videos: \(rows)"] + problems.filter { $0.1 > 0 }.map { "\($0.0): \($0.1)" }).joined(separator: "\n")
    }
}

extension Playlists {
    /// Only ever creates playlists; one that exists is never touched.
    mutating func importing(_ parsed: PlaylistText.Parsed) -> ImportReport {
        var report = ImportReport(linesSkipped: parsed.linesSkipped)
        for section in parsed.sections {
            // Checked first: a file can name hundreds of thousands, too many to find free names for.
            guard !isFull else {
                report.overLimit += 1
                continue
            }
            var name = section.name, number = 1
            while named(name) != nil {
                number += 1
                name = section.name.numbered(number)
            }
            let added = add(section.requests, to: create(name)!)
            report.playlists += 1
            report.rows += added.added
            report.renamed += number > 1 ? 1 : 0
            report.rowsSkipped += added.skipped + added.full
        }
        return report
    }
}
