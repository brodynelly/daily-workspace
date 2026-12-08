import AppKit
import SwiftUI

extension QuickPanelController {
    /// Sends the shared draft only on an explicit Return. No page focus is attached from the panel.
    func sendAssistantDraft() {
        guard let model else { return }
        model.assistant.send(model.navigation.assistantDraft)
        // Keep the draft when nothing was sent (Assistant off, no key, empty question).
        if model.assistant.isStreaming { model.navigation.assistantDraft = "" }
    }
}

/// Key strokes drawn as Raycast-style key caps: every modifier and key in its own small rounded square
/// (`⌘↵` → ⌘ ↵, `^B D` → ⌃ B · D), alternatives (`⌥H / ⌥L`) side by side, and an optional trailing label.
@MainActor
struct QuickPanelKeyCaps: View {
    let keys: String
    var label: String = ""
    var command: Bool = false
    private typealias Ink = QuickPanelPascalSkin.Ink

    private static let modifiers: Set<Character> = ["⌘", "⌥", "⌃", "⇧", "⇪"]

    static func strokes(_ keys: String) -> [String] {
        let trimmed = keys.trimmingCharacters(in: .whitespaces)
        // "j/k"-style alternatives and single glyphs stay together; spaces separate strokes.
        return trimmed.split(separator: " ").map { stroke in
            stroke.hasPrefix("^") && stroke.count > 1 ? "⌃" + stroke.dropFirst() : String(stroke)
        }
    }

    static func alternatives(_ keys: String) -> [[String]] {
        let trimmed = keys.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return [] }
        return trimmed.components(separatedBy: " / ")
            .map { strokes($0) }
            .filter { !$0.isEmpty }
    }

    /// One stroke split into caps: each leading modifier glyph on its own, then the key (`⇧⌘P` → ⇧ ⌘ P).
    static func caps(_ stroke: String) -> [String] {
        var rest = Substring(stroke)
        var caps: [String] = []
        while rest.count > 1, let first = rest.first, modifiers.contains(first) {
            caps.append(String(first))
            rest = rest.dropFirst()
        }
        if !rest.isEmpty { caps.append(String(rest)) }
        return caps
    }

    private func isCommandStroke(_ stroke: String) -> Bool {
        command || stroke.hasPrefix(":") || stroke.count > 6
    }

    var body: some View {
        HStack(spacing: 6) {
            HStack(spacing: 8) {
                ForEach(Array(Self.alternatives(keys).enumerated()), id: \.offset) { _, alternative in
                    HStack(spacing: 4) {
                        ForEach(Array(alternative.enumerated()), id: \.offset) { _, stroke in
                            if isCommandStroke(stroke) {
                                cap(Text(stroke).panelText(.codeSmall))
                            } else {
                                HStack(spacing: 2) {
                                    ForEach(Array(Self.caps(stroke).enumerated()), id: \.offset) { _, glyph in
                                        cap(Text(glyph).panelText(.keycap))
                                    }
                                }
                            }
                        }
                    }
                }
            }
            if !label.isEmpty {
                Text(label.trimmingCharacters(in: .whitespaces))
                    .panelText(.callout)
                    .foregroundStyle(Ink.secondary)
            }
        }
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label.isEmpty ? keys : "\(keys) \(label)")
    }

    private func cap(_ text: some View) -> some View {
        text
            .foregroundStyle(Ink.secondary)
            .lineLimit(1)
            .padding(.horizontal, 5)
            .frame(minWidth: PascalMetrics.keycapSize, minHeight: PascalMetrics.keycapSize)
            .frame(height: PascalMetrics.keycapSize)
            .background(
                RoundedRectangle(cornerRadius: PascalMetrics.keycapCornerRadius, style: .continuous)
                    .fill(Ink.header)
            )
    }
}
