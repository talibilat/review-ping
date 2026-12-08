import AppKit
import ReviewPingCore
import SwiftUI

struct ReviewPingSettingsView: View {
    let state: ReviewPingState

    @AppStorage(SettingsKey.githubLogin) private var githubLogin = ""
    @AppStorage(SettingsKey.githubOwners) private var githubOwners = ""
    @AppStorage(SettingsKey.teamsChatLink) private var teamsChatLink = ""
    @AppStorage(SettingsKey.teamsChatName) private var teamsChatName = ""
    @AppStorage(SettingsKey.checkIntervalMinutes) private var checkIntervalMinutes = 30
    @AppStorage(SettingsKey.pastesAutomatically) private var pastesAutomatically = true
    @AppStorage(SettingsKey.mentionsEveryone) private var mentionsEveryone = true
    @AppStorage(SettingsKey.githubOtherAccounts) private var otherAccounts = ""
    @AppStorage(SettingsKey.notifiesChanges) private var notifiesChanges = true

    @AppStorage(ReviewLauncher.folderKey) private var reviewFolder = ""
    @AppStorage(SettingsKey.prCheckRepos) private var prCheckRepos = ""

    @State private var accessAllowed = TeamsPaster.isAllowed
    @State private var opensAtLogin = LoginItem.wanted
    @State private var loginNeedsApproval = LoginItem.needsApproval
    @State private var loginItemProblem: String?

    var body: some View {
        Form {
            Section("GitHub") {
                TextField("Your GitHub username", text: $githubLogin, prompt: Text("octocat"))
                TextField("Only these owners", text: $githubOwners, prompt: Text("Leave empty for all, or acme"))
                TextField("Your other accounts", text: $otherAccounts, prompt: Text("Leave empty if you use one account"))
                Text("Their PRs show in Main and count as yours on the leaderboard. Separate several with commas.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("ReviewPing reads your PRs through the GitHub command line tool (gh). Sign in once with gh auth login.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Teams chat") {
                TextField("Chat link", text: $teamsChatLink, prompt: Text("Paste a message link from the chat"))
                Text(chatLinkHelp)
                    .font(.caption)
                    .foregroundStyle(TeamsChatLink(teamsChatLink) == nil && !teamsChatLink.isEmpty ? Color.orange : Color.secondary)
                TextField("Chat name", text: $teamsChatName, prompt: Text("Team chat"))
                Text("ReviewPing only pastes when the Teams window shows this name, so links never land in the wrong chat.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Toggle("Tag @everyone in a new message", isOn: $mentionsEveryone)
            }

            Section("Checking") {
                Picker("Check every", selection: $checkIntervalMinutes) {
                    Text("15 minutes").tag(15)
                    Text("30 minutes").tag(30)
                    Text("1 hour").tag(60)
                }
                .onChange(of: checkIntervalMinutes) { state.restartLoop() }
                Toggle("Paste into Teams by itself", isOn: $pastesAutomatically)
                Toggle("Notify me when my PRs change", isOn: $notifiesChanges)
                    .onChange(of: notifiesChanges) { _, on in if on { Notifier.shared.setUp() } }
                    .help("Approvals, changes asked, new comments, merge conflicts and failing checks.")
                Toggle("Open ReviewPing at login", isOn: $opensAtLogin)
                    .onChange(of: opensAtLogin) { _, on in setOpensAtLogin(on) }
                if let loginItemProblem {
                    Text(loginItemProblem).font(.caption).foregroundStyle(.orange)
                } else if opensAtLogin, loginNeedsApproval {
                    Text("macOS needs you to allow ReviewPing in Login Items before it can open at login.")
                        .font(.caption)
                        .foregroundStyle(.orange)
                    Button("Open Login Items settings") { LoginItem.openSettings() }
                }
                Button("Start from now") { state.startFromNow() }
                Text("Clears the list. PRs you opened before now won't be pasted.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("PR Check") {
                TextField("Repositories to check", text: $prCheckRepos, prompt: Text("shop-api, shop-web"))
                Text("Repositories in the first owner above, or your own account. Separate several with commas.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField("Review chats open in", text: $reviewFolder, prompt: Text(ReviewLauncher.defaultFolder))
                Text("The folder that holds your copies of the repositories. Review all opens its T3 Code chats there.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Accessibility") {
                LabeledContent("Paste access") {
                    Text(accessAllowed ? "Allowed" : "Not allowed")
                        .foregroundStyle(accessAllowed ? .green : .orange)
                }
                if !accessAllowed {
                    Button("Open Accessibility settings") {
                        state.openAccessibilitySettings()
                    }
                }
                Text("This opens System Settings > Privacy & Security > Accessibility. Switch ReviewPing on there. ReviewPing uses it to click the Teams message box and paste. It never presses Send.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onReceive(Timer.publish(every: 2, on: .main, in: .common).autoconnect()) { _ in
            accessAllowed = TeamsPaster.isAllowed
        }
    }

    private var chatLinkHelp: String {
        if teamsChatLink.isEmpty {
            return "In Teams, open the chat, hover over any message, click ..., then Copy link. Paste it here."
        }
        return TeamsChatLink(teamsChatLink) == nil
            ? "This link has no chat in it. Copy the link of a message in the chat."
            : "Chat found."
    }

    private func setOpensAtLogin(_ on: Bool) {
        LoginItem.wanted = on
        do {
            try LoginItem.sync()
            loginItemProblem = nil
        } catch {
            loginItemProblem = "Couldn't change the login setting: \(error.localizedDescription)"
        }
        loginNeedsApproval = LoginItem.needsApproval
    }
}
