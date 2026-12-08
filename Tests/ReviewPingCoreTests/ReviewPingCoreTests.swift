import XCTest
@testable import ReviewPingCore

final class GitHubSearchTests: XCTestCase {
    func testQueryJoinsLoginAndOwners() {
        XCTAssertEqual(
            GitHubSearch.query(login: "talibilat", owners: ["acme", "other"]),
            "is:pr is:open draft:false author:talibilat user:acme user:other sort:created-desc"
        )
    }

    func testDecodeReadsReviewStateAndDropsDraftsAndEmptyNodes() throws {
        let json = """
        {"data": {"search": {"nodes": [
          {"url": "https://github.com/acme/shop-evals/pull/29", "number": 29, "title": "Demo",
           "createdAt": "2026-12-07T15:40:00Z", "isDraft": false, "reviewDecision": "REVIEW_REQUIRED",
           "repository": {"nameWithOwner": "acme/shop-evals"}},
          {"url": "https://github.com/acme/shop-ml/pull/3", "number": 3, "title": "Draft",
           "createdAt": "2026-12-07T15:41:00Z", "isDraft": true, "reviewDecision": null,
           "repository": {"nameWithOwner": "acme/shop-ml"}},
          {"url": "https://github.com/acme/shop-api/pull/9", "number": 9, "title": "Approved",
           "createdAt": "2026-12-01T09:00:00Z", "isDraft": false, "reviewDecision": "APPROVED",
           "repository": {"nameWithOwner": "acme/shop-api"}},
          {}
        ]}}}
        """
        let prs = try GitHubSearch.decode(Data(json.utf8))
        XCTAssertEqual(prs.map(\.number), [29, 9])
        XCTAssertEqual(prs[0].repositoryName, "shop-evals")
        XCTAssertEqual(prs[0].reviewDecision, .reviewRequired)
        XCTAssertTrue(prs[0].isAwaitingApproval)
        XCTAssertFalse(prs[1].isAwaitingApproval)
    }

    func testDecodeTurnsGraphQLErrorsIntoAnError() {
        let json = #"{"data": null, "errors": [{"message": "Bad credentials"}]}"#
        XCTAssertThrowsError(try GitHubSearch.decode(Data(json.utf8))) { error in
            XCTAssertEqual(error as? GitHubError, .requestFailed(200, "Bad credentials"))
        }
    }

    func testRequestCarriesTokenAndQuery() throws {
        let request = GitHubSearch.request(query: "is:pr author:me", token: "abc")
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer abc")
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any])
        XCTAssertEqual((body["variables"] as? [String: String])?["q"], "is:pr author:me")
    }
}

final class TeamsChatLinkTests: XCTestCase {
    func testReadsChatIDFromEncodedMessageLink() {
        let link = "https://teams.microsoft.com/l/message/19%3Aab12cd34ef_56%40thread.v2/1765120000000?context=%7B%22contextType%22%3A%22chat%22%7D"
        XCTAssertEqual(TeamsChatLink(link)?.chatID, "19:ab12cd34ef_56@thread.v2")
    }

    func testReadsChatIDFromPlainChatLink() {
        let link = "https://teams.microsoft.com/l/chat/19:meeting_abc-1.2@thread.v2/conversations"
        XCTAssertEqual(TeamsChatLink(link)?.chatID, "19:meeting_abc-1.2@thread.v2")
    }

    func testBuildsDesktopLink() {
        let chat = TeamsChatLink("19:abc@thread.v2")!
        XCTAssertEqual(chat.desktopURL.absoluteString, "msteams:/l/chat/19:abc@thread.v2/conversations")
    }

    func testRejectsTextWithoutChatID() {
        XCTAssertNil(TeamsChatLink("https://example.com/no-chat-here"))
    }
}

final class PRLedgerTests: XCTestCase {
    let start = Date(timeIntervalSince1970: 1_000_000)

