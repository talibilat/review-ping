import Foundation
import ReviewPingCore

/// Made-up PRs, people and settings for screenshots. Only your own
/// username and picture are real, so no colleagues, repositories or tickets show. Turned on by starting ReviewPing with
/// REVIEWPING_DEMO set to the screen to open, for example
/// `REVIEWPING_DEMO=leaderboard`. A demo never asks GitHub, never pastes
/// into Teams and never saves over your PR list or settings.
enum Demo {
    enum Screen: String {
        case main, prCheck = "pr-check", leaderboard, trend, settings
    }

    static let screen = ProcessInfo.processInfo.environment["REVIEWPING_DEMO"].flatMap(Screen.init)
    static var isOn: Bool { screen != nil }

    static let me = "talibilat"
    static let myPicture = "https://github.com/talibilat.png"
    static let org = "acme"

    /// Settings kept apart from your own, and cleared on each start.
    static let defaults: UserDefaults = {
        let suite = "ReviewPing.demo"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        let values: [String: Any] = [
            SettingsKey.githubLogin: me,
            SettingsKey.githubOwners: org,
            SettingsKey.githubOtherAccounts: "talibilat-work",
            SettingsKey.teamsChatLink: "https://teams.microsoft.com/l/message/19:demo@thread.v2/1",
            SettingsKey.teamsChatName: "Shop Dev",
            ReviewLauncher.folderKey: "~/Code/acme",
        ]
        values.forEach { defaults.set($1, forKey: $0) }
        return defaults
    }()

    /// Where a demo saves, so your own files are never touched.
    static let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ReviewPingDemo")

    static let repos = [
        ReviewRepo(name: "shop-api", label: "API"),
        ReviewRepo(name: "shop-web", label: "Web"),
        ReviewRepo(name: "shop-app", label: "App"),
        ReviewRepo(name: "docs", label: "Docs"),
    ]

    // MARK: - Your PRs

    static func myPRs(now: Date) -> [PullRequest] {
        func pr(
            _ number: Int, _ title: String, _ repo: String, hoursAgo: Double,
            _ decision: ReviewDecision?, reviews: [Review] = [], mergeable: Mergeable = .mergeable,
            checks: CheckState = .success
        ) -> PullRequest {
            PullRequest(
                url: "https://github.com/\(org)/\(repo)/pull/\(number)", number: number, title: title,
                repository: "\(org)/\(repo)", createdAt: now.addingTimeInterval(-hoursAgo * 3600),
                reviewDecision: decision, mergeable: mergeable, checks: checks, reviews: reviews,
                mergeMethod: "SQUASH"
            )
        }
        return [
            pr(512, "[SHOP-214]: Show delivery dates at checkout", "shop-web", hoursAgo: 3, .reviewRequired),
            pr(1840, "[SHOP-209]: Retry card payments that time out", "shop-api", hoursAgo: 9, .reviewRequired),
            pr(1836, "[SHOP-205]: Add stock alerts for low items", "shop-api", hoursAgo: 30, .approved,
               reviews: [Review(login: "jordan-lee", state: .approved)]),
            pr(274, "[SHOP-198]: Fix basket total on small screens", "shop-app", hoursAgo: 52, .approved,
               reviews: [Review(login: "priya-k", state: .approved)], mergeable: .conflicting),
            pr(1829, "[SHOP-201]: Speed up the order history page", "shop-api", hoursAgo: 75, .changesRequested,
               reviews: [Review(login: "marco-r", state: .changesRequested)]),
            pr(88, "[SHOP-190]: Explain refunds in the help pages", "docs", hoursAgo: 120, nil),
        ]
    }

    /// Some PRs still to paste, some in the Teams message box.
    static func ledger(for prs: [PullRequest], now: Date) -> PRLedger {
        var ledger = PRLedger(trackingSince: now.addingTimeInterval(-60 * 3600))
        ledger.record(prs, now: now)
        ledger.markPasted([prs[1].url, prs[2].url], at: now)
        return ledger
    }

    // MARK: - PR Check

    static func teamPRs(now: Date) -> [TeamPR] {
        let jordan = GitHubPerson(login: "jordan-lee", name: "Jordan Lee")
        let priya = GitHubPerson(login: "priya-k", name: "Priya Kapoor")
        let marco = GitHubPerson(login: "marco-r", name: "Marco Rossi")
        let emma = GitHubPerson(login: "emma-w", name: "Emma Walsh")
        let you = GitHubPerson(login: me, avatarURL: myPicture)
        func pr(_ number: Int, _ title: String, _ repo: String, by author: GitHubPerson, hoursAgo: Double,
                head: String = "b2", reviews: [PRReview] = []) -> TeamPR {
            TeamPR(
                url: "https://github.com/\(org)/\(repo)/pull/\(number)", number: number, title: title,
                repository: "\(org)/\(repo)", author: author, createdAt: now.addingTimeInterval(-hoursAgo * 3600),
                headCommit: head, reviews: reviews
            )
        }
        return [
            pr(1842, "[SHOP-216]: Send order emails in the customer's language", "shop-api", by: jordan, hoursAgo: 2),
            pr(515, "[SHOP-215]: Remember the last delivery address", "shop-web", by: priya, hoursAgo: 4,
               reviews: [PRReview(reviewer: marco, decision: .approved, commit: "b2")]),
            pr(1838, "[SHOP-207]: Cache product prices for an hour", "shop-api", by: marco, hoursAgo: 20,
               reviews: [PRReview(reviewer: you, decision: .changesRequested, commit: "b1")]),
            pr(279, "[SHOP-211]: Dark mode for the order screen", "shop-app", by: emma, hoursAgo: 26,
               reviews: [PRReview(reviewer: you, decision: .approved, commit: "b2"),
                         PRReview(reviewer: jordan, decision: .commented, commit: "b2")]),
            pr(91, "[SHOP-203]: Document the returns API", "docs", by: jordan, hoursAgo: 48),
        ]
    }

    // MARK: - Leaderboard

    /// A month of PRs from six people, spread out so the trend lines differ.
    static func snapshot(now: Date) -> LeaderboardSnapshot {
        let people: [(login: String, perWeek: Int)] = [
            ("jordan-lee", 14), (me, 12), ("priya-k", 11), ("marco-r", 7), ("emma-w", 5), ("li-chen", 2),
        ]
        var prs: [RaisedPR] = []
        for (index, person) in people.enumerated() {
            let count = person.perWeek * 30 / 7
            for n in 0..<count {
                // Spread evenly over 30 days, shifted per person, with a few days busier than others.
                let day = (Double(n) + 0.5) * 30 / Double(count)
                let jitter = Double((n * 7 + index * 13) % 10) / 10
                let hoursAgo = (day + jitter) * 24
                prs.append(RaisedPR(
                    author: person.login, avatarURL: person.login == me ? myPicture : nil, repository: "\(org)/\(repos[(n + index) % repos.count].name)",
                    createdAt: now.addingTimeInterval(-hoursAgo * 3600)
                ))
            }
        }
        return LeaderboardSnapshot(org: org, login: me, loadedAt: now, orgPRs: prs, myPublicPRs: [])
    }
}
