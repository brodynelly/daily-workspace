import Foundation
import XCTest

@testable import DailyWorkspace

/// The Quick Panel sizes text only through `PanelText` and symbols only through `PanelIcon`, so one table in
/// `QuickPanelPascalTheme.swift` sets the whole panel's proportions (docs/DESIGN-SYSTEM.md, "Quick Panel").
@MainActor
final class QuickPanelDesignTokenTests: XCTestCase {
    func testQuickPanelViewsUseTypeRolesNotSizeLiterals() throws {
        let sources = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/DailyWorkspace/Features/QuickPanel")
        let themeFiles: Set<String> = ["QuickPanelPascalTheme.swift", "QuickPanelFont.swift"]
        let banned = try NSRegularExpression(
            pattern: #"panel(Mono)?Font\(\s*[0-9]|\.system\(size:\s*[0-9]|PascalType\.(mono)?[fF]ont\(\s*[0-9]|"#
                + #"(systemFont|monospacedSystemFont|monospacedDigitSystemFont)\(ofSize:\s*[0-9]"#)
        let enumerator = try XCTUnwrap(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
        var offenders: [String] = []
        for case let url as URL in enumerator where url.pathExtension == "swift" {
            if themeFiles.contains(url.lastPathComponent) { continue }
            let text = try String(contentsOf: url, encoding: .utf8)
            for (index, line) in text.components(separatedBy: "\n").enumerated() {
                let range = NSRange(line.startIndex..., in: line)
                if banned.firstMatch(in: line, range: range) != nil {
                    let code = line.trimmingCharacters(in: .whitespaces)
                    offenders.append("\(url.lastPathComponent):\(index + 1): \(code)")
                }
            }
        }
        XCTAssertEqual(offenders, [], "Size Quick Panel text with .panelText(_:) and symbols with .panelIcon(_:)")
    }

    func testTypeScaleKeepsItsHierarchy() {
        XCTAssertGreaterThan(PanelText.display.size, PanelText.search.size)
        XCTAssertGreaterThan(PanelText.search.size, PanelText.title.size)
        XCTAssertGreaterThan(PanelText.title.size, PanelText.body.size)
        XCTAssertGreaterThan(PanelText.body.size, PanelText.subtitle.size)
        XCTAssertGreaterThan(PanelText.subtitle.size, PanelText.callout.size)
        XCTAssertGreaterThan(PanelText.callout.size, PanelText.caption.size)
        XCTAssertEqual(PanelText.headline.size, PanelText.body.size)
        XCTAssertEqual(Set(PanelText.allCases.filter(\.isMonospaced)), [.code, .codeSmall])
        // A short scale is the point: hierarchy comes from colour tiers and weight, not new sizes.
        XCTAssertLessThanOrEqual(Set(PanelText.allCases.map(\.size)).count, 7)
        XCTAssertLessThan(PanelIcon.micro.size, PanelIcon.small.size)
        XCTAssertLessThan(PanelIcon.inline.size, PanelIcon.leading.size)
    }

    func testKeyCapsGiveEveryModifierItsOwnCap() {
        XCTAssertEqual(QuickPanelKeyCaps.caps("⇧⌘P"), ["⇧", "⌘", "P"])
        XCTAssertEqual(QuickPanelKeyCaps.caps("⌘↵"), ["⌘", "↵"])
        XCTAssertEqual(QuickPanelKeyCaps.caps("⌘"), ["⌘"])
        XCTAssertEqual(QuickPanelKeyCaps.caps("j/k"), ["j/k"])
        XCTAssertEqual(QuickPanelKeyCaps.strokes("^B D"), ["⌃B", "D"])
        XCTAssertEqual(QuickPanelKeyCaps.alternatives("⌥H / ⌥L"), [["⌥H"], ["⌥L"]])
    }

    func testInterfaceSizesGrowAndDefaultIsIdentity() {
        XCTAssertEqual(QuickPanelInterfaceSize.standard.scale, 1)
        let scales = QuickPanelInterfaceSize.allCases.map(\.scale)
        XCTAssertEqual(scales, scales.sorted())
        XCTAssertEqual(Set(QuickPanelInterfaceSize.allCases.map(\.title)).count, QuickPanelInterfaceSize.allCases.count)
        let controller = QuickPanelController()
        XCTAssertEqual(controller.interfaceSize, .standard, "No model means the default size, never a guess")
        XCTAssertEqual(controller.renderScale(for: "home"), 1)
    }
}
