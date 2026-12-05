import SwiftUI

/// Process list: pid, program, memory, and CPU with an inline meter. Selection follows the panel.
@MainActor
struct QuickPanelProcessTable: View {
    @ObservedObject var controller: QuickPanelController
    @ObservedObject var monitor: QuickPanelMonitor
    private typealias Ink = QuickPanelPascalSkin.Ink

    private var displayedProcesses: [QuickPanelProcess] {
        guard !controller.query.trimmingCharacters(in: .whitespaces).isEmpty else {
            return monitor.sortedProcesses
        }
        let byID = Dictionary(
            monitor.sortedProcesses.map { ("process:\($0.pid)", $0) },
            uniquingKeysWith: { first, _ in first }
        )
        return controller.rows.compactMap { byID[$0.id] }
    }

    var body: some View {
        let processes = displayedProcesses
        let total = monitor.sortedProcesses.count
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                heading(.pid, width: 60, alignment: .trailing)
                heading(.name, width: nil, alignment: .leading)
                heading(.memory, width: 86, alignment: .trailing)
                heading(.cpu, width: 150, alignment: .leading)
            }
            .padding(.horizontal, 10)
            .frame(height: 28)

            Rectangle().fill(Ink.subtleRule).frame(height: 0.5)

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 1) {
                        if processes.isEmpty {
                            Text(
                                monitor.processes.isEmpty
                                    ? (monitor.processError ?? "Reading processes…") : "No matching processes"
                            )
                            .panelFont(13)
                            .foregroundStyle(Ink.empty)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(10)
                        }
                        ForEach(Array(processes.enumerated()), id: \.element.pid) { index, process in
                            row(process, selected: index == controller.selectedIndex)
                                .id(process.pid)
                                .onTapGesture { controller.selectResultFromPointer(index) }
                        }
                    }
                    .padding(.vertical, 4)
                }
                .onChange(of: controller.selectedIndex) { _, index in
                    if processes.indices.contains(index) { proxy.scrollTo(processes[index].pid) }
                }
            }

            Rectangle().fill(Ink.subtleRule).frame(height: 0.5)

            HStack(spacing: 14) {
                QuickPanelKeyCaps(keys: "< >", label: "Sort")
                Button {
                    controller.focusedPane = "document"
                    monitor.reverseSort()
                } label: {
                    QuickPanelKeyCaps(keys: "i", label: monitor.descending ? "Descending" : "Ascending")
                }
                .buttonStyle(.plain)
                Spacer(minLength: 0)
                Text(
                    (processes.count == total
                        ? "\(total) processes" : "\(processes.count) of \(total) processes") + " · read-only"
                )
                .panelFont(11.5)
                .foregroundStyle(Ink.meta)
            }
            .padding(.horizontal, 10)
            .padding(.top, 8)
        }
        .panelFont(12)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Processes sorted by \(monitor.sort.title)")
    }

    @ViewBuilder private func heading(
        _ sort: QuickPanelMonitor.Sort, width: CGFloat?, alignment: Alignment
    ) -> some View {
        let active = monitor.sort == sort
        let label = Button {
            controller.focusedPane = "document"
            monitor.selectSort(sort)
        } label: {
            Text(sort.title.uppercased() + (active ? (monitor.descending ? " ▼" : " ▲") : ""))
                .panelFont(11, weight: .semibold)
                .foregroundStyle(active ? Ink.title : Ink.meta)
                .frame(maxWidth: .infinity, alignment: alignment)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? .isSelected : [])
        if let width {
            label.frame(width: width, alignment: alignment)
        } else {
            label.frame(maxWidth: .infinity, alignment: alignment)
        }
    }

    private func row(_ process: QuickPanelProcess, selected: Bool) -> some View {
        let fraction = min(1, process.cpu / 100)
        return HStack(spacing: 14) {
            Text(verbatim: String(process.pid))
                .panelMonoFont(11.5)
                .foregroundStyle(Ink.meta)
                .frame(width: 60, alignment: .trailing)
            Text(process.name)
                .panelFont(13)
                .foregroundStyle(Ink.primary)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(QuickPanelMonitor.bytes(process.residentKB * 1024))
                .panelMonoFont(11.5)
                .foregroundStyle(Ink.footer)
                .frame(width: 86, alignment: .trailing)
            HStack(spacing: 8) {
                QuickPanelMeter(fraction: fraction).frame(width: 90, height: 6)
                Text(String(format: "%5.1f", process.cpu))
                    .panelMonoFont(11.5, weight: .medium)
                    .foregroundStyle(QuickPanelMeter.color(fraction))
            }
            .frame(width: 150, alignment: .leading)
        }
        .padding(.horizontal, 10)
        .frame(height: 28)
        .pascalSelection(selected)
        .contentShape(Rectangle())
    }
}

