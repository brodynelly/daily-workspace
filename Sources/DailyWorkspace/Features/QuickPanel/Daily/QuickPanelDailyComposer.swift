import SwiftUI

/// The Daily composer under the notes: two resting actions, the line or fleeting-note form, then the exact-text
/// review that saves only on `y` or Return (`QuickPanelDaily` owns the save path; this view only presents it).
@MainActor
struct QuickPanelDailyComposer: View {
    @ObservedObject var controller: QuickPanelController
    @ObservedObject var daily: QuickPanelDaily
    @FocusState private var focus: Field?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private typealias Ink = QuickPanelPascalSkin.Ink

    private enum Field { case title, body }

    /// Label column width, so fields and the section picker line up.
    private static let labelWidth: CGFloat = 44

    var body: some View {
        if let review = daily.review {
            reviewBox(review)
        } else if let destination = daily.composing {
            composingBox(destination)
        } else {
            idleActions
        }
    }

    /// A card holding the composer or the review: `pane` ground, active hairline, 10 pt corners.
    private func card(@ViewBuilder _ content: () -> some View) -> some View {
        content()
            .padding(PascalMetrics.paneInsets)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .background(
                RoundedRectangle(cornerRadius: PascalMetrics.cardCornerRadius, style: .continuous)
                    .fill(Ink.pane)
            )
            .overlay(
                RoundedRectangle(cornerRadius: PascalMetrics.cardCornerRadius, style: .continuous)
                    .strokeBorder(Ink.activeRule, lineWidth: 0.5)
            )
    }

