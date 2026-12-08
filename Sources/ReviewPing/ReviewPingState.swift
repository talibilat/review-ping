import Foundation
import Observation
import ReviewPingCore

enum SettingsKey {
    static let githubLogin = "githubLogin"
    static let githubOwners = "githubOwners"
    static let teamsChatLink = "teamsChatLink"
    static let teamsChatName = "teamsChatName"
    static let checkIntervalMinutes = "checkIntervalMinutes"
    static let pastesAutomatically = "pastesAutomatically"
    static let mentionsEveryone = "mentionsEveryone"
    static let githubOtherAccounts = "githubOtherAccounts"
    static let notifiesChanges = "notifiesChanges"
    /// The repositories PR Check lists, separated by commas.
    static let prCheckRepos = "prCheckRepos"
    /// Your open PRs as of the last check, to tell what changed since.
    static let lastSeenPRs = "lastSeenPRs"
}

@MainActor
@Observable
final class ReviewPingState {
    static let shared = ReviewPingState()

    private(set) var ledger: PRLedger
    /// Every open PR from the last check, newest first.
    private(set) var openPRs: [PullRequest] = []
    private(set) var lastCheck: Date?
    private(set) var problem: String?
    /// A short note about the last thing ReviewPing did, such as a reminder it drafted.
    private(set) var notice: String?
    /// True after a paste failed for lack of Accessibility access, until the
    /// user switches it on.
    private(set) var needsAccessibility = false
    private var accessWatch: Task<Void, Never>?
    private(set) var isChecking = false
    private(set) var isPasting = false
    /// The URL of the PR being merged.
    private(set) var merging: String?
    private(set) var isWritingStandUp = false

    /// The last month of PRs behind the leaderboard, from GitHub or from disk.
    private var snapshot: LeaderboardSnapshot?
    var leaderboardLoadedAt: Date? { snapshot?.loadedAt }
    private(set) var leaderboardProblem: String?
    private(set) var isLoadingLeaderboard = false

    private let snapshotStore = Demo.isOn
        ? LeaderboardSnapshotStore(fileURL: Demo.folder.appendingPathComponent("leaderboard.json"))
        : LeaderboardSnapshotStore.standard()
    private var leaderboardLoop: Task<Void, Never>?
    /// A paste that failed for a passing reason tries again after 2, 4 and 8 minutes.
    private var pasteRetry: Task<Void, Never>?
    private var pasteRetries = 0
    private static let retryDelays: [Duration] = [.seconds(120), .seconds(240), .seconds(480)]
    private let store = Demo.isOn
        ? PRLedgerStore(fileURL: Demo.folder.appendingPathComponent("ledger.json"))
        : PRLedgerStore.standard()
    private let client = GitHubClient()
    private var loop: Task<Void, Never>?
    private let defaults = Demo.isOn ? Demo.defaults : UserDefaults.standard

    private init() {
        if !Demo.isOn { Self.moveOverFromPRBar() }
        defaults.register(defaults: [
            SettingsKey.checkIntervalMinutes: 30,
            SettingsKey.pastesAutomatically: true,
            SettingsKey.mentionsEveryone: true,
            SettingsKey.notifiesChanges: true,
        ])
        if Demo.isOn {
            let now = Date()
            let prs = Demo.myPRs(now: now)
            ledger = Demo.ledger(for: prs, now: now)
            openPRs = prs
            snapshot = Demo.snapshot(now: now)
            lastCheck = now.addingTimeInterval(-4 * 60)
            return
        }
        ledger = store.load() ?? PRLedger(trackingSince: Date())
        // Until the first check finishes, show what ReviewPing knew last time.
        openPRs = ledger.items.filter { $0.status != .dismissed }.map(\.pr)
        try? store.save(ledger)
        snapshot = snapshotStore.load()
    }

    /// Open PRs that aren't approved yet, old ones included.
    var awaitingApproval: [PullRequest] {
        openPRs.filter(\.isAwaitingApproval)
    }

    func teamsStatus(for pr: PullRequest) -> PRStatus? {
        ledger.status(for: pr.url)
    }

    var waitingCount: Int { ledger.waiting.count }

    var chatName: String {
        let name = defaults.string(forKey: SettingsKey.teamsChatName) ?? ""
        return name.trimmingCharacters(in: .whitespaces)
    }

    var chat: TeamsChatLink? {
        TeamsChatLink(defaults.string(forKey: SettingsKey.teamsChatLink) ?? "")
    }

