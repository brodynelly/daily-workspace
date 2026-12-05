import AppKit
import SwiftUI

/// Cards above the process table: CPU (total, history and cores), memory and storage, and network.
@MainActor
struct QuickPanelMonitorView: View {
    @ObservedObject var controller: QuickPanelController
    @ObservedObject var monitor: QuickPanelMonitor
    private typealias Ink = QuickPanelPascalSkin.Ink

    private var reading: QuickPanelMonitorReading { monitor.reading }

    var body: some View {
        GeometryReader { geometry in
            let spacing = PascalMetrics.cardSpacing
            let cpu = max(0, (geometry.size.width - spacing * 2) * 0.4)
            HStack(alignment: .top, spacing: spacing) {
                cpuBox.frame(width: cpu, height: geometry.size.height)
                memoryBox.frame(maxWidth: .infinity, maxHeight: geometry.size.height)
                networkBox.frame(maxWidth: .infinity, maxHeight: geometry.size.height)
            }
        }
        .panelText(.caption)
        .onAppear { monitor.start(owner: controller) }
        .onDisappear { monitor.stop() }
        .onReceive(
            NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification, object: controller.panel)
        ) { _ in
            if controller.currentRoute == .monitor { monitor.start(owner: controller) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("System monitor")
    }

    private var cpuBox: some View {
        QuickPanelMonitorBox(
            title: "CPU",
            trailing: "load \(reading.loadAverage.map { String(format: "%.2f", $0) }.joined(separator: " "))"
                + " · up \(QuickPanelMonitor.duration(reading.uptime))", fill: true
        ) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(String(format: "%.0f%%", reading.totalLoad * 100))
                        .panelText(.display)
                        .foregroundStyle(QuickPanelMeter.color(reading.totalLoad))
                    Text("total · \(reading.coreLoads.count) cores")
                        .panelText(.callout)
                        .foregroundStyle(Ink.secondary)
                }
                QuickPanelAreaGraph(values: monitor.cpuHistory, maximum: 1, length: QuickPanelMonitor.historyLength)
                    .frame(minHeight: 24, maxHeight: .infinity)
                cores
            }
        }
    }

    /// One slim vertical bar per core, numbered underneath (numbers drop when the bars get too narrow for them).
    private var cores: some View {
        let cores = reading.coreLoads
        let numbered = cores.count <= 16
        return HStack(alignment: .bottom, spacing: cores.count > 12 ? 3 : 5) {
            ForEach(Array(cores.enumerated()), id: \.offset) { core in
                VStack(spacing: 3) {
                    QuickPanelMonitorCoreBar(fraction: core.element)
                    if numbered {
                        Text(verbatim: String(core.offset))
                            .panelText(.codeSmall)
                            .foregroundStyle(Ink.tertiary)
                            .lineLimit(1)
                            .fixedSize()
                    }
                }
                .frame(maxWidth: .infinity)
                .help(String(format: "Core %d: %.0f%%", core.offset, core.element * 100))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(String(format: "Core %d, %.0f percent", core.offset, core.element * 100))
            }
        }
        .frame(height: numbered ? 40 : 26)
    }

    private var memoryBox: some View {
        let total = Double(max(1, reading.memoryTotal))
        let remaining = reading.memoryTotal > reading.memoryUsed ? reading.memoryTotal - reading.memoryUsed : 0
        let free = remaining > reading.memoryCached ? remaining - reading.memoryCached : 0
        let diskUsed = max(0, reading.diskTotal - reading.diskFree)
        return QuickPanelMonitorBox(
            title: "Memory", trailing: QuickPanelMonitor.bytes(reading.memoryTotal), fill: true
        ) {
            VStack(spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(QuickPanelMonitor.bytes(reading.memoryUsed))
                        .panelText(.metric)
                        .foregroundStyle(Ink.title)
                    Text("used")
                        .panelText(.callout)
                        .foregroundStyle(Ink.secondary)
                    Spacer(minLength: 4)
                    Text(String(format: "%.0f%%", Double(reading.memoryUsed) / total * 100))
                        .monospacedDigit()
                        .panelText(.callout)
                        .foregroundStyle(QuickPanelMeter.color(Double(reading.memoryUsed) / total))
                }
                .lineLimit(1)
                .padding(.bottom, 2)
                meterRow(
                    "cached", Double(reading.memoryCached) / total, QuickPanelMonitor.bytes(reading.memoryCached),
                    tint: Ink.cyan)
                meterRow("free", Double(free) / total, QuickPanelMonitor.bytes(free), tint: Ink.cyan)
                meterRow(
                    "swap", reading.swapTotal == 0 ? 0 : Double(reading.swapUsed) / Double(reading.swapTotal),
                    QuickPanelMonitor.bytes(reading.swapUsed))
                QuickPanelHairline().padding(.vertical, 2)
                meterRow(
                    "disk /", reading.diskTotal == 0 ? 0 : Double(diskUsed) / Double(reading.diskTotal),
                    "\(QuickPanelMonitor.bytes(reading.diskFree)) free")
                if let battery = reading.battery {
                    meterRow(
                        battery.charging ? "bat ⚡" : "bat", Double(battery.percent) / 100,
                        "\(battery.percent)%\(battery.onAC && !battery.charging ? " ac" : "")",
                        tint: battery.percent < 20 ? Ink.coral : Ink.cyan)
                }
                QuickPanelMonitorRoomyGraph(minimum: 18) {
                    QuickPanelAreaGraph(
                        values: monitor.memoryHistory, maximum: 1, length: QuickPanelMonitor.historyLength,
                        tint: Ink.gold)
                }
            }
        }
    }

    private var networkBox: some View {
        QuickPanelMonitorBox(
            title: "Network",
            trailing: "session ↓\(QuickPanelMonitor.bytes(Int64(monitor.sessionIn))) "
                + "↑\(QuickPanelMonitor.bytes(Int64(monitor.sessionOut)))", fill: true
        ) {
            VStack(alignment: .leading, spacing: 10) {
                netRow("arrow.down", "In", Ink.cyan, monitor.rateIn, monitor.inHistory)
                netRow("arrow.up", "Out", Ink.gold, monitor.rateOut, monitor.outHistory)
            }
        }
    }

    private func netRow(
        _ symbol: String, _ name: String, _ color: Color, _ rate: Double, _ history: [Double]
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: symbol)
                    .panelIcon(.small)
                    .foregroundStyle(color)
                    .accessibilityHidden(true)
                Text(Self.rate(rate))
                    .panelText(.metric)
                    .foregroundStyle(Ink.title)
                Spacer(minLength: 4)
                Text("peak \(Self.rate(history.max() ?? 0))")
                    .monospacedDigit()
                    .panelText(.caption)
                    .foregroundStyle(Ink.tertiary)
            }
            .lineLimit(1)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(name) \(Self.rate(rate))")
            QuickPanelAreaGraph(
                values: history, maximum: max(1, history.max() ?? 1), length: QuickPanelMonitor.historyLength,
                tint: color
            )
            .frame(minHeight: 12, maxHeight: .infinity)
        }
        .frame(maxHeight: .infinity)
    }

    private func meterRow(
        _ name: String, _ fraction: Double, _ value: String, tint: Color? = nil
    ) -> some View {
        HStack(spacing: 8) {
            Text(name)
                .panelText(.caption)
                .foregroundStyle(Ink.secondary)
                .lineLimit(1)
                .frame(width: 42, alignment: .leading)
            QuickPanelMeter(fraction: fraction, tint: tint).frame(height: 4)
            Text(value)
                .monospacedDigit()
                .panelText(.callout)
                .foregroundStyle(Ink.primary)
                .lineLimit(1)
                .frame(width: 92, alignment: .trailing)
        }
        .accessibilityElement(children: .combine)
    }

    /// A transfer rate in figures: "0 bytes/s", never the formatter's "Zero KB/s".
    private static let rateFormatter: ByteCountFormatter = {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .binary
        formatter.allowsNonnumericFormatting = false
        return formatter
    }()

    static func rate(_ bytesPerSecond: Double) -> String {
        rateFormatter.string(fromByteCount: Int64(max(0, bytesPerSecond))) + "/s"
    }
}

/// Shows a graph only when its share of the card is tall enough to read; otherwise the room stays empty.
private struct QuickPanelMonitorRoomyGraph<Graph: View>: View {
    let minimum: CGFloat
    @ViewBuilder let graph: Graph

    var body: some View {
        GeometryReader { geometry in
            if geometry.size.height >= minimum {
                graph.frame(width: geometry.size.width, height: geometry.size.height)
            }
        }
        .frame(maxHeight: .infinity)
    }
}

/// One core's load as a slim vertical capsule, filled from the bottom, coloured cool → warm → hot.
private struct QuickPanelMonitorCoreBar: View {
    let fraction: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geometry in
            let value = min(1, max(0, fraction.isFinite ? fraction : 0))
            ZStack(alignment: .bottom) {
                Capsule().fill(PascalInk.header)
                Capsule()
                    .fill(QuickPanelMeter.color(value))
                    .frame(height: max(value > 0 ? min(3, geometry.size.height) : 0, geometry.size.height * value))
                    .animation(reduceMotion ? nil : PascalMetrics.motion, value: value)
            }
            .frame(width: min(geometry.size.width, 8))
            .frame(maxWidth: .infinity)
        }
    }
}
