import Foundation

/// One pull request someone opened, as the leaderboard counts it.
public struct RaisedPR: Codable, Hashable, Sendable {
    public let author: String
    public let avatarURL: String?
    /// "owner/name", for example "acme/shop-api".
    public let repository: String
    public let createdAt: Date

    public init(author: String, avatarURL: String? = nil, repository: String, createdAt: Date) {
        self.author = author
        self.avatarURL = avatarURL
        self.repository = repository
        self.createdAt = createdAt
    }
}

extension RaisedPR {
    /// Counts PRs from your other accounts as yours, with your own photo.
    public static func merging(_ prs: [RaisedPR], otherAccounts: [String], into login: String) -> [RaisedPR] {
        let others = Set(otherAccounts.map { $0.lowercased() })
        guard !others.isEmpty, !login.isEmpty else { return prs }
        let photo = prs.first { $0.author.lowercased() == login.lowercased() && $0.avatarURL != nil }?.avatarURL
            ?? "https://github.com/\(login).png"
        return prs.map { pr in
            guard others.contains(pr.author.lowercased()) else { return pr }
            return RaisedPR(author: login, avatarURL: photo, repository: pr.repository, createdAt: pr.createdAt)
        }
    }
}

/// The time span the leaderboard covers.
public enum LeaderboardPeriod: String, CaseIterable, Identifiable, Sendable {
    case day, week, month

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .day: "24 hours"
        case .week: "1 week"
        case .month: "1 month"
        }
    }

    public func start(before now: Date) -> Date {
        let days: Double = switch self {
        case .day: 1
        case .week: 7
        case .month: 30
        }
        return now.addingTimeInterval(-days * 24 * 60 * 60)
    }

    /// How much time each point on the trend line covers: 3 hours for a day,
    /// a day for a week, 3 days for a month.
    public var step: TimeInterval {
        let hours: Double = switch self {
        case .day: 3
        case .week: 24
        case .month: 72
        }
        return hours * 60 * 60
    }
}

/// A running total at one moment.
public struct TrendPoint: Equatable, Sendable, Identifiable {
    public var id: Date { date }
    public let date: Date
    public let total: Int
}

/// One person's running total of PRs across a period.
public struct TrendLine: Equatable, Sendable, Identifiable {
    public var id: String { login }
    public let login: String
    public let avatarURL: String?
    /// Starts at 0 at the start of the period, then one point at the end of
    /// each step. Never goes down.
    public let points: [TrendPoint]
    public var total: Int { points.last?.total ?? 0 }
}

public enum LeaderboardTrend {
    /// One line per person, most PRs first. `org` and `myPublic` are merged,
    /// so your public PRs land on your line.
    public static func lines(org: [RaisedPR], myPublic: [RaisedPR], period: LeaderboardPeriod, now: Date) -> [TrendLine] {
        let start = period.start(before: now)
        let steps = Int((now.timeIntervalSince(start) / period.step).rounded())
        let prs = (org + myPublic).filter { $0.createdAt >= start && $0.createdAt <= now }
        let byPerson = Dictionary(grouping: prs) { $0.author.lowercased() }

        return byPerson.values.map { personPRs in
            var counts = Array(repeating: 0, count: steps)
            for pr in personPRs {
                counts[min(steps - 1, Int(pr.createdAt.timeIntervalSince(start) / period.step))] += 1
            }
            var running = 0
            var points = [TrendPoint(date: start, total: 0)]
            for (index, count) in counts.enumerated() {
                running += count
                points.append(TrendPoint(date: start.addingTimeInterval(Double(index + 1) * period.step), total: running))
            }
            let first = personPRs[0]
            return TrendLine(
                login: first.author,
                avatarURL: personPRs.lazy.compactMap(\.avatarURL).first,
                points: points
            )
        }
        .sorted { $0.total != $1.total ? $0.total > $1.total : $0.login.lowercased() < $1.login.lowercased() }
    }
}

/// The leaderboard's PRs, saved so the app opens with them and only asks
/// GitHub again once they're an hour old.
public struct LeaderboardSnapshot: Codable, Equatable, Sendable {
    public let org: String
    public let login: String
    public let loadedAt: Date
    public let orgPRs: [RaisedPR]
    public let myPublicPRs: [RaisedPR]

    public init(org: String, login: String, loadedAt: Date, orgPRs: [RaisedPR], myPublicPRs: [RaisedPR]) {
        self.org = org
        self.login = login
        self.loadedAt = loadedAt
        self.orgPRs = orgPRs
        self.myPublicPRs = myPublicPRs
    }

    /// How long a snapshot stays fresh.
    public static let lifetime: TimeInterval = 60 * 60

    public func isFresh(org: String, login: String, now: Date) -> Bool {
        self.org == org && self.login == login && now.timeIntervalSince(loadedAt) < Self.lifetime
    }
}

/// Keeps the snapshot in the Caches folder, which macOS may clear.
public struct LeaderboardSnapshotStore: Sendable {
    public let fileURL: URL

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    public static func standard() -> LeaderboardSnapshotStore {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        return LeaderboardSnapshotStore(fileURL: base.appendingPathComponent("ReviewPing/leaderboard.json"))
    }

    public func load() -> LeaderboardSnapshot? {
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(LeaderboardSnapshot.self, from: data)
    }

    public func save(_ snapshot: LeaderboardSnapshot) throws {
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(snapshot).write(to: fileURL, options: .atomic)
    }
}

