import Foundation

/// A Teams chat, read from a link the user copied in Teams.
///
/// Teams doesn't offer "copy link to chat" for group chats, but every message
/// has "Copy link", and that link contains the chat's ID. Both message links
/// and chat links work here.
public struct TeamsChatLink: Equatable, Sendable {
    public let chatID: String

    public init?(_ text: String) {
        let decoded = text.removingPercentEncoding ?? text
        let pattern = #"19:[A-Za-z0-9_\-.]+@(thread\.v2|thread\.tacv2|thread\.skype|unq\.gbl\.spaces)"#
        guard let range = decoded.range(of: pattern, options: .regularExpression) else { return nil }
        chatID = String(decoded[range])
    }

    /// Opens the chat in the Teams desktop app.
    public var desktopURL: URL {
        URL(string: "msteams:/l/chat/\(chatID)/conversations")!
    }

    /// Opens the chat in a browser.
    public var webURL: URL {
        URL(string: "https://teams.microsoft.com/l/chat/\(chatID)/conversations")!
    }
}