    private func cardHeader(_ symbol: String, _ title: String, trailing: String = "") -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: symbol)
                .panelIcon(.small)
                .foregroundStyle(Ink.secondary)
                .accessibilityHidden(true)
            Text(title)
                .panelText(.headline)
                .foregroundStyle(Ink.title)
                .layoutPriority(1)
            Spacer(minLength: 8)
            if !trailing.isEmpty {
                Text(trailing)
                    .panelText(.callout)
                    .foregroundStyle(Ink.secondary)
                    .truncationMode(.middle)
            }
        }
        .lineLimit(1)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private func reviewBox(_ review: QuickPanelDaily.Review) -> some View {
        card {
            VStack(alignment: .leading, spacing: 8) {
                cardHeader("checklist", "Review · \(review.destination.title)", trailing: review.note)
                // The exact path, whole: every save shows where it writes (never shortened).
                Text(verbatim: review.path)
                    .panelText(.code)
                    .foregroundStyle(Ink.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(QuickPanelDailyView.lines(review.added)) { line in
                            Text(verbatim: "+ \(line.text)")
                                .panelText(.code)
                                .foregroundStyle(Ink.cyan)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                }
                .frame(maxHeight: .infinity)
                .background(
                    RoundedRectangle(cornerRadius: PascalMetrics.controlCornerRadius, style: .continuous)
                        .fill(Ink.cyanSoft.opacity(0.5))
                )
                HStack(spacing: 8) {
                    reviewButton("Save", key: "y", accent: true) { controller.confirmDailyReview() }
                    reviewButton("Edit", key: "n") { daily.cancel() }
                    Text("y or ↵ saves exactly this · n or esc goes back to editing")
                        .panelText(.caption)
                        .foregroundStyle(Ink.notice)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 0)
                }
            }
        }
        .frame(height: 184)
    }

    private func composingBox(_ destination: QuickPanelDaily.Destination) -> some View {
        card {
            VStack(alignment: .leading, spacing: 10) {
                cardHeader(destination == .fleeting ? "square.and.pencil" : "plus", destination.title)
                if destination == .fleeting {
                    field("Title", text: $daily.title, field: .title, vertical: false)
                } else if let section = daily.section {
                    HStack(alignment: .center, spacing: 8) {
                        label("Under")
                        Button {
                            daily.cycleSection()
                        } label: {
                            HStack(spacing: 4) {
                                Text(verbatim: section == QuickPanelDaily.endOfNote ? section : "## \(section)")
                                    .panelText(.tag)
                                Image(systemName: "chevron.up.chevron.down")
                                    .panelIcon(.micro)
                            }
                            .foregroundStyle(Ink.cyan)
                            .lineLimit(1)
                            .padding(.horizontal, 7)
                            .frame(height: PascalMetrics.tagHeight + 4)
                            .background(
                                RoundedRectangle(cornerRadius: PascalMetrics.tagCornerRadius, style: .continuous)
                                    .fill(Ink.cyanSoft)
                            )
                            .fixedSize()
                        }
                        .buttonStyle(.plain)
                        .help("Click or press Tab to change section")
                        .accessibilityLabel("Section \(section)")
                        QuickPanelKeyCaps(keys: "⇥", label: "changes · \(daily.sections.count) places")
                        Spacer(minLength: 0)
                    }
                }
                field(destination == .fleeting ? "Note" : "Line", text: $daily.body, field: .body, vertical: true)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .onAppear(perform: syncFocus)
        .onChange(of: daily.composing) { _, _ in syncFocus() }
        .onChange(of: daily.editingTitle) { _, _ in syncFocus() }
        .onChange(of: focus) { _, newFocus in
            guard let newFocus else { return }
            if controller.focusedPane == "command" { controller.focusedPane = "document" }
            if daily.composing == .fleeting {
                let isTitle = newFocus == .title
                if daily.editingTitle != isTitle { daily.editingTitle = isTitle }
            }
        }
    }

    /// The resting composer: the two ways to write, as quiet buttons with their keys.
    private var idleActions: some View {
        HStack(spacing: 8) {
            QuickPanelDailyActionButton(
                symbol: "plus", title: "Add to today's note", detail: "tab picks section", key: "a"
            ) {
                if controller.focusedPane == "command" { controller.focusedPane = "document" }
                daily.begin(.today)
            }
            QuickPanelDailyActionButton(
                symbol: "square.and.pencil", title: "New fleeting note in 00-inbox", detail: "", key: "f"
            ) {
                if controller.focusedPane == "command" { controller.focusedPane = "document" }
                daily.begin(.fleeting)
            }
            Spacer(minLength: 0)
        }
    }

    private func reviewButton(
        _ title: String, key: String, accent: Bool = false, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(title)
                .panelText(.callout, weight: .medium)
                .foregroundStyle(accent ? Ink.title : Ink.footer)
                .padding(.horizontal, 12)
                .frame(height: PascalMetrics.controlSize)
                .background(
                    RoundedRectangle(cornerRadius: PascalMetrics.controlCornerRadius, style: .continuous)
                        .fill(accent ? Ink.activePill : Ink.header)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: PascalMetrics.controlCornerRadius, style: .continuous)
                        .strokeBorder(accent ? Ink.activeRule : Ink.subtleRule, lineWidth: 0.5)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("\(title) (\(key))")
    }

    private func label(_ text: String) -> some View {
        Text(text)
            .panelText(.callout)
            .foregroundStyle(Ink.secondary)
            .frame(width: Self.labelWidth, alignment: .trailing)
    }

    private func field(_ name: String, text: Binding<String>, field: Field, vertical: Bool) -> some View {
        let focused = focus == field
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            label(name)
            TextField(name, text: text, axis: vertical ? .vertical : .horizontal)
                .textFieldStyle(.plain)
                .panelText(.body)
                .foregroundStyle(Ink.primary)
                .lineLimit(vertical ? 1...4 : 1...1)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: PascalMetrics.controlCornerRadius, style: .continuous)
                        .fill(Ink.hover)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: PascalMetrics.controlCornerRadius, style: .continuous)
                        .strokeBorder(focused ? Ink.activeRule : Ink.subtleRule, lineWidth: focused ? 1 : 0.5)
                )
                .animation(reduceMotion ? nil : PascalMetrics.motion, value: focused)
                .focused($focus, equals: field)
                .accessibilityLabel(name)
        }
    }

    private func syncFocus() {
        if controller.focusedPane == "command" { controller.focusedPane = "document" }
        let wanted: Field = daily.composing == .fleeting && daily.editingTitle ? .title : .body
        DispatchQueue.main.async { focus = wanted }
    }
}

/// One resting composer action: symbol, title, a quieter hint and its key cap, on a hover ground.
private struct QuickPanelDailyActionButton: View {
    let symbol: String
    let title: String
    let detail: String
    let key: String
    let action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false
    private typealias Ink = QuickPanelPascalSkin.Ink

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: symbol)
                    .panelIcon(.small)
                    .foregroundStyle(Ink.secondary)
                Text(title)
                    .panelText(.callout)
                    .foregroundStyle(hovered ? Ink.title : Ink.primary)
                if !detail.isEmpty {
                    Text(detail)
                        .panelText(.callout)
                        .foregroundStyle(Ink.tertiary)
                }
                QuickPanelKeyCaps(keys: key)
            }
            .lineLimit(1)
            .padding(.leading, 10)
            .padding(.trailing, 6)
            .frame(height: 30)
            .background(
                RoundedRectangle(cornerRadius: PascalMetrics.controlCornerRadius, style: .continuous)
                    .fill(hovered ? Ink.hover : Ink.pane)
            )
            .overlay(
                RoundedRectangle(cornerRadius: PascalMetrics.controlCornerRadius, style: .continuous)
                    .strokeBorder(Ink.subtleRule, lineWidth: 0.5)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .animation(reduceMotion ? nil : PascalMetrics.motion, value: hovered)
        .accessibilityLabel("\(title), \(key)")
    }
}
