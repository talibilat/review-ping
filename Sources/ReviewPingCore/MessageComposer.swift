import Foundation

/// Writes the message ReviewPing puts into the Teams message box.
public enum MessageComposer {
    public enum Kind: Sendable {
        /// PRs that were just opened.
        case newPRs
        /// PRs the user picked to nudge reviewers about.
        case reminder
    }

    /// A message in two parts. Teams only makes a real mention when
    /// "@everyone" is typed and picked from its list, so the mention is
    /// typed and the rest is pasted.
    public struct Message: Equatable, Sendable {
        /// The name to mention, such as "everyone", or nil for no mention.
        public let mention: String?
        /// The text pasted after the mention.
        public let body: String

        /// The whole message as plain text, for the clipboard.
        public var plainText: String {
            guard let mention else { return body }
            return "@\(mention)\(body)"
        }
    }

    /// The message to add to the message box.
    ///
    /// When the box is empty, the message tags everyone (if asked), greets
    /// the chat and asks politely for a review. When the box already holds
    /// an unsent draft, new PRs go on new lines below it, so they add up
    /// until the user presses Send. A reminder below a draft gets its own
    /// polite line but no second tag.
    public static func message(
        for prs: [PullRequest],
        existingDraft: String,
        kind: Kind = .newPRs,
        mentionEveryone: Bool = true
    ) -> Message {
        let list = prs.map { "\($0.title) (\($0.repositoryName) #\($0.number))\n\($0.url)" }
            .joined(separator: "\n\n")
        let one = prs.count == 1
        let draftIsEmpty = existingDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        guard draftIsEmpty else {
            switch kind {
            case .newPRs:
                return Message(mention: nil, body: "\n\n\(list)")
            case .reminder:
                let ask = one
                    ? "Also, a gentle reminder that this PR is still waiting for review:"
                    : "Also, a gentle reminder that these PRs are still waiting for review:"
                return Message(mention: nil, body: "\n\n\(ask)\n\n\(list)")
            }
        }

        let ask: String
        switch kind {
        case .newPRs:
            ask = one
                ? "When you have a moment, could you please review this PR?"
                : "When you have a moment, could you please review these PRs?"
        case .reminder:
            ask = one
                ? "Just a gentle reminder that this PR is still waiting for review. Could you please take a look when you get a chance?"
                : "Just a gentle reminder that these PRs are still waiting for review. Could you please take a look when you get a chance?"
        }
        let greeting = "Hi all, hope you're doing well. \(ask)\n\n\(list)\n\nThank you!"
        return mentionEveryone
            ? Message(mention: "everyone", body: " \(greeting)")
            : Message(mention: nil, body: greeting)
    }

    /// What the user has actually typed in the message box. An empty Teams
    /// box reports its grey hint, "Type a message", as its text, so that
    /// hint counts as empty.
    public static func draftText(boxValue: String?, placeholders: [String]) -> String {
        let value = (boxValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let hints = (placeholders + ["Type a message"])
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { !$0.isEmpty }
        return hints.contains(value.lowercased()) ? "" : value
    }

    /// The PRs whose links aren't already in the draft.
    public static func missing(_ prs: [PullRequest], fromDraft draft: String) -> [PullRequest] {
        prs.filter { !mentions($0.url, in: draft) }
    }

    /// True when the link is in the text as a whole link, so the link to
    /// PR 234 doesn't match the one to PR 2348.
    public static func mentions(_ url: String, in text: String) -> Bool {
        var searchFrom = text.startIndex
        while let range = text.range(of: url, range: searchFrom..<text.endIndex) {
            if range.upperBound == text.endIndex || !text[range.upperBound].isNumber { return true }
            searchFrom = range.upperBound
        }
        return false
    }
}
