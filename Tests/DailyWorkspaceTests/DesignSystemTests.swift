import DailyCore
import SwiftUI
import XCTest

@testable import DailyWorkspace

/// The visual foundation: the seven screens, the tone taxonomy and the colour roles' contrast, computed from
/// the hex tokens copied from Luuna's `tokens.css`.
final class DesignSystemTests: XCTestCase {
    // MARK: Screens

    func testSectionsAreTheNineScreensInOrder() {
        XCTAssertEqual(
            AppSection.allCases.map(\.title),
            ["Today", "Projects", "Open Loops", "Notes", "Calendar", "Assistant", "Feed", "Mail", "Reminders"])
    }

    @MainActor
    func testDefaultSectionShortcutsAreCommandOneToNine() throws {
        let preferences = Preferences(store: InMemorySettings())
        for (index, section) in AppSection.allCases.enumerated() {
            let command = AppCommand.go(section)
            let binding = try XCTUnwrap(KeyboardShortcutCatalog.binding(for: command.id, preferences: preferences))
            XCTAssertEqual(KeyboardShortcutCatalog.label(for: binding), "⌘\(index + 1)")
            XCTAssertEqual(command.configuredShortcut(using: preferences)?.key.character, Character(String(index + 1)))
        }
    }

    func testEverySectionHasOneDescriptiveSentence() {
        for section in AppSection.allCases {
            let sentence = section.description
            XCTAssertTrue(sentence.hasSuffix("."), section.title)
            XCTAssertEqual(sentence.filter { $0 == "." }.count, 1, "\(section.title): one sentence")
            XCTAssertFalse(section.symbol.isEmpty)
        }
    }

    @MainActor
    func testRebindingUpdatesMenuShortcutAndDisplayedKeycap() {
        let preferences = Preferences(store: InMemorySettings())
        let command = AppCommand.go(.today)
        let custom = ShortcutBinding(ShortcutStroke("0", modifiers: .command))
        if case .failure(let error) = KeyboardShortcutCatalog.set(custom, for: command.id, preferences: preferences) {
            XCTFail("Unexpected shortcut conflict: \(error)")
        }
        XCTAssertEqual(command.configuredShortcut(using: preferences)?.key.character, "0")
        XCTAssertEqual(command.configuredLabel(using: preferences), "⌘0")
    }

    @MainActor
    func testPaletteListsTheScreensThenSearch() {
        let screens = AppCommand.paletteCommands.prefix(AppSection.allCases.count)
        XCTAssertEqual(Array(screens), AppSection.allCases.map(AppCommand.go))
        XCTAssertTrue(AppCommand.paletteCommands.contains(.searchNotes))
        let preferences = Preferences(store: InMemorySettings())
        XCTAssertEqual(AppCommand.searchNotes.configuredLabel(using: preferences), "⇧⌘F")
        let shortcuts = AppCommand.paletteCommands.map { $0.configuredLabel(using: preferences) }.filter { !$0.isEmpty }
        XCTAssertEqual(Set(shortcuts).count, shortcuts.count, "no two commands share a shortcut")
    }

    @MainActor
    func testSearchNotesOpensNotesInSearchMode() {
        let model = AppModel(dependencies: .test())
        model.navigation.section = .today
        CommandRunner(model: model, openWindow: EnvironmentValues().openWindow).run(.searchNotes)
        XCTAssertEqual(model.navigation.section, .notes)
        XCTAssertEqual(model.navigation.notesMode, .search)
    }

    // MARK: Tones

    func testEveryToneHasADistinctMark() {
        let marks = Tone.allCases.map(\.mark)
        XCTAssertEqual(Tone.allCases.count, 6)
        XCTAssertEqual(Set(marks).count, Tone.allCases.count)
        XCTAssertEqual(Set(marks), Set(Tone.Mark.allCases))
    }

    func testInterruptionIsNeverDangerAndOnlySuccessIsGreen() {
        XCTAssertNotEqual(Tone.interrupted.markToken, Tone.danger.markToken)
        let green = Tone.allCases.filter { $0.markToken == .success }
        XCTAssertEqual(green, [.success])
    }

