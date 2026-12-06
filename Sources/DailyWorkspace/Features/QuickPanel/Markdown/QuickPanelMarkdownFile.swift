import DailyCore
import Darwin
import Foundation

/// A Markdown file shown rendered in the Files route's detail pane. The read is read-only, off the main actor and
/// decided in an order that never reads refused content: an absolute path; when the file lies in the selected
/// vault (as written, or with symbolic links resolved), the vault's exclusion policy (`VaultScope.standard`) and
/// read policy (`VaultReadPolicy`); then a regular file of at most `maxBytes`, whose open descriptor's real path
/// passes the same policy again, decoded by `NoteVault.decode` (UTF-8 that re-encodes to exactly the bytes read).
/// File text is never logged.
enum QuickPanelMarkdownFile {
    static let maxBytes = 256 * 1024
    static let extensions: Set<String> = ["md", "markdown"]

    enum State: Equatable, Sendable {
        case loading
        case text(String)
        case empty
        case tooLarge(bytes: Int)
        case notUTF8
        /// In the selected vault but outside what it lets the app read. The reason names the rule, never content.
        case excluded(String)
        case unreadable(String)
    }

    struct Read: Equatable, Sendable {
        let state: State
        /// The file's modification date when its content was read; nil for a refusal.
        let modified: Date?
    }

    static func isMarkdown(_ path: String) -> Bool {
        extensions.contains((path as NSString).pathExtension.lowercased())
    }

    /// The path to render for a selected row: a file row (`openFile`) whose name ends in `.md` or `.markdown`.
    static func path(of row: QuickPanelDataRow) -> String? {
        guard case .openFile(let path) = row.action, isMarkdown(path) else { return nil }
        return path
    }

    static func read(path: String, vaultRoot: URL?) -> Read {
        load(path: path, vaultRoot: vaultRoot, cached: nil)
    }

    /// Daily previews must stay in the selected vault, even if the opened file has moved.
    static func readVaultNote(path: String, root: URL) -> State {
        do {
            let allowed = try VaultReadPolicy.resolve(path, root: root, scope: .standard)
            return contents(of: allowed.url, vaultRoot: root, requiresVaultContainment: true)
        } catch {
            return .unreadable(error.localizedDescription)
        }
    }

    /// Checks and reads `path`. `cached` stands when the policy still allows the file and its modification date
    /// has not changed.
    static func load(path: String, vaultRoot: URL?, cached: Read?) -> Read {
        let expanded = (path as NSString).expandingTildeInPath
        guard expanded.hasPrefix("/") else {
            return Read(state: .unreadable("The path is not absolute."), modified: nil)
        }
        let url = URL(fileURLWithPath: expanded).standardized
        if let vaultRoot, let reason = vaultRefusal(url, vaultRoot: vaultRoot) {
            return Read(state: .excluded(reason), modified: nil)
        }
        let resolved = url.resolvingSymlinksInPath()
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: resolved.path) else {
            return Read(state: .unreadable("It could not be found or opened."), modified: nil)
        }
        guard attributes[.type] as? FileAttributeType == .typeRegular else {
            return Read(state: .unreadable("It is not a regular file."), modified: nil)
        }
        let size = (attributes[.size] as? NSNumber)?.intValue ?? 0
        guard size <= maxBytes else { return Read(state: .tooLarge(bytes: size), modified: nil) }
        let modified = attributes[.modificationDate] as? Date
        if let cached, cached.modified != nil, cached.modified == modified { return cached }
        let state = contents(of: resolved, vaultRoot: vaultRoot)
        let settled = state == .notUTF8 || state == .empty || isText(state)
        return Read(state: state, modified: settled ? modified : nil)
    }

    /// Why the vault's policy refuses `url`, when `url` lies in the vault: as written (so a symbolic link or nested
    /// repository on the way is refused), with its folder resolved (a link named like a note), or fully resolved.
    static func vaultRefusal(_ url: URL, vaultRoot: URL) -> String? {
        let vault = NoteVault(root: vaultRoot)
        let roots = [vault.root.path, vaultRoot.standardized.path] + [realPath(vaultRoot.path)].compactMap { $0 }
        let folder = url.deletingLastPathComponent().resolvingSymlinksInPath()
        let parent = folder.appendingPathComponent(url.lastPathComponent)
        let candidates = [url.path, parent.path, url.resolvingSymlinksInPath().path]
        for path in candidates {
            guard let root = roots.first(where: { path.hasPrefix($0 + "/") }) else { continue }
            let relative = String(path.dropFirst(root.count + 1))
            if let exclusion = VaultScope.standard.exclusion(forPath: relative, isDirectory: false)
                ?? VaultReadPolicy.fileSystemExclusion(relative, root: vault.root)
            {
                return VaultReadPolicy.describe(exclusion)
            }
            guard (try? VaultReadPolicy.resolve(relative, root: vault.root, scope: .standard)) != nil else {
                return "outside what the vault allows"
            }
        }
        return nil
    }

    /// The path with every symbolic link resolved, `/private` kept (unlike `resolvingSymlinksInPath`).
    private static func realPath(_ path: String) -> String? {
        guard let resolved = realpath(path, nil) else { return nil }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    /// The path the open descriptor refers to now, from the file system rather than from the path that was opened.
    private static func openedPath(_ descriptor: Int32) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        guard fcntl(descriptor, F_GETPATH, &buffer) != -1 else { return nil }
        return buffer.withUnsafeBufferPointer { pointer in pointer.baseAddress.map { String(cString: $0) } }
    }

    /// Why the open file is refused with a vault selected, or nil when it is allowed: its real path (`F_GETPATH`) must
    /// still be inside the vault when containment is required, and allowed by the vault's policy.
    private static func vaultCheck(_ descriptor: Int32, vaultRoot: URL, containment: Bool) -> State? {
        guard let opened = openedPath(descriptor) else { return .unreadable("Its location could not be checked.") }
        if containment {
            guard let root = realPath(vaultRoot.path), opened.hasPrefix(root.hasSuffix("/") ? root : root + "/")
            else { return .excluded("outside the selected vault") }
        }
        if let reason = vaultRefusal(URL(fileURLWithPath: opened), vaultRoot: vaultRoot) {
            return .excluded(reason)
        }
        return nil
    }

    private static func isText(_ state: State) -> Bool {
        if case .text = state { return true }
        return false
    }

    /// The file's text, opened without following a link and checked again once open: a regular file, and, with a
    /// vault selected, its real path (`F_GETPATH`) still allowed by the vault's policy. A file swapped in after the
    /// first check is refused before a byte is read.
    static func contents(of url: URL, vaultRoot: URL?, requiresVaultContainment: Bool = false) -> State {
        let descriptor = Darwin.open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else { return .unreadable("It could not be opened.") }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        var status = stat()
        guard fstat(descriptor, &status) == 0, status.st_mode & S_IFMT == S_IFREG else {
            return .unreadable("It is not a regular file.")
        }
        if let vaultRoot,
            let refusal = vaultCheck(descriptor, vaultRoot: vaultRoot, containment: requiresVaultContainment)
        {
            return refusal
        }
        guard status.st_size <= maxBytes else { return .tooLarge(bytes: Int(status.st_size)) }
        let data: Data
        do {
            data = try handle.read(upToCount: maxBytes + 1) ?? Data()
        } catch {
            return .unreadable("It could not be read.")
        }
        guard data.count <= maxBytes else { return .tooLarge(bytes: data.count) }
        guard let text = NoteVault.decode(data) else { return .notUTF8 }
        return text.allSatisfy(\.isWhitespace) ? .empty : .text(text)
    }
}

