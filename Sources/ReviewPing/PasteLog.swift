import Foundation

/// One line per start and per paste attempt in ~/Library/Logs/ReviewPing.log,
/// so a paste that failed while you were away can be explained later.
enum PasteLog {
    static let fileURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/ReviewPing.log")

    static func write(_ text: String) {
        let line = Data("\(Date().formatted(.iso8601)) \(text)\n".utf8)
        if let handle = try? FileHandle(forWritingTo: fileURL) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: line)
        } else {
            try? line.write(to: fileURL)
        }
    }
}
