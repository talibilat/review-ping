import AppKit
import ApplicationServices
import Carbon.HIToolbox
import ReviewPingCore

/// Opens a Teams chat in the desktop app and pastes PR links into its
/// message box. It never presses Send.
///
/// Teams has no API ReviewPing can use without admin approval, so this works the
/// way a person would: open the chat, click the message box, paste. It uses
/// macOS Accessibility, which the user allows once in System Settings.
@MainActor
enum TeamsPaster {
    enum Failure: LocalizedError, Equatable {
        case accessibilityNotAllowed
        case screenLocked
        case teamsDidNotOpen
        case teamsNotInFront
        case wrongChat(String)
        case messageBoxNotFound
        case pasteNotConfirmed

        var errorDescription: String? {
            switch self {
            case .accessibilityNotAllowed:
                "ReviewPing needs Accessibility access to paste into Teams. Switch ReviewPing on in the Accessibility page that just opened."
            case .screenLocked:
                "The screen is locked. ReviewPing pastes as soon as you unlock it."
            case .teamsDidNotOpen:
                "Teams didn't open. Check that the Teams app is installed and signed in."
            case .teamsNotInFront:
                "Teams didn't come to the front, so nothing was pasted."
            case let .wrongChat(title):
                "Teams opened \"\(title)\" instead of the chat in Settings. Nothing was pasted."
            case .messageBoxNotFound:
                "ReviewPing couldn't find the message box in the Teams chat. Nothing was pasted."
            case .pasteNotConfirmed:
                "ReviewPing pasted, but couldn't see the links in the message box. Check the chat."
            }
        }

        /// Worth trying again by itself in a few minutes. Missing access needs you.
        var isTemporary: Bool {
            if case .accessibilityNotAllowed = self { return false }
            return true
        }
    }

    static let teamsBundleIDs = ["com.microsoft.teams2", "com.microsoft.teams"]

    static var isAllowed: Bool { AXIsProcessTrusted() }

