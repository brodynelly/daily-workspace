import AppKit
import XCTest

@testable import DailyWorkspace

@MainActor
final class QuickPanelCommandPaletteTests: XCTestCase {
    func testMusicIsAbsentFromPanelNavigation() {
        let panel = QuickPanelController()
        XCTAssertFalse(QuickPanelRoute.visibleRoutes.contains(.music))
        XCTAssertFalse(panel.paletteItems.contains { $0.id == "route:music" })
        XCTAssertFalse(panel.menuChoices(named: "Window").contains { $0.command == "route:music" })
        XCTAssertNil(QuickPanelController.vimNumberRoutes["0"])
        XCTAssertNil(KeyboardShortcutCatalog.definitions.first { $0.id == "panel.music" })
    }

    func testCommandPaletteShortcutStaysInsidePanel() {
        let panel = QuickPanelController()
        var opened: AppSection?
        panel.openWorkspace = { opened = $0 }
        XCTAssertTrue(panel.handleKey(keyCode: 40, characters: "k", modifiers: .command))
        XCTAssertTrue(panel.palette.isVisible)
        XCTAssertNil(opened)

        for character in "proj" {
            XCTAssertTrue(panel.handleKey(keyCode: 0, characters: String(character)))
        }
        XCTAssertEqual(panel.palette.query, "proj")
        XCTAssertEqual(panel.query, "")
        XCTAssertTrue(panel.handleKey(keyCode: 36))
        XCTAssertFalse(panel.palette.isVisible)
        XCTAssertEqual(panel.currentRoute, .projects)
        XCTAssertNil(opened)

        XCTAssertTrue(panel.handleKey(keyCode: 40, characters: "k", modifiers: .command))
        XCTAssertTrue(panel.handleKey(keyCode: 53))
        XCTAssertFalse(panel.palette.isVisible)
        XCTAssertEqual(panel.currentRoute, .projects)
    }

    func testMenuKeyOpensMenuInPopupStyle() {
        let panel = QuickPanelController()
        XCTAssertTrue(panel.handleKey(keyCode: 46, characters: "m"))
        XCTAssertTrue(panel.palette.isVisible)
        XCTAssertEqual(panel.palette.title, "MENU")
        XCTAssertTrue(panel.visiblePaletteItems.contains { $0.group == "File" && $0.title == "Refresh" })
        XCTAssertTrue(panel.handleKey(keyCode: 53))
        XCTAssertFalse(panel.palette.isVisible)

        XCTAssertTrue(panel.handleKey(keyCode: 3, characters: "f", modifiers: .option))
        XCTAssertEqual(panel.palette.title, "FILE")
        XCTAssertTrue(panel.visiblePaletteItems.allSatisfy { $0.group == "File" })
    }

    func testInterfaceSizeItemsCheckTheCurrentSizeAndStoreTheChoice() {
        let model = AppModel(dependencies: .test())
        let panel = QuickPanelController()
        panel.model = model
        let groups = panel.paletteItems.map(\.group).reduce(into: [String]()) { if $0.last != $1 { $0.append($1) } }
        XCTAssertEqual(groups, ["Go to", "Actions", "Appearance", "Daily Workspace"], "each group is contiguous")
        let sizes = panel.paletteItems.filter { $0.id.hasPrefix("interfaceSize:") }
        XCTAssertEqual(
            sizes.map(\.title), ["Interface Size: Default", "Interface Size: Large", "Interface Size: Larger"])
        XCTAssertEqual(sizes.map(\.checked), [true, false, false])
        XCTAssertTrue(sizes.allSatisfy { $0.group == "Appearance" })

        XCTAssertTrue(panel.handleKey(keyCode: 40, characters: "k", modifiers: .command))
        for character in "larger" {
            XCTAssertTrue(panel.handleKey(keyCode: 0, characters: String(character)))
        }
        XCTAssertEqual(panel.visiblePaletteItems.map(\.id), ["interfaceSize:larger"])
        XCTAssertTrue(panel.handleKey(keyCode: 36))
        XCTAssertFalse(panel.palette.isVisible)
        XCTAssertEqual(panel.interfaceSize, .larger)
        XCTAssertEqual(model.preferences.quickPanelZoom[QuickPanelInterfaceSize.preferenceKey], 1.25)
        XCTAssertEqual(panel.paletteItems.filter(\.checked).map(\.id), ["interfaceSize:larger"])

        panel.paletteItems.first { $0.id == "interfaceSize:standard" }?.perform()
        XCTAssertEqual(panel.interfaceSize, .standard)
        XCTAssertNil(model.preferences.quickPanelZoom[QuickPanelInterfaceSize.preferenceKey])
    }