    var nextCheck: Date? {
        lastCheck.map { $0.addingTimeInterval(TimeInterval(intervalMinutes * 60)) }
    }

    var menuBarDescription: String {
        if let problem { return "ReviewPing: \(problem)" }
        return waitingCount == 0 ? "ReviewPing: nothing waiting" : "ReviewPing: \(waitingCount) PRs waiting for Teams"
    }

    private var intervalMinutes: Int {
        max(5, defaults.integer(forKey: SettingsKey.checkIntervalMinutes))
    }

    func start() {
        guard loop == nil, !Demo.isOn else { return }
        if defaults.bool(forKey: SettingsKey.notifiesChanges) { Notifier.shared.setUp() }
        restartLoop()
        // A paste skipped because the screen was locked goes in as soon as you unlock.
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.apple.screenIsUnlocked"), object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.pasteAfterUnlock() }
        }
        // Keeps the leaderboard at most an hour old, even with the dropdown closed.
        leaderboardLoop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.loadLeaderboard()
                try? await Task.sleep(for: .seconds(5 * 60))
            }
        }
    }

    /// Starts checking again, for example after the interval changes.
    func restartLoop() {
        loop?.cancel()
        loop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.check()
                let minutes = self?.intervalMinutes ?? 30
                try? await Task.sleep(for: .seconds(minutes * 60))
            }
        }
    }

    func checkNow() {
        Task { await check() }
    }

    func check() async {
        guard !isChecking, !Demo.isOn else { return }
        let login = githubLogin
        guard !login.isEmpty else {
            problem = "Add your GitHub username in Settings."
            return
        }

        isChecking = true
        defer { isChecking = false }
        do {
            let prs = try await client.openPullRequests(login: login, authors: myAccounts, owners: owners)
            notifyChanges(to: prs)
            openPRs = prs
            ledger.record(prs, now: Date())
            lastCheck = Date()
            problem = nil
            save()
        } catch {
            problem = error.localizedDescription
            return
        }

        if waitingCount > 0, defaults.bool(forKey: SettingsKey.pastesAutomatically) {
            await pasteWaiting()
        }
    }

    /// Puts every waiting PR into the Teams chat's message box. Never sends.
    func pasteWaiting() async {
        guard !isPasting, !Demo.isOn else { return }
        let prs = ledger.waiting
        guard !prs.isEmpty else { return }
        guard let chat else {
            problem = "Add the Teams chat link in Settings."
            return
        }
        isPasting = true
        defer { isPasting = false }
        pasteRetry?.cancel()
        do {
            let result = try await TeamsPaster.paste(
                prs, into: chat, chatName: chatName, mentionEveryone: mentionsEveryone
            )
            ledger.markPasted(result.prs.map(\.url), at: Date())
            problem = result.mentionMissed ? Self.mentionMissedText : nil
            pasteRetries = 0
            PasteLog.write("pasted \(prs.count) PRs")
            save()
        } catch {
            PasteLog.write("couldn't paste \(prs.count) PRs: \(error.localizedDescription)")
            problem = error.localizedDescription
            handleAccessibility(error)
            retryPaste(after: error)
        }
    }

    private func retryPaste(after error: Error) {
        // A locked screen waits for the unlock instead.
        guard let failure = error as? TeamsPaster.Failure, failure.isTemporary, failure != .screenLocked,
              pasteRetries < Self.retryDelays.count
        else { return }
        let delay = Self.retryDelays[pasteRetries]
        pasteRetries += 1
        problem = "\(failure.localizedDescription) ReviewPing tries again in \(delay.components.seconds / 60) minutes."
        pasteRetry = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self else { return }
            // pasteWaiting cancels a pending retry, which is this one.
            self.pasteRetry = nil
            await self.pasteWaiting()
        }
    }

    private func pasteAfterUnlock() {
        guard waitingCount > 0, defaults.bool(forKey: SettingsKey.pastesAutomatically) else { return }
        pasteRetries = 0
        Task {
            // Let the desktop settle after the lock screen closes.
            try? await Task.sleep(for: .seconds(3))
            await pasteWaiting()
        }
    }

    /// Drafts one reminder message for the picked PRs in the Teams chat and
    /// leaves the same text on the clipboard. Never sends.
    func remind(_ prs: [PullRequest]) async {
        guard !prs.isEmpty, !isPasting else { return }
        notice = nil
        let text = MessageComposer.message(
            for: prs, existingDraft: "", kind: .reminder, mentionEveryone: mentionsEveryone
        ).plainText
        let place = chatName.isEmpty ? "the Teams chat" : chatName
        guard let chat else {
            TeamsPaster.copy(text)
            problem = "Add the Teams chat link in Settings. The reminder is copied, so you can paste it yourself."
            return
        }
        isPasting = true
        defer { isPasting = false }
        do {
            let result = try await TeamsPaster.paste(
                prs, into: chat, chatName: chatName, kind: .reminder,
                mentionEveryone: mentionsEveryone, keepOnClipboard: true
            )
            problem = result.mentionMissed ? Self.mentionMissedText : nil
            notice = "Reminder for \(prs.count == 1 ? "1 PR" : "\(prs.count) PRs") is in the \(place) message box, and copied. Press Send in Teams."
        } catch {
            TeamsPaster.copy(text)
            problem = "\(error.localizedDescription) The reminder is copied, so you can paste it yourself."
            handleAccessibility(error)
        }
    }

    var githubLogin: String {
        (defaults.string(forKey: SettingsKey.githubLogin) ?? "").trimmingCharacters(in: .whitespaces)
    }

    /// The organisation the leaderboard and PR Check cover: the first owner
    /// in Settings, or your own account.
    var leaderboardOrg: String {
        let owners = (defaults.string(forKey: SettingsKey.githubOwners) ?? "")
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        return owners.first ?? githubLogin
    }

    func leaderboard(for period: LeaderboardPeriod) -> LeaderboardSummary {
        LeaderboardSummary.make(org: mergedOrgPRs, myPublic: snapshot?.myPublicPRs ?? [], me: githubLogin, period: period, now: Date())
    }

    func trendLines(for period: LeaderboardPeriod) -> [TrendLine] {
        LeaderboardTrend.lines(org: mergedOrgPRs, myPublic: snapshot?.myPublicPRs ?? [], period: period, now: Date())
    }

    /// The organisation's PRs, with your other accounts counted as you.
    private var mergedOrgPRs: [RaisedPR] {
        RaisedPR.merging(snapshot?.orgPRs ?? [], otherAccounts: otherAccounts, into: githubLogin)
    }

    private var otherAccounts: [String] {
        list(SettingsKey.githubOtherAccounts)
    }

    /// Your username first, then your other accounts.
    private var myAccounts: [String] {
        [githubLogin] + otherAccounts.filter { $0.lowercased() != githubLogin.lowercased() }
    }

    private var owners: [String] {
        list(SettingsKey.githubOwners)
    }

    private func list(_ key: String) -> [String] {
        (defaults.string(forKey: key) ?? "")
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    // MARK: - Ready to merge

    /// Approved PRs, whether or not they have gone into Teams yet.
    var readyToMerge: [PullRequest] {
        openPRs.filter(\.isApproved)
    }

    /// Merges with the repository's own merge method, then checks again.
    func merge(_ pr: PullRequest) async {
        guard merging == nil else { return }
        merging = pr.url
        defer { merging = nil }
        do {
            try await client.merge(pr, login: githubLogin)
            notice = "Merged \(pr.shortName)."
            problem = nil
        } catch {
            problem = "Couldn't merge \(pr.shortName): \(error.localizedDescription)"
            return
        }
        await check()
    }

    // MARK: - Notifications

    /// Posts a notification for each change since the last check. The very
    /// first check has nothing to compare with, so it only remembers.
    private func notifyChanges(to prs: [PullRequest]) {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if defaults.bool(forKey: SettingsKey.notifiesChanges),
           let data = defaults.data(forKey: SettingsKey.lastSeenPRs),
           let before = try? decoder.decode([PullRequest].self, from: data) {
            PRChanges.between(before, prs).forEach(Notifier.shared.post)
        }
        defaults.set(try? encoder.encode(prs), forKey: SettingsKey.lastSeenPRs)
    }

    // MARK: - Stand-up

    /// Copies a summary of what you did since your last working day.
    func copyStandUp() async {
        guard !isWritingStandUp else { return }
        isWritingStandUp = true
        defer { isWritingStandUp = false }
        do {
            let text = try await client.standUp(
                login: githubLogin, accounts: myAccounts, owners: owners, open: openPRs, now: Date()
            )
            TeamsPaster.copy(text)
            notice = "Stand-up summary copied. Paste it into the meeting chat."
            problem = nil
        } catch {
            problem = "Couldn't write the stand-up summary: \(error.localizedDescription)"
        }
    }

    /// Loads the last month of PRs from GitHub, unless the saved ones are
    /// under an hour old. `force` asks GitHub anyway.
    func loadLeaderboard(force: Bool = false) async {
        guard !isLoadingLeaderboard, !Demo.isOn else { return }
        let login = githubLogin
        let org = leaderboardOrg
        if !force, snapshot?.isFresh(org: org, login: login, now: Date()) == true { return }
        guard !login.isEmpty else {
            leaderboardProblem = "Add your GitHub username in Settings."
            return
        }
        let since = LeaderboardPeriod.month.start(before: Date())
        isLoadingLeaderboard = true
        defer { isLoadingLeaderboard = false }
        do {
            async let team = client.raisedPullRequests(query: LeaderboardSearch.orgQuery(org: org, since: since), login: login)
            async let mine = client.raisedPullRequests(query: LeaderboardSearch.publicQuery(login: login, org: org, since: since), login: login)
            let fresh = LeaderboardSnapshot(
                org: org, login: login, loadedAt: Date(), orgPRs: try await team, myPublicPRs: try await mine
            )
            snapshot = fresh
            leaderboardProblem = nil
            try? snapshotStore.save(fresh)
        } catch {
            leaderboardProblem = error.localizedDescription
        }
    }

    /// Opens the Accessibility page in System Settings and watches for the
    /// user to switch ReviewPing on, then clears the warning.
    func openAccessibilitySettings() {
        TeamsPaster.openAccessibilitySettings()
        watchForAccess()
    }

    private func handleAccessibility(_ error: Error) {
        guard case TeamsPaster.Failure.accessibilityNotAllowed = error else { return }
        needsAccessibility = true
        openAccessibilitySettings()
    }

    private func watchForAccess() {
        accessWatch?.cancel()
        accessWatch = Task { [weak self] in
            // Check every 2 seconds for up to 10 minutes.
            for _ in 0..<300 {
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled else { return }
                if TeamsPaster.isAllowed {
                    guard let self else { return }
                    if self.needsAccessibility {
                        self.needsAccessibility = false
                        self.problem = nil
                        self.notice = "Accessibility access is on. Try again."
                    }
                    return
                }
            }
        }
    }

    /// Puts any PR, old or new, into the Teams message now.
    func addToTeams(_ pr: PullRequest) {
        ledger.queue(pr, now: Date())
        save()
        Task { await pasteWaiting() }
    }

    func setStatus(_ status: PRStatus, for url: String) {
        ledger.setStatus(status, for: url)
        save()
    }

    /// Ignores every PR opened before now.
    func startFromNow() {
        ledger = PRLedger(trackingSince: Date(), items: [])
        problem = nil
        save()
    }

    /// ReviewPing used to be called PRBar. Copies its settings and PR list
    /// once, so nothing has to be set up again.
    private static func moveOverFromPRBar() {
        let defaults = UserDefaults.standard
        if defaults.string(forKey: SettingsKey.githubLogin) == nil,
           let old = UserDefaults(suiteName: "com.talibilat.PRBar") {
            let keys = [
                SettingsKey.githubLogin, SettingsKey.githubOwners, SettingsKey.teamsChatLink,
                SettingsKey.teamsChatName, SettingsKey.checkIntervalMinutes, SettingsKey.pastesAutomatically,
            ]
            for key in keys {
                if let value = old.object(forKey: key) { defaults.set(value, forKey: key) }
            }
        }
        let newLedger = PRLedgerStore.standard().fileURL
        let oldLedger = newLedger.deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("PRBar/ledger.json")
        let files = FileManager.default
        if !files.fileExists(atPath: newLedger.path), files.fileExists(atPath: oldLedger.path) {
            try? files.createDirectory(at: newLedger.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? files.copyItem(at: oldLedger, to: newLedger)
        }
    }

    private var mentionsEveryone: Bool {
        defaults.bool(forKey: SettingsKey.mentionsEveryone)
    }

    private static let mentionMissedText =
        "The message is in Teams, but @everyone isn't a real tag yet. In Teams, delete @everyone, type it again and pick Everyone from the list, then press Send."

    private func save() {
        do {
            try store.save(ledger)
        } catch {
            problem = "Couldn't save the PR list: \(error.localizedDescription)"
        }
    }
}