    func testVaultStatusLine() {
        let url = URL(fileURLWithPath: "/tmp/vault")
        XCTAssertEqual(VaultSession.State.available(url).statusTone, .success)
        XCTAssertEqual(VaultSession.State.available(url).statusLabel, "Vault connected")
        XCTAssertEqual(VaultSession.State.needsReauthorization.statusTone, .attention)
        XCTAssertEqual(VaultSession.State.unavailable("gone").statusTone, .danger)
        XCTAssertEqual(VaultSession.State.notConfigured.statusTone, .neutral)
    }

    // MARK: Colour

    func testTokensMatchCurrentPalette() {
        XCTAssertEqual(ColorToken.surface.light, RGBA(hex: "#f9f9f9"))
        XCTAssertEqual(ColorToken.surface.dark, RGBA(hex: "#212121"))
        XCTAssertEqual(ColorToken.surfaceRaised.light, RGBA(hex: "#ffffff"))
        XCTAssertEqual(ColorToken.surfaceRaised.dark, RGBA(hex: "#303030"))
        XCTAssertEqual(ColorToken.accent.light, RGBA(hex: "#0169cc"))
        XCTAssertEqual(ColorToken.accent.dark, RGBA(hex: "#0285ff"))
        XCTAssertEqual(ColorToken.highlight.light, RGBA(hex: "#181818"))
        XCTAssertEqual(ColorToken.highlight.dark, RGBA(hex: "#f3f3f3"))
        XCTAssertEqual(ColorToken.edge.light, RGBA(hex: "#0d0d0d", alpha: 0.10))
        XCTAssertEqual(ColorToken.edge.dark, RGBA(hex: "#ffffff", alpha: 0.12))
        XCTAssertEqual(ColorToken.scrim.dark.alpha, 0.50)
        XCTAssertEqual(Set(ColorToken.all.map(\.name)).count, ColorToken.all.count, "role names are unique")
    }

    func testTextMeetsAAOnSurfacesInBothSchemes() {
        for dark in [false, true] {
            for ground in [ColorToken.surface, .surfaceRaised] {
                for ink in [ColorToken.ink, .inkBody, .inkMuted] {
                    assertContrast(ink, on: ground, dark: dark, atLeast: 4.5)
                }
            }
        }
    }

    func testAccentMeetsNonTextContrastOnTheSurface() {
        for dark in [false, true] {
            assertContrast(.accent, on: .surface, dark: dark, atLeast: 3)
            assertContrast(.accentText, on: .surface, dark: dark, atLeast: 4.5)
            assertContrast(.inkOnAccent, on: .accent, dark: dark, atLeast: 4.5)
        }
    }

    func testToneTextMeetsAAOnItsGroundAndMarksMeetThreeToOne() {
        for dark in [false, true] {
            for tone in Tone.allCases {
                assertContrast(tone.foregroundToken, on: tone.backgroundToken, dark: dark, atLeast: 4.5)
                assertContrast(tone.markToken, on: .surface, dark: dark, atLeast: 3)
            }
        }
    }

    /// Increase Contrast: hairlines and edges reach 3:1 and muted text 4.5:1 on the surfaces and the grouped fill,
    /// disabled text 3:1 (WCAG exempts it; Increase Contrast should still make it legible). The values come from
    /// other palette roles, and every other role keeps its own.
    func testIncreaseContrastStrengthensLinesAndMutedText() {
        for dark in [false, true] {
            for ground in [ColorToken.surface, .surfaceRaised, .fill] {
                for line in [ColorToken.separator, .border] {
                    assertContrast(line, on: ground, dark: dark, increased: true, atLeast: 3)
                }
                for ink in [ColorToken.inkMuted, .inkSubdued] {
                    assertContrast(ink, on: ground, dark: dark, increased: true, atLeast: 4.5)
                }
                assertContrast(.inkDisabled, on: ground, dark: dark, increased: true, atLeast: 3)
            }
        }
        // Values from other palette roles, not new colours.
        XCTAssertEqual(ColorToken.separator.increasedContrast?.light, RGBA(hex: "#5d5d5d"))
        XCTAssertEqual(ColorToken.separator.increasedContrast?.dark, ColorToken.borderStrong.dark)
        XCTAssertEqual(ColorToken.inkMuted.increasedContrast?.light, ColorToken.inkBody.light)
        XCTAssertEqual(ColorToken.inkMuted.increasedContrast?.dark, ColorToken.inkBody.dark)
        for token in ColorToken.all where token.increasedContrast == nil {
            XCTAssertEqual(token.value(dark: false, increasedContrast: true), token.light, token.name)
            XCTAssertEqual(token.value(dark: true, increasedContrast: true), token.dark, token.name)
        }
    }

