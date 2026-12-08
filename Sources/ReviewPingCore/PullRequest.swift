import Foundation

/// An open, non-draft pull request found on GitHub.
public struct PullRequest: Codable, Hashable, Sendable, Identifiable {
    public var id: String { url }
    public let url: String
    public let number: Int
    public let title: String
    /// "owner/name", for example "acme/shop-evals".
    public let repository: String
    public let createdAt: Date
    /// Empty when the repository doesn't require reviews.
    public var reviewDecision: ReviewDecision?
    /// GitHub's ID for the PR, needed to merge it.
    public var nodeID: String?
    public var mergeable: Mergeable?
    /// The combined state of the checks on the latest commit. Empty when the repository has none.
    public var checks: CheckState?
    /// Comments and review comments.
    public var commentCount: Int?
    /// Each reviewer's latest approve or changes-asked review.
    public var reviews: [Review]?
    /// The repository's merge method for you, such as "SQUASH".
    public var mergeMethod: String?

    public init(
        url: String, number: Int, title: String, repository: String, createdAt: Date,
        reviewDecision: ReviewDecision? = nil, nodeID: String? = nil, mergeable: Mergeable? = nil,
        checks: CheckState? = nil, commentCount: Int? = nil, reviews: [Review]? = nil, mergeMethod: String? = nil
    ) {
        self.url = url
        self.number = number
        self.title = title
        self.repository = repository
        self.createdAt = createdAt
        self.reviewDecision = reviewDecision
        self.nodeID = nodeID
        self.mergeable = mergeable
        self.checks = checks
        self.commentCount = commentCount
        self.reviews = reviews
        self.mergeMethod = mergeMethod
    }

    /// Open and not yet approved.
    public var isAwaitingApproval: Bool {
        reviewDecision != .approved
    }

    public var isApproved: Bool {
        reviewDecision == .approved
    }

    /// What stops an approved PR from merging, if anything.
    public var blocker: Blocker? {
        if mergeable == .conflicting { return .conflict }
        switch checks {
        case .failure, .error: return .checksFailing
        case .pending, .expected: return .checksRunning
        default: return nil
        }
    }

    public func reviewers(_ state: Review.State) -> [String] {
        (reviews ?? []).filter { $0.state == state }.map(\.login)
    }

    /// The repository name without its owner, for example "shop-evals".
    public var repositoryName: String {
        repository.split(separator: "/").last.map(String.init) ?? repository
    }

    /// "shop-api #2334"
    public var shortName: String {
        "\(repositoryName) #\(number)"
    }
}

public enum Mergeable: String, Codable, Sendable {
    case mergeable = "MERGEABLE"
    case conflicting = "CONFLICTING"
    case unknown = "UNKNOWN"
}

public enum CheckState: String, Codable, Sendable {
    case success = "SUCCESS"
    case failure = "FAILURE"
    case error = "ERROR"
    case pending = "PENDING"
    case expected = "EXPECTED"
}

public enum Blocker: Sendable {
    case conflict, checksFailing, checksRunning
}

public struct Review: Codable, Hashable, Sendable {
    public enum State: String, Codable, Sendable {
        case approved = "APPROVED"
        case changesRequested = "CHANGES_REQUESTED"
        case commented = "COMMENTED"
        case dismissed = "DISMISSED"
        case pending = "PENDING"
    }

    public let login: String
    public let state: State

    public init(login: String, state: State) {
        self.login = login
        self.state = state
    }
}
