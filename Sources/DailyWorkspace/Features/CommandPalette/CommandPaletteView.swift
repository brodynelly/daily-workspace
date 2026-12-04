import SwiftUI

/// The palette's results: the matching commands in registry order, grouped into "Go to" (every screen) and
/// "Actions". Each row keeps its index in the flat list, which ↑/↓ move through and ↩ runs.
struct PaletteSection: Identifiable, Equatable {
    struct Row: Equatable {
        let index: Int
        let command: AppCommand
    }

    let title: String
    let rows: [Row]
    var id: String { title }

    /// The enabled commands whose palette title contains `query` (all of them when it is empty), in registry order.
    static func matching(
        _ query: String, in commands: [AppCommand] = AppCommand.paletteCommands, isEnabled: (AppCommand) -> Bool
    ) -> [AppCommand] {
        commands.filter { command in
            isEnabled(command) && (query.isEmpty || command.paletteTitle.localizedCaseInsensitiveContains(query))
        }
    }

    /// `commands` grouped for display, empty groups left out.
    static func sections(for commands: [AppCommand]) -> [PaletteSection] {
        let indexed = commands.enumerated().map { Row(index: $0.offset, command: $0.element) }
        let screens = indexed.filter { if case .go = $0.command { return true } else { return false } }
        let actions = indexed.filter { if case .go = $0.command { return false } else { return true } }
        return [PaletteSection(title: "Go to", rows: screens), PaletteSection(title: "Actions", rows: actions)]
            .filter { !$0.rows.isEmpty }
    }
}

/// ⌘K palette over the command registry, laid out like Spotlight: a large search field, the matching commands
/// in a native list under "Go to" and "Actions" headers with each shortcut trailing as a menu writes it, and the
/// keys in a quiet line at the bottom. ↑↓ move, ↩ runs, esc closes; the pointer selects on hover and runs on
/// click.
struct CommandPaletteView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var document: NoteDocument
    @EnvironmentObject private var preferences: Preferences
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openWindow) private var openWindow
    @State private var query = ""
    @State private var selection = 0
    @FocusState private var searchFocused: Bool

    private var runner: CommandRunner {
        CommandRunner(model: model, openWindow: openWindow)
    }

    /// The matching commands in registry order: every screen first, then the actions.
    private var commands: [AppCommand] {
        let runner = runner
        return PaletteSection.matching(query, isEnabled: runner.isEnabled)
    }

    static let width: CGFloat = 640
    static let height: CGFloat = 460

    var body: some View {
        VStack(spacing: 0) {
            searchField
            Divider()
            results
            Divider()
            hint
        }
        .frame(width: Self.width, height: Self.height)
        .background(Theme.surfaceOverlay)
        .presentationBackground(Theme.surfaceOverlay)
        .onAppear { searchFocused = true }
        .onChange(of: query) { _, _ in selection = 0 }
        .onExitCommand { dismiss() }
    }

    private var searchField: some View {
        HStack(spacing: Space.s3) {
            Image(systemName: "magnifyingglass")
                .iconRole(.leading)
                .foregroundStyle(Theme.inkMuted)
                .accessibilityHidden(true)
            TextField("Search commands", text: $query, prompt: Text("Go to a screen or run a command"))
                .textFieldStyle(.plain)
                .iconRole(.leading)
                .foregroundStyle(Theme.ink)
                .focused($searchFocused)
                .onSubmit(runSelection)
                .onKeyPress(.downArrow) {
                    move(by: 1)
                    return .handled
                }
                .onKeyPress(.upArrow) {
                    move(by: -1)
                    return .handled
                }
                .onKeyPress(.escape) {
                    dismiss()
                    return .handled
                }
        }
        .padding(.horizontal, Space.s4)
        .frame(height: 52)
    }

    private var results: some View {
        let commands = commands
        return ScrollViewReader { proxy in
            List {
                ForEach(PaletteSection.sections(for: commands)) { group in
                    Section {
                        ForEach(group.rows, id: \.command.id) { row in
                            PaletteRow(command: row.command, selected: selection == row.index) {
                                execute(row.command)
                            }
                            .id(row.index)
                            .onHover { if $0 { selection = row.index } }
                            .listRowInsets(EdgeInsets(top: 0, leading: Space.s2, bottom: 0, trailing: Space.s2))
                            .listRowSeparator(.hidden)
                        }
                    } header: {
                        Text(group.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Theme.inkMuted)
                            .padding(.leading, Space.s2Half)
                            .accessibilityAddTraits(.isHeader)
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .environment(\.defaultMinListRowHeight, Metrics.controlLg)
            .overlay(alignment: .topLeading) {
                if commands.isEmpty {
                    EmptyState(
                        "No matching commands", description: "Try a screen name, such as Notes, or an action.",
                        systemImage: "magnifyingglass"
                    )
                    .padding(.horizontal, Space.s4)
                    .padding(.top, Space.s2)
                }
            }
            .onChange(of: selection) { _, value in proxy.scrollTo(value) }
        }
    }

    private var hint: some View {
        HStack(spacing: Space.s4) {
            keyHint("↑↓", "Move")
            keyHint("↩", "Run")
            keyHint("esc", "Close")
            Spacer(minLength: 0)
        }
        .font(TextRole.caption.font)
        .foregroundStyle(Theme.inkMuted)
        .padding(.horizontal, Space.s4)
        .padding(.vertical, Space.s2)
    }

    private func keyHint(_ keys: String, _ action: String) -> some View {
        HStack(spacing: Space.s1) {
            Text(verbatim: keys).fontWeight(.semibold)
            Text(action)
        }
        .accessibilityElement(children: .combine)
    }

    private func move(by step: Int) {
        guard !commands.isEmpty else { return }
        selection = min(max(0, selection + step), commands.count - 1)
    }

    private func runSelection() {
        if commands.indices.contains(selection) { execute(commands[selection]) }
    }

    private func execute(_ command: AppCommand) {
        let runner = runner
        dismiss()
        // Let the palette finish dismissing before another sheet or panel opens.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { runner.run(command) }
    }
}

/// One command: its symbol, its title, and its shortcut trailing as menus write it. The selected row (by the keys
/// or the pointer) is filled with the accent, as Spotlight and menus highlight theirs.
private struct PaletteRow: View {
    @EnvironmentObject private var preferences: Preferences
    let command: AppCommand
    let selected: Bool
    let action: () -> Void

    var body: some View {
        let shortcut = command.configuredLabel(using: preferences)
        Button(action: action) {
            HStack(spacing: Space.s3) {
                Image(systemName: command.symbol)
                    .iconRole(.inline)
                    .foregroundStyle(selected ? Theme.inkOnAccent : Theme.inkMuted)
                    .frame(width: Space.s5)
                    .accessibilityHidden(true)
                Text(rowTitle)
                    .font(TextRole.body.font)
                    .foregroundStyle(selected ? Theme.inkOnAccent : Theme.ink)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if !shortcut.isEmpty {
                    Text(verbatim: shortcut)
                        .font(TextRole.body.font)
                        .foregroundStyle(selected ? Theme.inkOnAccent.opacity(0.85) : Theme.inkMuted)
                        .fixedSize()
                }
            }
            .padding(.horizontal, Space.s2Half)
            .frame(minHeight: Metrics.controlLg)
            .background(
                RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                    .fill(selected ? Theme.accent : .clear)
            )
            .contentShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(command.paletteTitle)
        .accessibilityValue(shortcut)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// Under the "Go to" heading a screen reads by its name alone.
    private var rowTitle: String {
        if case .go(let section) = command { return section.title }
        return command.title
    }
}
