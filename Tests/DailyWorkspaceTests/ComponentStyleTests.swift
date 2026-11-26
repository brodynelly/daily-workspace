import AppKit
import SwiftUI
import XCTest

@testable import DailyWorkspace

/// The shared components' native styling: the grouped ground keeps every text and mark readable in both
/// appearances, quiet fills never vanish into their ground, identities stay whole, and the compact layouts wrap
/// instead of clipping.
final class ComponentStyleTests: XCTestCase {
    // MARK: Grounds and contrast

    func testGroupedGroundKeepsTextAAAndMarksThreeToOneInBothSchemes() {
        for dark in [false, true] {
            for ink in [ColorToken.ink, .inkBody, .inkMuted] {
                assertContrast(ink, on: GroupedSurface.fillToken, dark: dark, atLeast: 4.5)
            }
            for tone in Tone.allCases {
                assertContrast(tone.markToken, on: GroupedSurface.fillToken, dark: dark, atLeast: 3)
            }
            // Links and text buttons in a grouped section.
            assertContrast(.accentText, on: GroupedSurface.fillToken, dark: dark, atLeast: 4.5)
        }
    }

    func testQuietFillsStandOutFromTheirGround() {
        for ground in [ComponentGround.surface, .grouped] {
            XCTAssertNotEqual(ground.quietFillToken, ground.groundToken, "\(ground)")
            for dark in [false, true] {
                let fill = ground.quietFillToken.value(dark: dark)
                let base = ground.groundToken.value(dark: dark)
                XCTAssertGreaterThan(fill.contrast(with: base), 1.05, "\(ground) \(dark ? "dark" : "light")")
            }
        }
    }

    func testChipsAndKeyCapsKeepAAText() {
        for dark in [false, true] {
            // An untoned badge: body ink on the strong fill.
            assertContrast(.inkBody, on: .fillStrong, dark: dark, atLeast: 4.5)
            // A tag: body ink on whichever ground it sits on.
            for ground in [ComponentGround.surface, .grouped] {
                assertContrast(.inkBody, on: ground.groundToken, dark: dark, atLeast: 4.5)
                // A key cap and an id chip: muted (or body) ink on the quiet fill.
                assertContrast(.inkMuted, on: ground.quietFillToken, dark: dark, atLeast: 4.5)
                assertContrast(.inkBody, on: ground.quietFillToken, dark: dark, atLeast: 4.5)
            }
        }
    }

    func testOnlyTheSuccessToneDrawsGreenInABadge() {
        let green = Tone.allCases.filter { $0.foregroundToken == .success || $0.backgroundToken == .successSoft }
        XCTAssertEqual(green, [.success])
    }

    // MARK: Identities

    func testShortIdAddsAnEllipsisOnlyWhenItShortens() {
        let uuid = "0f3a9c21-1b2c-4d5e-8f90-123456789abc"
        XCTAssertEqual(ShortId.displayed(uuid), "0f3a9c21…")
        XCTAssertEqual(ShortId.displayed("sha256:" + String(repeating: "ab", count: 32)), "sha256:abababababab…")
        XCTAssertEqual(ShortId.displayed("project:alpha"), "project:alpha")
        XCTAssertEqual(ShortId.displayed("9ea1d23"), "9ea1d23")
    }

    func testShortIdTooltipCarriesTheWholeValue() {
        let hash = "sha256:" + String(repeating: "cd", count: 32)
        XCTAssertTrue(ShortId.help(hash).hasPrefix(hash))
        XCTAssertTrue(ShortId.help(hash).contains("Click to copy"))
    }

    // MARK: Layout

    func testStatFlowWrapsInsteadOfOverflowing() {
        let sizes = Array(repeating: CGSize(width: 90, height: 34), count: 4)
        let wide = StatFlow.arrange(sizes, width: 800)
        XCTAssertEqual(Set(wide.origins.map(\.y)), [0], "one line when there is room")
        XCTAssertEqual(wide.size.height, 34)

        let narrow = StatFlow.arrange(sizes, width: 260)
        XCTAssertGreaterThan(Set(narrow.origins.map(\.y)).count, 1, "wraps when narrow")
        for (origin, size) in zip(narrow.origins, sizes) {
            XCTAssertLessThanOrEqual(origin.x + size.width, 260, "nothing past the column's edge")
        }
        XCTAssertEqual(StatFlow.arrange([], width: 300).size, .zero)
        XCTAssertEqual(Set(StatFlow.arrange(sizes, width: nil).origins.map(\.y)), [0])
    }

    func testFactTermsTakeAColumnOrGoAboveTheValueWhenNarrow() {
        XCTAssertEqual(FactColumns.termWidth(for: 800), Metrics.factsTerm)
        XCTAssertEqual(FactColumns.termWidth(for: 300), 120)
        XCTAssertNil(FactColumns.termWidth(for: 200))
    }

