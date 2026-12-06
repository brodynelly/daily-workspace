import AppKit
import DailyCore
import Foundation

/// What the Mail screen can do to one message, Superhuman style: one key each, on the selected row. Each change runs
/// in Mail.app only when the person presses its key or picks it from the menu (owner decision 2026-12-05). Nothing
/// here sends mail: Reply opens Mail's own reply window, and the person sends from there.
enum MailMessageAction: String, CaseIterable, Hashable, Sendable {
    case open, archive, markRead, markUnread, flag, unflag, reply

    var title: String {
        switch self {
        case .open: return "Open in Mail"
        case .archive: return "Archive"
        case .markRead: return "Mark as read"
        case .markUnread: return "Mark as unread"
        case .flag: return "Flag"
        case .unflag: return "Remove flag"
        case .reply: return "Reply in Mail"
        }
    }

    /// The key that runs it on the selected message (Return opens).
    var key: String {
        switch self {
        case .open: return "↵"
        case .archive: return "e"
        case .markRead: return "u"
        case .markUnread: return "⇧U"
        case .flag, .unflag: return "s"
        case .reply: return "r"
        }
    }

    /// What it says once Mail confirmed the change.
    var doneWords: String {
        switch self {
        case .open: return "Opened in Mail"
        case .archive: return "Archived in Mail"
        case .markRead: return "Marked as read in Mail"
        case .markUnread: return "Marked as unread in Mail"
        case .flag: return "Flagged in Mail"
        case .unflag: return "Removed the flag in Mail"
        case .reply: return "Reply opened in Mail. Send it from there."
        }
    }

    /// The actions a listed message offers, from Mail's own status for it: an unread message can be marked read, a
    /// flagged one unflagged. The read state of a flagged message is not listed, so it offers both read and unread.
    static func offered(for loop: OpenLoop) -> [MailMessageAction] {
        guard loop.authority.isMail else { return [] }
        let unread = isUnread(loop)
        let flagged = isFlagged(loop)
        var actions: [MailMessageAction] = [.open, .reply, .archive]
        actions += unread ? [.markRead] : [.markRead, .markUnread]
        actions.append(flagged ? .unflag : .flag)
        return actions
    }

    /// The action a key runs on `loop`, or nil when the key means nothing for it. `u` and `s` toggle from Mail's
    /// status: `u` marks an unread message read (and a flagged one, whose read state is not listed, read too).
    static func forKey(_ key: String, loop: OpenLoop) -> MailMessageAction? {
        guard loop.authority.isMail else { return nil }
        let flagged = isFlagged(loop)
        switch key {
        case "e": return .archive
        case "r": return .reply
        case "u": return .markRead
        case "U": return .markUnread
        case "s": return flagged ? .unflag : .flag
        default: return nil
        }
    }

    /// Flagged in Mail, or starred in Gmail.
    static func isFlagged(_ loop: OpenLoop) -> Bool {
        [MailOpenLoopReader.flaggedStatus, GmailOpenLoopReader.starredStatus, GmailOpenLoopReader.starredUnreadStatus]
            .contains(loop.nativeStatus)
    }

    /// Unread as its owner states it (Mail lists a flagged message's read state as unknown, so it is not unread).
    static func isUnread(_ loop: OpenLoop) -> Bool {
        [MailOpenLoopReader.unreadStatus, GmailOpenLoopReader.starredUnreadStatus].contains(loop.nativeStatus)
    }

    /// The message's id in its owner (Mail's message id or Gmail's), from the loop's qualified id.
    static func messageID(of loop: OpenLoop) -> String? {
        let prefix = loop.authority.rawValue + ":"
        guard loop.authority.isMail, loop.id.hasPrefix(prefix) else { return nil }
        let id = String(loop.id.dropFirst(prefix.count))
        return id.isEmpty ? nil : id
    }

    /// Mail's own link to a message (`message://<id>`), which opens it in Mail.
    static func messageURL(for messageID: String) -> URL? {
        let bare = messageID.trimmingCharacters(in: CharacterSet(charactersIn: "<> "))
        guard !bare.isEmpty, let encoded = bare.addingPercentEncoding(withAllowedCharacters: .alphanumerics) else {
            return nil
        }
        return URL(string: "message://%3C\(encoded)%3E")
    }
}

