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

/// Key strokes drawn as translucent frosted pills (`^B D` → ⌃B · D, `⌥H / ⌥L` → separate alternatives)
/// with an optional trailing label, matching `.keys` / `.alt` / `.key` in `frosted_panel.lua`.
@MainActor
struct QuickPanelKeyCaps: View {
    let keys: String
    var label: String = ""
    var command: Bool = false
    private typealias Ink = QuickPanelPascalSkin.Ink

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

    private func isCommandStroke(_ stroke: String) -> Bool {
        command || stroke.hasPrefix(":") || stroke.count > 6
    }

    var body: some View {
        HStack(spacing: 6) {
            HStack(spacing: 8) {
                ForEach(Array(Self.alternatives(keys).enumerated()), id: \.offset) { _, alternative in
                    HStack(spacing: 3) {
                        ForEach(Array(alternative.enumerated()), id: \.offset) { _, stroke in
                            Group {
                                if isCommandStroke(stroke) {
                                    Text(stroke).panelMonoFont(11)
                                } else {
                                    Text(stroke).panelFont(12)
                                }
                            }
                            .foregroundStyle(Ink.footer)
                            .padding(.horizontal, 6)
                            .frame(minWidth: 16, minHeight: 16)
                            .frame(height: 16)
                            .background(Capsule().fill(Ink.header))
                        }
                    }
                }
            }
            if !label.isEmpty {
                Text(label.trimmingCharacters(in: .whitespaces))
                    .panelFont(12)
                    .foregroundStyle(Ink.meta)
            }
        }
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label.isEmpty ? keys : "\(keys) \(label)")
    }
}
