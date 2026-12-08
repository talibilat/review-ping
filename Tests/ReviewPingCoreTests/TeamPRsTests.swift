import XCTest
@testable import ReviewPingCore

final class TeamPRsTests: XCTestCase {
    private func pr(
        _ number: Int, repo: String = "shop-api", title: String, author: String = "jordan-lee",
        branch: String? = nil, head: String? = "aaa", reviews: [PRReview] = []
    ) -> TeamPR {
        TeamPR(
            url: "https://github.com/acme/\(repo)/pull/\(number)", number: number, title: title,
            repository: "acme/\(repo)", author: GitHubPerson(login: author),
            createdAt: Date(timeIntervalSince1970: 0), branch: branch, headCommit: head, reviews: reviews
        )
    }

    func testQueryListsEveryCoveredRepository() {
        XCTAssertEqual(
            TeamPRSearch.query(org: "acme", repos: ReviewRepo.list("shop-api, shop-web, doc-parser")),
            "is:pr is:open draft:false repo:acme/shop-api repo:acme/shop-web repo:acme/doc-parser sort:updated-desc"
        )
    }

    func testRepoListLabelsDropTheSharedStart() {
        let repos = ReviewRepo.list(" shop-api, shop-web,, shop-checkout-flow, shop-api ")
        XCTAssertEqual(repos.map(\.name), ["shop-api", "shop-web", "shop-checkout-flow"])
        XCTAssertEqual(repos.map(\.label), ["API", "WEB", "Checkout"])
        XCTAssertEqual(ReviewRepo.list("docs, shop-api").map(\.label), ["Docs", "Shop"])
        XCTAssertEqual(ReviewRepo.list("api").map(\.label), ["API"])
        XCTAssertEqual(ReviewRepo.list(" ").count, 0)
    }

    func testDecodeReadsAuthorReviewsAndNextPage() throws {
        let json = """
        {"data": {"search": {"pageInfo": {"hasNextPage": true, "endCursor": "abc"}, "nodes": [
          {"url": "https://github.com/acme/doc-parser/pull/80", "number": 80,
           "title": "[SHOP-4936] feat: report shipping cost totals",
           "createdAt": "2026-12-07T15:40:00Z", "isDraft": false,
           "headRefName": "feature/SHOP-4936-shipping-totals", "headRefOid": "f00",
           "author": {"login": "jordan-lee", "avatarUrl": "https://avatars/e", "name": "Jordan Lee"},
           "repository": {"nameWithOwner": "acme/doc-parser"},
           "latestReviews": {"nodes": [
             {"state": "APPROVED", "submittedAt": "2026-12-07T16:00:00Z",
              "author": {"login": "talibilat", "avatarUrl": "https://avatars/t"}, "commit": {"oid": "f00"}},
             {"state": "PENDING", "author": {"login": "someone"}, "commit": null},
             {"state": "COMMENTED", "author": null, "commit": null}
           ]}},
          {"url": "https://github.com/acme/shop-api/pull/9", "number": 9, "title": "Draft",
           "createdAt": "2026-12-01T09:00:00Z", "isDraft": true,
           "author": {"login": "x"}, "repository": {"nameWithOwner": "acme/shop-api"},
           "latestReviews": {"nodes": []}},
          {}
        ]}}}
        """
        let page = try TeamPRSearch.decode(Data(json.utf8))
        XCTAssertEqual(page.next, "abc")
        XCTAssertEqual(page.prs.map(\.number), [80])
        let pr = page.prs[0]
        XCTAssertEqual(pr.author.displayName, "Jordan Lee")
        XCTAssertEqual(pr.repositoryName, "doc-parser")
        XCTAssertEqual(pr.ticket, "SHOP-4936")
        XCTAssertEqual(pr.reviews, [
            PRReview(
                reviewer: GitHubPerson(login: "talibilat", avatarURL: "https://avatars/t"), decision: .approved,
                commit: "f00", submittedAt: ISO8601DateFormatter().date(from: "2026-12-07T16:00:00Z")
            ),
        ])
    }

    func testDecodeTurnsGraphQLErrorsIntoAnError() {
        let json = #"{"data": null, "errors": [{"message": "Bad credentials"}]}"#
        XCTAssertThrowsError(try TeamPRSearch.decode(Data(json.utf8))) { error in
            XCTAssertEqual(error as? GitHubError, .requestFailed(200, "Bad credentials"))
        }
    }

    func testDisplayNameFallsBackToLogin() {
        XCTAssertEqual(GitHubPerson(login: "priya-k", name: nil).displayName, "priya-k")
        XCTAssertEqual(GitHubPerson(login: "priya-k", name: "  ").displayName, "priya-k")
    }

    func testWithoutMineDropsEveryOneOfMyAccounts() {
        let prs = [
            pr(1, title: "a", author: "talibilat"),
            pr(2, title: "b", author: "talibilat-work"),
            pr(3, title: "c", author: "jordan-lee"),
        ]
        XCTAssertEqual(TeamPRSearch.withoutMine(prs, mine: ["talibilat", "talibilat-work"]).map(\.number), [3])
    }