/// Counts for one period, worked out from the PRs fetched for the longest period.
public struct LeaderboardSummary: Equatable, Sendable {
    public struct Person: Equatable, Sendable, Identifiable {
        public var id: String { login }
        public let login: String
        public let avatarURL: String?
        /// PRs in the organisation's repos.
        public let orgCount: Int
        /// Public PRs outside the organisation. Only counted for you.
        public let publicCount: Int
        public var total: Int { orgCount + publicCount }
    }


    /// Most PRs first. Ties go by name.
    public let people: [Person]
    public let totalPRs: Int

    public static func make(
        org: [RaisedPR], myPublic: [RaisedPR], me: String, period: LeaderboardPeriod, now: Date
    ) -> LeaderboardSummary {
        let start = period.start(before: now)
        let orgPRs = org.filter { $0.createdAt >= start }
        let publicPRs = myPublic.filter { $0.createdAt >= start }

        var orgCounts: [String: Int] = [:]
        var avatars: [String: String] = [:]
        for pr in orgPRs {
            let key = pr.author.lowercased()
            orgCounts[key, default: 0] += 1
            if avatars[key] == nil, let url = pr.avatarURL { avatars[key] = url }
        }
        var names: [String: String] = Dictionary(orgPRs.map { ($0.author.lowercased(), $0.author) }, uniquingKeysWith: { a, _ in a })
        let meKey = me.lowercased()
        if !publicPRs.isEmpty {
            names[meKey] = names[meKey] ?? me
            if avatars[meKey] == nil { avatars[meKey] = publicPRs.first?.avatarURL }
        }

        let people = names.map { key, login in
            Person(
                login: login,
                avatarURL: avatars[key],
                orgCount: orgCounts[key] ?? 0,
                publicCount: key == meKey ? publicPRs.count : 0
            )
        }
        .sorted { $0.total != $1.total ? $0.total > $1.total : $0.login.lowercased() < $1.login.lowercased() }

        return LeaderboardSummary(people: people, totalPRs: orgPRs.count + publicPRs.count)
    }
}

/// GitHub searches for the leaderboard.
public enum LeaderboardSearch {
    /// Every PR opened in the organisation's repos since `since`, drafts included.
    public static func orgQuery(org: String, since: Date) -> String {
        "is:pr org:\(org) created:>=\(day(since))"
    }

    /// Your public PRs outside the organisation since `since`.
    public static func publicQuery(login: String, org: String, since: Date) -> String {
        "is:pr author:\(login) is:public -org:\(org) created:>=\(day(since))"
    }

    static func day(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    static let graphQL = """
    query($q: String!, $after: String) {
      search(type: ISSUE, query: $q, first: 100, after: $after) {
        pageInfo { hasNextPage endCursor }
        nodes {
          ... on PullRequest {
            createdAt
            author { __typename login avatarUrl }
            repository { nameWithOwner }
          }
        }
      }
    }
    """

    public static func request(query: String, after: String?, token: String) -> URLRequest {
        var request = URLRequest(url: URL(string: "https://api.github.com/graphql")!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("ReviewPing", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 30
        var variables: [String: Any] = ["q": query]
        if let after { variables["after"] = after }
        request.httpBody = try? JSONSerialization.data(withJSONObject: ["query": graphQL, "variables": variables])
        return request
    }

    /// One page of results, without bots, and the cursor for the next page.
    public static func decode(_ data: Data) throws -> (prs: [RaisedPR], next: String?) {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let reply = try decoder.decode(Reply.self, from: data)
        guard let search = reply.data?.search else {
            throw GitHubError.requestFailed(200, reply.errors?.first?.message ?? "no data")
        }
        let prs: [RaisedPR] = search.nodes.compactMap { node in
            guard let createdAt = node.createdAt, let author = node.author, let repository = node.repository,
                  author.__typename != "Bot", !author.login.hasSuffix("[bot]")
            else { return nil }
            return RaisedPR(author: author.login, avatarURL: author.avatarUrl, repository: repository.nameWithOwner, createdAt: createdAt)
        }
        return (prs, search.pageInfo.hasNextPage ? search.pageInfo.endCursor : nil)
    }

    private struct Reply: Decodable {
        let data: DataField?
        let errors: [Message]?
    }

    private struct DataField: Decodable {
        let search: Search
    }

    private struct Search: Decodable {
        let pageInfo: PageInfo
        let nodes: [Node]
    }

    private struct PageInfo: Decodable {
        let hasNextPage: Bool
        let endCursor: String?
    }

    private struct Node: Decodable {
        let createdAt: Date?
        let author: Author?
        let repository: Repository?
    }

    private struct Author: Decodable {
        let __typename: String?
        let login: String
        let avatarUrl: String?
    }

    private struct Repository: Decodable {
        let nameWithOwner: String
    }

    private struct Message: Decodable {
        let message: String
    }
}

extension GitHubClient {
    /// Every PR matching `query`, following pages. GitHub search stops at 1,000 results.
    public func raisedPullRequests(query: String, login: String) async throws -> [RaisedPR] {
        let token = try GitHubToken.read(login: login)
        var all: [RaisedPR] = []
        var after: String?
        for _ in 0..<10 {
            let request = LeaderboardSearch.request(query: query, after: after, token: token)
            let (data, response) = try await URLSession.shared.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard status == 200 else {
                let message = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["message"] as? String
                throw GitHubError.requestFailed(status, message ?? "no details")
            }
            let page = try LeaderboardSearch.decode(data)
            all += page.prs
            guard let next = page.next else { break }
            after = next
        }
        return all
    }
}
