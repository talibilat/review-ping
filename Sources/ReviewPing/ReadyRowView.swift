import AppKit
import ReviewPingCore
import SwiftUI

/// An approved PR. Shows what blocks it, or a Merge button that asks you to
/// confirm with a second click.
struct ReadyRowView: View {
    let pr: PullRequest
    let state: ReviewPingState
    @State private var confirming = false

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "checkmark.seal.fill")
                .font(.body)
                .foregroundStyle(.green)
                .padding(.top, 1)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    TeamsDot(status: state.teamsStatus(for: pr))
                    Text(pr.title)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .help(pr.title)
                }
                Text(verbatim: detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            trailing
            Menu {
                Button("Open on GitHub") { open() }
                Button("Copy link") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(pr.url, forType: .string)
                }
                if state.teamsStatus(for: pr) == .waiting {
                    Divider()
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
        .background(.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var detail: String {
        let approvers = pr.reviewers(.approved)
        return approvers.isEmpty ? pr.shortName : "\(pr.shortName) · approved by \(approvers.joined(separator: ", "))"
    }

    @ViewBuilder
    private var trailing: some View {
        switch pr.blocker {
        case .conflict:
            Tag(text: "Conflict", color: .red)
                .help("Resolve the merge conflict on GitHub, then merge.")
        case .checksFailing:
            Tag(text: "Checks failing", color: .red)
                .help("A check failed on the latest commit.")
        case .checksRunning:
            Tag(text: "Checks running", color: .secondary)
        case nil:
            if state.merging == pr.url {
                ProgressView().controlSize(.small)
            } else {
                Button(confirming ? "Confirm" : "Merge") {
                    if confirming {
                        confirming = false
                        Task { await state.merge(pr) }
                    } else {
                        confirming = true
                        Task {
                            try? await Task.sleep(for: .seconds(4))
                            confirming = false
                        }
                    }
                }
                .controlSize(.small)
                .tint(confirming ? .green : nil)
                .buttonStyle(.borderedProminent)
                .disabled(state.merging != nil)
                .help(confirming ? "Click again to merge \(pr.shortName)." : "Merges with \(methodName). Asks you to confirm.")
            }
        }
    }

    private var methodName: String {
        switch pr.mergeMethod {
        case "SQUASH": "squash and merge"
        case "REBASE": "rebase and merge"
        default: "a merge commit"
        }
    }

    private func open() {
        if let url = URL(string: pr.url) { NSWorkspace.shared.open(url) }
    }
}

private struct Tag: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(.caption2.weight(.bold))
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(color.opacity(0.14), in: Capsule())
            .fixedSize()
    }
}