    func testTicketComesFromTheTitleThenTheBranch() {
        XCTAssertEqual(pr(1, title: "[SHOP-4327] - FE: sale banner").ticket, "SHOP-4327")
        XCTAssertEqual(pr(1, title: "SHOP-4328: show results").ticket, "SHOP-4328")
        XCTAssertEqual(pr(1, title: "feat(checkout): saved carts", branch: "feature/shop-4950-saved-carts").ticket, "SHOP-4950")
        XCTAssertNil(pr(1, title: "Bump vite from 5.1.0 to 5.4.2", branch: "dependabot/npm/vite-5.4.2").ticket)
        XCTAssertNil(pr(1, title: "Bump vite", branch: "chore/vite-5.4.2").ticket)
        XCTAssertNil(pr(1, title: "Fix CVE-2026-1234 in the UTF-8 reader").ticket)
        XCTAssertEqual(pr(1, title: "Fix CVE-2026-1234 for SHOP-12").ticket, "SHOP-12")
    }

    func testMyReviewComesFirstAndDismissedOnesDontCount() {
        let mine = PRReview(reviewer: GitHubPerson(login: "talibilat"), decision: .commented, commit: "aaa")
        let theirs = PRReview(reviewer: GitHubPerson(login: "jordan-lee"), decision: .approved, commit: "aaa")
        let dismissed = PRReview(reviewer: GitHubPerson(login: "old"), decision: .dismissed, commit: "aaa")
        let reviewed = pr(1, title: "a", reviews: [theirs, dismissed, mine])
        XCTAssertEqual(reviewed.reviewers(mine: ["talibilat"]), [mine, theirs])
        XCTAssertEqual(reviewed.myReview(mine: ["talibilat"]), mine)
        XCTAssertNil(reviewed.myReview(mine: ["nobody"]))
        XCTAssertTrue(pr(1, title: "a", reviews: [dismissed]).reviewers(mine: []).isEmpty)
    }

    func testHasChangedComparesTheReviewedCommitWithTheNewest() {
        let review = PRReview(reviewer: GitHubPerson(login: "talibilat"), decision: .approved, commit: "aaa")
        XCTAssertFalse(pr(1, title: "a", head: "aaa").hasChanged(since: review))
        XCTAssertTrue(pr(1, title: "a", head: "bbb").hasChanged(since: review))
        XCTAssertFalse(pr(1, title: "a", head: nil).hasChanged(since: review))
    }

    func testIsReviewedNeedsAReviewOfMineNewerThanTheStart() {
        let start = Date(timeIntervalSince1970: 1_000)
        func mine(at seconds: TimeInterval?) -> TeamPR {
            let review = PRReview(
                reviewer: GitHubPerson(login: "Talibilat"), decision: .commented, commit: "aaa",
                submittedAt: seconds.map(Date.init(timeIntervalSince1970:))
            )
            return pr(1, title: "a", reviews: [review])
        }
        XCTAssertTrue(mine(at: 1_200).isReviewed(by: ["talibilat"], since: start))
        XCTAssertFalse(mine(at: 900).isReviewed(by: ["talibilat"], since: start))
        XCTAssertFalse(mine(at: nil).isReviewed(by: ["talibilat"], since: start))
        XCTAssertFalse(mine(at: 1_200).isReviewed(by: ["someone-else"], since: start))
        XCTAssertFalse(pr(1, title: "a").isReviewed(by: ["talibilat"], since: start))
    }

    func testJobsGroupThePRsOfOneTicketAndNameTheRest() {
        let prs = [
            pr(2344, repo: "shop-api", title: "[SHOP-4936] - BE: shipping totals"),
            pr(1358, repo: "shop-web", title: "feat(checkout): saved carts"),
            pr(326, repo: "shop-ml", title: "SHOP-4936: shipping usage"),
            pr(1360, repo: "shop-web", title: "[SHOP-4908] - FE: account type"),
        ]
        let jobs = ReviewPlan.jobs(for: prs)
        XCTAssertEqual(jobs.map(\.title), ["PR-SHOP-4936", "PR-shop-web-1358", "PR-SHOP-4908"])
        XCTAssertEqual(jobs[0].prs.map(\.number), [2344, 326])
        XCTAssertTrue(jobs[0].prompt.contains("https://github.com/acme/shop-api/pull/2344\nhttps://github.com/acme/shop-ml/pull/326"))
        XCTAssertTrue(jobs[0].prompt.contains("code-review-sync"))
        XCTAssertTrue(jobs[1].prompt.contains("post the review on GitHub:\nhttps://github.com/acme/shop-web/pull/1358\n\n"))
        for job in jobs {
            XCTAssertTrue(job.prompt.contains(#"t3_thread_organize with action "settle""#))
            XCTAssertTrue(job.prompt.hasSuffix("say what is missing."))
        }
    }
}
