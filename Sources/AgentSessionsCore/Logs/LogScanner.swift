import Foundation

/// Limits for one scan. Hooks use a tight budget so an agent never waits; `agentctl scan` uses none.
public struct ScanBudget: Sendable {
    public var maxBytesPerFile: Int64
    /// `DispatchTime` uptime in nanoseconds after which no more lines are read.
    public var deadlineNanoseconds: UInt64?

    public init(maxBytesPerFile: Int64 = .max, deadlineNanoseconds: UInt64? = nil) {
        self.maxBytesPerFile = maxBytesPerFile
        self.deadlineNanoseconds = deadlineNanoseconds
    }

    public static let unlimited = ScanBudget()

    /// The budget a hook gets for catching up its own session: 2 MB or 300 ms, resumed next time.
    public static func hook(now: UInt64 = DispatchTime.now().uptimeNanoseconds) -> ScanBudget {
        ScanBudget(maxBytesPerFile: 2 << 20, deadlineNanoseconds: now + 300_000_000)
    }

    var expired: Bool {
        guard let deadlineNanoseconds else { return false }
        return DispatchTime.now().uptimeNanoseconds >= deadlineNanoseconds
    }
}

public struct ScanReport: Codable, Equatable, Sendable {
    public var filesSeen = 0
    public var filesRead = 0
    public var filesUnchanged = 0
    public var bytesRead: Int64 = 0
    public var records = 0
    public var inserted = 0
    public var conflicts = 0
    public var skippedCompressed = 0
    public var errors: [String] = []

    public init() {}

    mutating func merge(_ other: ScanReport) {
        filesSeen += other.filesSeen
        filesRead += other.filesRead
        filesUnchanged += other.filesUnchanged
        bytesRead += other.bytesRead
        records += other.records
        inserted += other.inserted
        conflicts += other.conflicts
        skippedCompressed += other.skippedCompressed
        errors += other.errors
    }
}

/// Finds each agent's logs and folds their new bytes into the store.
public final class LogScanner {
    let store: AgentStore
    let paths: AgentPaths
    let clock: () -> Int64

    public init(store: AgentStore, paths: AgentPaths, clock: @escaping () -> Int64 = { Clock.nowMilliseconds() }) {
        self.store = store
        self.paths = paths
        self.clock = clock
    }

    public func scan(agents: Set<AgentKind> = Set(AgentKind.allCases), budget: ScanBudget = .unlimited) -> ScanReport {
        var report = ScanReport()
        let known: [String: LogFileState]
        do { known = try store.allLogFiles() } catch {
            report.errors.append("log index: \(error)")
            return report
        }
        for agent in AgentKind.allCases where agents.contains(agent) {
            if agent == .opencode {
                report.merge(scanOpenCode())
                continue
            }
            for path in discover(agent) {
                report.merge(scanFile(path: path, agent: agent, previous: known[path], budget: budget))
                if budget.expired { return report }
            }
        }
        return report
    }

    /// Catches up one transcript named by a hook. The path must sit inside that agent's own log folder.
    public func scan(transcript path: String, agent: AgentKind, budget: ScanBudget) -> ScanReport {
        guard let root = logRoot(agent), Self.isInside(path, root: root.path), path.hasSuffix(".jsonl") else {
            return ScanReport()
        }
        let previous = (try? store.logFile(path: path)) ?? nil
        return scanFile(path: path, agent: agent, previous: previous, budget: budget)
    }

    func logRoot(_ agent: AgentKind) -> URL? {
        switch agent {
        case .claude: paths.claudeProjects
        case .codex: paths.codexSessions
        case .pi: paths.piSessions
        case .omp: paths.ompSessions
        case .opencode: nil
        }
    }

    static func isInside(_ path: String, root: String) -> Bool {
        let standardized = URL(fileURLWithPath: path).standardizedFileURL.path
        return standardized == path && standardized.hasPrefix(root.hasSuffix("/") ? root : root + "/")
    }

