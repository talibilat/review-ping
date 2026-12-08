import AppKit
import ReviewPingCore
import SwiftUI

struct PopoverView: View {
    let state: ReviewPingState
    /// Settings show in the same dropdown, in place of the PR list.
    @State private var showingSettings = Demo.screen == .settings
    @State private var tab: DropdownTab = switch Demo.screen {
    case .prCheck: .prCheck
    case .leaderboard, .trend: .leaderboard
    default: .main
    }
    /// URLs of the PRs ticked for a reminder.
    @State private var selection: Set<String> = []

    /// Ticked PRs that are still on the list, in list order.
    private var selectedPRs: [PullRequest] {
        state.awaitingApproval.filter { selection.contains($0.url) }
    }

    var body: some View {
        Group {
            if showingSettings {
                settingsPage
            } else {
                VStack(alignment: .leading, spacing: 16) {
                    DropdownTabBar(selection: $tab)
                    switch tab {
                    case .main: listPage
                    case .prCheck: PRCheckView(state: state)
                    case .leaderboard: LeaderboardView(state: state)
                    }
                    footer
                }
                .padding(20)
            }
        }
        .frame(width: 420, height: 560, alignment: .topLeading)
        .glassBackground()
        .defaultAppStorage(Demo.isOn ? Demo.defaults : .standard)
    }

    private var settingsPage: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Button {
                    showingSettings = false
                } label: {
                    Label("Back", systemImage: "chevron.left")
                }
                .keyboardShortcut(.cancelAction)
                Spacer()
                Text("Settings")
                    .font(.headline)
                Spacer()
                // Balances the Back button so the title stays centred.
                Label("Back", systemImage: "chevron.left").hidden()
            }
            .padding(.horizontal, 20)
            .padding(.top, 16)
            .padding(.bottom, 4)

            ReviewPingSettingsView(state: state)
        }
    }

    private var listPage: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let problem = state.problem {
                VStack(alignment: .leading, spacing: 8) {
                    Label(problem, systemImage: "exclamationmark.triangle.fill")
                        .font(.callout)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("problem")
                    if state.needsAccessibility {
                        Button("Open Accessibility settings") {
                            state.openAccessibilitySettings()
                        }
                        .padding(.leading, 26)
                    }
                }
            } else if let notice = state.notice {
                Label(notice, systemImage: "checkmark.circle.fill")
                    .font(.callout)
                    .foregroundStyle(.blue)
                    .fixedSize(horizontal: false, vertical: true)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    if !state.readyToMerge.isEmpty {
                        sectionHeader("Ready to merge", count: state.readyToMerge.count)
                        ForEach(state.readyToMerge) { pr in
                            ReadyRowView(pr: pr, state: state)
                        }
                        Spacer().frame(height: 8)
                    }

                    sectionHeader("Waiting for approval", count: state.awaitingApproval.count) {
                        if !state.awaitingApproval.isEmpty {
                            Button(selectedPRs.count == state.awaitingApproval.count ? "Clear" : "Select all") {
                                if selectedPRs.count == state.awaitingApproval.count {
                                    selection.removeAll()
                                } else {
                                    selection = Set(state.awaitingApproval.map(\.url))
                                }
                            }
                            .buttonStyle(.link)
                            .font(.callout)
                        }
                    }
                    if state.awaitingApproval.isEmpty {
                        emptyState
                    }
                    ForEach(state.awaitingApproval) { pr in
                        PRRowView(
                            pr: pr,
                            teamsStatus: state.teamsStatus(for: pr),
                            isSelected: selection.contains(pr.url),
                            toggle: { toggle(pr) },
                            state: state
                        )
                    }
                }
            }
            .scrollIndicators(.hidden)

            Spacer(minLength: 0)

            actions
        }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            switch tab {
            case .main:
                Text(checkText)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            case .prCheck:
                Text(prCheckText)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Button {
                    Task { await prCheck.load(force: true, login: state.githubLogin, org: state.leaderboardOrg) }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
                .disabled(prCheck.isLoading)
                .help("Look on GitHub again")
                .accessibilityLabel("Refresh the PR list")
            case .leaderboard:
                Text(leaderboardText)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Button {
                    Task { await state.loadLeaderboard(force: true) }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
                .disabled(state.isLoadingLeaderboard)
                .help("Count again")
                .accessibilityLabel("Refresh leaderboard")
            }
            Spacer()
            Button("Settings") { showingSettings = true }
            Button("Quit") { NSApp.terminate(nil) }
                .keyboardShortcut("q")
        }
    }

    private var prCheck: PRCheckState { PRCheckState.shared }

    private var prCheckText: String {
        if prCheck.isLoading { return "Looking..." }
        guard let loaded = prCheck.loadedAt else { return "Not loaded yet" }
        return "Updated \(loaded.formatted(date: .omitted, time: .shortened))"
    }

    private var leaderboardText: String {
        if state.isLoadingLeaderboard { return "Counting..." }
        guard let loaded = state.leaderboardLoadedAt else { return "Not counted yet" }
        return "Updated \(loaded.formatted(date: .omitted, time: .shortened))"
    }

    private func sectionHeader(
        _ title: String, count: Int, @ViewBuilder trailing: () -> some View = { EmptyView() }
    ) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(.headline)
            Text("\(count)")
                .font(.headline)
                .monospacedDigit()
                .foregroundStyle(.secondary)
            Spacer()
            trailing()
        }
        .padding(.bottom, 2)
    }

    private var emptyState: some View {
        Label(state.lastCheck == nil ? "Checking GitHub..." : "None of your open PRs are waiting for approval.", systemImage: "checkmark.circle")
            .font(.callout)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var actions: some View {
        HStack(spacing: 8) {
            Button {
                state.checkNow()
            } label: {
                if state.isChecking {
                    ProgressView().controlSize(.small)
                } else {
                    Text("Check now")
                }
            }
            .disabled(state.isChecking)

            Button {
                let picked = selectedPRs
                Task {
                    await state.remind(picked)
                    if state.problem == nil { selection.removeAll() }
                }
            } label: {
                Text(selectedPRs.isEmpty ? "Remind" : "Remind (\(selectedPRs.count))")
            }
            .buttonStyle(.borderedProminent)
            .disabled(selectedPRs.isEmpty || state.isPasting)
            .help("Drafts one reminder with the ticked PRs in the Teams chat and copies it. You press Send.")

            if state.waitingCount > 0 {
                Button {
                    Task { await state.pasteWaiting() }
                } label: {
                    Text(state.isPasting ? "Pasting..." : "Paste \(state.waitingCount)")
                }
                .disabled(state.isPasting)
                .help("Pastes the PRs waiting for Teams into the chat now. You press Send.")
            }

            Spacer()

            Button {
                Task { await state.copyStandUp() }
            } label: {
                if state.isWritingStandUp {
                    ProgressView().controlSize(.small)
                } else {
                    Label("Stand-up", systemImage: "text.bubble")
                }
            }
            .disabled(state.isWritingStandUp)
            .help("Copies what you merged, opened and reviewed since your last working day, grouped by ticket.")
        }
    }

    private func toggle(_ pr: PullRequest) {
        if selection.contains(pr.url) {
            selection.remove(pr.url)
        } else {
            selection.insert(pr.url)
        }
    }

    private var checkText: String {
        guard let last = state.lastCheck else { return "Not checked yet" }
        let lastText = last.formatted(date: .omitted, time: .shortened)
        guard let next = state.nextCheck else { return "Checked \(lastText)" }
        return "Checked \(lastText), next \(next.formatted(date: .omitted, time: .shortened))"
    }
}