    func testActionPanelSizesToItsRows() {
        typealias Layout = QuickPanelCommandPaletteOverlay.Layout
        let item = { (id: String, group: String) in
            QuickPanelPaletteItem(id: id, title: id, symbol: "circle", group: group) {}
        }
        XCTAssertEqual(Layout.listHeight(for: []), Layout.emptyHeight)
        let items = [item("a", "One"), item("b", "One"), item("c", "Two")]
        XCTAssertEqual(
            Layout.listHeight(for: items), 3 * Layout.rowHeight + 2 * Layout.labelHeight + 2 * Layout.listInset)
    }

    func testOnlyRunningAttentionAndStaleStatusesAreTintedTags() {
        XCTAssertEqual(QuickPanelRowSignal(status: "running"), .running)
        XCTAssertEqual(QuickPanelRowSignal(status: "Busy"), .running)
        XCTAssertEqual(QuickPanelRowSignal(status: "attention"), .attention)
        XCTAssertEqual(QuickPanelRowSignal(status: "stale"), .stale)
        for neutral in ["idle", "ended", "completed", "not reporting", "", "1 tabs · current"] {
            XCTAssertNil(QuickPanelRowSignal(status: neutral), neutral)
        }
        let panel = QuickPanelController()
        let skin = QuickPanelPascalSkin(controller: panel)
        var row = QuickPanelDataRow(id: "agent-session:a", title: "Claude", detail: "", group: "Agents")
        row.status = "idle"
        XCTAssertEqual(skin.badgeGround(for: row, hasAttention: false), PascalInk.header)
        XCTAssertEqual(skin.badgeGround(for: row, hasAttention: true), PascalInk.coralSoft)
        row.status = "running"
        XCTAssertEqual(skin.badgeTint(for: row, hasAttention: false), PascalInk.cyan)
        XCTAssertEqual(skin.badgeGround(for: row, hasAttention: false), PascalInk.cyanSoft)
    }

    func testMusicRowsKeepTheirPlayHintInTheFooter() {
        let panel = QuickPanelController()
        panel.currentRoute = .music
        let row = QuickPanelDataRow(id: "music:1", title: "Song", detail: "", group: "Music")
        XCTAssertEqual(
            QuickPanelPascalSkin(controller: panel).actionHints(for: row), [.init(keys: "↵", label: "play")])
    }

    func testQuestionMarkOpensAIPageAndSlashOpensSearch() {
        let panel = QuickPanelController()
        XCTAssertTrue(panel.handleKey(keyCode: 44, characters: "/"))
        XCTAssertEqual(panel.focusedPane, "command")
        XCTAssertTrue(panel.handleKey(keyCode: 53))
        XCTAssertEqual(panel.focusedPane, "document")

        XCTAssertTrue(panel.handleKey(keyCode: 44, characters: "?", modifiers: .shift))
        XCTAssertTrue(panel.aiPopup.isVisible)
        // Typing, including vim letters and `?`, belongs to the AI field.
        XCTAssertFalse(panel.handleKey(keyCode: 38, characters: "j"))
        XCTAssertFalse(panel.handleKey(keyCode: 44, characters: "?", modifiers: .shift))
        XCTAssertEqual(panel.query, "")
        XCTAssertEqual(panel.vimHints.first?.1, "Ask")
        XCTAssertTrue(panel.handleKey(keyCode: 53))
        XCTAssertFalse(panel.aiPopup.isVisible)
    }

