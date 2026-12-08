import Foundation

/// Someone on GitHub: the author of a PR, or a reviewer.
public struct GitHubPerson: Codable, Hashable, Sendable {
    public let login: String
    /// The name on their profile. Empty for bots and for people who haven't set one.
    public let name: String?
    public let avatarURL: String?

    public init(login: String, name: String? = nil, avatarURL: String? = nil) {
        self.login = login
        self.name = name
        self.avatarURL = avatarURL
    }

    /// Their profile name, or their login when they have none.
    public var displayName: String {
        guard let name, !name.trimmingCharacters(in: .whitespaces).isEmpty else { return login }
        return name
    }
}

/// One person's latest review of a PR.
public struct PRReview: Codable, Hashable, Sendable {
    public let reviewer: GitHubPerson
    public let decision: Decision
    /// The commit the review was written against.
    public let commit: String?
    /// When the review was posted.
    public let submittedAt: Date?

    public enum Decision: String, Codable, Sendable {
        case approved = "APPROVED"
        case changesRequested = "CHANGES_REQUESTED"
        case commented = "COMMENTED"
        case dismissed = "DISMISSED"

        public var label: String {
            switch self {
            case .approved: "approved"
            case .changesRequested: "asked for changes"
            case .commented: "commented"
            case .dismissed: "review dismissed"
            }
        }
    }

    public init(reviewer: GitHubPerson, decision: Decision, commit: String? = nil, submittedAt: Date? = nil) {
        self.reviewer = reviewer
        self.decision = decision
        self.commit = commit
        self.submittedAt = submittedAt
    }
}

/// An open PR that someone else opened.
public struct TeamPR: Codable, Hashable, Sendable, Identifiable {
    public var id: String { url }
    public let url: String
    public let number: Int
    public let title: String
    /// "owner/name", for example "acme/shop-api".
    public let repository: String
    public let author: GitHubPerson
    public let createdAt: Date
    /// The branch the PR comes from, for example "feature/SHOP-4936-cost".
    public let branch: String?
    /// The newest commit on the PR.
    public let headCommit: String?
    /// Each reviewer's latest review. Empty when nobody has reviewed yet.
    public let reviews: [PRReview]

    public init(
        url: String, number: Int, title: String, repository: String, author: GitHubPerson, createdAt: Date,
        branch: String? = nil, headCommit: String? = nil, reviews: [PRReview] = []
    ) {
        self.url = url
        self.number = number
        self.title = title
        self.repository = repository
        self.author = author
        self.createdAt = createdAt
        self.branch = branch
        self.headCommit = headCommit
        self.reviews = reviews
    }

    /// The repository name without its owner, for example "shop-api".
    public var repositoryName: String {
        repository.split(separator: "/").last.map(String.init) ?? repository
    }

    /// The Jira ticket, such as "SHOP-4936", read from the title, then from the branch.
    public var ticket: String? {
        TicketKey.first(in: title) ?? branch.flatMap(TicketKey.first(inBranch:))
    }

    /// The reviewers, yours first. A dismissed review doesn't count.
    public func reviewers(mine: Set<String>) -> [PRReview] {
        let live = reviews.filter { $0.decision != .dismissed }
        return live.filter { mine.contains($0.reviewer.login.lowercased()) }
            + live.filter { !mine.contains($0.reviewer.login.lowercased()) }
    }

    /// Your own latest review, if you wrote one.
    public func myReview(mine: Set<String>) -> PRReview? {
        reviews.first { $0.decision != .dismissed && mine.contains($0.reviewer.login.lowercased()) }
    }

    /// True once you have posted a review after `start`. This is how a
    /// review chat that started at `start` is known to have finished.
    public func isReviewed(by mine: Set<String>, since start: Date) -> Bool {
        guard let posted = myReview(mine: mine)?.submittedAt else { return false }
        return posted >= start
    }

    /// True when the PR got new commits after this review.
    public func hasChanged(since review: PRReview) -> Bool {
        guard let headCommit, let commit = review.commit else { return false }
        return headCommit != commit
    }
}

/// Finds a Jira ticket key in a title or a branch name.
public enum TicketKey {
    /// Words that look like a ticket key but aren't one.
    static let notTickets: Set<String> = ["CVE", "UTF", "SHA", "ISO", "RFC", "HTTP", "TLS", "ES", "GPT"]

    /// Capital letters and digits, a dash, then a number, not inside a longer
    /// word and not the start of a version such as "vite-5.4".
    private static let pattern = try! NSRegularExpression(
        pattern: #"(?<![A-Za-z0-9])([A-Z][A-Z0-9]{1,9})-(\d+)(?![A-Za-z0-9]|\.\d)"#
    )

