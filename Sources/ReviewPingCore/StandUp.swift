import Foundation

/// A PR you merged or reviewed, for the stand-up summary.
public struct StandUpPR: Equatable, Sendable {
    public let url: String
    public let number: Int
    public let title: String
    public let repository: String
    public let author: String

    public init(url: String, number: Int, title: String, repository: String, author: String) {
        self.url = url
        self.number = number
        self.title = title
        self.repository = repository
        self.author = author
    }

    var shortName: String {
        "\(repository.split(separator: "/").last.map(String.init) ?? repository) #\(number)"
    }
}

/// Writes what you did since your last working day, grouped by Jira ticket,
/// ready to paste into the stand-up chat.
public enum StandUp {
    /// The start of your last working day: Friday on a Monday, otherwise yesterday.
    public static func since(now: Date, calendar: Calendar = .current) -> Date {
        let today = calendar.startOfDay(for: now)
        var day = calendar.date(byAdding: .day, value: -1, to: today)!
        while calendar.isDateInWeekend(day) {
            day = calendar.date(byAdding: .day, value: -1, to: day)!
        }
        return day
    }

    /// The ticket key in a PR title, such as "SHOP-4785".
    public static func ticket(in title: String) -> String? {
        title.range(of: #"\b[A-Z][A-Z0-9]+-\d+\b"#, options: .regularExpression).map { String(title[$0]) }
    }

    /// The title without its ticket prefix, such as "[SHOP-4785]: ".
    static func plainTitle(_ title: String) -> String {
        let stripped = title.replacingOccurrences(
            of: #"^\s*\[?[A-Z][A-Z0-9]+-\d+\]?\s*[:\-–]?\s*"#, with: "", options: .regularExpression
        )
        return stripped.isEmpty ? title : stripped
    }

    public static func summary(
        merged: [StandUpPR], open: [PullRequest], reviewed: [StandUpPR],
        since: Date, now: Date, calendar: Calendar = .current
    ) -> String {
        struct Line { let ticket: String?; let text: String }
        var lines = merged.map { Line(ticket: ticket(in: $0.title), text: "Merged: \(plainTitle($0.title)) (\($0.shortName))") }
        lines += open.map { pr in
            let state = switch pr.reviewDecision {
            case .approved: "Ready to merge"
            case .changesRequested: "Changes asked"
            default: "In review"
            }
            return Line(ticket: ticket(in: pr.title), text: "\(state): \(plainTitle(pr.title)) (\(pr.shortName))")
        }

        var parts = [heading(since: since, now: now, calendar: calendar)]
        if lines.isEmpty, reviewed.isEmpty {
            parts.append("No PRs merged, open or reviewed.")
            return parts.joined(separator: "\n")
        }

        // Tickets in the order they first come up; PRs without one go last.
        var tickets: [String] = []
        for line in lines {
            if let ticket = line.ticket, !tickets.contains(ticket) { tickets.append(ticket) }
        }
        let order: [String?] = tickets + (lines.contains { $0.ticket == nil } ? [nil] : [])
        for ticket in order {
            let group = lines.filter { $0.ticket == ticket }.map { "• \($0.text)" }
            parts.append(([ticket ?? "Other"] + group).joined(separator: "\n"))
        }
        if !reviewed.isEmpty {
            let list = reviewed.map { "• \(plainTitle($0.title)) (\($0.shortName), \($0.author))" }
            parts.append((["Reviewed"] + list).joined(separator: "\n"))
        }
        return parts.joined(separator: "\n\n")
    }

    private static func heading(since: Date, now: Date, calendar: Calendar) -> String {
        if calendar.isDate(since, inSameDayAs: calendar.date(byAdding: .day, value: -1, to: now)!) {
            return "Since yesterday"
        }
        return "Since \(since.formatted(.dateTime.weekday(.wide)))"
    }
}

/// GitHub searches for the stand-up summary.
public enum StandUpSearch {
    static let graphQL = """
    query($q: String!, $reviewer: String) {
      search(type: ISSUE, query: $q, first: 50) {
        nodes {
          ... on PullRequest {
            url
            number
            title
            author { login }
            repository { nameWithOwner }
            reviews(author: $reviewer, last: 20) { nodes { submittedAt } }
          }
        }
      }
    }
    """

