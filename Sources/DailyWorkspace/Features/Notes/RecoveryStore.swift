import DailyCore
import Foundation

/// Where the discarded side of a conflict is kept. Outside the vault, so the vault stays untouched.
protocol RecoveryStoring {
    var folder: URL? { get }
    /// Write `text` to the recovery folder. Throws so callers never discard text that was not kept.
    func stash(_ text: String, label: String) throws
}

struct RecoveryStore: RecoveryStoring {
    let folder: URL?

    /// Writes the exact bytes atomically, readable only by this user (it is full note text), and never replaces
    /// an earlier stash. `.atomic` and `.withoutOverwriting` cannot be combined, so the check is explicit.
    func stash(_ text: String, label: String) throws {
        guard let folder else { throw CocoaError(.fileNoSuchFile) }
        let stamp = Date().ISO8601Format().replacingOccurrences(of: ":", with: "-")
        let file = folder.appendingPathComponent("\(stamp)-\(label)-\(UUID().uuidString.prefix(8)).md")
        guard !FileManager.default.fileExists(atPath: file.path) else { throw CocoaError(.fileWriteFileExists) }
        try PrivateFile.write(Data(text.utf8), to: file)
        Log.notes.info("Stashed \(label, privacy: .public) in recovery folder")
    }
}
