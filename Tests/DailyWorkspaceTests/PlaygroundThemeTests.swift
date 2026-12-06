import XCTest

@testable import DailyWorkspace

/// The Playground system's own pieces: ink outlines on controls, the sidebar rail's tiles and selection, and the
/// push buttons' labels stay legible in both appearances.
final class PlaygroundThemeTests: XCTestCase {
    /// Playground's ink outlines: a control's edge reaches 3:1 on every ground it sits on (in dark the card ink
    /// would vanish, so controls take a lavender edge), and the rail's current-screen outline reaches 3:1 on the
    /// rail.
    func testControlEdgesMeetNonTextContrast() {
        for dark in [false, true] {
            for ground in [ColorToken.surface, .surfaceRaised, .field, .sidebar] {
                assertContrast(.controlEdge, on: ground, dark: dark, atLeast: 3)
            }
            assertContrast(.sidebarSelectedEdge, on: .sidebar, dark: dark, atLeast: 3)
            assertContrast(.focusRing, on: .sidebar, dark: dark, atLeast: 3)
        }
    }

    /// Every screen's tile carries its glyph at 3:1 or better (the glyph is the tile's only content), and the
    /// rail's text reads on the rail and on the current screen's card.
    func testSidebarTilesAndTextStayLegible() {
        for dark in [false, true] {
            for section in AppSection.allCases {
                assertContrast(section.tileGlyphToken, on: section.tileToken, dark: dark, atLeast: 3)
            }
            for ground in [ColorToken.sidebar, .sidebarSelected] {
                assertContrast(.ink, on: ground, dark: dark, atLeast: 4.5)
                assertContrast(.inkBody, on: ground, dark: dark, atLeast: 4.5)
                assertContrast(.inkMuted, on: ground, dark: dark, atLeast: 4.5)
            }
            assertContrast(.surface, on: .ink, dark: dark, atLeast: 4.5)
        }
        XCTAssertEqual(Set(AppSection.allCases.map(\.tileToken.name)).count, AppSection.allCases.count)
    }

    /// The push buttons' label on their fill: ink on the yellow and on the raised fill, the danger ink on danger.
    func testPushButtonLabelsMeetAA() {
        for dark in [false, true] {
            for variant in [WorkspaceButtonStyle.Variant.secondary, .primary, .danger] {
                let tokens = PlaygroundPushButtonStyle.tokens(variant)
                assertContrast(tokens.ink, on: tokens.fill, dark: dark, atLeast: 4.5)
            }
            assertContrast(.inkDisabled, on: .surfaceDisabled, dark: dark, atLeast: 2.5)
        }
    }

    /// The Playroom washes keep every body ink at AA in both appearances, cobalt keeps its white ink, and a name
    /// always gets the same wash.
    func testWashesKeepTextLegible() {
        for dark in [false, true] {
            for wash in Wash.allCases {
                for ink in [ColorToken.ink, .inkBody, .inkMuted] {
                    assertContrast(ink, on: wash.token, dark: dark, atLeast: 4.5)
                }
            }
            assertContrast(.inkOnAccent, on: .washCobalt, dark: dark, atLeast: 4.5)
        }
        XCTAssertEqual(Wash.stable(for: "daily-workspace"), Wash.stable(for: "daily-workspace"))
        XCTAssertNotEqual(Wash.ordered(0), Wash.ordered(1))
        XCTAssertEqual(Wash.ordered(Wash.allCases.count), Wash.ordered(0))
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