    public static func mergedQuery(author: String, owners: [String], since: Date) -> String {
        (["is:pr", "is:merged", "author:\(author)"] + owners.map { "user:\($0)" } + ["merged:>=\(LeaderboardSearch.day(since))"])
            .joined(separator: " ")
    }

    public static func reviewedQuery(reviewer: String, owners: [String], since: Date) -> String {
        (["is:pr", "reviewed-by:\(reviewer)", "-author:\(reviewer)"] + owners.map { "user:\($0)" } + ["updated:>=\(LeaderboardSearch.day(since))"])
            .joined(separator: " ")
    }

    /// The PRs in a reply. With `reviewedSince`, only PRs with a review from
    /// the reviewer at or after that time.
    public static func decode(_ data: Data, reviewedSince: Date? = nil) throws -> [StandUpPR] {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let reply = try decoder.decode(Reply.self, from: data)
        guard let nodes = reply.data?.search.nodes else {
            throw GitHubError.requestFailed(200, reply.errors?.first?.message ?? "no data")
        }
        return nodes.compactMap { node in
            guard let url = node.url, let number = node.number, let title = node.title,
                  let repository = node.repository?.nameWithOwner
            else { return nil }
            if let reviewedSince {
                let times = node.reviews?.nodes.compactMap(\.submittedAt) ?? []
                guard times.contains(where: { $0 >= reviewedSince }) else { return nil }
            }
            return StandUpPR(url: url, number: number, title: title, repository: repository, author: node.author?.login ?? "")
        }
    }

    private struct Reply: Decodable {
        let data: DataField?
        let errors: [Message]?
    }

    private struct DataField: Decodable { let search: Search }
    private struct Search: Decodable { let nodes: [Node] }
    private struct Message: Decodable { let message: String }

    private struct Node: Decodable {
        let url: String?
        let number: Int?
        let title: String?
        let author: Login?
        let repository: Repository?
        let reviews: Reviews?
    }

    private struct Login: Decodable { let login: String }
    private struct Repository: Decodable { let nameWithOwner: String }
    private struct Reviews: Decodable { let nodes: [ReviewTime] }
    private struct ReviewTime: Decodable { let submittedAt: Date? }
}

extension GitHubClient {
    /// The stand-up summary for `accounts` since your last working day.
    public func standUp(login: String, accounts: [String], owners: [String], open: [PullRequest], now: Date) async throws -> String {
        let token = try GitHubToken.read(login: login)
        let since = StandUp.since(now: now)
        var merged: [StandUpPR] = []
        var reviewed: [StandUpPR] = []
        for account in accounts {
            let mergedReply = try await send(GitHubSearch.graphQLRequest(
                query: StandUpSearch.graphQL,
                variables: ["q": StandUpSearch.mergedQuery(author: account, owners: owners, since: since)],
                token: token
            ))
            merged += try StandUpSearch.decode(mergedReply)
            let reviewedReply = try await send(GitHubSearch.graphQLRequest(
                query: StandUpSearch.graphQL,
                variables: ["q": StandUpSearch.reviewedQuery(reviewer: account, owners: owners, since: since), "reviewer": account],
                token: token
            ))
            reviewed += try StandUpSearch.decode(reviewedReply, reviewedSince: since)
        }
        // Your own PRs from another account aren't reviews of someone else's work.
        let mine = Set(accounts.map { $0.lowercased() })
        var seen = Set<String>()
        reviewed = reviewed.filter { !mine.contains($0.author.lowercased()) && seen.insert($0.url).inserted }
        seen.removeAll()
        merged = merged.filter { seen.insert($0.url).inserted }
        return StandUp.summary(merged: merged, open: open, reviewed: reviewed, since: since, now: now)
    }
}