    func testRecordTrailingItemsMoveUnderTheTextInsteadOfSqueezing() {
        // A wide row keeps badges and actions beside the title.
        XCTAssertFalse(RecordRowColumns.stacks(width: 800, leading: 0, textIdeal: 300, trailing: 280))
        // A narrow row puts them under the title rather than squeezing either.
        XCTAssertTrue(RecordRowColumns.stacks(width: 420, leading: 0, textIdeal: 300, trailing: 280))
        // A short title keeps its line as long as it fits whole.
        XCTAssertFalse(RecordRowColumns.stacks(width: 420, leading: 0, textIdeal: 90, trailing: 280))
        // Nothing trailing: never stacked.
        XCTAssertFalse(RecordRowColumns.stacks(width: 100, leading: 0, textIdeal: 300, trailing: 0))
        // A leading column (an agenda time) counts against the room.
        XCTAssertTrue(RecordRowColumns.stacks(width: 560, leading: 150, textIdeal: 300, trailing: 220))
    }

    func testRecordTrailingFlowWrapsWholeItems() {
        let widths: [CGFloat] = [60, 50, 40, 70]
        XCTAssertEqual(RecordTrailingFlow.lines(widths, width: nil), [0..<4])
        let total = widths.reduce(0, +) + RecordTrailingFlow.spacing * 3
        XCTAssertEqual(RecordTrailingFlow.lines(widths, width: total), [0..<4], "its own ideal width is one line")
        XCTAssertEqual(RecordTrailingFlow.lines(widths, width: 130), [0..<2, 2..<4])
        XCTAssertEqual(RecordTrailingFlow.lines(widths, width: 100), [0..<1, 1..<3, 3..<4])
        XCTAssertEqual(RecordTrailingFlow.lines([200], width: 100), [0..<1], "an item is never split")
        XCTAssertEqual(RecordTrailingFlow.lines([], width: 100), [])
    }

    @MainActor
    func testNarrowRecordRowKeepsItsActionOnOneLine() {
        let row = RecordRow(title: "Renew the domain for the reading notes site", meta: "Due Nov 24") {
            Tag("overdue")
            StatusBadge("open", tone: .attention)
            Tag("Local")
            Button("Complete") {}.buttonStyle(.text)
        }
        let narrow = NSHostingView(rootView: row.frame(width: 360))
        let wide = NSHostingView(rootView: row.frame(width: 900))
        // Stacked: the title and meta lines plus one line of chips, not a column of single letters.
        XCTAssertLessThan(narrow.fittingSize.height, 110)
        XCTAssertGreaterThan(narrow.fittingSize.height, wide.fittingSize.height)
        XCTAssertLessThanOrEqual(wide.fittingSize.height, 52)
    }

    @MainActor
    func testFactValuesWrapWholeInsteadOfTruncating() {
        let path = "01-projects/daily-workspace/notes/a-very-long-note-name-that-keeps-going-past-the-column.md"
        let narrow = NSHostingView(rootView: Facts([Fact("Hub", path, monospaced: true)]).frame(width: 300))
        let wide = NSHostingView(rootView: Facts([Fact("Hub", path, monospaced: true)]).frame(width: 1000))
        XCTAssertGreaterThan(narrow.fittingSize.height, wide.fittingSize.height, "the value wraps onto more lines")
        XCTAssertLessThanOrEqual(wide.fittingSize.height, TextRole.mono.lineHeightPoints + 2)
    }

    @MainActor
    func testBadgeNeverTruncatesItsText() {
        let text = "Not allowed yet"
        let badge = NSHostingView(rootView: StatusBadge(text, tone: .attention))
        let font = NSFont.systemFont(ofSize: TextRole.overline.size, weight: .semibold)
        let textWidth = (text as NSString).size(withAttributes: [.font: font]).width
        XCTAssertGreaterThan(badge.fittingSize.width, textWidth + StatusBadge.markSize)
        XCTAssertLessThanOrEqual(badge.fittingSize.height, StatusBadge.height + 1, "compact")
    }

    // MARK: Review sheet

    /// Opt-in, like `ScreenSnapshotTests`: with `DW_SNAPSHOT_DIR` set (and `DW_SNAPSHOT_FILTER` empty or matching
    /// "components"), draws every shared component in both appearances, wide and narrow, to
    /// `components-gallery-<light|dark>-<width>.png`, including the ones no screen state shows (the inline vault
    /// and permission prompts, the info banner, `.cards` records).
    @MainActor
    func testRenderComponentGallery() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let path = environment["DW_SNAPSHOT_DIR"], !path.isEmpty else {
            throw XCTSkip("Set DW_SNAPSHOT_DIR to render the component gallery.")
        }
        if let filter = environment["DW_SNAPSHOT_FILTER"], !filter.isEmpty, !"components-gallery".contains(filter) {
            throw XCTSkip("DW_SNAPSHOT_FILTER does not match the component gallery.")
        }
        let directory = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        _ = NSApplication.shared
        let scale = environment["DW_SNAPSHOT_SCALE"].flatMap(Double.init).map { CGFloat($0) }
        let renderer = SnapshotRenderer(directory: directory, scale: scale)
        let model = AppModel(dependencies: .test())
        for appearance in SnapshotAppearance.allCases {
            for size in [CGSize(width: 900, height: 1700), CGSize(width: 460, height: 1700)] {
                try renderer.render(
                    ComponentGallery().environmentObject(model),
                    name: "components-gallery-\(appearance.rawValue)-\(Int(size.width))", appearance: appearance,
                    size: size)
            }
        }
    }

    private func assertContrast(
        _ text: ColorToken, on ground: ColorToken, dark: Bool, atLeast minimum: Double,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        let ratio = text.value(dark: dark).contrast(with: ground.value(dark: dark))
        XCTAssertGreaterThanOrEqual(
            ratio, minimum,
            "\(text.name) on \(ground.name) (\(dark ? "dark" : "light")): \(String(format: "%.2f", ratio)):1",
            file: file, line: line)
    }
}

