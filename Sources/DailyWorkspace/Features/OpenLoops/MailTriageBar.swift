import DailyCore
import SwiftUI

/// The Mail screen's split inbox: every message, only unread, or only flagged and starred, as Mail and Gmail state it.
enum MailSplit: String, CaseIterable, Hashable, Sendable {
    case all, unread, flagged, snoozed

    var title: String {
        switch self {
        case .all: return "Inbox"
        case .unread: return "Unread"
        case .flagged: return "Flagged"
        case .snoozed: return "Snoozed"
        }
    }

    var help: String {
        switch self {
        case .all: return "Every unread or flagged message that was read"
        case .unread: return "Messages Mail or Gmail reports as unread"
        case .flagged: return "Messages flagged in Mail or starred in Gmail"
        case .snoozed: return "Messages snoozed here (h); Mail and Gmail are unchanged"
        }
    }

    /// Whether `loop` belongs in this split. Rows that are not mail pass every split.
    func keeps(_ loop: OpenLoop) -> Bool {
        guard loop.authority.isMail else { return true }
        switch self {
        case .all: return true
        case .unread: return MailMessageAction.isUnread(loop)
        case .flagged: return MailMessageAction.isFlagged(loop)
        // Which messages are snoozed is the snooze store's to say (`OpenLoopsView.shown`).
        case .snoozed: return true
        }
    }
}

/// The split tabs and search above the Mail list. ⌘F moves to the search field; Esc clears it.
struct MailTriageBar: View {
    @Binding var filter: OpenLoopsFilter
    /// How many messages each split holds before the split is applied, so the tabs can show counts.
    let counts: [MailSplit: Int]

    @State private var focusRequest = 0

    var body: some View {
        ViewThatFits(in: .horizontal) {
            controls
            VStack(alignment: .leading, spacing: Space.s3) {
                tabs
                search
            }
        }
    }

    private var controls: some View {
        HStack(alignment: .center, spacing: Space.s3) {
            tabs
            search
        }
    }

    private var tabs: some View {
        PillTabs(
            options: MailSplit.allCases, selection: $filter.mailSplit,
            title: { split in counts[split].map { "\(split.title) \($0)" } ?? split.title },
            help: \.help)
    }

    private var search: some View {
        SearchField(
            "Search subjects", text: $filter.query, accessibilityLabel: "Search Mail subjects",
            focusRequest: focusRequest
        )
        .frame(minHeight: Metrics.controlMd)
        .background {
            Button("Search Mail") { focusRequest += 1 }
                .keyboardShortcut("f", modifiers: .command)
                .hidden()
                .accessibilityHidden(true)
        }
    }

    /// Each split's size among `loops` (already filtered by everything but the split).
    static func counts(of loops: [OpenLoop]) -> [MailSplit: Int] {
        let mail = loops.filter { $0.authority.isMail }
        let sizes = MailSplit.allCases.map { split in (split, mail.filter(split.keeps).count) }
        return Dictionary(uniqueKeysWithValues: sizes)
    }
}

extension View {
    /// Asks when a snoozed message should come back: later today, tomorrow morning or next Monday morning, or
    /// now when it is already snoozed. `done` gets what happened, once it is saved.
    func mailSnoozeDialog(
        _ loop: Binding<OpenLoop?>, store: MailSnoozeStore, done: @escaping (String) -> Void
    ) -> some View {
        confirmationDialog(
            "Snooze “\(loop.wrappedValue?.title ?? "")”?",
            isPresented: Binding(get: { loop.wrappedValue != nil }, set: { if !$0 { loop.wrappedValue = nil } })
        ) {
            if let message = loop.wrappedValue {
                let times = MailSnoozes.wakeTimes(now: Date(), calendar: .current)
                ForEach(Array(zip(["Later today", "Tomorrow morning", "Next week"], times)), id: \.0) { name, date in
                    Button(name) { done(store.snooze(message, until: date)) }
                }
                if store.hides(message) { Button("Unsnooze") { done(store.snooze(message, until: nil)) } }
            }
        } message: {
            Text("It leaves this list until then. Mail and Gmail are not changed.")
        }
    }
}
