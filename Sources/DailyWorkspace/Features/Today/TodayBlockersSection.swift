import DailyCore
import SwiftUI

/// The blockers Luuna's all-project Home reports, read-only: each blocker's title, its detail, Luuna's own state
/// and kind verbatim, and the project, ticket and run ids (short, copyable, whole on hover). Not read yet, empty
/// and failed reads each say so.
struct TodayBlockersSection: View {
    @EnvironmentObject private var luunaWork: LuunaWorkStore
    @EnvironmentObject private var luuna: LuunaStore

    var body: some View {
        TodaySection("Project blockers", wash: Wash.mint.color) {
            Text("From Luuna")
                .textRole(.caption, lineBox: false)
                .foregroundStyle(Theme.inkMuted)
            Button {
                Task { await luunaWork.refreshGlobalHome() }
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .buttonStyle(.quiet)
            .controlSize(.small)
            .help("Refresh project blockers")
            .accessibilityLabel("Refresh project blockers")
        } content: {
            VStack(alignment: .leading, spacing: Space.s2) {
                if let home = luunaWork.globalHome.value {
                    if home.blockers.isEmpty {
                        quiet("Luuna Home reports no blockers.")
                    } else {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(Array(home.blockers.enumerated()), id: \.offset) { index, blocker in
                                if index > 0 { Divider() }
                                BlockerRow(blocker: blocker)
                            }
                        }
                    }
                } else if luunaWork.globalHome.state == .empty {
                    quiet("Luuna Home reports no blockers.")
                } else if luunaWork.globalHome.state == .unavailable(.notChecked) {
                    quiet("Luuna Home has not been read on this connection.")
                }
                LuunaObservedNote(name: "All-project Home", observation: luunaWork.globalHome, origin: luuna.origin)
            }
        }
    }

    private func quiet(_ text: String) -> some View {
        Text(text)
            .textRole(.bodySmall, lineBox: false)
            .foregroundStyle(Theme.inkMuted)
            .padding(.vertical, Space.s1)
    }
}

/// One blocker: the title with Luuna's state beside it, the detail under it, then the kind and the ids.
private struct BlockerRow: View {
    let blocker: LuunaHomeBlocker

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s1) {
            HStack(alignment: .firstTextBaseline, spacing: Space.s3) {
                Text(verbatim: blocker.title ?? blocker.kind.rawValue)
                    .textRole(.body, lineBox: false)
                    .foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let state = blocker.state {
                    StatusBadge(state.rawValue, tone: LuunaStatusWords.tone(forNative: state))
                }
            }
            if let detail = blocker.detail {
                Text(verbatim: detail)
                    .textRole(.bodySmall, lineBox: false)
                    .foregroundStyle(Theme.inkBody)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Space.s2) { identities }
                VStack(alignment: .leading, spacing: Space.s1) { identities }
            }
        }
        .padding(.vertical, Space.s2)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private var identities: some View {
        Text(verbatim: blocker.kind.rawValue)
            .textRole(.caption, lineBox: false)
            .foregroundStyle(Theme.inkMuted)
            .accessibilityLabel("Kind \(blocker.kind.rawValue)")
        if let project = blocker.projectID { ShortId(project, kind: "project id") }
        if let ticket = blocker.ticketID { ShortId(ticket, kind: "ticket id") }
        if let run = blocker.runID { ShortId(run, kind: "run id") }
    }
}
