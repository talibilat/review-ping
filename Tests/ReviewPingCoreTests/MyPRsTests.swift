import XCTest
@testable import ReviewPingCore

private func pr(
    _ number: Int, _ title: String = "[SHOP-1]: Fix search", repo: String = "acme/shop-api",
    decision: ReviewDecision? = .reviewRequired, mergeable: Mergeable? = .mergeable, checks: CheckState? = .success,
    comments: Int? = 0, reviews: [Review]? = []
) -> PullRequest {
    PullRequest(
        url: "https://github.com/\(repo)/pull/\(number)", number: number, title: title, repository: repo,
        createdAt: Date(timeIntervalSince1970: 1_800_000_000), reviewDecision: decision, nodeID: "PR_\(number)",
        mergeable: mergeable, checks: checks, commentCount: comments, reviews: reviews, mergeMethod: "SQUASH"
    )
}

final class PRChangesTests: XCTestCase {
    func testFindsEachKindOfChange() {
        let old = [pr(1), pr(2), pr(3), pr(4), pr(5)]
        let new = [
            pr(1, decision: .approved, reviews: [Review(login: "jordan-lee", state: .approved)]),
            pr(2, decision: .changesRequested, reviews: [Review(login: "marco-r", state: .changesRequested)]),
            pr(3, comments: 2),
            pr(4, mergeable: .conflicting),
            pr(5, checks: .failure),
            pr(6),
        ]
        let changes = PRChanges.between(old, new)
        XCTAssertEqual(changes.map(\.pr.number), [1, 2, 3, 4, 5])
        XCTAssertEqual(changes[0].kind, .approved(by: ["jordan-lee"]))
        XCTAssertEqual(changes[0].title, "Approved: [SHOP-1]: Fix search")
        XCTAssertEqual(changes[0].body, "shop-api #1 by jordan-lee. Ready to merge.")
        XCTAssertEqual(changes[1].kind, .changesRequested(by: ["marco-r"]))
        XCTAssertEqual(changes[2].kind, .newComments(2))
        XCTAssertEqual(changes[2].title, "2 new comments: [SHOP-1]: Fix search")
        XCTAssertEqual(changes[3].kind, .conflict)
        XCTAssertEqual(changes[4].kind, .checksFailed)
    }

    func testNothingChangedOrUnknownBeforeMeansNoNotification() {
        XCTAssertEqual(PRChanges.between([pr(1)], [pr(1)]), [])
        // Saved before ReviewPing read comments and checks.
        let saved = pr(1, mergeable: nil, checks: nil, comments: nil)
        XCTAssertEqual(PRChanges.between([saved], [pr(1, comments: 3)]), [])
        // Still failing is not news.
        XCTAssertEqual(PRChanges.between([pr(1, checks: .error)], [pr(1, checks: .failure)]), [])
    }

    func testBlocker() {
        XCTAssertNil(pr(1).blocker)
        XCTAssertNil(pr(1, checks: nil).blocker)
        XCTAssertEqual(pr(1, mergeable: .conflicting, checks: .failure).blocker, .conflict)
        XCTAssertEqual(pr(1, checks: .error).blocker, .checksFailing)
        XCTAssertEqual(pr(1, checks: .pending).blocker, .checksRunning)
    }
}

