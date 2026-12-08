import Foundation
import Observation
import ReviewPingCore

/// Where a PR is with your review, as the PR Check tab shows it.
enum ReviewProgress: Equatable {
    /// Waiting for a free slot. Only a few review chats run at once.
    case queued
    /// A review chat is working on it.
    case reviewing
}

/// What the PR Check tab knows: other people's open PRs, and the reviews in progress.
@MainActor
@Observable
final class PRCheckState {
    static let shared = PRCheckState()

    /// Other people's open PRs, newest change first.
    private(set) var prs: [TeamPR] = []
    private(set) var loadedAt: Date?
    private(set) var problem: String?
    private(set) var notice: String?
    private(set) var isLoading = false

    /// Review chats that are running, with the time each started.
    private var running: [(job: ReviewJob, startedAt: Date)] = []
    /// Review chats still to open, first in line first.
    private var queue: [ReviewJob] = []
    private var watch: Task<Void, Never>?

    private let client = GitHubClient()
    private let defaults = Demo.isOn ? Demo.defaults : UserDefaults.standard

    /// How many review chats run at once. More than this and the chats get
    /// turned away for asking too much at once.
    static let chatsAtOnce = 4
    /// A chat that hasn't posted a review after this long no longer holds a slot.
    static let chatTimeout: TimeInterval = 45 * 60
    /// The list is asked for again once it is this old.
    static let lifetime: TimeInterval = 2 * 60

    private init() {
        guard Demo.isOn else { return }
        let now = Date()
        prs = Demo.teamPRs(now: now)
        loadedAt = now.addingTimeInterval(-60)
    }

    /// Your GitHub logins, in lower case: the one in Settings and your other accounts.
    var myLogins: Set<String> {
        let other = (defaults.string(forKey: SettingsKey.githubOtherAccounts) ?? "").split(separator: ",")
        let all = [defaults.string(forKey: SettingsKey.githubLogin) ?? ""] + other.map(String.init)
        return Set(all.map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.filter { !$0.isEmpty })
    }

    /// The repositories to list, from Settings.
    var repos: [ReviewRepo] {
        Demo.isOn ? Demo.repos : ReviewRepo.list(defaults.string(forKey: SettingsKey.prCheckRepos) ?? "")
    }

    func progress(for pr: TeamPR) -> ReviewProgress? {
        if running.contains(where: { $0.job.prs.contains { $0.url == pr.url } }) { return .reviewing }
        if queue.contains(where: { $0.prs.contains { $0.url == pr.url } }) { return .queued }
        return nil
    }

    var isBusy: Bool { !running.isEmpty || !queue.isEmpty }

    /// Asks GitHub for the list, unless it is under two minutes old. `force` asks anyway.
    func load(force: Bool = false, login: String, org: String) async {
        guard !isLoading, !Demo.isOn else { return }
        if !force, let loadedAt, Date().timeIntervalSince(loadedAt) < Self.lifetime { return }
        guard !login.isEmpty else {
            problem = "Add your GitHub username in Settings."
            return
        }
        guard !repos.isEmpty else {
            problem = "Add the repositories to check in Settings, under PR Check."
            return
        }
        isLoading = true
        defer { isLoading = false }
        do {
            let all = try await client.teamPullRequests(org: org, repos: repos, login: login)
            prs = TeamPRSearch.withoutMine(all, mine: myLogins)
            loadedAt = Date()
            problem = nil
            finishReviewed()
        } catch {
            problem = error.localizedDescription
        }
    }

    /// Opens one review chat per ticket for the picked PRs. Only a few run
    /// at once. The rest wait in line and open as the first ones finish.
    func review(_ picked: [TeamPR], login: String, org: String) {
        let fresh = picked.filter { progress(for: $0) == nil }
        guard !fresh.isEmpty else { return }
        notice = nil
        problem = nil
        queue += ReviewPlan.jobs(for: fresh)
        Task {
            await openNext()
            startWatching(login: login, org: org)
        }
    }

    /// Opens queued chats until every slot is taken.
    private func openNext() async {
        var opened = 0
        var failures: [String] = []
        while running.count < Self.chatsAtOnce, !queue.isEmpty {
            let job = queue.removeFirst()
            do {
                try await ReviewLauncher.open(job)
                running.append((job, Date()))
                opened += 1
            } catch {
                failures.append("\(job.title): \(error.localizedDescription)")
            }
        }
        if !failures.isEmpty {
            problem = "Couldn't open \(failures.count == 1 ? "a review chat" : "\(failures.count) review chats"). \(failures[0])"
        }
        if opened > 0 {
            let chats = opened == 1 ? "1 review chat" : "\(opened) review chats"
            let waiting = queue.isEmpty ? "" : " \(queue.count) more wait in line."
            notice = "Opened \(chats) in T3 Code.\(waiting) Your picture shows here once a review is posted."
        }
    }

    /// Frees the slot of every chat that has posted its reviews, or that ran out of time.
    private func finishReviewed() {
        let mine = myLogins
        let now = Date()
        let byURL = Dictionary(prs.map { ($0.url, $0) }, uniquingKeysWith: { first, _ in first })
        running.removeAll { entry in
            if now.timeIntervalSince(entry.startedAt) > Self.chatTimeout { return true }
            return entry.job.prs.allSatisfy { picked in
                // A PR that left the list was merged or closed.
                guard let current = byURL[picked.url] else { return true }
                // GitHub's clock and this Mac's can differ a little.
                return current.isReviewed(by: mine, since: entry.startedAt.addingTimeInterval(-60))
            }
        }
        if !isBusy { notice = nil }
    }

    /// While reviews are in progress, looks on GitHub every minute and opens
    /// the next chats in line as slots free up.
    private func startWatching(login: String, org: String) {
        guard watch == nil else { return }
        watch = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                guard let self, self.isBusy else { break }
                await self.load(force: true, login: login, org: org)
                await self.openNext()
            }
            self?.watch = nil
        }
    }
}
