import AppKit
import DailyCore
import SwiftUI

/// The repositories the project note links to, and the checkouts added on this Mac. Each path is shown whole in
/// monospace, selectable, with Reveal in Finder and Copy path. "Add checkout…" picks a folder with the system
/// open panel; adding or removing a checkout changes only the app's `associations.json`, through
/// `ProjectsStore`, and never the project note or the repository.
struct ProjectRepositoriesPanel: View {
    let detail: ProjectDetail

    @EnvironmentObject private var projects: ProjectsStore
    @State private var message: String?

    var body: some View {
        Panel("Repositories", variant: .subpanel) {
            Button("Add checkout…", action: chooseCheckout)
                .buttonStyle(.workspace(.secondary, size: .small))
                .disabled(!projects.canEditAssociations)
                .help("Choose a checkout folder for this project. Only the app's associations.json changes.")
        } content: {
            associationNotice
            let references = detail.hub.repositories
            let checkouts = detail.association?.checkouts ?? []
            if references.isEmpty, checkouts.isEmpty {
                Text("The project note links no repository, and no checkout was added on this Mac.")
                    .textRole(.bodySmall, lineBox: false)
                    .foregroundStyle(Theme.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(references.enumerated()), id: \.offset) { index, reference in
                        if index > 0 { Divider() }
                        PathRow(
                            path: reference.path, label: reference.label,
                            origin: "Linked in the project note, line \(reference.line)")
                    }
                    ForEach(Array(checkouts.enumerated()), id: \.element.path) { index, checkout in
                        if index > 0 || !references.isEmpty { Divider() }
                        PathRow(path: checkout.path, label: checkout.label, origin: "Added on this Mac") {
                            Button("Remove") { message = projects.removeCheckout(path: checkout.path) }
                                .buttonStyle(.workspace(.quiet, size: .small))
                                .disabled(!projects.canEditAssociations)
                                .help("Remove this checkout from the project. The folder is not touched.")
                                .accessibilityLabel(Text(verbatim: "Remove checkout \(checkout.path)"))
                        }
                    }
                }
            }
            if let message { ReasonNote(message, tone: .danger) }
        }
    }

    /// The system open panel, folders only, as a sheet on the window. The checkout is added to the project that
    /// was selected when the panel opened; if the selection changed meanwhile, nothing is added.
    private func chooseCheckout() {
        let slug = detail.hub.slug
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.prompt = "Add"
        panel.message = "Choose a checkout folder for \(detail.hub.title)."
        let github = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("github")
        if FileManager.default.fileExists(atPath: github.path) { panel.directoryURL = github }
        let finish: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let url = panel.url else { return }
            guard projects.selectedSlug == slug else {
                message = "The selected project changed, so no checkout was added. Choose the folder again."
                return
            }
            message = projects.addCheckout(path: url.path)
        }
        if let window = NSApp.keyWindow {
            panel.beginSheetModal(for: window, completionHandler: finish)
        } else {
            panel.begin(completionHandler: finish)
        }
    }

    @ViewBuilder private var associationNotice: some View {
        switch projects.associationsStatus {
        case .movedAside(let url):
            ReasonNote(
                "associations.json could not be read and was moved to \(url.path). Associations start empty.",
                tone: .attention, next: "Add the checkouts again, or restore them from the moved file.")
        case .readOnly(let version):
            ReasonNote(
                "associations.json was written by a newer version of Daily Workspace (format \(version)), so it is "
                    + "read-only here and never overwritten.",
                tone: .attention, next: "Update Daily Workspace to add or remove checkouts.")
        case .unreadable(let reason):
            ReasonNote(
                "associations.json could not be read, so it is not changed: \(reason)", tone: .danger,
                next: "Check that the file in ~/.config/daily-workspace can be read, then refresh.")
        case .notLoaded, .loaded:
            EmptyView()
        }
    }
}

/// One repository path: its label when it has one, the path whole in monospace with Reveal in Finder and Copy
/// path, then where it came from. Revealing reads the file system only.
struct PathRow<Extra: View>: View {
    let path: String
    var label: String?
    let origin: String
    @ViewBuilder var extra: Extra

    init(path: String, label: String?, origin: String, @ViewBuilder extra: () -> Extra) {
        self.path = path
        self.label = label
        self.origin = origin
        self.extra = extra()
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.s3) {
            VStack(alignment: .leading, spacing: Space.sHalf) {
                if let label, !label.isEmpty {
                    Text(verbatim: label).textRole(.bodyStrong, lineBox: false).foregroundStyle(Theme.ink)
                }
                PathText(path: path, url: URL(fileURLWithPath: path), name: "checkout")
                Text(origin).textRole(.caption, lineBox: false).foregroundStyle(Theme.inkMuted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            extra
        }
        .padding(.vertical, Space.s2)
    }
}

extension PathRow where Extra == EmptyView {
    init(path: String, label: String?, origin: String) {
        self.init(path: path, label: label, origin: origin) { EmptyView() }
    }
}

/// A path whole in monospace, selectable, followed by Reveal in Finder and Copy path. The path is the
/// accessibility value; a short note says when it was copied or is not on this Mac.
struct PathText: View {
    let path: String
    /// Where the path is on this Mac (a vault-relative path resolved against the vault).
    let url: URL?
    /// What the path names, for the buttons' accessibility labels ("project note", "checkout").
    var name = "path"

    @State private var notice: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.s2) {
            Text(verbatim: path)
                .font(TextRole.mono.font)
                .foregroundStyle(Theme.ink)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .layoutPriority(1)
                .accessibilityLabel(Text(name.prefix(1).uppercased() + name.dropFirst()))
                .accessibilityValue(Text(verbatim: path))
            HStack(spacing: Space.s1) {
                if let url {
                    Button {
                        notice = PathActions.reveal(url) ? nil : "Not found on this Mac."
                    } label: {
                        Label("Reveal in Finder", systemImage: "folder")
                    }
                    .help("Reveal in Finder")
                    .accessibilityLabel("Reveal \(name) in Finder")
                }
                Button {
                    PathActions.copy(path)
                    notice = "Copied."
                } label: {
                    Label("Copy path", systemImage: "doc.on.doc")
                }
                .help("Copy path")
                .accessibilityLabel("Copy \(name) path")
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .controlSize(.small)
            .foregroundStyle(Theme.inkMuted)
            if let notice {
                Text(notice).textRole(.caption, lineBox: false).foregroundStyle(Theme.inkMuted)
            }
        }
    }
}

/// Reveal in Finder and Copy path. Revealing only reads the file system; copying puts the path as shown on the
/// pasteboard, never a retyped one.
enum PathActions {
    /// Selects the item in a Finder window. False when it is not on this Mac.
    @MainActor
    static func reveal(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path)
            && NSWorkspace.shared.selectFile(url.path, inFileViewerRootedAtPath: "")
    }

    @MainActor
    static func copy(_ path: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(path, forType: .string)
    }
}