    /// The dynamic colour picks the Increase Contrast values when the appearance is a high-contrast one. macOS only
    /// hands out those appearances while the setting is on, so this checks what it can here.
    func testDynamicColourFollowsIncreaseContrast() throws {
        XCTAssertFalse(ColorToken.isIncreasedContrast(try XCTUnwrap(NSAppearance(named: .aqua))))
        XCTAssertFalse(ColorToken.isIncreasedContrast(try XCTUnwrap(NSAppearance(named: .darkAqua))))
        guard let contrast = NSAppearance(named: .accessibilityHighContrastAqua),
            ColorToken.isIncreasedContrast(contrast)
        else { throw XCTSkip("macOS gives a high-contrast appearance only while Increase Contrast is on.") }
        XCTAssertFalse(ColorToken.isDark(contrast))
        var red: CGFloat = -1
        contrast.performAsCurrentDrawingAppearance {
            red = ColorToken.separator.nsColor.usingColorSpace(.sRGB)?.redComponent ?? -1
        }
        XCTAssertEqual(red, 0x5d / 255, accuracy: 0.001, "the separator takes its Increase Contrast value")
    }

    func testContrastFormula() {
        XCTAssertEqual(RGBA(hex: "#000000").contrast(with: RGBA(hex: "#ffffff")), 21, accuracy: 0.001)
        XCTAssertEqual(RGBA(hex: "#777777").contrast(with: RGBA(hex: "#777777")), 1, accuracy: 0.001)
    }

    func testDynamicColourFollowsTheAppearance() throws {
        let dark = try XCTUnwrap(NSAppearance(named: .darkAqua))
        let light = try XCTUnwrap(NSAppearance(named: .aqua))
        XCTAssertTrue(ColorToken.isDark(dark))
        XCTAssertFalse(ColorToken.isDark(light))
        var resolved: [CGFloat] = []
        for appearance in [light, dark] {
            appearance.performAsCurrentDrawingAppearance {
                let color = ColorToken.surface.nsColor.usingColorSpace(.sRGB)
                resolved.append(color?.redComponent ?? -1)
            }
        }
        XCTAssertEqual(resolved[0], 0xf9 / 255, accuracy: 0.001)
        XCTAssertEqual(resolved[1], 0x21 / 255, accuracy: 0.001)
    }

    // MARK: Type and identities

    /// The OpenAI Apps SDK UI scale in SF Pro (text) and SF Mono (identities).
    func testTypeRolesFollowThePlaygroundScale() {
        let sizes: [TextRole: CGFloat] = [
            .body: 14, .bodyStrong: 14, .bodySmall: 12, .label: 14, .caption: 11, .overline: 11, .mono: 12,
            .sectionTitle: 16, .metric: 28, .pageTitle: 24, .wordmark: 15,
        ]
        let weights: [TextRole: Font.Weight] = [
            .body: .regular, .bodyStrong: .semibold, .bodySmall: .regular, .label: .medium, .caption: .regular,
            .overline: .semibold, .mono: .regular, .sectionTitle: .semibold, .metric: .semibold, .pageTitle: .semibold,
            .wordmark: .semibold,
        ]
        for (role, size) in sizes {
            XCTAssertEqual(role.size, size, "\(role)")
            XCTAssertEqual(role.weight, weights[role], "\(role)")
        }
        XCTAssertEqual(TextRole.body.lineHeightPoints, 20)
        XCTAssertEqual(TextRole.pageTitle.lineHeightPoints, 28)
        XCTAssertEqual(TextRole.sectionTitle.lineHeightPoints, 24)
        for role in TextRole.allCases {
            let expected: TextRole.Family =
                (role == .mono || role == .monoCaption) ? .mono : .text
            XCTAssertEqual(role.family, expected, "\(role)")
            XCTAssertGreaterThanOrEqual(role.leading, 0)
            XCTAssertEqual(role.lineHeight, role.lineHeightPoints / role.size, accuracy: 0.0001)
        }
    }

