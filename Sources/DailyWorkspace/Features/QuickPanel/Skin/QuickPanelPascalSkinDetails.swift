import SwiftUI

extension QuickPanelPascalSkin {
    /// Width of the leading status column. When any row in a list can show a status dot, every row in that list
    /// reserves it, so titles line up whether or not a row has a dot; a list without dots (shortcuts) drops it.
    static let rowLeadingColumn: CGFloat = 16

    func displayTitle(for row: QuickPanelDataRow) -> String {
        route == .attention && controller.attentionIdentities[row.id] != nil ? "! \(row.title)" : row.title
    }

    var playlistList: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: PascalMetrics.playlistSpacing) {
                ForEach(controller.music.library?.playlists ?? []) { playlist in
                    let active = playlist.id == controller.music.selectedPlaylistID
                    Button {
                        controller.selectPlaylistFromPointer(playlist.id)
                    } label: {
                        HStack(spacing: PascalMetrics.rowSpacing) {
                            leadingDot(active ? "running" : "")
                            Text(playlist.name)
                                .panelText(.body, weight: active ? .medium : nil)
                                .foregroundStyle(active ? Ink.title : Ink.primary)
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            Text("\(playlist.tracks.count)")
                                .panelText(.callout)
                                .monospacedDigit()
                                .foregroundStyle(Ink.tertiary)
                        }
                        .frame(height: PascalMetrics.playlistRowHeight)
                        .padding(.horizontal, PascalMetrics.rowPadding)
                        .pascalSelection(active, focused: controller.focusedPane == "playlists")
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .onGeometryChange(for: CGFloat.self) {
            $0.size.height
        } action: {
            controller.playlistViewportHeight = $0
        }
        .accessibilityLabel("Music playlists")
    }

    /// The result list. It adds no horizontal inset of its own: the page places it `listInset` from the panel edge,
    /// rows pad their content by `rowPadding`, and section labels use the same padding so they line up with rows.
    var documentTable: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    let rows = controller.rows
                    let dots = music || rows.contains { !effectiveDotStatus(for: $0).isEmpty }
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                        if let heading = sectionHeading(in: rows, at: index) {
                            QuickPanelSectionHeader(title: heading.title, context: heading.context)
                                .padding(.horizontal, PascalMetrics.rowPadding)
                                .padding(.top, index == 0 ? 0 : PascalMetrics.sectionSpacing)
                        }
                        resultRow(row, at: index, dots: dots)
                    }
                }
                .padding(.vertical, PascalMetrics.listInset)
            }
            .onGeometryChange(for: CGFloat.self) {
                $0.size.height
            } action: {
                controller.resultViewportHeight = $0
            }
            .onChange(of: controller.selectedIndex) { _, index in
                guard controller.rows.indices.contains(index) else { return }
                proxy.scrollTo(controller.rows[index].id)
            }
        }
        .overlay {
            if controller.rows.isEmpty { listEmptyView }
        }
        .accessibilityLabel("\(route.title) results")
    }

    private func resultRow(_ row: QuickPanelDataRow, at index: Int, dots: Bool) -> some View {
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
            rowContent(row, dots: dots)
        }
        .id(row.id)
        .help([row.title, row.detail, row.keys].filter { !$0.isEmpty }.joined(separator: " · "))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityLabel("\(displayTitle(for: row)), \(row.detail), \(row.group), \(row.status)")
    }

    @ViewBuilder
    private func rowContent(_ row: QuickPanelDataRow, dots: Bool) -> some View {
        if music {
            musicRowContent(row)
        } else if route == .shortcuts && isShortcutToolRow(row) {
            shortcutToolRowContent(row, dots: dots)
        } else if route == .shortcuts {
            shortcutEntryRowContent(row, dots: dots)
        } else {
            standardRowContent(row, dots: dots)
        }
    }

    // MARK: Rows
    //
    // Raycast's list row: a fixed leading column, the title in `.body`, a `.subtitle` beside it that truncates
    // first, then right-aligned accessories (key caps, plain `.callout` text, and a tinted tag only for a signal).
    // Key hints for the selected row live in the footer action bar, never in the row.

    private func musicRowContent(_ row: QuickPanelDataRow) -> some View {
        let trackID = row.id.split(separator: ":").last.map(String.init)
        let isPlaying = trackID != nil && controller.music.status?.playingTrackID == trackID
        let isShuffling = trackID != nil && controller.music.animationTrackID == trackID
        let dotState = isShuffling ? "attention" : (isPlaying ? "running" : "")
        let context = [row.musicArtist, row.musicAlbum].filter { !$0.isEmpty }.joined(separator: " · ")

        return HStack(spacing: PascalMetrics.rowSpacing) {
            leadingDot(dotState)
            Text(row.title)
                .panelText(.body, weight: isPlaying ? .medium : nil)
                .foregroundStyle(isPlaying ? Ink.cyan : Ink.primary)
                .lineLimit(1)
            if !context.isEmpty {
                rowSubtitle(context)
            }
            Spacer(minLength: 8)
            if !row.badge.isEmpty {
                accessoryText(row.badge, tint: Ink.tertiary)
                    .monospacedDigit()
            }
        }
    }

    private func shortcutToolRowContent(_ row: QuickPanelDataRow, dots: Bool) -> some View {
        HStack(spacing: PascalMetrics.rowSpacing) {
            leadingDot("", reserved: dots)
            Text(row.title)
                .panelText(.body)
                .foregroundStyle(Ink.primary)
                .lineLimit(1)
            if !row.detail.isEmpty {
                rowSubtitle(row.detail)
            }
            Spacer(minLength: 16)
            Image(systemName: "chevron.right")
                .panelIcon(.micro)
                .foregroundStyle(Ink.tertiary)
                .accessibilityHidden(true)
        }
    }

    private func shortcutEntryRowContent(_ row: QuickPanelDataRow, dots: Bool) -> some View {
        let context = shortcutNote(for: row)
        return HStack(spacing: PascalMetrics.rowSpacing) {
            leadingDot("", reserved: dots)
            Text(row.title)
                .panelText(.body)
                .foregroundStyle(Ink.primary)
                .lineLimit(1)
            if !context.isEmpty {
                rowSubtitle(context)
            }
            Spacer(minLength: 16)
            if !row.keys.isEmpty {
                QuickPanelKeyCaps(keys: row.keys)
            }
        }
    }

    private func standardRowContent(_ row: QuickPanelDataRow, dots: Bool) -> some View {
        let hasAttention = route == .attention && controller.attentionIdentities[row.id] != nil

        return HStack(spacing: PascalMetrics.rowSpacing) {
            leadingDot(effectiveDotStatus(for: row), reserved: dots)
            Text(row.title)
                .panelText(.body, weight: hasAttention ? .medium : nil)
                .foregroundStyle(hasAttention ? Ink.coral : Ink.primary)
                .lineLimit(1)
            if !row.detail.isEmpty {
                rowSubtitle(row.detail, middle: QuickPanelColumns.isPath(row.detail))
            }
            Spacer(minLength: 8)
            if !row.keys.isEmpty && row.keys != "↵" && !row.id.hasPrefix("agent:") {
                rowKeyCaps(row.keys)
            }
            statusAccessory(for: row, hasAttention: hasAttention)
        }
    }

    /// The fixed leading column: a status dot, or nothing, always the same width while the list reserves it.
    @ViewBuilder
    private func leadingDot(_ status: String, reserved: Bool = true) -> some View {
        if reserved {
            ZStack {
                if !status.isEmpty { QuickPanelStatusDot(status: status) }
            }
            .frame(width: Self.rowLeadingColumn)
            .accessibilityHidden(true)
        }
    }

    private func rowSubtitle(_ text: String, middle: Bool = false) -> some View {
        Text(text)
            .panelText(.subtitle)
            .foregroundStyle(Ink.secondary)
            .lineLimit(1)
            .truncationMode(middle ? .middle : .tail)
            .layoutPriority(-1)
    }

    private func accessoryText(_ text: String, tint: Color) -> some View {
        Text(text)
            .panelText(.callout)
            .foregroundStyle(tint)
            .lineLimit(1)
            .fixedSize()
    }

    /// The row's status or badge: a tinted tag only when it states a running, attention or stale status; quiet
    /// text for everything else. A badge that carries data (`3 tabs · current`) stays plain even on a running row,
    /// whose dot already shows the status.
    @ViewBuilder
    private func statusAccessory(for row: QuickPanelDataRow, hasAttention: Bool) -> some View {
        let text = row.badge.isEmpty ? row.status : row.badge
        let statesStatus =
            row.badge.isEmpty || hasAttention || row.badge.hasPrefix("needs you")
            || (!row.status.isEmpty && row.badge.lowercased().hasPrefix(row.status.lowercased()))
        if !text.isEmpty {
            if statesStatus, let signal = rowSignal(for: row, hasAttention: hasAttention) {
                QuickPanelBadgePill(text: text, tint: signal.tint, background: signal.ground)
            } else {
                // A bare status word (idle, ended) is quieter than a badge that carries data (counts, tabs, cost).
                accessoryText(text, tint: statesStatus ? Ink.tertiary : Ink.secondary)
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

    func sectionHeading(in rows: [QuickPanelDataRow], at index: Int) -> (title: String, context: String)? {
        let row = rows[index]
        let key = controller.resultSectionKey(for: row)
        if index > 0 && controller.resultSectionKey(for: rows[index - 1]) == key {
            return nil
        }
        let agentList = route == .agents && controller.sessionPage == nil && controller.workspacePath == nil
        let group = rows[index...].prefix { controller.resultSectionKey(for: $0) == key }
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

    /// The selected row's actions as key and label pairs (`↵ inspect · ⌘↵ go` → [↵ inspect, ⌘↵ go]), for the
    /// footer action bar. The first pair is the row's primary action.
    func actionHints(for row: QuickPanelDataRow) -> [QuickPanelActionHint] {
        guard let hint = selectionHint(for: row) else { return [] }
        return hint.components(separatedBy: " · ").compactMap { part in
            let pieces = part.split(separator: " ", maxSplits: 1).map(String.init)
            guard pieces.count == 2 else { return nil }
            return QuickPanelActionHint(keys: pieces[0], label: pieces[1])
        }
    }

    private func selectionHint(for row: QuickPanelDataRow) -> String? {
        if music {
            return "↵ play"
        }
        if route == .attention {
            if controller.attentionIdentities[row.id] != nil {
                return "↵ jump · ⌘⌫ dismiss"
            }
            return row.action != nil ? "↵ focus" : nil
        }
        // Inside a shortcut tool, Return only shows the entry's keys in a toast; there is nothing to open.
        if route == .shortcuts && controller.shortcutTool != nil {
            return nil
        }
        // Return opens the session board (`openSessionBoardIfSession`) on every route; ⌘↵ goes to the session.
        if row.id.hasPrefix(QuickPanelController.sessionRowPrefix) && controller.sessionPage == nil
            && controller.workspacePath == nil
        {
            return row.remove != nil ? "↵ inspect · ⌘↵ go · ⌘⌫ stop" : "↵ inspect · ⌘↵ go"
        }
        if route == .agents {
            if row.remove != nil { return "↵ focus · ⌘⌫ stop" }
            return row.action != nil ? "↵ focus" : nil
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

    /// The signal colour of a row's status tag; quiet `footer` text for a status without a signal.
    func badgeTint(for row: QuickPanelDataRow, hasAttention: Bool) -> Color {
        rowSignal(for: row, hasAttention: hasAttention)?.tint ?? Ink.footer
    }

    /// The soft ground behind a row's status tag (`header` for a status without a signal).
    func badgeGround(for row: QuickPanelDataRow, hasAttention: Bool) -> Color {
        rowSignal(for: row, hasAttention: hasAttention)?.ground ?? Ink.header
    }

    private func rowSignal(for row: QuickPanelDataRow, hasAttention: Bool) -> QuickPanelRowSignal? {
        hasAttention ? .attention : QuickPanelRowSignal(status: row.status)
    }
}

/// One action a row offers, as shown in the footer action bar: `Inspect ↵`.
struct QuickPanelActionHint: Hashable {
    let keys: String
    let label: String
}
