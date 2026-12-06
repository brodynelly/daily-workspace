import AppKit
import SwiftUI

/// Shown above the editor while saving is paused because the note changed on disk: a strip in the attention tone
/// with its mark, what happened and what each way out keeps, then the ways out as buttons under the text. Neither
/// version is the primary: which to keep is Brody's call. The actions stay separate controls for VoiceOver.
struct ConflictBanner: View {
    @EnvironmentObject private var document: NoteDocument

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.s2) {
            ToneMark(tone: .attention).alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 }
            VStack(alignment: .leading, spacing: Space.s2) {
                VStack(alignment: .leading, spacing: Space.sHalf) {
                    Text("This note changed outside the app")
                        .textRole(.bodyStrong, lineBox: false)
                        .foregroundStyle(Theme.ink)
                    Text(
                        "Saving is paused so nothing is overwritten. Reload the note from disk, or keep your version; "
                            + "the one you don't keep is saved to a recovery folder."
                    )
                    .foregroundStyle(Theme.inkBody)
                    .fixedSize(horizontal: false, vertical: true)
                    if let message = document.message {
                        Text(message)
                            .foregroundStyle(Theme.inkMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .textRole(.bodySmall, lineBox: false)
                .accessibilityElement(children: .combine)
                ChipFlow(spacing: Space.s2) {
                    Button("Reload from disk") { document.resolveConflictByReloading() }
                        .buttonStyle(.workspace(.soft, size: .small))
                        .help("Show the note as it is on disk; your version is saved to the recovery folder")
                    Button("Keep my version") { document.resolveConflictByKeepingMine() }
                        .buttonStyle(.workspace(.soft, size: .small))
                        .help("Save your version over the note; the version on disk is saved to the recovery folder")
                    if let folder = document.recoveryFolder {
                        Button("Show recovery folder") { NSWorkspace.shared.open(folder) }
                            .buttonStyle(.text)
                            .help(folder.path)
                    }
                }
            }
        }
        .padding(.horizontal, Space.s4)
        .padding(.vertical, Space.s3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Tone.attention.background)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Note changed outside the app")
    }
}
