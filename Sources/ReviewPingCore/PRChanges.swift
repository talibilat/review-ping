import Foundation

/// Something that happened to one of your open PRs between two checks.
public struct PRChange: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case approved(by: [String])
        case changesRequested(by: [String])
        case newComments(Int)
        case conflict
        case checksFailed
    }

    public let pr: PullRequest
    public let kind: Kind

    public var title: String {
        switch kind {
        case .approved: "Approved: \(pr.title)"
        case .changesRequested: "Changes asked: \(pr.title)"
        case let .newComments(count): count == 1 ? "New comment: \(pr.title)" : "\(count) new comments: \(pr.title)"
        case .conflict: "Merge conflict: \(pr.title)"
        case .checksFailed: "Checks failing: \(pr.title)"
        }
    }

    public var body: String {
        switch kind {
        case let .approved(by):
            "\(pr.shortName)\(Self.byline(by)). Ready to merge."
        case let .changesRequested(by):
            "\(pr.shortName)\(Self.byline(by))."
        case .newComments:
            pr.shortName
        case .conflict:
            "\(pr.shortName) conflicts with its base branch."
        case .checksFailed:
            "\(pr.shortName). A check failed on the latest commit."
        }
    }

    private static func byline(_ logins: [String]) -> String {
        logins.isEmpty ? "" : " by \(logins.joined(separator: ", "))"
    }
}

public enum PRChanges {
    /// What changed on PRs that were open at both checks. PRs that are new
    /// or gone are left out: new ones go to Teams, gone ones were merged or closed.
    public static func between(_ old: [PullRequest], _ new: [PullRequest]) -> [PRChange] {
        let before = Dictionary(old.map { ($0.url, $0) }, uniquingKeysWith: { first, _ in first })
        var changes: [PRChange] = []
        for pr in new {
            guard let was = before[pr.url] else { continue }
            if pr.reviewDecision == .approved, was.reviewDecision != .approved {
                changes.append(PRChange(pr: pr, kind: .approved(by: pr.reviewers(.approved))))
            }
            if pr.reviewDecision == .changesRequested, was.reviewDecision != .changesRequested {
                changes.append(PRChange(pr: pr, kind: .changesRequested(by: pr.reviewers(.changesRequested))))
            }
            if let now = pr.commentCount, let then = was.commentCount, now > then {
                changes.append(PRChange(pr: pr, kind: .newComments(now - then)))
            }
            if pr.mergeable == .conflicting, was.mergeable != .conflicting {
                changes.append(PRChange(pr: pr, kind: .conflict))
            }
            if pr.checks.map(isFailing) == true, was.checks.map(isFailing) != true {
                changes.append(PRChange(pr: pr, kind: .checksFailed))
            }
        }
        return changes
    }

    private static func isFailing(_ state: CheckState) -> Bool {
        state == .failure || state == .error
    }
}