/// Every shared component once, on the page surface, for the review sheet.
private struct ComponentGallery: View {
    @State private var query = ""
    @State private var text = ""
    @State private var secret = "token"
    @State private var showDone = true
    @State private var dueToday = false

    private let path = "01-projects/daily-workspace/notes/a-long-note-name-that-keeps-going-past-the-column.md"

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.s5) {
                StatGrid(label: "Counts") {
                    StatTile("Events today", value: 4)
                    StatTile("Due today", value: 2, comparison: "+1 since yesterday")
                    StatTile("Overdue", value: 1)
                    StatTile("Sources", value: "2 of 3 connected", tone: .attention)
                }
                Panel("Card panel", description: "Updated 6:02 AM") {
                    Button("Open Loops") {}.buttonStyle(.text)
                } content: {
                    RecordList(variant: .rows) {
                        RecordRow(title: "Renew the domain for the reading notes site", meta: "Due Nov 24") {
                            Tag("overdue")
                            StatusBadge("open", tone: .attention)
                            Tag("Local")
                            Button("Complete") {}.buttonStyle(.text)
                        }
                        RecordRow(title: "Calendar", meta: "Connected") {
                            StatusBadge("Allowed", tone: .success)
                        }
                        RecordRow(title: "An actionable row", meta: "Opens on click", action: {})
                        RecordRow(title: "Mail", meta: "Read failed") {
                            StatusBadge("Unavailable", tone: .danger)
                            StatusBadge("Stopped", tone: .interrupted)
                            StatusBadge("Running", tone: .active)
                            StatusBadge("Untoned", tone: nil)
                        }
                    }
                }
                Panel("Subpanel", variant: .subpanel) {
                    Facts {
                        FactRow("Hub") { Text(verbatim: path).font(TextRole.mono.font) }
                        FactRow("Next exact action") { Text(verbatim: "Render the snapshots").fontWeight(.semibold) }
                        FactRow("Record") { ShortId("0f3a9c21-1b2c-4d5e-8f90-123456789abc", kind: "record ID") }
                        FactRow("Hash") { ShortId("sha256:" + String(repeating: "ab", count: 32), kind: "hash") }
                    }
                }
                Tray {
                    Facts([Fact("Folder", "03-daily", monospaced: true), Fact("Template", "None")])
                }
                Panel("Fields", variant: .plain) {
                    SearchField("Filter projects", text: $query)
                    BoxedTextField("~/github/project", text: $text, monospaced: true)
                    BoxedTextField("Bearer token", text: $secret, secure: true)
                    LabeledField("Title", hint: "A short name for the event.") {
                        TextField("", text: $text, prompt: Text("Standup")).fieldChrome(focused: false)
                    }
                    HStack(spacing: Space.s4) {
                        Toggle(isOn: $showDone) { Text("Show done") }.toggleStyle(.quiet)
                        Toggle(isOn: $dueToday) { Text("Due today") }.toggleStyle(.quiet)
                        Kbd("⌘K")
                        Kbd("esc")
                        StreamingDots(label: "Working")
                    }
                    FormFooter(hint: "Saved to tasks.json.") {
                        Button("Cancel") {}.buttonStyle(.secondary)
                        Button("Add") {}.buttonStyle(.primary)
                    }
                }
                VStack(alignment: .leading, spacing: 0) {
                    SettingsRow("Enable the Assistant", description: "Questions are sent to Anthropic.") {
                        Toggle("", isOn: $showDone).toggleStyle(.switch).labelsHidden()
                    }
                    SettingsRow("Model", description: "The model ID.", stacked: true, divider: false) {
                        StatusBadge("Saved", tone: nil)
                    } control: {
                        BoxedTextField("claude-opus-5-5", text: $text, monospaced: true)
                    }
                }
                InfoBanner(text: "Mail returned a limited read; 100 of more messages are shown.")
                PermissionPrompt(kind: .reminders, status: .notRequested) {}
                PermissionPrompt(kind: .calendar, status: .denied) {}
                VaultStatusView(state: .needsReauthorization, style: .inline)
                VaultStatusView(state: .notConfigured)
                NoteLabel(path: path, icon: "doc.text")
                RecordList {
                    RecordRow(title: "A record in the cards variant", meta: "01-projects/atlas", action: {})
                    RecordRow(title: "Another record", meta: "01-projects/reading-list")
                }
            }
            .padding(Metrics.pagePadding)
        }
        .background(Theme.surface)
    }
}
