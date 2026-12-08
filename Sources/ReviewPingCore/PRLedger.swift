import Foundation

/// Where a PR is on its way into the Teams chat.
public enum PRStatus: String, Codable, Sendable {
    /// Found on GitHub and not yet put into the chat's message box.
    case waiting
    /// Put into the chat's message box. The user sends it.
    case pasted
    /// The user chose not to share it.
    case dismissed
}

public struct TrackedPR: Codable, Hashable, Sendable, Identifiable {
    public var id: String { pr.url }
    public var pr: PullRequest
    public var status: PRStatus
    public var foundAt: Date
    public var pastedAt: Date?
}

/// The list of PRs ReviewPing has seen and what it did with each one.
public struct PRLedger: Codable, Equatable, Sendable {
    /// PRs opened before this time are ignored, so the first check
    /// doesn't paste every PR that was already open.
    public var trackingSince: Date
    /// Newest first.
    public private(set) var items: [TrackedPR]

    public static let keepCount = 60

    public init(trackingSince: Date, items: [TrackedPR] = []) {
        self.trackingSince = trackingSince
        self.items = items
    }

    /// Adds PRs that are new since `trackingSince` and not already listed.
    /// Updates the title of listed PRs. Returns the PRs it added.
    @discardableResult
    public mutating func record(_ prs: [PullRequest], now: Date) -> [PullRequest] {
        var added: [PullRequest] = []
        for pr in prs {
            if let index = items.firstIndex(where: { $0.pr.url == pr.url }) {
                items[index].pr = pr
                continue
            }
            guard pr.createdAt >= trackingSince else { continue }
            items.append(TrackedPR(pr: pr, status: .waiting, foundAt: now, pastedAt: nil))
            added.append(pr)
        }
        items.sort { $0.pr.createdAt > $1.pr.createdAt }
        if items.count > Self.keepCount {
            items.removeLast(items.count - Self.keepCount)
        }
        return added
    }

    /// Puts a PR in line for the chat, whatever its age. Used when the user
    /// asks to share an older PR.
    public mutating func queue(_ pr: PullRequest, now: Date) {
        if let index = items.firstIndex(where: { $0.pr.url == pr.url }) {
            items[index].pr = pr
            items[index].status = .waiting
            items[index].pastedAt = nil
            return
        }
        items.append(TrackedPR(pr: pr, status: .waiting, foundAt: now, pastedAt: nil))
        items.sort { $0.pr.createdAt > $1.pr.createdAt }
    }

    public func status(for url: String) -> PRStatus? {
        items.first { $0.pr.url == url }?.status
    }

    /// PRs still to put into the chat, oldest first.
    public var waiting: [PullRequest] {
        items.filter { $0.status == .waiting }.map(\.pr).reversed()
    }

    public mutating func markPasted(_ urls: [String], at date: Date) {
        let set = Set(urls)
        for index in items.indices where set.contains(items[index].pr.url) {
            items[index].status = .pasted
            items[index].pastedAt = date
        }
    }

    public mutating func setStatus(_ status: PRStatus, for url: String) {
        guard let index = items.firstIndex(where: { $0.pr.url == url }) else { return }
        items[index].status = status
        if status != .pasted { items[index].pastedAt = nil }
    }
}

/// Saves the ledger as JSON in Application Support.
public struct PRLedgerStore: Sendable {
    public let fileURL: URL

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    public static func standard() -> PRLedgerStore {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return PRLedgerStore(fileURL: base.appendingPathComponent("ReviewPing/ledger.json"))
    }

    public func load() -> PRLedger? {
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(PRLedger.self, from: data)
    }

    public func save(_ ledger: PRLedger) throws {
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(ledger).write(to: fileURL, options: .atomic)
    }
}
