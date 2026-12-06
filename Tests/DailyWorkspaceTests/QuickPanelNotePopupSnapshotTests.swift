import AppKit
import SwiftUI
import XCTest

@testable import DailyWorkspace

/// Opt-in snapshots of the note popup, gated like `QuickPanelSnapshotTests`: skipped unless `DW_SNAPSHOT_DIR` is set.
///
///     DW_SNAPSHOT_DIR=/tmp/qp swift test --filter QuickPanelNotePopupSnapshotTests
///
/// Writes `notePopup-<scene>.png`: the popup's own view on its glass over a dark desktop gradient. Documents live in
/// memory and their saves are never called, so nothing reads or writes a vault or runs `lu`.
@MainActor
final class QuickPanelNotePopupSnapshotTests: XCTestCase {
    private static let margin: CGFloat = 48
    private var windows: [NSWindow] = []

    override func tearDown() {
        for window in windows {
            window.orderOut(nil)
            window.contentView = nil
            window.close()
        }
        windows = []
        super.tearDown()
    }

    func testRenderTheNotePopup() throws {
        guard let path = ProcessInfo.processInfo.environment["DW_SNAPSHOT_DIR"], !path.isEmpty else {
            throw XCTSkip("Set DW_SNAPSHOT_DIR to render note popup snapshots.")
        }
        let directory = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        _ = NSApplication.shared
        SnapshotFonts.registerRepositoryFonts()
        let note = QuickPanelSnapshotFixtures.markdownNote
        let today = "# 2026-12-05\n\n## Daily Note\n\n- Land the note popup\n- Review the board edits\n\n## Work\n\n"
        let daily = { self.document(.dailyNote, "Today", "03-daily/2026-12-05.md", today) }
        let inbox = { self.document(.note, "harness-basics", "00-inbox/harness-basics.md", note) }
        let fleeting = document(
            .fleetingNote, "Deep Dive: Harness Basics", "00-inbox/deep-dive-harness-basics.md",
            "# Deep Dive: Harness Basics\n\n## Captures\n\n", editable: true, isNew: true)
        let scenes = [
            Scene(name: "daily", document: daily()),
            Scene(name: "note", document: inbox()),
            Scene(
                name: "ticket",
                document: document(
                    .ticket, "Keep the reading column clear", "Luuna · daily-workspace · tkt_fixture",
                    "## Intent\n\nKeep source identity and reviewed writes visible at narrow widths.\n", editable: true)
            ),
            Scene(
                name: "newTicket",
                document: document(
                    .ticket, "", "Luuna · daily-workspace",
                    "## Intent\n\n\n## Acceptance criteria\n\n- ", editable: true, isNew: true)),
            Scene(name: "fleeting", document: fleeting),
            Scene(name: "actions", document: inbox()) { $0.toggleActions() },
            Scene(name: "slash", document: daily()) { Self.type("/h", in: $0) },
        ]
        for scene in scenes {
            try render(scene.document, name: "notePopup-\(scene.name)", in: directory, prepare: scene.prepare)
        }
    }

    private struct Scene {
        let name: String
        let document: QuickPanelNoteDocument
        var prepare: (QuickPanelNoteEditor) -> Void = { _ in }
    }

    private func document(
        _ kind: QuickPanelNoteDocument.Kind, _ title: String, _ location: String, _ text: String,
        editable: Bool = false, isNew: Bool = false
    ) -> QuickPanelNoteDocument {
        QuickPanelNoteDocument(
            kind: kind, title: title, titleIsEditable: editable, titlePlaceholder: editable ? "Note title" : "",
            location: location, text: text, initialCursor: text.utf16.count, isNew: isNew,
            save: { _ in .failed("Snapshots never save") })
    }

    /// Types at the end of the note, as a person would, so the slash menu opens from the text view itself.
    private static func type(_ text: String, in editor: QuickPanelNoteEditor) {
        let end = (editor.textView.string as NSString).length
        editor.textView.setSelectedRange(NSRange(location: end, length: 0))
        for character in text {
            editor.textView.insertText(String(character), replacementRange: editor.textView.selectedRange())
        }
    }

    private func render(
        _ document: QuickPanelNoteDocument, name: String, in directory: URL,
        prepare: (QuickPanelNoteEditor) -> Void
    ) throws {
        let popup = QuickPanelNotePopupController.defaultSize
        let size = CGSize(width: popup.width + 2 * Self.margin, height: popup.height + 2 * Self.margin)
        let window = NSWindow(
            contentRect: NSRect(origin: CGPoint(x: -30_000, y: -30_000), size: size), styleMask: [.borderless],
            backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.appearance = NSAppearance(named: .darkAqua)
        windows.append(window)

        let editor = QuickPanelNoteEditor(document: document)
        let bounds = NSRect(origin: .zero, size: popup)
        let glass = NSVisualEffectView(frame: NSRect(origin: CGPoint(x: Self.margin, y: Self.margin), size: popup))
        glass.material = .hudWindow
        glass.blendingMode = .withinWindow
        glass.state = .active
        glass.appearance = NSAppearance(named: .darkAqua)
        glass.wantsLayer = true
        glass.layer?.cornerRadius = PascalMetrics.panelCornerRadius
        glass.layer?.cornerCurve = .continuous
        glass.layer?.masksToBounds = true
        let host = NSHostingView(rootView: QuickPanelNotePopupView(editor: editor, document: document))
        host.frame = bounds
        host.sizingOptions = []
        editor.host = host
        glass.addSubview(host)
        let backdrop = NotePopupBackdrop(frame: NSRect(origin: .zero, size: size))
        backdrop.addSubview(glass)
        window.contentView = backdrop
        window.orderFrontRegardless()
        window.makeFirstResponder(editor.textView)
        RunLoopSpin.spin(for: 0.3)
        prepare(editor)
        RunLoopSpin.spin(for: 0.4)
        window.layoutIfNeeded()
        window.displayIfNeeded()

        let image: NSBitmapImageRep
        if let composite = WindowServerCapture.image(of: window) {
            image = NSBitmapImageRep(cgImage: composite)
        } else if let cached = backdrop.bitmapImageRepForCachingDisplay(in: backdrop.bounds) {
            backdrop.cacheDisplay(in: backdrop.bounds, to: cached)
            image = cached
        } else {
            throw TestFailure("\(name): the popup could not be drawn")
        }
        guard let png = image.representation(using: .png, properties: [:]) else {
            throw TestFailure("\(name): the popup could not be encoded")
        }
        try png.write(to: directory.appendingPathComponent("\(name).png"))
    }
}

/// A dark desktop gradient, so the popup's glass reads as it does over a real desktop.
private final class NotePopupBackdrop: NSView {
    override func draw(_ dirtyRect: NSRect) {
        let colors = [
            NSColor(srgbRed: 0.08, green: 0.09, blue: 0.24, alpha: 1),
            NSColor(srgbRed: 0.27, green: 0.13, blue: 0.36, alpha: 1),
        ]
        NSGradient(colors: colors)?.draw(in: bounds, angle: -60)
    }
}