    func discover(_ agent: AgentKind) -> [String] {
        var roots: [URL] = []
        if let root = logRoot(agent) { roots.append(root) }
        if agent == .codex { roots.append(paths.codexArchived) }
        var files: [String] = []
        for root in roots {
            guard
                let enumerator = FileManager.default.enumerator(
                    at: root, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsPackageDescendants])
            else { continue }
            for case let url as URL in enumerator {
                let name = url.lastPathComponent
                if name.hasSuffix(".jsonl") || name.hasSuffix(".jsonl.zst") { files.append(url.path) }
            }
        }
        return files.sorted()
    }

    func scanFile(path: String, agent: AgentKind, previous: LogFileState?, budget: ScanBudget) -> ScanReport {
        switch agent {
        case .claude: scanFile(ClaudeTranscriptParser.self, path: path, agent: agent, previous: previous, budget)
        case .codex: scanFile(CodexRolloutParser.self, path: path, agent: agent, previous: previous, budget)
        case .pi: scanFile(PiSessionParser.self, path: path, agent: agent, previous: previous, budget)
        case .omp: scanFile(OmpSessionParser.self, path: path, agent: agent, previous: previous, budget)
        case .opencode: ScanReport()
        }
    }

    private func scanFile<Parser: LogParser>(
        _ type: Parser.Type, path: String, agent: AgentKind, previous: LogFileState?, _ budget: ScanBudget
    ) -> ScanReport {
        var report = ScanReport()
        report.filesSeen = 1
        guard let identity = FileIdentity.of(path: path) else { return report }
        if let previous, previous.identity == identity, previous.offset >= identity.size,
            previous.parserVersion == Parser.parserVersion
        {
            report.filesUnchanged = 1
            return report
        }
        if path.hasSuffix(".zst") {
            return scanCompressed(type, path: path, agent: agent, identity: identity, previous: previous)
        }
        let start = LogCursor.resumeOffset(
            previous: previous, identity: identity, path: path, parserVersion: Parser.parserVersion)
        var parser = Parser(path: path, context: start == 0 ? nil : previous?.context)
        var chunk = LogChunk()
        let end: Int64
        do {
            end = try LogCursor.readLines(
                path: path, from: start, maxBytes: budget.maxBytesPerFile,
                deadlineNanoseconds: budget.deadlineNanoseconds
            ) { line in
                parser.consume(line, into: &chunk)
                return true
            }
        } catch {
            report.errors.append("\(agent.rawValue) read failed")
            return report
        }
        parser.finish(into: &chunk)
        let head = LogCursor.headHash(path: path, length: Int(min(Int64(LogCursor.headBytes), end))) ?? ""
        var grown = identity
        grown.size = max(identity.size, end)
        let state = LogFileState(
            id: previous?.id, agent: agent, format: Parser.format, path: path, identity: grown, offset: end,
            headHash: head, parserVersion: Parser.parserVersion, context: parser.context, lastScanMs: clock())
        report.bytesRead = end - start
        report.filesRead = 1
        report.records = chunk.records.count
        commit(chunk, state: state, previous: previous, into: &report)
        return report
    }

    private func commit(_ chunk: LogChunk, state: LogFileState, previous: LogFileState?, into report: inout ScanReport)
    {
        do {
            if let inserted = try store.commit(chunk, file: state, expectedOffset: previous?.offset, nowMs: clock()) {
                report.inserted = inserted
            } else {
                report.conflicts = 1
            }
        } catch {
            report.errors.append("\(state.agent.rawValue) commit: \(error)")
        }
    }

    /// Codex compresses archived rollouts with zstd. They no longer change, so each is read once whole.
    private func scanCompressed<Parser: LogParser>(
        _ type: Parser.Type, path: String, agent: AgentKind, identity: FileIdentity, previous: LogFileState?
    ) -> ScanReport {
        var report = ScanReport()
        report.filesSeen = 1
        guard let data = ZstdReader.decompress(path: path) else {
            report.skippedCompressed = 1
            return report
        }
        var parser = Parser(path: path, context: nil)
        var chunk = LogChunk()
        for line in data.split(separator: 0x0A, omittingEmptySubsequences: true) {
            parser.consume(Data(line), into: &chunk)
        }
        parser.finish(into: &chunk)
        let state = LogFileState(
            id: previous?.id, agent: agent, format: Parser.format + "+zst", path: path, identity: identity,
            offset: identity.size, headHash: "", parserVersion: Parser.parserVersion, context: nil,
            lastScanMs: clock())
        report.filesRead = 1
        report.bytesRead = Int64(data.count)
        report.records = chunk.records.count
        commit(chunk, state: state, previous: previous, into: &report)
        return report
    }

    func scanOpenCode() -> ScanReport {
        var report = ScanReport()
        let path = paths.openCodeDatabase.path
        guard FileIdentity.of(path: path) != nil else { return report }
        report.filesSeen = 1
        do {
            var checkpoint = try store.openCodeCheckpoint()
            // Replay the boundary millisecond. OpenCode can update a row twice within that millisecond
            // or add a message with a smaller ID since the last scan.
            var cursor = OpenCodeDatabaseReader.Cursor(
                time: OpenCodeDatabaseReader.Cursor(text: checkpoint.position).time)
            let reader = OpenCodeDatabaseReader(path: path)
            let limit = 5000
            while true {
                let (chunk, next) = try reader.read(after: cursor, limit: limit)
                guard !chunk.records.isEmpty else { break }
                guard
                    let committed = try store.commitOpenCodePage(
                        chunk, endingAt: next, expected: checkpoint, nowMs: clock())
                else {
                    report.conflicts += 1
                    break
                }
                report.inserted += committed.inserted
                report.records += chunk.records.count
                report.filesRead = 1
                if chunk.records.count < limit || next == cursor { break }
                cursor = next
                checkpoint = committed.checkpoint
            }
        } catch {
            report.errors.append("opencode: \(error)")
        }
        return report
    }
}

/// Wall-clock helpers in one place so tests can see what time means here.
public enum Clock {
    public static func nowMilliseconds() -> Int64 { Int64((Date().timeIntervalSince1970 * 1000).rounded()) }
    public static func nowMicroseconds() -> Int64 { Int64((Date().timeIntervalSince1970 * 1_000_000).rounded()) }
}

/// Decompresses archived Codex rollouts with the `zstd` tool when it is installed.
enum ZstdReader {
    static let candidates = ["/opt/homebrew/bin/zstd", "/usr/local/bin/zstd", "/usr/bin/zstd"]

    static func decompress(path: String, maxBytes: Int = 256 << 20) -> Data? {
        guard let tool = candidates.first(where: FileManager.default.isExecutableFile(atPath:)),
            let output = ChildProcess.run([tool, "-dcq", "--", path], timeout: 30, maxBytes: maxBytes),
            output.status == 0
        else { return nil }
        return output.data
    }
}
