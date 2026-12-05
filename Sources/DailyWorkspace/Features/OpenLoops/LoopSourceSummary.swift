import DailyCore
import Foundation

/// One source in the Open Loops source strip: its state in a few words with the tone's mark, the whole story for
/// the tooltip and VoiceOver, and at most one action that fixes it.
///
/// A source that cannot be read always says so ("Not allowed", "Off", "Not read yet"); it never reads as "Nothing
/// open". A capped Mail read says "100+" and that it was capped: its counts are lower bounds.
struct LoopSourceSummary: Equatable, Identifiable {
    /// The one control that fixes a source.
    enum Fix: Equatable, Sendable {
        /// Ask macOS for Reminders access (the system prompt; only from this button).
        case allowReminders
        /// Reminders access was turned off: System Settings → Privacy & Security → Reminders.
        case openRemindersPrivacy
        /// Mail is off in this app: Settings → Permissions, where the Mail opt-in lives.
        case openMailSettings
        /// macOS did not allow Mail Automation: System Settings → Privacy & Security → Automation.
        case openAutomationPrivacy

        var title: String {
            switch self {
            case .allowReminders: return "Allow access…"
            case .openRemindersPrivacy, .openAutomationPrivacy: return "Open System Settings"
            case .openMailSettings: return "Open Settings"
            }
        }

        var help: String {
            switch self {
            case .allowReminders: return "Ask macOS for access to Apple Reminders"
            case .openRemindersPrivacy: return "Open Privacy & Security → Reminders in System Settings"
            case .openMailSettings: return "Open Settings → Permissions to turn on Mail access"
            case .openAutomationPrivacy: return "Open Privacy & Security → Automation in System Settings"
            }
        }
    }

    let authority: LoopAuthority
    let tone: Tone
    /// A few words after the source's name: "5 open", "Not allowed", "100+ messages, capped".
    let state: String
    /// What was read and when, or why it was not and what fixes it, in sentences.
    let detail: String
    var fix: Fix?

    var id: LoopAuthority { authority }

    /// The source as the strip names it.
    var name: String { Self.name(of: authority) }

    static func name(of authority: LoopAuthority) -> String {
        authority == .local ? "Local tasks" : authority.ownerName
    }

    // MARK: Building

    /// - Parameters:
    ///   - observation: the source's latest observation, or nil when it has not been read.
    ///   - reminders: Apple Reminders' permission, which decides whether Reminders is read at all.
    ///   - mailEnabled: the Mail opt-in.
    ///   - isRefreshing: a read is under way, so "not read yet" is "Reading…".
    init(
        _ authority: LoopAuthority, observation: SourceObservation<[OpenLoop]>?, reminders: PermissionStatus,
        mailEnabled: Bool, isRefreshing: Bool = false, now: Date = Date()
    ) {
        if authority == .reminders, reminders != .authorized {
            self = Self.remindersNotConnected(reminders)
            return
        }
        if authority == .mail {
            if !mailEnabled {
                self.init(
                    authority, tone: .neutral, state: "Off",
                    detail: "Mail is off, so flagged and unread messages are not listed. Turn on Mail "
                        + "access in Settings → Permissions.",
                    fix: .openMailSettings)
                return
            }
            if observation?.state == .unauthorized {
                self.init(
                    authority, tone: .attention, state: "Not allowed",
                    detail: "macOS has not allowed this app to read Mail. Allow it in System Settings → Privacy & "
                        + "Security → Automation.",
                    fix: .openAutomationPrivacy)
                return
            }
        }
        if authority == .gmail, observation?.state == .unauthorized {
            self.init(
                authority, tone: .neutral, state: "Not connected",
                detail: "No Gmail account is connected. Connect one in Settings → Permissions → Gmail.",
                fix: .openMailSettings)
            return
        }
        guard let observation else {
            self.init(
                authority, tone: .neutral, state: isRefreshing ? "Reading…" : "Not read yet",
                detail: "\(Self.name(of: authority)) has not been read yet.")
            return
        }
        self = Self.read(authority, observation, now: now)
    }

    init(_ authority: LoopAuthority, tone: Tone, state: String, detail: String, fix: Fix? = nil) {
        self.authority = authority
        self.tone = tone
        self.state = state
        self.detail = detail
        self.fix = fix
    }