    func pr(_ number: Int, minutesAfterStart: Double) -> PullRequest {
        PullRequest(
            url: "https://github.com/o/r/pull/\(number)",
            number: number,
            title: "PR \(number)",
            repository: "o/r",
            createdAt: start.addingTimeInterval(minutesAfterStart * 60)
        )
    }

    func testIgnoresPRsOpenedBeforeTracking() {
        var ledger = PRLedger(trackingSince: start)
        let added = ledger.record([pr(1, minutesAfterStart: -5), pr(2, minutesAfterStart: 5)], now: start)
        XCTAssertEqual(added.map(\.number), [2])
        XCTAssertEqual(ledger.waiting.map(\.number), [2])
    }

    func testDoesNotAddTheSamePRTwice() {
        var ledger = PRLedger(trackingSince: start)
        ledger.record([pr(2, minutesAfterStart: 5)], now: start)
        let added = ledger.record([pr(2, minutesAfterStart: 5)], now: start)
        XCTAssertTrue(added.isEmpty)
        XCTAssertEqual(ledger.items.count, 1)
    }

    func testPastedPRsLeaveTheWaitingList() {
        var ledger = PRLedger(trackingSince: start)
        ledger.record([pr(2, minutesAfterStart: 5), pr(3, minutesAfterStart: 6)], now: start)
        ledger.markPasted([pr(2, minutesAfterStart: 5).url], at: start)
        XCTAssertEqual(ledger.waiting.map(\.number), [3])
        XCTAssertEqual(ledger.items.first { $0.pr.number == 2 }?.status, .pasted)
    }

    func testWaitingIsOldestFirst() {
        var ledger = PRLedger(trackingSince: start)
        ledger.record([pr(4, minutesAfterStart: 9), pr(2, minutesAfterStart: 1)], now: start)
        XCTAssertEqual(ledger.waiting.map(\.number), [2, 4])
    }

    func testKeepsOnlyTheNewestPRs() {
        var ledger = PRLedger(trackingSince: start)
        ledger.record((1...70).map { pr($0, minutesAfterStart: Double($0)) }, now: start)
        XCTAssertEqual(ledger.items.count, PRLedger.keepCount)
        XCTAssertEqual(ledger.items.first?.pr.number, 70)
    }

    func testQueueAddsAnOlderPR() {
        var ledger = PRLedger(trackingSince: start)
        ledger.queue(pr(1, minutesAfterStart: -600), now: start)
        XCTAssertEqual(ledger.waiting.map(\.number), [1])
        XCTAssertEqual(ledger.status(for: pr(1, minutesAfterStart: -600).url), .waiting)
    }

    func testQueuePutsAPastedPRBackInLine() {
        var ledger = PRLedger(trackingSince: start)
        ledger.record([pr(2, minutesAfterStart: 5)], now: start)
        ledger.markPasted([pr(2, minutesAfterStart: 5).url], at: start)
        ledger.queue(pr(2, minutesAfterStart: 5), now: start)
        XCTAssertEqual(ledger.waiting.map(\.number), [2])
        XCTAssertEqual(ledger.items.count, 1)
    }