    /// Branch names are often lower case, such as "feature/shop-4950-timed".
    /// Branches that update a package, such as "dependabot/npm/vite-5.4.2", have no ticket.
    public static func first(inBranch branch: String) -> String? {
        let lower = branch.lowercased()
        guard !lower.hasPrefix("dependabot/"), !lower.hasPrefix("renovate/") else { return nil }
        return first(in: branch.uppercased())
    }

    public static func first(in text: String) -> String? {
        let whole = NSRange(text.startIndex..., in: text)
        for match in pattern.matches(in: text, range: whole) {
            guard let project = Range(match.range(at: 1), in: text), let number = Range(match.range(at: 2), in: text),
                  !notTickets.contains(String(text[project]))
            else { continue }
            return "\(text[project])-\(text[number])"
        }
        return nil
    }
}

/// The repositories the PR Check tab covers, in the order of its filter row.
public struct ReviewRepo: Hashable, Sendable, Identifiable {
    public var id: String { name }
    /// The repository name without its owner, for example "doc-parser".
    public let name: String
    /// The short label on the filter row, for example "Doc".
    public let label: String

    public init(name: String, label: String) {
        self.name = name
        self.label = label
    }

    /// The repositories in a comma-separated setting, such as
    /// "shop-api, shop-web". Each label is the name without the start all
    /// the names share: "API" and "Web". A short label is in capitals.
    public static func list(_ text: String) -> [ReviewRepo] {
        var names: [String] = []
        for part in text.split(separator: ",") {
            let name = part.trimmingCharacters(in: .whitespaces)
            if !name.isEmpty, !names.contains(name) { names.append(name) }
        }
        let prefix = sharedPrefix(names)
        return names.map { name in
            let rest = String(name.dropFirst(prefix.count))
            let word = rest.split(separator: "-").first.map(String.init) ?? rest
            let label = word.count <= 3 ? word.uppercased() : word.prefix(1).uppercased() + word.dropFirst()
            return ReviewRepo(name: name, label: label)
        }
    }

    /// The start shared by every name, up to and including a dash, such as
    /// "shop-". Empty for a single name.
    private static func sharedPrefix(_ names: [String]) -> String {
        guard names.count > 1, var prefix = names.first else { return "" }
        for name in names.dropFirst() {
            while !name.hasPrefix(prefix) { prefix.removeLast() }
        }
        guard let dash = prefix.lastIndex(of: "-") else { return "" }
        return String(prefix[...dash])
    }
}

/// One review chat to open: a title and the PRs it covers.
public struct ReviewJob: Equatable, Sendable, Identifiable {
    public var id: String { title }
    /// The chat's name, for example "PR-SHOP-4936".
    public let title: String
    public let prs: [TeamPR]

    /// What the chat is asked to do: review, post, then settle itself.
    public var prompt: String {
        let links = prs.map(\.url).joined(separator: "\n")
        let task = prs.count == 1
            ? "Use the code-review-sync skill. Review only this pull request, with no scan, and post the review on GitHub:"
            : "Use the code-review-sync skill. These pull requests belong to one ticket. Review only these, with no scan, check that they fit together, and post a review on each on GitHub:"
        return "\(task)\n\(links)\n\n\(Self.settleStep)"
    }

    /// The chat settles itself in T3 Code once its work is posted. A chat
    /// that couldn't post, or that needs an answer, stays open so it gets noticed.
    static let settleStep = """
    When every review is posted on GitHub, settle this chat: call the T3 Code tool t3_thread_organize with \
    action "settle" and no threadId, as your last step before the final message. If a review could not be \
    posted, or you need an answer from me, do not settle. Leave the chat open and say what is missing.
    """
}

public enum ReviewPlan {
    /// One job per ticket, in the order the PRs were picked. PRs of the same
    /// ticket share a job, so a backend and frontend pair is reviewed
    /// together. A PR with no ticket gets its own job, named after its
    /// repository and number.
    public static func jobs(for prs: [TeamPR]) -> [ReviewJob] {
        var order: [String] = []
        var groups: [String: [TeamPR]] = [:]
        for pr in prs {
            let title = pr.ticket.map { "PR-\($0)" } ?? "PR-\(pr.repositoryName)-\(pr.number)"
            if groups[title] == nil { order.append(title) }
            groups[title, default: []].append(pr)
        }
        return order.map { ReviewJob(title: $0, prs: groups[$0] ?? []) }
    }
}