private struct PRRowView: View {
    let pr: PullRequest
    let teamsStatus: PRStatus?
    let isSelected: Bool
    let toggle: () -> Void
    let state: ReviewPingState

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Button(action: toggle) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.body)
                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
            }
            .buttonStyle(.plain)
            .padding(.top, 1)
            .accessibilityLabel(isSelected ? "Unpick \(pr.title)" : "Pick \(pr.title) for a reminder")
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    TeamsDot(status: teamsStatus)
                    Text(pr.title)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .help(pr.title)
                }
                Text(verbatim: "\(pr.repositoryName) #\(pr.number) · opened \(pr.createdAt.formatted(.relative(presentation: .named)))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            ReviewPill(decision: pr.reviewDecision)
            Menu {
                Button("Open on GitHub") {
                    if let url = URL(string: pr.url) { NSWorkspace.shared.open(url) }
                }
                Button("Copy link") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(pr.url, forType: .string)
                }
                Divider()
                if teamsStatus != .waiting {
                    Button(teamsStatus == .pasted ? "Paste into Teams again" : "Add to Teams message") {
                        state.addToTeams(pr)
                    }
                }
                if teamsStatus == .waiting {
                    Button("I've shared this") { state.setStatus(.pasted, for: pr.url) }
                    Button("Don't share this PR") { state.setStatus(.dismissed, for: pr.url) }
                }
            } label: {
                Image(systemName: "ellipsis")
                    .frame(width: 20, height: 20)
                    .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("More for \(pr.title)")
        }
        .padding(12)
        .background(
            isSelected ? Color.accentColor.opacity(0.12) : Color.secondary.opacity(0.08),
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .onTapGesture(perform: toggle)
    }
}

private struct ReviewPill: View {
    let decision: ReviewDecision?

    var body: some View {
        Text(label)
            .font(.caption2.weight(.bold))
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(color.opacity(0.14), in: Capsule())
            .fixedSize()
    }

    private var label: String {
        switch decision {
        case .reviewRequired: "Needs review"
        case .changesRequested: "Changes asked"
        case .approved: "Approved"
        case nil: "No review yet"
        }
    }

    private var color: Color {
        switch decision {
        case .reviewRequired: .orange
        case .changesRequested: .red
        case .approved: .green
        case nil: .secondary
        }
    }
}

/// Where a PR is with Teams: blue when it hasn't gone into the chat yet,
/// yellow once it's in the message box. Nothing for PRs ReviewPing doesn't share.
struct TeamsDot: View {
    let status: PRStatus?

    var body: some View {
        if let look {
            Circle()
                .fill(look.color)
                .frame(width: 7, height: 7)
                .help(look.help)
                .accessibilityLabel(look.help)
        }
    }

    private var look: (color: Color, help: String)? {
        switch status {
        case .waiting: (.blue, "Not in Teams yet")
        case .pasted: (.yellow, "In the Teams message")
        case .dismissed, nil: nil
        }
    }
}
