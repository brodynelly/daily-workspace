import SwiftUI

/// Process list: pid, program, memory, and CPU with an inline meter. Selection follows the panel.
@MainActor
struct QuickPanelProcessTable: View {
    @ObservedObject var controller: QuickPanelController
    @ObservedObject var monitor: QuickPanelMonitor
    private typealias Ink = QuickPanelPascalSkin.Ink

    /// Column widths, shared by the header and the rows so they line up.
    private enum Column {
        static let pid: CGFloat = 56
        static let memory: CGFloat = 80
        static let cpu: CGFloat = 140
        static let spacing: CGFloat = 14
    }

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
            HStack(spacing: Column.spacing) {
                heading(.pid, width: Column.pid, alignment: .trailing)
                heading(.name, width: nil, alignment: .leading)
                heading(.memory, width: Column.memory, alignment: .trailing)
                heading(.cpu, width: Column.cpu, alignment: .leading)
            }
            .padding(.horizontal, PascalMetrics.rowPadding)
            .frame(height: 26)

            QuickPanelHairline()

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        if processes.isEmpty {
                            Text(
                                monitor.processes.isEmpty
                                    ? (monitor.processError ?? "Reading processes…") : "No matching processes"
                            )
                            .panelText(.body)
                            .foregroundStyle(Ink.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(PascalMetrics.rowPadding)
                        }
                        ForEach(Array(processes.enumerated()), id: \.element.pid) { index, process in
                            row(process, selected: index == controller.selectedIndex)
                                .id(process.pid)
                                .onTapGesture { controller.selectResultFromPointer(index) }
                        }
                    }
                    .padding(.vertical, 4)
                }
                .scrollIndicators(.never)
                .onChange(of: controller.selectedIndex) { _, index in
                    if processes.indices.contains(index) { proxy.scrollTo(processes[index].pid) }
                }
            }

            QuickPanelHairline()

            HStack(spacing: 12) {
                Text(
                    (processes.count == total
                        ? "\(total) processes" : "\(processes.count) of \(total) processes") + " · read-only"
                )
                .monospacedDigit()
                .panelText(.caption)
                .foregroundStyle(Ink.tertiary)
                Spacer(minLength: 0)
                QuickPanelKeyCaps(keys: "< >", label: "Sort")
                Button {
                    controller.focusedPane = "document"
                    monitor.reverseSort()
                } label: {
                    QuickPanelKeyCaps(keys: "i", label: monitor.descending ? "Descending" : "Ascending")
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, PascalMetrics.rowPadding)
            .padding(.top, 8)
        }
        .panelText(.callout)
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
            HStack(spacing: 3) {
                Text(sort.columnTitle)
                    .panelText(.section)
                if active {
                    Image(systemName: monitor.descending ? "chevron.down" : "chevron.up")
                        .panelIcon(.micro)
                        .accessibilityHidden(true)
                }
            }
            .foregroundStyle(active ? Ink.title : Ink.secondary)
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: alignment)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Sort by \(sort.columnTitle.lowercased())")
        .accessibilityLabel(sort.columnTitle)
        .accessibilityAddTraits(active ? .isSelected : [])
        if let width {
            label.frame(width: width, alignment: alignment)
        } else {
            label.frame(maxWidth: .infinity, alignment: alignment)
        }
    }

    private func row(_ process: QuickPanelProcess, selected: Bool) -> some View {
        let fraction = min(1, process.cpu / 100)
        return HStack(spacing: Column.spacing) {
            Text(verbatim: String(process.pid))
                .panelText(.codeSmall)
                .foregroundStyle(Ink.tertiary)
                .frame(width: Column.pid, alignment: .trailing)
            Text(process.name)
                .panelText(.callout)
                .foregroundStyle(selected ? Ink.title : Ink.primary)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(QuickPanelMonitor.bytes(process.residentKB * 1024))
                .panelText(.codeSmall)
                .foregroundStyle(Ink.secondary)
                .lineLimit(1)
                .frame(width: Column.memory, alignment: .trailing)
            HStack(spacing: 8) {
                QuickPanelMeter(fraction: fraction).frame(height: 4)
                Text(String(format: "%5.1f", process.cpu))
                    .panelText(.codeSmall, weight: .medium)
                    .foregroundStyle(QuickPanelMeter.color(fraction))
                    .fixedSize()
            }
            .frame(width: Column.cpu, alignment: .leading)
        }
        .padding(.horizontal, PascalMetrics.rowPadding)
        .frame(height: 28)
        .pascalSelection(selected)
        .contentShape(Rectangle())
    }
}

extension QuickPanelMonitor.Sort {
    /// The process table's column heading (the sort's `title` stays the accessibility and row wording).
    var columnTitle: String {
        switch self {
        case .pid: "PID"
        case .name: "Program"
        case .memory: "Memory"
        case .cpu: "CPU %"
        }
    }
}

/// A frosted translucent Monitor card: a quiet sentence-case label with an optional tertiary note, over the card's
/// content.
struct QuickPanelMonitorBox<Content: View>: View {
    let title: String
    var trailing = ""
    var fill = false
    @ViewBuilder let content: Content
    private typealias Ink = QuickPanelPascalSkin.Ink

    /// `cpu` → `Cpu`, `14 days` stays: only the first letter is raised, so callers can pass acronyms as they are.
    static func label(_ title: String) -> String {
        title.prefix(1).uppercased() + title.dropFirst()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(Self.label(title))
                    .panelText(.section)
                    .foregroundStyle(Ink.secondary)
                    .lineLimit(1)
                    .layoutPriority(1)
                Spacer(minLength: 4)
                if !trailing.isEmpty {
                    Text(trailing)
                        .monospacedDigit()
                        .panelText(.caption)
                        .foregroundStyle(Ink.tertiary)
                        .lineLimit(1)
                        .truncationMode(.head)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            content
                .frame(maxHeight: fill ? .infinity : nil, alignment: .topLeading)
        }
        .padding(PascalMetrics.paneInsets)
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
            RoundedRectangle(cornerRadius: PascalMetrics.controlCornerRadius, style: .continuous)
                .fill(Ink.footerBar)
        )
        .clipShape(RoundedRectangle(cornerRadius: PascalMetrics.controlCornerRadius, style: .continuous))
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
            RoundedRectangle(cornerRadius: PascalMetrics.controlCornerRadius, style: .continuous)
                .fill(QuickPanelPascalSkin.Ink.footerBar)
        )
        .clipShape(RoundedRectangle(cornerRadius: PascalMetrics.controlCornerRadius, style: .continuous))
    }
}