    static let accessibilitySettingsURL = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
    )!

    /// Adds ReviewPing to the Accessibility list, switched off, and opens
    /// System Settings > Privacy & Security > Accessibility so the user can
    /// switch it on.
    static func openAccessibilitySettings() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: false] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        NSWorkspace.shared.open(accessibilitySettingsURL)
    }

    struct Result {
        /// The PRs that are now in the message box.
        let prs: [PullRequest]
        /// True when "@everyone" was typed but Teams' list to pick it from
        /// didn't appear, so it's plain text that notifies nobody.
        let mentionMissed: Bool
    }

    /// Adds a message for `prs` to the chat's message box. Never sends.
    /// With `keepOnClipboard`, the whole message stays on the clipboard
    /// afterwards; otherwise the user's clipboard is put back.
    static func paste(
        _ prs: [PullRequest],
        into chat: TeamsChatLink,
        chatName: String,
        kind: MessageComposer.Kind = .newPRs,
        mentionEveryone: Bool = true,
        keepOnClipboard: Bool = false
    ) async throws -> Result {
        guard isAllowed else { throw Failure.accessibilityNotAllowed }
        guard !isScreenLocked() else { throw Failure.screenLocked }

        NSWorkspace.shared.open(chat.desktopURL)

        // Teams can take a while to start after the Mac restarts.
        guard let app = await waitFor(seconds: 60, { runningTeams() }) else { throw Failure.teamsDidNotOpen }
        let axApp = AXUIElementCreateApplication(app.processIdentifier)
        bringToFront(app, axApp)
        // Teams draws its window with web content. This asks it to expose
        // that content to Accessibility, as screen readers do.
        AXUIElementSetAttributeValue(axApp, "AXManualAccessibility" as CFString, kCFBooleanTrue)

        var lastTitle = ""
        let window = await waitFor(seconds: 30) { () -> AXUIElement? in
            guard let window = element(axApp, kAXFocusedWindowAttribute) else { return nil }
            lastTitle = string(window, kAXTitleAttribute) ?? ""
            if chatName.isEmpty { return window }
            return lastTitle.localizedCaseInsensitiveContains(chatName) ? window : nil
        }
        guard let window else { throw Failure.wrongChat(lastTitle.isEmpty ? "another window" : lastTitle) }

        // Teams only builds the chat for Accessibility while its window shows,
        // so keep raising it while looking.
        let box = await waitFor(seconds: 30) { () -> AXUIElement? in
            AXUIElementPerformAction(window, kAXRaiseAction as CFString)
            return messageBox(in: window)
        }
        guard let box else {
            let front = NSWorkspace.shared.frontmostApplication?.localizedName ?? "nothing"
            PasteLog.write("message box not found: \(front) in front, window \"\(lastTitle)\", \(count(in: window)) items readable")
            throw Failure.messageBoxNotFound
        }

        // A PR already in the draft, or already sent in the chat, counts as shared.
        let draftBefore = draft(in: box)
        let sent = chatText(in: window, skipping: box)
        let missing = MessageComposer.missing(prs, fromDraft: draftBefore ?? "")
            .filter { !MessageComposer.mentions($0.url, in: sent) }
        guard !missing.isEmpty else { return Result(prs: prs, mentionMissed: false) }

        // Keys go to whichever app is in front, so only type once Teams is.
        let inFront = await waitFor(seconds: 5) { () -> Bool? in
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier else {
                bringToFront(app, axApp)
                return nil
            }
            return true
        }
        guard inFront == true else { throw Failure.teamsNotInFront }
        AXUIElementSetAttributeValue(box, kAXFocusedAttribute as CFString, kCFBooleanTrue)
        try? await Task.sleep(for: .milliseconds(300))
        // Command-Down moves to the end of any draft already in the box.
        press(UInt16(kVK_DownArrow), flags: .maskCommand)
        try? await Task.sleep(for: .milliseconds(150))

        let message = MessageComposer.message(
            for: missing, existingDraft: draftBefore ?? "", kind: kind, mentionEveryone: mentionEveryone
        )

        // A mention only works when it's typed and picked from Teams' list.
        // ReviewPing clicks the list item. It never presses Enter, because
        // Enter sends the message if the list has closed.
        var mentionMissed = false
        if let mention = message.mention {
            let alreadyShown = mentionOptions(named: mention, in: window)
            await type("@\(mention)")
            let option = await waitFor(seconds: 4) {
                mentionOptions(named: mention, in: window).first { found in
                    !alreadyShown.contains { CFEqual($0, found) }
                }
            }
            if let option, AXUIElementPerformAction(option, kAXPressAction as CFString) == .success {
                try? await Task.sleep(for: .milliseconds(400))
                AXUIElementSetAttributeValue(box, kAXFocusedAttribute as CFString, kCFBooleanTrue)
                try? await Task.sleep(for: .milliseconds(150))
                press(UInt16(kVK_DownArrow), flags: .maskCommand)
                try? await Task.sleep(for: .milliseconds(150))
            } else {
                mentionMissed = true
            }
        }

        await pasteThroughClipboard(message.body, keepOnClipboard: false)
        if keepOnClipboard { copy(message.plainText) }

        // Confirm the links landed, when Teams lets us read the box. Teams
        // can take a few seconds to show a long paste.
        if draftBefore != nil {
            let landed = await waitFor(seconds: 4) { () -> Bool? in
                guard let draftAfter = draft(in: box) else { return nil }
                return missing.allSatisfy { MessageComposer.mentions($0.url, in: draftAfter) } ? true : nil
            }
            guard landed == true else { throw Failure.pasteNotConfirmed }
        }
        return Result(prs: prs, mentionMissed: mentionMissed)
    }

    /// macOS can turn down an activate request from an app in the
    /// background. Asking through Accessibility isn't turned down.
    private static func bringToFront(_ app: NSRunningApplication, _ axApp: AXUIElement) {
        app.activate()
        AXUIElementSetAttributeValue(axApp, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
    }

    // MARK: - Finding things

    private static func runningTeams() -> NSRunningApplication? {
        NSWorkspace.shared.runningApplications.first { app in
            teamsBundleIDs.contains(app.bundleIdentifier ?? "") && !app.isTerminated
        }
    }

    /// The chat's message box: an editable text area labelled as a message,
    /// not the search box.
    private static func messageBox(in window: AXUIElement) -> AXUIElement? {
        var queue: [AXUIElement] = [window]
        var visited = 0
        while !queue.isEmpty, visited < 30_000 {
            let node = queue.removeFirst()
            visited += 1
            let role = string(node, kAXRoleAttribute) ?? ""
            if role == kAXTextAreaRole || role == kAXTextFieldRole {
                let labels = [kAXDescriptionAttribute, kAXTitleAttribute, kAXPlaceholderValueAttribute, kAXHelpAttribute]
                    .compactMap { string(node, $0)?.lowercased() }
                    .joined(separator: " ")
                if labels.contains("message"), !labels.contains("search") {
                    return node
                }
            }
            queue.append(contentsOf: children(node))
        }
        return nil
    }

    /// The text and links of the chat's messages, without the message box.
    private static func chatText(in window: AXUIElement, skipping box: AXUIElement) -> String {
        var parts: [String] = []
        var queue: [AXUIElement] = [window]
        var visited = 0
        while !queue.isEmpty, visited < 30_000 {
            let node = queue.removeFirst()
            visited += 1
            if CFEqual(node, box) { continue }
            if let url = value(node, kAXURLAttribute) as? URL { parts.append(url.absoluteString) }
            if string(node, kAXRoleAttribute) == kAXStaticTextRole, let text = string(node, kAXValueAttribute) {
                parts.append(text)
            }
            queue.append(contentsOf: children(node))
        }
        return parts.joined(separator: "\n")
    }

    /// How many elements of the window Accessibility can see, for the log.
    private static func count(in window: AXUIElement) -> Int {
        var queue: [AXUIElement] = [window]
        var visited = 0
        while !queue.isEmpty, visited < 30_000 {
            visited += 1
            queue.append(contentsOf: children(queue.removeFirst()))
        }
        return visited
    }

    /// What the user has typed in the box, or nil if Teams doesn't say.
    private static func draft(in box: AXUIElement) -> String? {
        guard let value = string(box, kAXValueAttribute) else { return nil }
        let placeholders = [kAXPlaceholderValueAttribute, kAXDescriptionAttribute, kAXTitleAttribute]
            .compactMap { string(box, $0) }
        return MessageComposer.draftText(boxValue: value, placeholders: placeholders)
    }

    /// Items labelled with the name, such as "Everyone" in Teams' mention
    /// list, that can be clicked. Text boxes are skipped.
    private static func mentionOptions(named name: String, in window: AXUIElement) -> [AXUIElement] {
        var found: [AXUIElement] = []
        var queue: [AXUIElement] = [window]
        var visited = 0
        while !queue.isEmpty, visited < 30_000 {
            let node = queue.removeFirst()
            visited += 1
            let role = string(node, kAXRoleAttribute) ?? ""
            if role != kAXTextAreaRole, role != kAXTextFieldRole {
                let labels = [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute]
                    .compactMap { string(node, $0)?.lowercased().trimmingCharacters(in: .whitespaces) }
                if labels.contains(where: { $0 == name || $0.hasPrefix(name + " ") || $0.hasPrefix(name + ",") }),
                   let pressable = pressable(node) {
                    found.append(pressable)
                }
            }
            queue.append(contentsOf: children(node))
        }
        return found
    }

    /// The element itself if it can be clicked, or the nearest parent that can.
    private static func pressable(_ node: AXUIElement) -> AXUIElement? {
        var current: AXUIElement? = node
        for _ in 0..<4 {
            guard let element = current else { return nil }
            var names: CFArray?
            AXUIElementCopyActionNames(element, &names)
            if ((names as? [String]) ?? []).contains(kAXPressAction) { return element }
            current = self.element(element, kAXParentAttribute)
        }
        return nil
    }

    private static func isScreenLocked() -> Bool {
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        return (session["CGSSessionScreenIsLocked"] as? Bool) == true
    }

    // MARK: - Typing

    static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private static func pasteThroughClipboard(_ text: String, keepOnClipboard: Bool) async {
        let pasteboard = NSPasteboard.general
        let saved = pasteboard.pasteboardItems?.map { item -> NSPasteboardItem in
            let copy = NSPasteboardItem()
            for type in item.types {
                if let data = item.data(forType: type) { copy.setData(data, forType: type) }
            }
            return copy
        } ?? []

        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        press(UInt16(kVK_ANSI_V), flags: .maskCommand)

        // Give Teams time to read the clipboard before putting the old one back.
        try? await Task.sleep(for: .milliseconds(800))
        if keepOnClipboard { return }
        pasteboard.clearContents()
        if !saved.isEmpty { pasteboard.writeObjects(saved) }
    }

    /// Types text one character at a time, as a person would, so Teams
    /// reacts to it (for example by opening its mention list after "@").
    private static func type(_ text: String) async {
        let source = CGEventSource(stateID: .combinedSessionState)
        for character in text {
            let units = Array(String(character).utf16)
            for keyDown in [true, false] {
                let event = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: keyDown)
                event?.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
                event?.post(tap: .cghidEventTap)
            }
            try? await Task.sleep(for: .milliseconds(45))
        }
    }

    private static func press(_ key: UInt16, flags: CGEventFlags) {
        let source = CGEventSource(stateID: .combinedSessionState)
        let down = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: true)
        let up = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: false)
        down?.flags = flags
        up?.flags = flags
        down?.post(tap: .cghidEventTap)
        up?.post(tap: .cghidEventTap)
    }

    // MARK: - Accessibility helpers

    private static func waitFor<T>(seconds: Double, _ attempt: () -> T?) async -> T? {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if let value = attempt() { return value }
            try? await Task.sleep(for: .milliseconds(400))
        }
        return attempt()
    }

    private static func value(_ element: AXUIElement, _ attribute: String) -> AnyObject? {
        var value: AnyObject?
        AXUIElementCopyAttributeValue(element, attribute as CFString, &value)
        return value
    }

    private static func string(_ element: AXUIElement, _ attribute: String) -> String? {
        value(element, attribute) as? String
    }

    private static func element(_ element: AXUIElement, _ attribute: String) -> AXUIElement? {
        guard let value = value(element, attribute), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    private static func children(_ element: AXUIElement) -> [AXUIElement] {
        (value(element, kAXChildrenAttribute) as? [AXUIElement]) ?? []
    }
}