    private static func remindersNotConnected(_ status: PermissionStatus) -> LoopSourceSummary {
        switch status {
        case .notRequested, .authorized:
            return LoopSourceSummary(
                .reminders, tone: .attention, state: "Not allowed",
                detail: "Apple Reminders is not allowed yet, so reminders are not listed. Allow access to list "
                    + "incomplete reminders here.",
                fix: .allowReminders)
        case .denied:
            return LoopSourceSummary(
                .reminders, tone: .attention, state: "Access off",
                detail: "Reminders access is off, so reminders are not listed. Turn it on in System Settings → "
                    + "Privacy & Security → Reminders.",
                fix: .openRemindersPrivacy)
        case .restricted:
            return LoopSourceSummary(
                .reminders, tone: .attention, state: "Restricted",
                detail: "Access to Reminders is restricted on this Mac, so reminders are not listed.")
        case .unavailable:
            return LoopSourceSummary(
                .reminders, tone: .interrupted, state: "Unavailable",
                detail: "Reminders is unavailable right now, so reminders are not listed.")
        }
    }

    /// An observation that exists: what it holds, or why it could not be read (and the last good read, if any).
    private static func read(
        _ authority: LoopAuthority, _ observation: SourceObservation<[OpenLoop]>, now: Date
    ) -> LoopSourceSummary {
        let name = name(of: authority)
        let readAt = observation.lastSuccessAt.map { "Read at \(ObservedSource.time($0, now: now))." }
        if !observation.state.isReadable {
            let failure = failure(observation.state)
            guard let last = observation.lastSuccessAt else {
                return LoopSourceSummary(
                    authority, tone: failure.tone, state: failure.words, detail: "\(name): \(failure.reason)")
            }
            let time = ObservedSource.time(last, now: now)
            return LoopSourceSummary(
                authority, tone: failure.tone, state: "\(failure.words) · last read \(time)",
                detail: "\(name): \(failure.reason) Showing the last read, from \(time).")
        }
        let open = observation.value.filter { !$0.isDoneInSource }
        if authority == .mail, MailOpenLoopReader.isCapped(observation) {
            return LoopSourceSummary(
                authority, tone: .attention, state: "\(MailOpenLoopReader.maximumRows)+ messages, capped",
                detail: [MailOpenLoopReader.cappedIssue.description, readAt].compactMap { $0 }.joined(separator: " "))
        }
        let held = authority.isMail ? mailWords(open) : (open.isEmpty ? "Nothing open" : "\(open.count) open")
        if case .partial(let issues) = observation.state {
            let shown =
                authority.isMail
                ? (open.count == 1 ? "1 message" : "\(open.count) messages") : "\(open.count) open"
            return LoopSourceSummary(
                authority, tone: .attention, state: "\(shown), some unreadable",
                detail: (issues.map(\.description) + [readAt].compactMap { $0 }).joined(separator: " "))
        }
        return LoopSourceSummary(
            authority, tone: .neutral, state: held,
            detail: [held + ".", readAt].compactMap { $0 }.joined(separator: " "))
    }

    /// "2 flagged, 5 unread" (Mail) or "1 starred, 5 unread" (Gmail), or "Nothing flagged or unread".
    private static func mailWords(_ messages: [OpenLoop]) -> String {
        let flagged = messages.filter { $0.nativeStatus == MailOpenLoopReader.flaggedStatus }.count
        let starred = messages.filter { $0.authority == .gmail && MailMessageAction.isFlagged($0) }.count
        let unread = messages.filter { $0.nativeStatus == MailOpenLoopReader.unreadStatus }.count
        let parts = [
            flagged > 0 ? "\(flagged) flagged" : nil, starred > 0 ? "\(starred) starred" : nil,
            unread > 0 ? "\(unread) unread" : nil,
        ].compactMap { $0 }
        return parts.isEmpty ? "Nothing flagged or unread" : parts.joined(separator: ", ")
    }

    /// Why a read failed: the tone, a few words for the strip, and the reason in a sentence.
    private struct Failure {
        let tone: Tone
        let words: String
        let reason: String

        init(_ tone: Tone, _ words: String, _ reason: String) {
            self.tone = tone
            self.words = words
            self.reason = reason
        }
    }

    private static func failure(_ state: SourceState) -> Failure {
        switch state {
        case .unsupported: return Failure(.neutral, "Not on this Mac", "not supported on this Mac.")
        case .unauthorized: return Failure(.attention, "Not allowed", "access was not allowed.")
        case .unavailable(let reason): return Failure(.interrupted, "Unavailable", reason)
        case .uninitialized: return Failure(.neutral, "Not set up", "not set up.")
        case .refused(let reason): return Failure(.attention, "Refused", reason)
        case .partial, .empty, .populated: return Failure(.neutral, "Read", "read.")
        }
    }
}