final class StandUpTests: XCTestCase {
    var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/London")!
        return calendar
    }()

    func date(_ text: String) -> Date {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = calendar.timeZone
        return formatter.date(from: text)!
    }

    func testSinceSkipsTheWeekend() {
        // 2026-12-07 is a Monday.
        XCTAssertEqual(StandUp.since(now: date("2026-12-07T09:30:00Z"), calendar: calendar), date("2026-12-04T00:00:00Z"))
        XCTAssertEqual(StandUp.since(now: date("2026-12-08T09:30:00Z"), calendar: calendar), date("2026-12-07T00:00:00Z"))
    }

    func testTicketAndTitle() {
        XCTAssertEqual(StandUp.ticket(in: "[SHOP-4785]: block banned card numbers"), "SHOP-4785")
        XCTAssertNil(StandUp.ticket(in: "Fix the build"))
        XCTAssertEqual(StandUp.plainTitle("[SHOP-4785]: block banned card numbers"), "block banned card numbers")
        XCTAssertEqual(StandUp.plainTitle("SHOP-12 - tidy"), "tidy")
        XCTAssertEqual(StandUp.plainTitle("Fix the build"), "Fix the build")
    }

    func testSummaryGroupsByTicket() {
        let merged = [StandUpPR(url: "m", number: 2334, title: "[SHOP-4785]: block banned card numbers", repository: "acme/shop-api", author: "talibilat")]
        let open = [
            pr(323, "[SHOP-4785]: log which items were viewed", repo: "acme/shop-ml"),
            pr(2321, "[SHOP-4570]: pin featured products", decision: .approved),
            pr(9, "Bump the build image", decision: .changesRequested),
        ]
        let reviewed = [StandUpPR(url: "r", number: 1357, title: "[SHOP-4936]: Add tags", repository: "acme/shop-web", author: "jordan-lee")]
        let now = date("2026-12-08T09:30:00Z")
        let text = StandUp.summary(
            merged: merged, open: open, reviewed: reviewed,
            since: StandUp.since(now: now, calendar: calendar), now: now, calendar: calendar
        )
        XCTAssertEqual(text, """
        Since yesterday

        SHOP-4785
        • Merged: block banned card numbers (shop-api #2334)
        • In review: log which items were viewed (shop-ml #323)

        SHOP-4570
        • Ready to merge: pin featured products (shop-api #2321)

        Other
        • Changes asked: Bump the build image (shop-api #9)

        Reviewed
        • Add tags (shop-web #1357, jordan-lee)
        """)
    }

    func testSummaryOnAMondayWithNothing() {
        let now = date("2026-12-07T09:30:00Z")
        let text = StandUp.summary(merged: [], open: [], reviewed: [], since: StandUp.since(now: now, calendar: calendar), now: now, calendar: calendar)
        XCTAssertEqual(text, "Since Friday\nNo PRs merged, open or reviewed.")
    }

    func testReviewedDecodeKeepsOnlyRecentReviews() throws {
        let json = """
        {"data": {"search": {"nodes": [
          {"url": "a", "number": 1, "title": "A", "author": {"login": "jordan-lee"}, "repository": {"nameWithOwner": "acme/shop-web"},
           "reviews": {"nodes": [{"submittedAt": "2026-12-07T10:00:00Z"}]}},
          {"url": "b", "number": 2, "title": "B", "author": {"login": "jordan-lee"}, "repository": {"nameWithOwner": "acme/shop-web"},
           "reviews": {"nodes": [{"submittedAt": "2026-12-01T10:00:00Z"}]}}
        ]}}}
        """
        let prs = try StandUpSearch.decode(Data(json.utf8), reviewedSince: date("2026-12-07T00:00:00Z"))
        XCTAssertEqual(prs.map(\.number), [1])
    }
}

final class OpenPRDecodeTests: XCTestCase {
    func testReadsMergeStateChecksReviewsAndComments() throws {
        let json = """
        {"data": {"search": {"nodes": [
          {"id": "PR_1", "url": "https://github.com/acme/shop-api/pull/2321", "number": 2321, "title": "Pin",
           "createdAt": "2026-12-03T10:00:00Z", "isDraft": false, "reviewDecision": "APPROVED", "mergeable": "CONFLICTING",
           "totalCommentsCount": 4, "repository": {"nameWithOwner": "acme/shop-api", "viewerDefaultMergeMethod": "SQUASH"},
           "latestOpinionatedReviews": {"nodes": [{"author": {"login": "jordan-lee"}, "state": "APPROVED"}]},
           "commits": {"nodes": [{"commit": {"statusCheckRollup": null}}]}}
        ]}}}
        """
        let found = try XCTUnwrap(GitHubSearch.decode(Data(json.utf8)).first)
        XCTAssertEqual(found.nodeID, "PR_1")
        XCTAssertEqual(found.mergeable, .conflicting)
        XCTAssertNil(found.checks)
        XCTAssertEqual(found.commentCount, 4)
        XCTAssertEqual(found.reviewers(.approved), ["jordan-lee"])
        XCTAssertEqual(found.mergeMethod, "SQUASH")
        XCTAssertEqual(found.blocker, .conflict)
    }
}