    func testMonitorSortKeys() {
        let panel = QuickPanelController()
        panel.navigate(to: .monitor)
        panel.monitor.apply(processes: [
            .init(pid: 5, cpu: 1, memoryPercent: 0, residentKB: 900, name: "beta"),
            .init(pid: 9, cpu: 40, memoryPercent: 0, residentKB: 100, name: "Alpha"),
        ])
        panel.updateRows()
        XCTAssertEqual(panel.monitor.sortedProcesses.map(\.pid), [9, 5], "CPU, highest first")
        XCTAssertTrue(panel.handleKey(keyCode: 47, characters: ">", modifiers: .shift))
        XCTAssertEqual(panel.monitor.sort, .pid)
        XCTAssertEqual(panel.monitor.sortedProcesses.map(\.pid), [5, 9])
        XCTAssertTrue(panel.handleKey(keyCode: 43, characters: "<", modifiers: .shift))
        XCTAssertTrue(panel.handleKey(keyCode: 43, characters: "<", modifiers: .shift))
        XCTAssertEqual(panel.monitor.sort, .memory)
        XCTAssertEqual(panel.rows.map(\.id), ["process:5", "process:9"])
        XCTAssertTrue(panel.handleKey(keyCode: 34, characters: "i"))
        XCTAssertEqual(panel.rows.map(\.id), ["process:9", "process:5"])
    }

    func testAgentHeadingsCountOnlySourceRecords() {
        let panel = QuickPanelController()
        panel.currentRoute = .agents
        let skin = QuickPanelPascalSkin(controller: panel)
        let notice = QuickPanelDataRow(id: "luuna:binding", title: "Choose a project", detail: "", group: "Luuna runs")
        let run = QuickPanelDataRow(
            id: "luuna:run:p:1", title: "Run", detail: "", group: "Luuna runs", nativeRunID: "1")
        XCTAssertEqual(skin.sectionHeadings(in: [notice], at: 0).map(\.context), [""])
        XCTAssertEqual(skin.sectionHeadings(in: [run, notice], at: 0).map(\.context), ["1 run"])
        XCTAssertEqual(skin.sectionHeadings(in: [run, notice], at: 1), [])
        let rows: [QuickPanelDataRow] = [
            .init(id: "agent-session:a", title: "Claude", detail: "", group: "Agents"),
            .init(id: "agent:3", title: "Kitty", detail: "", group: "Agents"),
            .init(id: "agent-sessions:store", title: "Unavailable", detail: "", group: "Agents"),
        ]
        XCTAssertEqual(skin.sectionHeadings(in: rows, at: 0).map(\.context), ["2 sessions"])
    }

    func testPanelFontRespectsExplicitFaceAndUsesSystemByDefault() throws {
        XCTAssertEqual(QuickPanelControlConfiguration().font, "System")
        let selected = try JSONDecoder().decode(
            QuickPanelControlConfiguration.self, from: Data(#"{"font":"VGA"}"#.utf8))
        XCTAssertEqual(PascalType.name(selected.font), BundledFonts.vgaName ?? "VGA")
        XCTAssertEqual(PascalType.name("JetBrains Mono"), "JetBrains Mono")
    }

    func testPausedTrackIsNotMarkedPlaying() {
        let track = QuickPanelMusicStatus.Track(id: "song", name: "Track", artist: "", album: "", duration: 10)
        for state in ["paused", "stopped", "playing"] {
            let status = QuickPanelMusicStatus(state: state, volume: 50, track: track, position: 2)
            XCTAssertEqual(status.playingTrackID, state == "playing" ? track.id : nil)
        }
    }

    func testKeyCapsSplitStrokesAndShowControl() {
        XCTAssertEqual(QuickPanelKeyCaps.strokes("^B D"), ["⌃B", "D"])
        XCTAssertEqual(QuickPanelKeyCaps.strokes("[ ]"), ["[", "]"])
        XCTAssertEqual(QuickPanelKeyCaps.strokes(" j/k "), ["j/k"])

        XCTAssertEqual(QuickPanelKeyCaps.alternatives("⌥H / ⌥L"), [["⌥H"], ["⌥L"]])
        XCTAssertEqual(QuickPanelKeyCaps.alternatives("Space f f / ⌃^"), [["Space", "f", "f"], ["⌃^"]])
        XCTAssertEqual(QuickPanelKeyCaps.alternatives("j/k"), [["j/k"]])
        XCTAssertEqual(QuickPanelKeyCaps.alternatives(""), [])
        XCTAssertEqual(QuickPanelKeyCaps.alternatives("   "), [])
    }
}
