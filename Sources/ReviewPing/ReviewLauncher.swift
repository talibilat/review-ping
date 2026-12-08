import Foundation
import ReviewPingCore

/// Opens a review chat in T3 Code through its command line tool (t3). The
/// chat gets the job's name, such as "PR-SHOP-214", and starts working at once.
enum ReviewLauncher {
    /// The setting that holds the folder the review chats open in.
    static let folderKey = "reviewChatFolder"
    /// The folder that holds the clones of the reviewed repositories.
    static let defaultFolder = "~/Code"

    enum Failure: LocalizedError {
        case t3NotFound
        case folderMissing(String)
        case failed(String)

        var errorDescription: String? {
            switch self {
            case .t3NotFound:
                "The T3 Code command line tool (t3) isn't installed. Open T3 Code once, then try again."
            case let .folderMissing(folder):
                "The folder for review chats, \(folder), doesn't exist. Change it in Settings."
            case let .failed(message):
                message.isEmpty ? "T3 Code didn't open the chat. Check that T3 Code is running." : message
            }
        }
    }

    static var t3Paths: [String] {
        [NSHomeDirectory() + "/.t3/bin/t3", "/opt/homebrew/bin/t3", "/usr/local/bin/t3"]
    }

    static var folder: String {
        let saved = (UserDefaults.standard.string(forKey: folderKey) ?? "").trimmingCharacters(in: .whitespaces)
        return NSString(string: saved.isEmpty ? defaultFolder : saved).expandingTildeInPath
    }

    static func open(_ job: ReviewJob) async throws {
        guard let t3 = t3Paths.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
            throw Failure.t3NotFound
        }
        let folder = folder
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder, isDirectory: &isFolder), isFolder.boolValue else {
            throw Failure.folderMissing(folder)
        }
        let title = job.title
        let prompt = job.prompt
        // t3 takes a second or two, so it runs off the main thread.
        try await Task.detached {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: t3)
            // "-" makes t3 read the message from standard input.
            process.arguments = ["thread", "start", "--json", "--title", title, folder, "-"]
            let input = Pipe(), output = Pipe(), errors = Pipe()
            process.standardInput = input
            process.standardOutput = output
            process.standardError = errors
            try process.run()
            input.fileHandleForWriting.write(Data(prompt.utf8))
            try? input.fileHandleForWriting.close()
            _ = output.fileHandleForReading.readDataToEndOfFile()
            let complaint = errors.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else {
                let text = String(decoding: complaint, as: UTF8.self)
                    .split(whereSeparator: \.isNewline).last.map(String.init) ?? ""
                throw Failure.failed(text.trimmingCharacters(in: .whitespaces))
            }
        }.value
    }
}
