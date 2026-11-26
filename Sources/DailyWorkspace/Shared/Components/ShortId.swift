import AppKit
import SwiftUI

/// A generated identity or hash by its short form: the first 8 hex digits (or `sha256:` and 12), with "…"
/// only when shortened. The whole value is the tooltip and the accessibility value, one click (or the context
/// menu) copies it, so nobody retypes an id. Nothing truncates it visually.
struct ShortId: View {
    let value: String
    var kind = "id"

    @Environment(\.componentGround) private var ground
    @State private var copied = false
    @State private var hovered = false

    init(_ value: String, kind: String = "id") {
        self.value = value
        self.kind = kind
    }

    var body: some View {
        Button(action: copy) {
            HStack(alignment: .firstTextBaseline, spacing: Space.s1) {
                Text(verbatim: Self.displayed(value))
                    .font(.system(size: TextRole.caption.size, design: .monospaced))
                    .foregroundStyle(hovered ? Theme.accentText : Theme.inkBody)
                    .padding(.horizontal, Space.s1)
                    .padding(.vertical, Space.sHalf / 2)
                    .background(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous).fill(ground.quietFill))
                if copied {
                    Text("Copied").textRole(.caption, lineBox: false).foregroundStyle(Theme.inkMuted)
                }
            }
            .fixedSize()
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help(Self.help(value))
        .contextMenu {
            Button("Copy \(kind)") { copy() }
        }
        .accessibilityLabel(Text(kind))
        .accessibilityValue(Text(verbatim: value))
        .accessibilityHint(Text("Copies the whole \(kind)"))
    }

    private func copy() {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(value, forType: .string)
        copied = true
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.5))
            copied = false
        }
    }

    /// The visible text: the short form, with "…" only when it is shorter than the value.
    static func displayed(_ value: String) -> String {
        let shown = shortForm(value)
        return shown == value ? shown : shown + "…"
    }

    /// The tooltip: the whole value, then what a click does.
    static func help(_ value: String) -> String { "\(value)\nClick to copy" }

    /// The short form: the first 8 hex digits of a UUID inside the value (`ticket-…`, a bare UUID), `sha256:`
    /// plus 12 digits of a content hash, the first 8 of a longer hex string (a commit), else the value.
    static func shortForm(_ value: String) -> String {
        let uuid = #/(?:^|-)([0-9a-fA-F]{8})-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}/#
        if let match = value.firstMatch(of: uuid) { return String(match.1).lowercased() }
        if value.hasPrefix("sha256:"), value.count > 19, value.dropFirst(7).allSatisfy(\.isHexDigit) {
            return String(value.prefix(19))
        }
        if value.count > 8, value.allSatisfy(\.isHexDigit) { return String(value.prefix(8)) }
        return value
    }
}
