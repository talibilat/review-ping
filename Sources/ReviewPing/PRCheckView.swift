import AppKit
import ReviewPingCore
import SwiftUI

/// The PR Check tab: other people's open PRs, who reviewed each, and a
/// button that opens a review chat for the ticked ones.
struct PRCheckView: View {
    let state: ReviewPingState
    private let check = PRCheckState.shared

    /// The repository filter. Empty shows every repository.
    @State private var repo: String?
    /// URLs of the PRs ticked for review.
    @State private var selection: Set<String> = []

    private var shown: [TeamPR] {
        guard let repo else { return check.prs }
        return check.prs.filter { $0.repositoryName == repo }
    }

    /// Ticked PRs that are still open and not already being reviewed, in list order.
    private var picked: [TeamPR] {
        check.prs.filter { selection.contains($0.url) && check.progress(for: $0) == nil }
    }

    /// The shown PRs that still need your review: none from you yet, or new
    /// commits since, and no review chat on them.
    private var needingReview: [TeamPR] {
        let mine = check.myLogins
        return shown.filter { pr in
            guard check.progress(for: pr) == nil else { return false }
            guard let review = pr.myReview(mine: mine) else { return true }
            return pr.hasChanged(since: review)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            message
            header
            RepoFilterBar(selection: $repo, prs: check.prs, repos: check.repos)
            if shown.isEmpty {
                emptyState
            } else {
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(shown) { pr in
                            TeamPRRow(
                                pr: pr,
                                showsRepository: repo == nil,
                                mine: check.myLogins,
                                progress: check.progress(for: pr),
                                isSelected: selection.contains(pr.url),
                                toggle: { toggle(pr) }
                            )
                        }
                    }
                }
                .scrollIndicators(.hidden)
            }
            Spacer(minLength: 0)
            actions
        }
        .task { await check.load(login: state.githubLogin, org: state.leaderboardOrg) }
    }

    @ViewBuilder
    private var message: some View {
        if let problem = check.problem {
            Label(problem, systemImage: "exclamationmark.triangle.fill")
                .font(.callout)
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
        } else if let notice = check.notice {
            Label(notice, systemImage: "checkmark.circle.fill")
                .font(.callout)
                .foregroundStyle(.blue)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            Text("Open PRs from others")
                .font(.headline)
            Text("\(shown.count)")
                .font(.headline)
                .monospacedDigit()
                .foregroundStyle(.secondary)
            Spacer()
            if !selection.isEmpty {
                Button("Clear") { selection.removeAll() }
                    .buttonStyle(.link)
                    .font(.callout)
            } else if !needingReview.isEmpty {
                Button("Select all") { selection = Set(needingReview.map(\.url)) }
                    .buttonStyle(.link)
                    .font(.callout)
                    .help("Ticks the PRs here that you haven't reviewed, or that changed since your review.")
            }
        }
    }

    private var emptyState: some View {
        Label(emptyText, systemImage: check.loadedAt == nil && check.problem == nil ? "clock" : "checkmark.circle")
            .font(.callout)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var emptyText: String {
        if check.loadedAt == nil { return check.problem == nil ? "Looking on GitHub..." : "The list couldn't be loaded." }
        return repo == nil ? "Nobody else has an open PR." : "No open PRs from others in this repository."
    }

    private var actions: some View {
        let jobs = ReviewPlan.jobs(for: picked)
        return HStack(spacing: 10) {
            Button {
                check.review(picked, login: state.githubLogin, org: state.leaderboardOrg)
                selection.removeAll()
            } label: {
                Text(picked.isEmpty ? "Review all" : "Review all (\(picked.count))")
            }
            .buttonStyle(.borderedProminent)
            .disabled(picked.isEmpty)
            .help("Opens a review chat in T3 Code for the ticked PRs. Each chat reviews with the code-review-sync skill and posts the review on GitHub.")

            Text(hint(jobs: jobs.count))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func hint(jobs: Int) -> String {
        if jobs == 0 { return "Tick the PRs to review." }
        let chats = jobs == 1 ? "1 chat" : "\(jobs) chats"
        return jobs > PRCheckState.chatsAtOnce
            ? "Opens \(chats) in T3 Code, \(PRCheckState.chatsAtOnce) at a time."
            : "Opens \(chats) in T3 Code."
    }

    private func toggle(_ pr: TeamPR) {
        guard check.progress(for: pr) == nil else { return }
        if selection.contains(pr.url) {
            selection.remove(pr.url)
        } else {
            selection.insert(pr.url)
        }
    }
}

// MARK: - Repository filter

/// The row under the tabs that narrows the list to one repository.
private struct RepoFilterBar: View {
    @Binding var selection: String?
    let prs: [TeamPR]
    let repos: [ReviewRepo]

    var body: some View {
        HStack(spacing: 4) {
            chip(label: "All", name: nil, count: prs.count, help: "Every repository")
            ForEach(repos) { repo in
                chip(
                    label: repo.label, name: repo.name,
                    count: prs.filter { $0.repositoryName == repo.name }.count, help: repo.name
                )
            }
            Spacer(minLength: 0)
        }
    }

    private func chip(label: String, name: String?, count: Int, help: String) -> some View {
        let isOn = selection == name
        return Button {
            selection = name
        } label: {
            HStack(spacing: 4) {
                Text(label)
                    .font(.callout.weight(isOn ? .semibold : .regular))
                Text("\(count)")
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .foregroundStyle(isOn ? Color.primary : Color.secondary)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(isOn ? Color.accentColor.opacity(0.22) : Color.clear, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel("\(help), \(count) open")
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

// MARK: - Row

private struct TeamPRRow: View {
    let pr: TeamPR
    let showsRepository: Bool
    let mine: Set<String>
    let progress: ReviewProgress?
    let isSelected: Bool
    let toggle: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                .font(.body)
                .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                .opacity(progress == nil ? 1 : 0.3)
                .accessibilityHidden(true)
            PersonAvatar(person: pr.author, size: 28)
                .help(pr.author.displayName)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(verbatim: "#\(pr.number)")
                        .font(.subheadline.weight(.semibold))
                        .monospacedDigit()
                    if showsRepository {
                        Text(pr.repositoryName)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Text(pr.title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .help(pr.title)
            }
            Spacer(minLength: 8)
            ReviewTag(pr: pr, mine: mine, progress: progress)
            Menu {
                Button("Open on GitHub") {
                    if let url = URL(string: pr.url) { NSWorkspace.shared.open(url) }
                }
                Button("Copy link") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(pr.url, forType: .string)
                }
            } label: {
                Image(systemName: "ellipsis")
                    .frame(width: 20, height: 20)
                    .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("More for PR \(pr.number)")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            isSelected ? Color.accentColor.opacity(0.12) : Color.secondary.opacity(0.08),
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .onTapGesture(perform: toggle)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("PR \(pr.number) by \(pr.author.displayName), \(pr.title)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: - Review tag

/// Says whether anyone has reviewed the PR: the reviewers' pictures, yours
/// first, or "Ready" when nobody has.
private struct ReviewTag: View {
    let pr: TeamPR
    let mine: Set<String>
    let progress: ReviewProgress?

    var body: some View {
        switch progress {
        case .reviewing:
            HStack(spacing: 5) {
                ProgressView().controlSize(.mini)
                Text("Reviewing")
            }
            .modifier(Pill(color: .orange))
            .help("A review chat in T3 Code is working on this PR.")
        case .queued:
            Text("In line")
                .modifier(Pill(color: .secondary))
                .help("Its review chat opens when an earlier one finishes.")
        case nil:
            let reviews = pr.reviewers(mine: mine)
            if reviews.isEmpty {
                Text("Ready")
                    .modifier(Pill(color: .blue))
                    .help("Nobody has reviewed this PR yet.")
            } else {
                reviewers(reviews)
            }
        }
    }

    private func reviewers(_ reviews: [PRReview]) -> some View {
        HStack(spacing: -6) {
            ForEach(reviews.prefix(3), id: \.reviewer.login) { review in
                let changed = pr.hasChanged(since: review)
                PersonAvatar(person: review.reviewer, size: 22)
                    .overlay(Circle().strokeBorder(Self.ring, lineWidth: 1))
                    .overlay(alignment: .bottomTrailing) {
                        Circle()
                            .fill(Self.color(review.decision, changed: changed))
                            .frame(width: 8, height: 8)
                            .overlay(Circle().strokeBorder(Self.ring, lineWidth: 1))
                            .offset(x: 1, y: 1)
                    }
                    .help(Self.help(review, changed: changed, isMine: mine.contains(review.reviewer.login.lowercased())))
            }
            if reviews.count > 3 {
                Text("+\(reviews.count - 3)")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.secondary)
                    .padding(.leading, 10)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Reviewed by \(reviews.map(\.reviewer.displayName).joined(separator: ", "))")
    }

    /// A dark edge that keeps overlapping pictures apart on the see-through background.
    private static let ring = Color.black.opacity(0.4)

    /// Green for approved, red for changes asked, grey for a comment. Orange
    /// when the PR got new commits after the review.
    private static func color(_ decision: PRReview.Decision, changed: Bool) -> Color {
        if changed { return .orange }
        switch decision {
        case .approved: return .green
        case .changesRequested: return .red
        case .commented, .dismissed: return .gray
        }
    }

    private static func help(_ review: PRReview, changed: Bool, isMine: Bool) -> String {
        let who = isMine ? "You" : review.reviewer.displayName
        let said = "\(who) \(review.decision.label)."
        return changed ? "\(said) The PR has new commits since." : said
    }
}

private struct Pill: ViewModifier {
    let color: Color

    func body(content: Content) -> some View {
        content
            .font(.caption2.weight(.bold))
            .foregroundStyle(color)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(color.opacity(0.14), in: Capsule())
            .fixedSize()
    }
}

// MARK: - Avatar

/// A person's GitHub picture in a circle, or their first letter until it loads.
private struct PersonAvatar: View {
    let person: GitHubPerson
    let size: CGFloat

    var body: some View {
        AsyncImage(url: pictureURL) { image in
            image.resizable().scaledToFill()
        } placeholder: {
            Text(person.login.prefix(1).uppercased())
                .font(.system(size: size * 0.42, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(hue: hue, saturation: 0.55, brightness: 0.65))
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .accessibilityLabel(person.displayName)
    }

    /// Asks GitHub for a small picture, sharp on a Retina screen.
    private var pictureURL: URL? {
        guard let url = person.avatarURL else { return nil }
        return URL(string: url.contains("?") ? "\(url)&s=96" : "\(url)?s=96")
    }

    private var hue: Double {
        Double(person.login.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) % 360 }) / 360
    }
}