    func testLedgerSavedBeforeReviewStateStillLoads() throws {
        let json = """
        {"trackingSince": "2026-12-07T15:43:55Z", "items": [{"status": "pasted", "foundAt": "2026-12-07T16:00:00Z",
          "pr": {"url": "u", "number": 1, "title": "t", "repository": "o/r", "createdAt": "2026-12-07T15:50:00Z"}}]}
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let ledger = try decoder.decode(PRLedger.self, from: Data(json.utf8))
        XCTAssertNil(ledger.items[0].pr.reviewDecision)
    }

    func testStoreRoundTrips() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "/ledger.json")
        let store = PRLedgerStore(fileURL: url)
        var ledger = PRLedger(trackingSince: start)
        ledger.record([pr(2, minutesAfterStart: 5)], now: start)
        try store.save(ledger)
        XCTAssertEqual(store.load(), ledger)
    }
}

final class MessageComposerTests: XCTestCase {
    let one = PullRequest(url: "https://github.com/o/shop-evals/pull/29", number: 29, title: "Fix search", repository: "o/shop-evals", createdAt: Date())
    let two = PullRequest(url: "https://github.com/o/shop-ml/pull/7", number: 7, title: "Add tags", repository: "o/shop-ml", createdAt: Date())

    func testNewPRInEmptyBoxTagsEveryoneGreetsAndAsks() {
        let message = MessageComposer.message(for: [one], existingDraft: "")
        XCTAssertEqual(message.mention, "everyone")
        XCTAssertEqual(
            message.body,
            " Hi all, hope you're doing well. When you have a moment, could you please review this PR?\n\nFix search (shop-evals #29)\nhttps://github.com/o/shop-evals/pull/29\n\nThank you!"
        )
        XCTAssertTrue(message.plainText.hasPrefix("@everyone Hi all,"))
    }

    func testSeveralNewPRsAskForThesePRs() {
        let message = MessageComposer.message(for: [one, two], existingDraft: " ")
        XCTAssertTrue(message.body.contains("could you please review these PRs?"))
    }

    func testNewPRsBelowADraftAreJustAdded() {
        let message = MessageComposer.message(for: [two], existingDraft: "@everyone Hi all ...")
        XCTAssertNil(message.mention)
        XCTAssertEqual(message.body, "\n\nAdd tags (shop-ml #7)\nhttps://github.com/o/shop-ml/pull/7")
    }

    func testReminderInEmptyBoxIsPolite() {
        let message = MessageComposer.message(for: [one, two], existingDraft: "", kind: .reminder)
        XCTAssertEqual(message.mention, "everyone")
        XCTAssertTrue(message.body.hasPrefix(" Hi all, hope you're doing well. Just a gentle reminder that these PRs are still waiting for review."))
        XCTAssertTrue(message.body.hasSuffix("Thank you!"))
    }

    func testReminderBelowADraftHasNoSecondTag() {
        let message = MessageComposer.message(for: [one], existingDraft: "Morning", kind: .reminder)
        XCTAssertNil(message.mention)
        XCTAssertTrue(message.body.hasPrefix("\n\nAlso, a gentle reminder that this PR is still waiting for review:"))
    }

    func testNoTagWhenTurnedOff() {
        let message = MessageComposer.message(for: [one], existingDraft: "", mentionEveryone: false)
        XCTAssertNil(message.mention)
        XCTAssertTrue(message.body.hasPrefix("Hi all,"))
        XCTAssertEqual(message.plainText, message.body)
    }

    func testEmptyTeamsBoxHintCountsAsEmpty() {
        XCTAssertEqual(MessageComposer.draftText(boxValue: "Type a message\n", placeholders: ["Type a message"]), "")
        XCTAssertEqual(MessageComposer.draftText(boxValue: "Type a message", placeholders: []), "")
        XCTAssertEqual(MessageComposer.draftText(boxValue: nil, placeholders: []), "")
    }

    func testRealDraftIsKept() {
        XCTAssertEqual(MessageComposer.draftText(boxValue: "Morning all\n", placeholders: ["Type a message"]), "Morning all")
    }

    func testSkipsPRsAlreadyInTheDraft() {
        let draft = "Fix search (shop-evals #29)\nhttps://github.com/o/shop-evals/pull/29"
        XCTAssertEqual(MessageComposer.missing([one, two], fromDraft: draft), [two])
    }
}

final class LeaderboardTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    func pr(_ author: String, _ repo: String, hoursAgo: Double) -> RaisedPR {
        RaisedPR(author: author, repository: "acme/\(repo)", createdAt: now.addingTimeInterval(-hoursAgo * 3600))
    }

    func testCountsPeopleInsideThePeriod() {
        let org = [
            pr("ann", "shop-api", hoursAgo: 2), pr("ann", "shop-web", hoursAgo: 5),
            pr("Bob", "shop-api", hoursAgo: 3), pr("bob", "shop-api", hoursAgo: 30),
            pr("cat", "shop-ml", hoursAgo: 24 * 10),
        ]
        let day = LeaderboardSummary.make(org: org, myPublic: [], me: "ann", period: .day, now: now)
        XCTAssertEqual(day.people.map(\.login), ["ann", "Bob"])
        XCTAssertEqual(day.people.map(\.total), [2, 1])
        XCTAssertEqual(day.totalPRs, 3)

        let month = LeaderboardSummary.make(org: org, myPublic: [], me: "ann", period: .month, now: now)
        XCTAssertEqual(month.people.map(\.total), [2, 2, 1])
    }

    func testAddsMyPublicPRsOnlyToMe() {
        let org = [pr("ann", "shop-api", hoursAgo: 2), pr("bob", "shop-api", hoursAgo: 2), pr("bob", "shop-web", hoursAgo: 2)]
        let mine = [RaisedPR(author: "ann", repository: "someone/lib", createdAt: now.addingTimeInterval(-3600)),
                    RaisedPR(author: "ann", repository: "someone/lib", createdAt: now.addingTimeInterval(-7200))]
        let summary = LeaderboardSummary.make(org: org, myPublic: mine, me: "ann", period: .week, now: now)
        XCTAssertEqual(summary.people.first?.login, "ann")
        XCTAssertEqual(summary.people.first?.orgCount, 1)
        XCTAssertEqual(summary.people.first?.publicCount, 2)
    }

    func testDecodeSkipsBotsAndReadsCursor() throws {
        let json = """
        {"data": {"search": {"pageInfo": {"hasNextPage": true, "endCursor": "abc"}, "nodes": [
          {"createdAt": "2026-12-07T15:40:00Z", "author": {"__typename": "User", "login": "ann", "avatarUrl": "https://a"},
           "repository": {"nameWithOwner": "acme/shop-api"}},
          {"createdAt": "2026-12-07T15:40:00Z", "author": {"__typename": "Bot", "login": "dependabot", "avatarUrl": null},
           "repository": {"nameWithOwner": "acme/shop-api"}},
          {"createdAt": "2026-12-07T15:40:00Z", "author": null, "repository": {"nameWithOwner": "acme/shop-api"}}
        ]}}}
        """
        let page = try LeaderboardSearch.decode(Data(json.utf8))
        XCTAssertEqual(page.prs.map(\.author), ["ann"])
        XCTAssertEqual(page.next, "abc")
    }

    func testQueries() {
        let since = Date(timeIntervalSince1970: 1_796_000_000)
        XCTAssertEqual(LeaderboardSearch.orgQuery(org: "acme", since: since), "is:pr org:acme created:>=2026-11-30")
        XCTAssertEqual(LeaderboardSearch.publicQuery(login: "ann", org: "acme", since: since),
                       "is:pr author:ann is:public -org:acme created:>=2026-11-30")
    }

    func testTrendLinesAreRunningTotalsPerPerson() {
        let org = [pr("ann", "shop-api", hoursAgo: 1), pr("bob", "shop-api", hoursAgo: 2), pr("ann", "shop-web", hoursAgo: 23),
                   pr("cat", "shop-ml", hoursAgo: 24 * 20)]
        let mine = [RaisedPR(author: "Ann", repository: "someone/lib", createdAt: now.addingTimeInterval(-3600 * 10))]

        let day = LeaderboardTrend.lines(org: org, myPublic: mine, period: .day, now: now)
        XCTAssertEqual(day.map(\.login), ["ann", "bob"])
        XCTAssertEqual(day[0].points.count, 9)
        XCTAssertEqual(day[0].points.map(\.total), [0, 1, 1, 1, 1, 2, 2, 2, 3])
        XCTAssertEqual(day[0].points.first?.date, LeaderboardPeriod.day.start(before: now))
        XCTAssertEqual(day[0].points.last?.date, now)
        XCTAssertEqual(day[1].points.map(\.total), [0, 0, 0, 0, 0, 0, 0, 0, 1])

        let week = LeaderboardTrend.lines(org: org, myPublic: mine, period: .week, now: now)
        XCTAssertEqual(week[0].points.count, 8)
        XCTAssertEqual(week.map(\.login), ["ann", "bob"])

        let month = LeaderboardTrend.lines(org: org, myPublic: [], period: .month, now: now)
        XCTAssertEqual(month.map(\.login), ["ann", "bob", "cat"])
        XCTAssertEqual(month[2].points.count, 11)
        XCTAssertEqual(month[2].points.map(\.total), [0, 0, 0, 0, 1, 1, 1, 1, 1, 1, 1])
    }

    func testSnapshotIsFreshForAnHourForTheSameAccount() throws {
        let snapshot = LeaderboardSnapshot(org: "acme", login: "ann", loadedAt: now, orgPRs: [pr("ann", "shop-api", hoursAgo: 1)], myPublicPRs: [])
        XCTAssertTrue(snapshot.isFresh(org: "acme", login: "ann", now: now.addingTimeInterval(59 * 60)))
        XCTAssertFalse(snapshot.isFresh(org: "acme", login: "ann", now: now.addingTimeInterval(61 * 60)))
        XCTAssertFalse(snapshot.isFresh(org: "acme", login: "bob", now: now))

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = LeaderboardSnapshotStore(fileURL: dir.appendingPathComponent("leaderboard.json"))
        try store.save(snapshot)
        XCTAssertEqual(store.load(), snapshot)
        try? FileManager.default.removeItem(at: dir)
    }

    func testMergesOtherAccountsIntoMeWithMyPhoto() {
        let prs = [
            RaisedPR(author: "talibilat", avatarURL: "https://me", repository: "acme/shop-api", createdAt: now.addingTimeInterval(-3600)),
            RaisedPR(author: "talibilat-work", avatarURL: "https://work", repository: "acme/shop-ml", createdAt: now.addingTimeInterval(-3600)),
            RaisedPR(author: "bob", avatarURL: "https://bob", repository: "acme/shop-ml", createdAt: now.addingTimeInterval(-3600)),
        ]
        let merged = RaisedPR.merging(prs, otherAccounts: ["talibilat-work"], into: "talibilat")
        XCTAssertEqual(merged.map(\.author), ["talibilat", "talibilat", "bob"])
        XCTAssertEqual(merged.map(\.avatarURL), ["https://me", "https://me", "https://bob"])

        let summary = LeaderboardSummary.make(org: merged, myPublic: [], me: "talibilat", period: .day, now: now)
        XCTAssertEqual(summary.people.first?.login, "talibilat")
        XCTAssertEqual(summary.people.first?.total, 2)

        let onlyWork = RaisedPR.merging([prs[1]], otherAccounts: ["talibilat-work"], into: "talibilat")
        XCTAssertEqual(onlyWork.first?.avatarURL, "https://github.com/talibilat.png")
    }
}

final class MentionTests: XCTestCase {
    func testMatchesWholeLinksOnly() {
        let text = "Fix (shop-api #2348)\nhttps://github.com/acme/shop-api/pull/2348\nThank you!"
        XCTAssertTrue(MessageComposer.mentions("https://github.com/acme/shop-api/pull/2348", in: text))
        XCTAssertFalse(MessageComposer.mentions("https://github.com/acme/shop-api/pull/234", in: text))
        XCTAssertTrue(MessageComposer.mentions("https://github.com/acme/shop-api/pull/234", in: text + " https://github.com/acme/shop-api/pull/234."))
        XCTAssertFalse(MessageComposer.mentions("https://github.com/acme/shop-api/pull/2349", in: text))
    }
}