/// A frosted translucent card container used across Monitor, Session Board, and Workspace Insights.
struct QuickPanelMonitorBox<Content: View>: View {
    let title: String
    var trailing = ""
    var fill = false
    @ViewBuilder let content: Content
    private typealias Ink = QuickPanelPascalSkin.Ink

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title.uppercased())
                    .panelFont(11, weight: .semibold)
                    .foregroundStyle(Ink.inactiveTitle)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if !trailing.isEmpty {
                    Text(trailing)
                        .panelMonoFont(11)
                        .foregroundStyle(Ink.meta)
                        .lineLimit(1)
                }
            }
            content
                .frame(maxHeight: fill ? .infinity : nil, alignment: .topLeading)
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: fill ? .infinity : nil, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: PascalMetrics.cardCornerRadius, style: .continuous)
                .fill(Ink.pane)
        )
        .overlay(
            RoundedRectangle(cornerRadius: PascalMetrics.cardCornerRadius, style: .continuous)
                .strokeBorder(Ink.subtleRule, lineWidth: 0.5)
        )
    }
}

/// A horizontal frosted meter coloured cool → warm → hot by how full it is.
struct QuickPanelMeter: View {
    let fraction: Double
    var inverted = false
    var tint: Color?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private typealias Ink = QuickPanelPascalSkin.Ink

    static func color(_ value: Double) -> Color {
        value < 0.5 ? Ink.cyan : value < 0.8 ? Ink.gold : Ink.coral
    }

    var body: some View {
        GeometryReader { geometry in
            let value = min(1, max(0, fraction.isFinite ? fraction : 0))
            ZStack(alignment: .leading) {
                Capsule().fill(Ink.header)
                Capsule()
                    .fill(tint ?? (inverted ? Ink.cyan : Self.color(value)))
                    .frame(width: max(value > 0 ? min(3, geometry.size.width) : 0, geometry.size.width * value))
                    .animation(reduceMotion ? nil : PascalMetrics.motion, value: value)
            }
        }
    }
}

/// A filled history graph with a frosted cool → hot vertical gradient.
struct QuickPanelAreaGraph: View {
    let values: [Double]
    let maximum: Double
    let length: Int
    var tint: Color?
    private typealias Ink = QuickPanelPascalSkin.Ink

    var body: some View {
        Canvas { context, size in
            let visible = values.count > length ? Array(values.suffix(max(1, length))) : values
            guard visible.count > 1, size.width > 0, size.height > 0 else { return }
            let span = max(length, visible.count)
            let step = size.width / CGFloat(max(1, span - 1))
            let start = CGFloat(span - visible.count) * step
            func point(_ index: Int) -> CGPoint {
                let sample = visible[index].isFinite ? visible[index] : 0
                let fraction = min(1, max(0, sample / max(maximum, .leastNonzeroMagnitude)))
                return CGPoint(x: start + CGFloat(index) * step, y: size.height * (1 - fraction))
            }
            var line = Path()
            line.move(to: point(0))
            for index in 1..<visible.count { line.addLine(to: point(index)) }
            var area = line
            area.addLine(to: CGPoint(x: point(visible.count - 1).x, y: size.height))
            area.addLine(to: CGPoint(x: start, y: size.height))
            area.closeSubpath()
            let gradient =
                tint.map { Gradient(colors: [$0.opacity(0.45), $0.opacity(0.05)]) }
                ?? Gradient(colors: [Ink.coral.opacity(0.6), Ink.gold.opacity(0.4), Ink.cyan.opacity(0.12)])
            context.fill(
                area,
                with: .linearGradient(
                    gradient, startPoint: CGPoint(x: 0, y: 0), endPoint: CGPoint(x: 0, y: size.height)))
            context.stroke(line, with: .color(tint ?? Ink.cyan), lineWidth: 1.5)
        }
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Ink.pane)
        )
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}

/// A bar graph of recent samples, newest on the right.
struct QuickPanelSparkGraph: View {
    let values: [Double]
    let maximum: Double
    let length: Int

    var body: some View {
        Canvas { context, size in
            guard size.width > 0, size.height > 0 else { return }
            let visible = values.count > length ? Array(values.suffix(max(1, length))) : values
            let span = max(length, visible.count)
            let step = size.width / CGFloat(max(1, span))
            let start = span - visible.count
            for (index, value) in visible.enumerated() {
                let sample = value.isFinite ? value : 0
                let fraction = min(1, max(0, sample / max(maximum, .leastNonzeroMagnitude)))
                let height = max(1.5, size.height * fraction)
                let rect = CGRect(
                    x: CGFloat(start + index) * step, y: size.height - height, width: max(1.5, step - 1.5),
                    height: height)
                context.fill(
                    Path(roundedRect: rect, cornerRadius: 1.5),
                    with: .color(QuickPanelMeter.color(fraction).opacity(0.85)))
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(QuickPanelPascalSkin.Ink.pane)
        )
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}
