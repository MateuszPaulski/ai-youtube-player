import Foundation

/// Files in `<Application Support>/<bundle id>` inside the app's container.
enum AppFiles {
    enum ReadFailure: String, Error { case read, size }

    static func url(fileName: String) -> URL? {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        return base.appending(path: Bundle.main.bundleIdentifier ?? "YTPlayer", directoryHint: .isDirectory).appending(path: fileName)
    }

    /// Nil when there is no file. Only a regular file is opened, and at most one byte past the cap is read, so a link, a pipe or a growing file cannot outrun the size check.
    static func read(_ url: URL, maxBytes: Int) throws(ReadFailure) -> Data? {
        let values: URLResourceValues
        do {
            values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return nil
        } catch {
            throw .read
        }
        guard values.isRegularFile == true, values.isSymbolicLink != true else { throw .read }
        let data: Data
        do {
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            data = try handle.read(upToCount: maxBytes + 1) ?? Data()
        } catch {
            throw .read
        }
        guard data.count <= maxBytes else { throw .size }
        return data
    }
}
