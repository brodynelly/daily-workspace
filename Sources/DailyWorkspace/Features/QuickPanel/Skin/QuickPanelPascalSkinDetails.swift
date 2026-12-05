import SwiftUI

extension QuickPanelPascalSkin {
    func displayTitle(for row: QuickPanelDataRow) -> String {
        route == .attention && controller.attentionIdentities[row.id] != nil ? "! \(row.title)" : row.title
    }

    var playlistList: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 2) {
                ForEach(controller.music.library?.playlists ?? []) { playlist in
                    let active = playlist.id == controller.music.selectedPlaylistID
                    Button {
                        controller.selectPlaylistFromPointer(playlist.id)
                    } label: {
                        HStack(spacing: 8) {
                            QuickPanelStatusDot(status: active ? "running" : "")
                            Text(playlist.name)
                                .panelFont(13.5, weight: active ? .medium : .regular)
                                .foregroundStyle(active ? Ink.title : Ink.footer)
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            QuickPanelBadgePill(text: "\(playlist.tracks.count)")
                        }
                        .frame(height: 32)
                        .padding(.horizontal, 8)
                        .pascalSelection(active, focused: controller.focusedPane == "playlists")
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .accessibilityLabel("Music playlists")
    }

    var documentTable: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    let rows = controller.rows
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                        if let heading = sectionHeading(in: rows, at: index) {
                            QuickPanelSectionHeader(title: heading.title, context: heading.context)
                                .padding(.horizontal, 8)
                                .padding(.top, index == 0 ? 0 : 8)
                        }
                        resultRow(row, at: index)
                    }
                }
                .padding(.bottom, 12)
            }
            .onChange(of: controller.selectedIndex) { _, index in
                guard controller.rows.indices.contains(index) else { return }
                proxy.scrollTo(controller.rows[index].id)
            }
        }
        .overlay(alignment: .topLeading) {
            if controller.rows.isEmpty {
                Text(controller.query.isEmpty ? emptyMessage : "No matches. Try a different search.")
                    .panelFont(14.25)
                    .foregroundStyle(Ink.empty)
                    .padding(.horizontal, 8)
                    .padding(.top, 10)
            }
        }
        .accessibilityLabel("\(route.title) results")
    }

    private func resultRow(_ row: QuickPanelDataRow, at index: Int) -> some View {
        let selected = controller.selectedIndex == index
        return QuickPanelFrostedRow(
            selected: selected,
            focused: controller.focusedPane == "document" || controller.focusedPane == "command",
            activatesOnSingleClick: route == .shortcuts && isShortcutToolRow(row),
            onSelect: { controller.selectResultFromPointer(index) },
            onActivate: {
                controller.selectResultFromPointer(index)
                controller.activateSelected()
            }
        ) {
            rowContent(row, selected: selected)
        }
        .id(row.id)
        .help([row.title, row.detail, row.keys].filter { !$0.isEmpty }.joined(separator: " · "))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityLabel("\(displayTitle(for: row)), \(row.detail), \(row.group), \(row.status)")
    }

    @ViewBuilder
    private func rowContent(_ row: QuickPanelDataRow, selected: Bool) -> some View {
        if music {
            musicRowContent(row, selected: selected)
        } else if route == .shortcuts && isShortcutToolRow(row) {
            shortcutToolRowContent(row)
        } else if route == .shortcuts {
            shortcutEntryRowContent(row)
        } else {
            standardRowContent(row, selected: selected)
        }
    }

    private func musicRowContent(_ row: QuickPanelDataRow, selected: Bool) -> some View {
        let trackID = row.id.split(separator: ":").last.map(String.init)
        let isPlaying = trackID != nil && controller.music.status?.playingTrackID == trackID
        let isShuffling = trackID != nil && controller.music.animationTrackID == trackID
        let dotState = isShuffling ? "attention" : (isPlaying ? "running" : "")
        let context = [row.musicArtist, row.musicAlbum].filter { !$0.isEmpty }.joined(separator: " · ")

        return HStack(spacing: 10) {
            QuickPanelStatusDot(status: dotState)
            Text(row.title)
                .panelFont(14.25, weight: isPlaying ? .medium : .regular)
                .foregroundStyle(isPlaying ? Ink.cyan : Ink.primary)
                .lineLimit(1)
            if !context.isEmpty {
                Text(context)
                    .panelFont(13)
                    .foregroundStyle(Ink.context)
                    .lineLimit(1)
                    .layoutPriority(-1)
            }
            Spacer(minLength: 8)
            if selected {
                Text("↵ play")
                    .panelFont(12)
                    .foregroundStyle(Ink.meta)
                    .fixedSize()
            }
            if !row.badge.isEmpty {
                QuickPanelBadgePill(text: row.badge)
            }
        }
    }

    private func shortcutToolRowContent(_ row: QuickPanelDataRow) -> some View {
        HStack(spacing: 12) {
            Text(row.title)
                .panelFont(14.25, weight: .medium)
                .foregroundStyle(Ink.primary)
                .lineLimit(1)
            Spacer(minLength: 16)
            HStack(spacing: 10) {
                if !row.detail.isEmpty {
                    Text(row.detail)
                        .panelFont(13)
                        .foregroundStyle(Ink.meta)
                        .lineLimit(1)
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Ink.meta)
            }
        }
    }

    private func shortcutEntryRowContent(_ row: QuickPanelDataRow) -> some View {
        let context = shortcutNote(for: row)
        return HStack(spacing: 12) {
            Text(row.title)
                .panelFont(14.25)
                .foregroundStyle(Ink.footer)
                .lineLimit(1)
            if !context.isEmpty {
                Text(context)
                    .panelFont(13)
                    .foregroundStyle(Ink.context)
                    .lineLimit(1)
                    .layoutPriority(-1)
            }
            Spacer(minLength: 16)
            if !row.keys.isEmpty {
                QuickPanelKeyCaps(keys: row.keys)
            }
        }
    }

    private func standardRowContent(_ row: QuickPanelDataRow, selected: Bool) -> some View {
        let hasAttention = route == .attention && controller.attentionIdentities[row.id] != nil
        let dotState = effectiveDotStatus(for: row)
        let badgeText = row.badge.isEmpty ? row.status : row.badge

        return HStack(spacing: 10) {
            if !dotState.isEmpty {
                QuickPanelStatusDot(status: dotState)
            }
            Text(row.title)
                .panelFont(14.25, weight: hasAttention ? .medium : .regular)
                .foregroundStyle(hasAttention ? Ink.coral : Ink.primary)
                .lineLimit(1)
            if !row.detail.isEmpty {
                Text(row.detail)
                    .panelFont(13)
                    .foregroundStyle(Ink.context)
                    .lineLimit(1)
                    .truncationMode(QuickPanelColumns.isPath(row.detail) ? .middle : .tail)
                    .layoutPriority(-1)
            }
            Spacer(minLength: 8)
            if selected, let hint = selectionHint(for: row) {
                Text(hint)
                    .panelFont(12)
                    .foregroundStyle(Ink.meta)
                    .fixedSize()
            }
            if !row.keys.isEmpty && row.keys != "↵" && !row.id.hasPrefix("agent:") {
                rowKeyCaps(row.keys)
            }
            if !badgeText.isEmpty {
                QuickPanelBadgePill(
                    text: badgeText,
                    tint: badgeTint(for: row, hasAttention: hasAttention),
                    background: hasAttention ? Ink.coral.opacity(0.14) : Ink.header
                )
            }
        }
    }

    // MARK: Section & Row Helpers

    @ViewBuilder
    func rowKeyCaps(_ keys: String) -> some View {
        if keys == "⌘↵ launch" {
            QuickPanelKeyCaps(keys: "⌘↵", label: "launch")
        } else {
            QuickPanelKeyCaps(keys: keys)
        }
    }

    private func isShortcutToolRow(_ row: QuickPanelDataRow) -> Bool {
        guard controller.shortcutTool == nil, case .shortcutTool = row.action else { return false }
        return row.detail.range(of: " / ") == nil
    }

    private func shortcutNote(for row: QuickPanelDataRow) -> String {
        guard let slashRange = row.detail.range(of: " / ") else { return row.detail }
        let afterTool = String(row.detail[slashRange.upperBound...])
        if controller.shortcutTool != nil {
            if let dotRange = afterTool.range(of: " · ") {
                return String(afterTool[dotRange.upperBound...])
            }
            return ""
        }
        return afterTool
    }

    private func sectionKey(for row: QuickPanelDataRow) -> String {
        if route == .shortcuts {
            if controller.shortcutTool != nil {
                let afterSlash = row.detail.range(of: " / ").map { String(row.detail[$0.upperBound...]) } ?? row.group
                return afterSlash.components(separatedBy: " · ").first ?? afterSlash
            }
            if row.detail.range(of: " / ") != nil {
                return "tool:\(row.group)"
            }
            return "group:\(row.group)"
        }
        return row.group
    }

    func sectionHeading(in rows: [QuickPanelDataRow], at index: Int) -> (title: String, context: String)? {
        let row = rows[index]
        let key = sectionKey(for: row)
        if index > 0 && sectionKey(for: rows[index - 1]) == key {
            return nil
        }
        let agentList = route == .agents && controller.sessionPage == nil && controller.workspacePath == nil
        let group = rows[index...].prefix { sectionKey(for: $0) == key }
        let count = agentList ? group.filter(\.isAgentOrRun).count : group.count
        if music {
            return (controller.music.selectedPlaylist?.name ?? "Tracks", "\(count) track\(count == 1 ? "" : "s")")
        }
        if route == .shortcuts {
            if controller.shortcutTool != nil {
                return (key, "")
            }
            if let slashRange = row.detail.range(of: " / ") {
                let toolName = String(row.detail[..<slashRange.lowerBound])
                return (toolName, "\(count) match\(count == 1 ? "" : "es")")
            }
            return (row.group, "")
        }
        if route == .attention {
            if row.id == "attention-status" { return (row.group, "") }
            return (row.group, row.group == "Not reporting" ? "\(count)" : "\(count) waiting")
        }
        if agentList {
            guard count > 0 else { return (row.group, "") }
            let unit = row.group == "Agents" ? "session" : "run"
            return (row.group, "\(count) \(unit)\(count == 1 ? "" : "s")")
        }
        return (row.group, count > 0 ? "\(count)" : "")
    }

    private func effectiveDotStatus(for row: QuickPanelDataRow) -> String {
        if route == .attention {
            if row.id == "attention-status" { return "idle" }
            if row.status == "not reporting" { return "unknown" }
            return row.status.isEmpty ? "attention" : row.status
        }
        if !row.status.isEmpty { return row.status }
        if route == .agents || row.group == "Agents" { return "unknown" }
        return ""
    }

    private func selectionHint(for row: QuickPanelDataRow) -> String? {
        if route == .attention {
            if controller.attentionIdentities[row.id] != nil {
                return "↵ jump · ⌘⌫ dismiss"
            }
            return row.action != nil ? "↵ focus" : nil
        }
        if route == .agents {
            if row.remove != nil { return "↵ focus · ⌘⌫ stop" }
            return row.action != nil ? "↵ focus" : nil
        }
        if row.id.hasPrefix("agent-session:") {
            return "↵ inspect · ⌘↵ go"
        }
        if route == .home && !row.path.isEmpty && controller.workspacePath == nil {
            return "↵ open · ⌘↵ go"
        }
        if row.remove != nil {
            return "↵ open · ⌘⌫ close"
        }
        if row.action != nil || row.nativeRunID != nil {
            return "↵ open"
        }
        return nil
    }

    func badgeTint(for row: QuickPanelDataRow, hasAttention: Bool) -> Color {
        if hasAttention || row.status == "attention" { return Ink.coral }
        if row.status == "running" || row.status == "busy" || row.status == "active" { return Ink.cyan }
        if row.status == "stale" { return Ink.gold }
        return Ink.footer
    }

    private var emptyMessage: String {
        if route == .calendar {
            switch controller.calendarSnapshot {
            case nil: return "Loading calendar…"
            case .access: return "Calendar access unavailable. See Preview for its status."
            case .agenda: return "No events today. See the next event in Preview."
            }
        }
        if route == .music {
            if controller.musicLoading { return "Loading Music library…" }
            return controller.music.errorMessage
                ?? (controller.music.library == nil
                    ? "Music library unavailable" : "No songs in this playlist")
        }
        if case .ready = controller.dataProvider.refreshState { return "Nothing here yet. ⌘R to refresh." }
        return "Loading source results…"
    }
}