    @MainActor
    func testShortIdShowsEightHexDigits() {
        XCTAssertEqual(ShortId.shortForm("ticket-0f3a9c21-1b2c-4d5e-8f90-123456789abc"), "0f3a9c21")
        XCTAssertEqual(ShortId.shortForm("0F3A9C21-1B2C-4D5E-8F90-123456789ABC"), "0f3a9c21")
        XCTAssertEqual(ShortId.shortForm("9ea1d23f5c0e8b7a6d4c3b2a1f0e9d8c7b6a5f4e"), "9ea1d23f")
        XCTAssertEqual(ShortId.shortForm("sha256:" + String(repeating: "ab", count: 32)), "sha256:abababababab")
        XCTAssertEqual(ShortId.shortForm("9ea1d23"), "9ea1d23")
        XCTAssertEqual(ShortId.shortForm("project:alpha"), "project:alpha")
    }

    func testSelectedAndMutedStatesStayReadable() {
        for dark in [false, true] {
            // Selected tabs and palette rows: accent text on the accent-soft ground.
            assertContrast(.accentText, on: .accentSoft, dark: dark, atLeast: 4.5)
            // Selected list rows, and muted text on the grouped and inset grounds.
            assertContrast(.ink, on: .controlSelected, dark: dark, atLeast: 4.5)
            for ground in [ColorToken.surfaceMuted, .fill, .surfaceOverlay, .field] {
                assertContrast(.inkMuted, on: ground, dark: dark, atLeast: 4.5)
            }
        }
    }

    func testIconRolesStayAtOrAboveTheDesktopMinimum() {
        for role in IconRole.allCases { XCTAssertGreaterThanOrEqual(role.size, 10, "\(role)") }
        XCTAssertEqual(IconRole.leading.size, Metrics.iconSize)
        XCTAssertEqual(TextRole.monoCaption.size, TextRole.caption.size)
        XCTAssertEqual(TextRole.monoCaption.family, .mono)
    }

    func testSheetWidthsAreOrdered() {
        typealias Width = FormSheet<EmptyView, EmptyView>.Width
        XCTAssertLessThan(Width.form.points, Width.review.points)
        XCTAssertLessThan(Width.review.points, Width.comparison.points)
    }

    /// Main-window views draw through tokens and shared components. The Quick Panel keeps its own Pascal
    /// palette (`QuickPanelPascalTheme`) and the theme files define the tokens, so both are exempt.
    func testMainWindowViewsUseTokensNotLiterals() throws {
        let sources = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/DailyWorkspace")
        let textStyles = "body|callout|caption|caption2|footnote|headline|subheadline|title|title2|title3|largeTitle"
        let banned = try NSRegularExpression(
            pattern: #"Color\(red:|\.font\(\.system\(size: [0-9]|RoundedRectangle\(cornerRadius: [0-9]|"#
                + #"\.font\(\.("# + textStyles + #")\)|foregroundStyle\(\.(primary|secondary|tertiary)\)"#)
        let enumerator = try XCTUnwrap(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
        var offenders: [String] = []
        for case let url as URL in enumerator where url.pathExtension == "swift" {
            let path = url.path
            if path.contains("/Features/QuickPanel/") || path.contains("/Shared/Theme/") { continue }
            let text = try String(contentsOf: url, encoding: .utf8)
            for (index, line) in text.components(separatedBy: "\n").enumerated() {
                let range = NSRange(line.startIndex..., in: line)
                if banned.firstMatch(in: line, range: range) != nil {
                    let trimmed = line.trimmingCharacters(in: .whitespaces)
                    offenders.append("\(url.lastPathComponent):\(index + 1): \(trimmed)")
                }
            }
        }
        XCTAssertEqual(offenders, [], "Use Theme, TextRole, IconRole and .surface(...) instead of literals")
    }
}

extension DesignSystemTests {
    fileprivate func assertContrast(
        _ text: ColorToken, on ground: ColorToken, dark: Bool, increased: Bool = false, atLeast minimum: Double,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        let ratio = text.value(dark: dark, increasedContrast: increased)
            .contrast(with: ground.value(dark: dark, increasedContrast: increased))
        let scheme = (dark ? "dark" : "light") + (increased ? ", increased contrast" : "")
        XCTAssertGreaterThanOrEqual(
            ratio, minimum, "\(text.name) on \(ground.name) (\(scheme)): \(String(format: "%.2f", ratio)):1",
            file: file, line: line)
    }
}