/// The GitHub search for open PRs in the covered repositories.
public enum TeamPRSearch {
    /// The search text, for example
    /// `is:pr is:open draft:false repo:acme/shop-api repo:acme/shop-web sort:updated-desc`.
    /// GitHub treats several repositories as "any of these".
    public static func query(org: String, repos: [ReviewRepo]) -> String {
        (["is:pr", "is:open", "draft:false"] + repos.map { "repo:\(org)/\($0.name)" } + ["sort:updated-desc"])
            .joined(separator: " ")
    }

    static let graphQL = """
    query($q: String!, $after: String) {
      search(type: ISSUE, query: $q, first: 50, after: $after) {
        pageInfo { hasNextPage endCursor }
        nodes {
          ... on PullRequest {
            url
            number
            title
            createdAt
            isDraft
            headRefName
            headRefOid
            author { login avatarUrl ... on User { name } }
            repository { nameWithOwner }
            latestReviews(first: 10) {
              nodes {
                state
                submittedAt
                author { login avatarUrl ... on User { name } }
                commit { oid }
              }
            }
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

    /// One page of results and the cursor for the next page. Drafts are left out.
    public static func decode(_ data: Data) throws -> (prs: [TeamPR], next: String?) {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let reply = try decoder.decode(Reply.self, from: data)
        guard let search = reply.data?.search else {
            throw GitHubError.requestFailed(200, reply.errors?.first?.message ?? "no data")
        }
        let prs: [TeamPR] = search.nodes.compactMap { node in
            guard let url = node.url, let number = node.number, let title = node.title,
                  let createdAt = node.createdAt, let repository = node.repository,
                  let author = node.author, node.isDraft != true
            else { return nil }
            let reviews: [PRReview] = (node.latestReviews?.nodes ?? []).compactMap { review in
                guard let reviewer = review.author, let decision = PRReview.Decision(rawValue: review.state) else { return nil }
                return PRReview(
                    reviewer: reviewer.person, decision: decision, commit: review.commit?.oid,
                    submittedAt: review.submittedAt
                )
            }
            return TeamPR(
                url: url, number: number, title: title, repository: repository.nameWithOwner,
                author: author.person, createdAt: createdAt, branch: node.headRefName,
                headCommit: node.headRefOid, reviews: reviews
            )
        }
        return (prs, search.pageInfo.hasNextPage ? search.pageInfo.endCursor : nil)
    }

    /// Leaves out the PRs you opened yourself, from any of your accounts.
    public static func withoutMine(_ prs: [TeamPR], mine: Set<String>) -> [TeamPR] {
        prs.filter { !mine.contains($0.author.login.lowercased()) }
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

    /// Every field is optional because nodes that aren't pull requests come back empty.
    private struct Node: Decodable {
        let url: String?
        let number: Int?
        let title: String?
        let createdAt: Date?
        let isDraft: Bool?
        let headRefName: String?
        let headRefOid: String?
        let author: Actor?
        let repository: Repository?
        let latestReviews: Reviews?
    }

    private struct Reviews: Decodable {
        let nodes: [Review]
    }

    private struct Review: Decodable {
        let state: String
        let submittedAt: Date?
        let author: Actor?
        let commit: Commit?
    }

    private struct Commit: Decodable {
        let oid: String
    }

    private struct Actor: Decodable {
        let login: String
        let avatarUrl: String?
        let name: String?

        var person: GitHubPerson { GitHubPerson(login: login, name: name, avatarURL: avatarUrl) }
    }

    private struct Repository: Decodable {
        let nameWithOwner: String
    }

    private struct Message: Decodable {
        let message: String
    }
}

extension GitHubClient {
    /// Every open, non-draft PR in the covered repositories, newest change
    /// first. Your own PRs are still in the list.
    public func teamPullRequests(org: String, repos: [ReviewRepo], login: String) async throws -> [TeamPR] {
        let token = try GitHubToken.read(login: login)
        let query = TeamPRSearch.query(org: org, repos: repos)
        var all: [TeamPR] = []
        var after: String?
        for _ in 0..<10 {
            let request = TeamPRSearch.request(query: query, after: after, token: token)
            let (data, response) = try await URLSession.shared.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard status == 200 else {
                let message = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["message"] as? String
                throw GitHubError.requestFailed(status, message ?? "no details")
            }
            let page = try TeamPRSearch.decode(data)
            all += page.prs
            guard let next = page.next else { break }
            after = next
        }
        return all
    }
}