extension QuickPanelMarkdownFile.State {
    /// What the pane says instead of the rendered file.
    var message: String {
        switch self {
        case .loading: "Loading…"
        case .text: ""
        case .empty: "Empty file"
        case .tooLarge(let bytes):
            "Too large to preview: \(bytes / 1024) KB. The limit is \(QuickPanelMarkdownFile.maxBytes / 1024) KB."
        case .notUTF8: "Not UTF-8, so it is not shown."
        case .excluded(let reason): "Excluded from the vault's read scope (\(reason)), so it was not read."
        case .unreadable(let reason): "Unreadable. \(reason)"
        }
    }

    /// A refusal or failure, as opposed to loading, empty or text.
    var isRefusal: Bool {
        switch self {
        case .tooLarge, .notUTF8, .excluded, .unreadable: true
        case .loading, .text, .empty: false
        }
    }
}

/// Reads one previewed file off the main actor, newest request wins. Reads that reached the file's text are kept
/// by vault and path, and reused while the file's modification date is unchanged.
@MainActor
final class QuickPanelMarkdownFileLoader: ObservableObject {
    @Published private(set) var state: QuickPanelMarkdownFile.State = .loading
    private static var cache: [String: QuickPanelMarkdownFile.Read] = [:]
    private static var recent: [String] = []
    private static let cacheLimit = 16
    private var generation = 0

    func load(path: String, vaultRoot: URL?) async {
        generation += 1
        let current = generation
        let key = (vaultRoot?.path ?? "") + "\n" + path
        let cached = Self.cache[key]
        state = cached?.state ?? .loading
        let read = await Task.detached(priority: .userInitiated) {
            QuickPanelMarkdownFile.load(path: path, vaultRoot: vaultRoot, cached: cached)
        }.value
        guard current == generation else { return }
        state = read.state
        Self.remember(read, for: key)
    }

    private static func remember(_ read: QuickPanelMarkdownFile.Read, for key: String) {
        recent.removeAll { $0 == key }
        guard read.modified != nil else {
            cache[key] = nil
            return
        }
        cache[key] = read
        recent.append(key)
        while recent.count > cacheLimit { cache[recent.removeFirst()] = nil }
    }
}

extension QuickPanelController {
    /// The selected Files row's path when it names a Markdown file; the detail pane renders it.
    var markdownPreviewPath: String? {
        guard currentRoute == .files, rows.indices.contains(selectedIndex) else { return nil }
        return QuickPanelMarkdownFile.path(of: rows[selectedIndex])
    }
}
