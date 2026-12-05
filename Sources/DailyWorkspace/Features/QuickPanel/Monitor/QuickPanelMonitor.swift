import Foundation
import SwiftUI

/// Live system readings for the Monitor view. It samples only while the panel is visible on that view,
/// and only reads: it never starts, signals or kills a process.
@MainActor
final class QuickPanelMonitor: ObservableObject {
    static let historyLength = 90

    @Published private(set) var reading = QuickPanelMonitorReading()
    @Published private(set) var cpuHistory: [Double] = []
    @Published private(set) var inHistory: [Double] = []
    @Published private(set) var outHistory: [Double] = []
    @Published private(set) var memoryHistory: [Double] = []
    @Published private(set) var processes: [QuickPanelProcess] = [] { didSet { resort() } }
    @Published private(set) var processError: String?
    @Published private(set) var sort: Sort = .cpu { didSet { resort() } }
    @Published private(set) var descending = true { didSet { resort() } }
    /// `processes` in the current sort order, computed once per change rather than on every read.
    @Published private(set) var sortedProcesses: [QuickPanelProcess] = []
    @Published private(set) var sessionIn: Double = 0
    @Published private(set) var sessionOut: Double = 0

    enum Sort: String, CaseIterable {
        case pid, name, memory, cpu

        var title: String {
            switch self {
            case .pid: "pid"
            case .name: "program"
            case .memory: "mem"
            case .cpu: "cpu%"
            }
        }
    }

    private var sampler = QuickPanelMonitorSampler()
    private var task: Task<Void, Never>?
    private var previousNetwork: (bytes: (UInt64, UInt64), at: Date)?
    private weak var owner: QuickPanelController?
    private let runner = QuickPanelCommandRunner(timeout: 3, outputLimit: 512 * 1024)

    var rateIn: Double { inHistory.last ?? 0 }
    var rateOut: Double { outHistory.last ?? 0 }

    var processRows: [QuickPanelDataRow] {
        if processes.isEmpty {
            return [.unavailable("Processes", processError ?? "Reading processes…")]
        }
        return sortedProcesses.map { process in
            var row = QuickPanelDataRow(
                id: "process:\(process.pid)", title: process.name,
                detail: "pid \(process.pid) · \(Self.bytes(process.residentKB * 1024))", group: "Processes")
            row.badge = String(format: "%.1f%% cpu", process.cpu)
            row.keywords = "\(process.pid)"
            return row
        }
    }

    private func resort() {
        let ascending: [QuickPanelProcess]
        switch sort {
        case .pid: ascending = processes.sorted { $0.pid < $1.pid }
        case .name:
            ascending = processes.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        case .memory: ascending = processes.sorted { $0.residentKB < $1.residentKB }
        case .cpu: ascending = processes.sorted { $0.cpu < $1.cpu }
        }
        sortedProcesses = descending ? ascending.reversed() : ascending
    }

    /// `<` / `>` move the sort column like btop; `i` reverses it.
    func cycleSort(by offset: Int) {
        let all = Sort.allCases
        let index = all.firstIndex(of: sort) ?? 0
        sort = all[(index + offset + all.count) % all.count]
        descending = sort != .name && sort != .pid
        owner?.updateRows()
    }

    func reverseSort() {
        descending.toggle()
        owner?.updateRows()
    }

    func selectSort(_ target: Sort) {
        if sort == target {
            descending.toggle()
        } else {
            sort = target
            descending = target != .name && target != .pid
        }
        owner?.updateRows()
    }

    func start(owner: QuickPanelController) {
        self.owner = owner
        guard task == nil else { return }
        task = Task { [weak self] in
            var tick = 0
            while !Task.isCancelled {
                guard let self, let owner = self.owner, owner.isVisible,
                    owner.currentRoute == .monitor
                else {
                    self?.task = nil
                    return
                }
                self.takeSample()
                if tick % 2 == 0 { await self.readProcesses() }
                tick += 1
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
    }

    func apply(processes: [QuickPanelProcess]) {
        self.processes = processes
        processError = nil
    }

    func stop() {
        task?.cancel()
        task = nil
    }

    func takeSample(now: Date = Date()) {
        let next = sampler.sample()
        if let previous = previousNetwork {
            let (received, sent) = previous.bytes
            let seconds = max(0.25, now.timeIntervalSince(previous.at))
            // 32-bit interface counters wrap; the wrapping difference is still the bytes moved.
            let inBytes = Double(UInt32(truncatingIfNeeded: next.bytesIn &- received))
            let outBytes = Double(UInt32(truncatingIfNeeded: next.bytesOut &- sent))
            sessionIn += inBytes
            sessionOut += outBytes
            append(&inHistory, inBytes / seconds)
            append(&outHistory, outBytes / seconds)
        }
        previousNetwork = ((next.bytesIn, next.bytesOut), now)
        append(&cpuHistory, next.totalLoad)
        append(&memoryHistory, Double(next.memoryUsed) / Double(max(1, next.memoryTotal)))
        reading = next
    }

    private func readProcesses() async {
        do {
            let output = try await runner.run(
                executable: URL(fileURLWithPath: "/bin/ps"), arguments: QuickPanelMonitorSampler.processArguments)
            guard output.exitStatus == 0 else { throw QuickPanelCommandError.exited(output.exitStatus) }
            apply(
                processes: QuickPanelMonitorSampler.parseProcesses(String(bytes: output.stdout, encoding: .utf8) ?? ""))
        } catch {
            processError = "Process list unavailable"
        }
        owner?.updateRows()
    }

    private func append(_ history: inout [Double], _ value: Double) {
        history.append(value)
        if history.count > Self.historyLength { history.removeFirst(history.count - Self.historyLength) }
    }

    /// Shared: `bytes` runs for every process row on every sample.
    private static let memoryFormatter: ByteCountFormatter = {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .memory
        formatter.allowsNonnumericFormatting = false
        formatter.zeroPadsFractionDigits = false
        return formatter
    }()

    static func bytes<T: BinaryInteger>(_ value: T) -> String {
        memoryFormatter.string(fromByteCount: Int64(clamping: value))
    }

    static func duration(_ seconds: TimeInterval) -> String {
        let minutes = Int(seconds) / 60
        let days = minutes / 1440
        let hours = minutes / 60 % 24
        return days > 0 ? "\(days)d \(hours)h" : "\(hours)h \(minutes % 60)m"
    }
}