/// Runs a message action in Mail.app. The message id is passed to a fixed AppleScript handler as an Apple Event
/// parameter, never spliced into script text. Returns nil once Mail reported the change, or the reason it did not.
enum MailMessageRunner {
    @MainActor
    static func perform(_ action: MailMessageAction, messageID: String) async -> String? {
        if action == .open {
            guard let url = MailMessageAction.messageURL(for: messageID), NSWorkspace.shared.open(url) else {
                return "Mail could not open the message."
            }
            return nil
        }
        return await Task.detached(priority: .userInitiated) { run(action, messageID: messageID) }.value
    }

    private static func run(_ action: MailMessageAction, messageID: String) -> String? {
        guard NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.mail") != nil else {
            return "Mail is not on this Mac."
        }
        guard let script = NSAppleScript(source: script) else { return "Mail could not be asked." }
        let (handler, flag) = handlerCall(action)
        let parameters = NSAppleEventDescriptor.list()
        parameters.insert(NSAppleEventDescriptor(string: messageID), at: 1)
        parameters.insert(NSAppleEventDescriptor(boolean: flag), at: 2)
        let event = NSAppleEventDescriptor(
            eventClass: fourCharCode("ascr"), eventID: fourCharCode("psbr"), targetDescriptor: .null(),
            returnID: -1, transactionID: 0)
        event.setDescriptor(NSAppleEventDescriptor(string: handler), forKeyword: fourCharCode("snam"))
        event.setDescriptor(parameters, forKeyword: fourCharCode("----"))
        var error: NSDictionary?
        script.executeAppleEvent(event, error: &error)
        guard let error else { return nil }
        switch error[NSAppleScript.errorNumber] as? Int {
        case -1743: return "macOS has not allowed this app to control Mail."
        case -1728: return "Mail no longer has this message. Refresh to see the current list."
        case 9001: return "This account has no Archive mailbox, so the message stayed where it is."
        default: return "Mail did not make the change."
        }
    }

    /// The handler and its true/false argument for an action.
    static func handlerCall(_ action: MailMessageAction) -> (handler: String, flag: Bool) {
        switch action {
        case .markRead: return ("setread", true)
        case .markUnread: return ("setread", false)
        case .flag: return ("setflagged", true)
        case .unflag: return ("setflagged", false)
        case .archive: return ("archivemessage", true)
        case .reply, .open: return ("replymessage", true)
        }
    }

    private static func fourCharCode(_ text: String) -> FourCharCode {
        text.utf8.reduce(0) { ($0 << 8) | FourCharCode($1) }
    }

    /// Finds a message by its id in the unified inbox, then in each account's mailboxes and their children. Every
    /// handler changes only that one message.
    private static let script = """
        on findmessage(messageID)
            tell application id "com.apple.mail"
                try
                    return first message of inbox whose message id is messageID
                end try
                repeat with mailAccount in accounts
                    set pending to every mailbox of mailAccount
                    repeat while (count of pending) > 0
                        set currentMailbox to item 1 of pending
                        set pending to rest of pending
                        try
                            return first message of currentMailbox whose message id is messageID
                        end try
                        try
                            set pending to pending & (every mailbox of currentMailbox)
                        end try
                    end repeat
                end repeat
            end tell
            error "Message not found" number -1728
        end findmessage

        on setread(messageID, flag)
            set found to findmessage(messageID)
            tell application id "com.apple.mail" to set read status of found to flag
        end setread

        on setflagged(messageID, flag)
            set found to findmessage(messageID)
            tell application id "com.apple.mail" to set flagged status of found to flag
        end setflagged

        on archivemessage(messageID, flag)
            set found to findmessage(messageID)
            tell application id "com.apple.mail"
                set messageAccount to account of mailbox of found
                set archiveBox to missing value
                repeat with archiveName in {"Archive", "Archives", "[Gmail]/All Mail", "All Mail"}
                    try
                        set archiveBox to mailbox (archiveName as text) of messageAccount
                        exit repeat
                    end try
                end repeat
                if archiveBox is missing value then error "No archive" number 9001
                move found to archiveBox
            end tell
        end archivemessage

        on replymessage(messageID, flag)
            set found to findmessage(messageID)
            tell application id "com.apple.mail"
                reply found with opening window
                activate
            end tell
        end replymessage
        """
}
