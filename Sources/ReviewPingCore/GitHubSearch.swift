import Foundation

/// GitHub's review verdict for a pull request. GitHub leaves it empty when
/// the repository doesn't require reviews.
public enum ReviewDecision: String, Codable, Sendable {
    case approved = "APPROVED"
    case changesRequested = "CHANGES_REQUESTED"
    case reviewRequired = "REVIEW_REQUIRED"
}

/// Builds the GitHub search for "my open PRs" and reads its reply. It uses
/// GitHub's GraphQL API because that reply includes each PR's review state.
public enum GitHubSearch {
    /// The search text, for example
    /// `is:pr is:open draft:false author:talibilat user:acme sort:created-desc`.
    /// Several owners are joined, and GitHub treats them as "any of these".
    public static func query(login: String, owners: [String]) -> String {
        var parts = ["is:pr", "is:open", "draft:false", "author:\(login)"]
        parts += owners.map { "user:\($0)" }
        parts.append("sort:created-desc")
        return parts.joined(separator: " ")
    }

    static let graphQL = """
    query($q: String!) {
      search(type: ISSUE, query: $q, first: 50) {
        nodes {
          ... on PullRequest {
            id
            url
            number
            title
            createdAt
            isDraft
            reviewDecision
            mergeable
            totalCommentsCount
            repository { nameWithOwner viewerDefaultMergeMethod }
            latestOpinionatedReviews(first: 10) { nodes { author { login } state } }
            commits(last: 1) { nodes { commit { statusCheckRollup { state } } } }
          }
        }
      }
    }
    """

    public static func request(query: String, token: String) -> URLRequest {
        graphQLRequest(query: graphQL, variables: ["q": query], token: token)
    }

    public static func graphQLRequest(query: String, variables: [String: Any], token: String) -> URLRequest {
        var request = URLRequest(url: URL(string: "https://api.github.com/graphql")!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("ReviewPing", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 30
        request.httpBody = try? JSONSerialization.data(withJSONObject: ["query": query, "variables": variables])
        return request
    }

    public static func decode(_ data: Data) throws -> [PullRequest] {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let reply = try decoder.decode(Reply.self, from: data)
        guard let nodes = reply.data?.search.nodes else {
            throw GitHubError.requestFailed(200, reply.errors?.first?.message ?? "no data")
        }
        return nodes.compactMap { node in
            guard let url = node.url, let number = node.number, let title = node.title,
                  let createdAt = node.createdAt, let repository = node.repository,
                  node.isDraft != true
            else { return nil }
            return PullRequest(
                url: url,
                number: number,
                title: title,
                repository: repository.nameWithOwner,
                createdAt: createdAt,
                reviewDecision: node.reviewDecision,
                nodeID: node.id,
                mergeable: node.mergeable,
                checks: node.commits?.nodes.first?.commit.statusCheckRollup?.state,
                commentCount: node.totalCommentsCount,
                reviews: node.latestOpinionatedReviews?.nodes.compactMap { review in
                    review.author.map { Review(login: $0.login, state: review.state) }
                },
                mergeMethod: repository.viewerDefaultMergeMethod
            )
        }
    }

    private struct Reply: Decodable {
        let data: DataField?
        let errors: [Message]?
    }

    private struct DataField: Decodable {
        let search: Search
    }

    private struct Search: Decodable {
        let nodes: [Node]
    }

    /// Every field is optional because nodes that aren't pull requests come back empty.
    private struct Node: Decodable {
        let id: String?
        let url: String?
        let number: Int?
        let title: String?
        let createdAt: Date?
        let isDraft: Bool?
        let reviewDecision: ReviewDecision?
        let mergeable: Mergeable?
        let totalCommentsCount: Int?
        let repository: Repository?
        let latestOpinionatedReviews: Connection<ReviewNode>?
        let commits: Connection<CommitNode>?
    }

    private struct Repository: Decodable {
        let nameWithOwner: String
        let viewerDefaultMergeMethod: String?
    }

    private struct Connection<Item: Decodable>: Decodable {
        let nodes: [Item]
    }

    private struct ReviewNode: Decodable {
        let author: Login?
        let state: Review.State
    }

    private struct Login: Decodable {
        let login: String
    }

    private struct CommitNode: Decodable {
        let commit: Commit
    }

    private struct Commit: Decodable {
        let statusCheckRollup: Rollup?
    }

    private struct Rollup: Decodable {
        let state: CheckState
    }

    private struct Message: Decodable {
        let message: String
    }
}

public enum GitHubError: LocalizedError, Equatable {
    case ghNotFound
    case notSignedIn(String)
    case requestFailed(Int, String)

    public var errorDescription: String? {
        switch self {
        case .ghNotFound:
            "The GitHub command line tool (gh) isn't installed. Install it with Homebrew, then run gh auth login."
        case let .notSignedIn(login):
            login.isEmpty
                ? "gh isn't signed in. Run gh auth login in Terminal."
                : "gh isn't signed in as \(login). Run gh auth login in Terminal."
        case let .requestFailed(status, message):
            "GitHub replied with error \(status): \(message)"
        }
    }
}

/// Reads the GitHub token that the `gh` command line tool already stores.
public enum GitHubToken {
    static let ghPaths = ["/opt/homebrew/bin/gh", "/usr/local/bin/gh", "/usr/bin/gh"]

    public static func read(login: String) throws -> String {
        guard let gh = ghPaths.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
            throw GitHubError.ghNotFound
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: gh)
        process.arguments = login.isEmpty ? ["auth", "token"] : ["auth", "token", "--user", login]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = Pipe()
        try process.run()
        process.waitUntilExit()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        let token = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard process.terminationStatus == 0, !token.isEmpty else { throw GitHubError.notSignedIn(login) }
        return token
    }
}

public struct GitHubClient: Sendable {
    public init() {}

    /// Open PRs by any of `authors`, newest first. GitHub search can't
    /// combine two authors, so each gets its own search with `login`'s token.
    public func openPullRequests(login: String, authors: [String], owners: [String]) async throws -> [PullRequest] {
        let token = try GitHubToken.read(login: login)
        var found: [PullRequest] = []
        for author in authors {
            let request = GitHubSearch.request(query: GitHubSearch.query(login: author, owners: owners), token: token)
            found += try GitHubSearch.decode(try await send(request))
        }
        var seen = Set<String>()
        return found.filter { seen.insert($0.url).inserted }.sorted { $0.createdAt > $1.createdAt }
    }

    /// Merges a PR the way its repository merges for you, such as squash.
    public func merge(_ pr: PullRequest, login: String) async throws {
        guard let nodeID = pr.nodeID else {
            throw GitHubError.requestFailed(0, "ReviewPing doesn't have this PR's ID yet. Check again, then merge.")
        }
        let token = try GitHubToken.read(login: login)
        let mutation = """
        mutation($id: ID!, $method: PullRequestMergeMethod) {
          mergePullRequest(input: {pullRequestId: $id, mergeMethod: $method}) { pullRequest { merged } }
        }
        """
        var variables: [String: Any] = ["id": nodeID]
        if let method = pr.mergeMethod { variables["method"] = method }
        let data = try await send(GitHubSearch.graphQLRequest(query: mutation, variables: variables, token: token))
        let reply = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        if let errors = reply?["errors"] as? [[String: Any]], let message = errors.first?["message"] as? String {
            throw GitHubError.requestFailed(200, message)
        }
    }

    func send(_ request: URLRequest) async throws -> Data {
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            let message = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["message"] as? String
            throw GitHubError.requestFailed(status, message ?? "no details")
        }
        return data
    }
}
