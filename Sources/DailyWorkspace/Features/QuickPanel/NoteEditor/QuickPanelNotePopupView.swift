import AppKit
import SwiftUI

/// The note popup, Raycast Notes style: the note kind's badge over a centred title and the note's location, on a
/// soft wash of the kind's colour (`QuickPanelNoteMode`), small icon buttons at the top corners, the live-styled Markdown body, and a bottom toolbar of format buttons with the counts and save phase.
/// The `/` menu, the ⌘K actions panel and the close ask sit over it and fade in and out.
struct QuickPanelNotePopupView: View {
    @ObservedObject var editor: QuickPanelNoteEditor
    @ObservedObject var document: QuickPanelNoteDocument
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Height of the title block at the top.
    static let headerHeight: CGFloat = 80

    private var mode: QuickPanelNoteMode { QuickPanelNoteMode(document.kind) }

    var body: some View {
        VStack(spacing: 0) {
            header
            QuickPanelNoteTextBody(editor: editor)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            QuickPanelHairline()
            toolbar
        }
        .background(PascalInk.overlay)
        .overlay { QuickPanelNoteSlashMenu(editor: editor) }
        .overlay {
            if editor.actionsVisible {
                QuickPanelNoteActionsPanel(editor: editor).transition(.opacity)
            }
        }
        .overlay {
            if let pending = editor.pending {
                QuickPanelNoteCloseAsk(editor: editor, document: document, pending: pending).transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : PascalMetrics.motion, value: editor.actionsVisible)
        .animation(reduceMotion ? nil : PascalMetrics.motion, value: editor.pending != nil)
        .environment(\.colorScheme, .dark)
    }

    // MARK: Header

    private var header: some View {
        ZStack {
            VStack(spacing: 3) {
                QuickPanelNoteModeBadge(mode: mode)
                    .padding(.bottom, 2)
                title
                Text(document.location)
                    .panelText(.codeSmall)
                    .foregroundStyle(PascalInk.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(document.location)
                    .accessibilityLabel("Location: \(document.location)")
            }
            .padding(.horizontal, 3 * PascalMetrics.controlSize + 2 * PascalMetrics.edgeInset)
            HStack(spacing: 6) {
                QuickPanelCircleButton(systemName: "xmark", label: "Close (esc)") { editor.requestClose() }
                Spacer(minLength: 0)
                QuickPanelCircleButton(systemName: "doc.on.doc", label: "Copy Note (⇧⌘C)") { editor.copyNote() }
                QuickPanelCircleButton(systemName: "command", label: "Actions (⌘K)") { editor.toggleActions() }
            }
            .padding(.horizontal, PascalMetrics.edgeInset - 4)
        }
        .frame(height: Self.headerHeight)
        .background {
            LinearGradient(colors: [mode.tint.opacity(0.14), .clear], startPoint: .top, endPoint: .bottom)
        }
        .overlay(alignment: .top) { mode.tint.frame(height: 2).accessibilityHidden(true) }
    }

    @ViewBuilder private var title: some View {
        if document.titleIsEditable {
            TextField(
                "", text: $document.title,
                prompt: Text(document.titlePlaceholder).foregroundStyle(PascalInk.tertiary)
            )
            .textFieldStyle(.plain)
            .multilineTextAlignment(.center)
            .panelText(.headline)
            .foregroundStyle(PascalInk.title)
            .onSubmit { editor.focusBody() }
            .accessibilityLabel("Title")
        } else {
            Text(document.title.isEmpty ? document.titlePlaceholder : document.title)
                .panelText(.headline)
                .foregroundStyle(document.title.isEmpty ? PascalInk.tertiary : PascalInk.title)
                .lineLimit(1)
                .truncationMode(.tail)
                .help(document.title)
        }
    }

    // MARK: Toolbar

    private var toolbar: some View {
        let phase = QuickPanelNotePhaseLabel.label(
            phase: document.phase, isDirty: document.isDirty, isNew: document.isNew)
        let status = editor.flash ?? (phase.text.isEmpty && !document.isDirty ? mode.hint : phase.text)
        return HStack(spacing: 2) {
            ForEach(QuickPanelNoteTool.allCases) { tool in
                QuickPanelNoteToolButton(tool: tool) { editor.perform(tool) }
            }
            Spacer(minLength: 12)
            Text(editor.counts.label)
                .panelText(.caption)
                .foregroundStyle(PascalInk.tertiary)
                .lineLimit(1)
                .fixedSize()
            if !status.isEmpty {
                Text("·")
                    .panelText(.caption)
                    .foregroundStyle(PascalInk.tertiary)
                    .accessibilityHidden(true)
                Text(status)
                    .panelText(.caption, weight: phase.isError && editor.flash == nil ? .medium : nil)
                    .foregroundStyle(phase.isError && editor.flash == nil ? PascalInk.coral : PascalInk.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .help(status)
                    .accessibilityLabel("Status: \(status)")
            }
        }
        .padding(.leading, PascalMetrics.listInset)
        .padding(.trailing, PascalMetrics.edgeInset)
        .frame(height: PascalMetrics.footerHeight)
        .background(PascalInk.footerBar)
    }
}

/// A quiet toolbar button: an SF Symbol (or "H" for headings) that lights up on hover.
private struct QuickPanelNoteToolButton: View {
    let tool: QuickPanelNoteTool
    let action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Group {
                if let symbol = tool.symbol {
                    Image(systemName: symbol).panelIcon(.inline)
                } else {
                    Text("H").panelText(.headline)
                }
            }
            .foregroundStyle(hovered ? PascalInk.title : PascalInk.secondary)
            .frame(width: PascalMetrics.controlSize + 4, height: PascalMetrics.controlSize + 4)
            .background(
                RoundedRectangle(cornerRadius: PascalMetrics.controlCornerRadius, style: .continuous)
                    .fill(hovered ? PascalInk.hover : .clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .animation(reduceMotion ? nil : PascalMetrics.motion, value: hovered)
        .help(tool.keys.isEmpty ? tool.title : "\(tool.title) (\(tool.keys))")
        .accessibilityLabel(tool.title)
    }
}
