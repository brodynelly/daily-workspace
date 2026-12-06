import Darwin
import Foundation

/// A file's identity on disk. A changed device/inode or a shrunk size means the file was replaced.
public struct FileIdentity: Equatable, Sendable {
    public var device: Int64
    public var inode: Int64
    public var size: Int64
    public var modifiedNanoseconds: Int64

    public init(device: Int64, inode: Int64, size: Int64, modifiedNanoseconds: Int64) {
        self.device = device
        self.inode = inode
        self.size = size
        self.modifiedNanoseconds = modifiedNanoseconds
    }

    /// `lstat`, so a symlink is never followed into a file outside the agent's folder.
    public static func of(path: String) -> FileIdentity? {
        var info = stat()
        guard lstat(path, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else { return nil }
        let nanoseconds = Int64(info.st_mtimespec.tv_sec) * 1_000_000_000 + Int64(info.st_mtimespec.tv_nsec)
        return FileIdentity(
            device: Int64(info.st_dev), inode: Int64(info.st_ino), size: Int64(info.st_size),
            modifiedNanoseconds: nanoseconds)
    }
}

/// Incremental, line-oriented reading of append-only agent logs.
///
/// A file is re-read from the start when it was replaced (new inode), shrank, its first bytes changed,
/// or the parser version moved; that is always safe because usage rows are keyed per response.
/// Reading stops at the last complete line, so a line still being written is picked up next time.
public enum LogCursor {
    static let headBytes = 4096

    /// Where to resume, or 0 to start over.
    public static func resumeOffset(
        previous: LogFileState?, identity: FileIdentity, path: String, parserVersion: Int
    ) -> Int64 {
        guard let previous, previous.parserVersion == parserVersion,
            previous.identity.device == identity.device, previous.identity.inode == identity.inode,
            identity.size >= previous.offset, previous.offset > 0
        else { return 0 }
        let length = Int(min(Int64(headBytes), previous.offset))
        return headHash(path: path, length: length) == previous.headHash ? previous.offset : 0
    }

    /// FNV-1a over the first `length` bytes, prefixed with the length so prefixes of different sizes differ.
    public static func headHash(path: String, length: Int) -> String? {
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: length), data.count == length else { return nil }
        return "\(length):" + String(fnv1a(data), radix: 16)
    }

    static func fnv1a(_ data: Data) -> UInt64 {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in data {
            hash ^= UInt64(byte)
            hash = hash &* 0x100_0000_01b3
        }
        return hash
    }

    /// Calls `body` with each complete line from `offset` and returns the offset just past the last
    /// accepted line. Without a deadline, one buffer of read-ahead can complete the line crossing
    /// `maxBytes`. An interactive scan with a deadline never reads beyond its byte budget.
    public static func readLines(
        path: String, from offset: Int64, maxBytes: Int64, chunkSize: Int = 1 << 20,
        deadlineNanoseconds: UInt64? = nil,
        _ body: (Data) -> Bool
    ) throws -> Int64 {
        guard let handle = FileHandle(forReadingAtPath: path) else { throw CocoaError(.fileReadNoPermission) }
        defer { try? handle.close() }
        try handle.seek(toOffset: UInt64(offset))
        var position = offset
        var readPosition = offset
        var pending = Data()
        let (sum, overflow) = offset.addingReportingOverflow(max(0, maxBytes))
        let limit = overflow ? Int64.max : sum
        let (ahead, aheadOverflow) = limit.addingReportingOverflow(Int64(chunkSize))
        let readLimit = deadlineNanoseconds != nil ? limit : (aheadOverflow ? Int64.max : ahead)
        func hasTime() -> Bool {
            guard let deadlineNanoseconds else { return true }
            return DispatchTime.now().uptimeNanoseconds < deadlineNanoseconds
        }
        while position < limit, readPosition < readLimit, hasTime() {
            let length = min(chunkSize, Int(clamping: readLimit - readPosition))
            guard let chunk = try handle.read(upToCount: length), !chunk.isEmpty else { break }
            readPosition += Int64(chunk.count)
            var lineStart = chunk.startIndex
            while let newline = chunk[lineStart...].firstIndex(of: 0x0A) {
                guard hasTime() else { return position }
                let suffix = chunk[lineStart..<newline]
                let line: Data
                if pending.isEmpty {
                    line = suffix
                } else {
                    pending.append(suffix)
                    line = pending
                    pending = Data()
                }
                // A declined line is not consumed: the next scan starts with it.
                if !line.isEmpty, !body(line) { return position }
                lineStart = chunk.index(after: newline)
                position += Int64(line.count + 1)
                if position >= limit { return position }
            }
            pending.append(chunk[lineStart...])
        }
        return position
    }
}

/// Fast substring checks on raw bytes before paying for JSON decoding.
extension Data {
    func containsBytes(_ needle: [UInt8]) -> Bool {
        guard !needle.isEmpty, count >= needle.count else { return false }
        return withUnsafeBytes { haystack in
            needle.withUnsafeBytes { pattern in
                memmem(haystack.baseAddress, haystack.count, pattern.baseAddress, pattern.count) != nil
            }
        }
    }
}

extension StaticString {
    var bytes: [UInt8] { withUTF8Buffer { Array($0) } }
}
