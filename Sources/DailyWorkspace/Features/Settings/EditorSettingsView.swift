import DailyCore
import SwiftUI

struct EditorSettingsView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var preferences: Preferences

    var body: some View {
        SettingsForm {
            Section {
                Picker(selection: $preferences.caretPreset) {
                    ForEach(CaretPreset.allCases) { preset in
                        Text(preset.title).tag(preset)
                    }
                } label: {
                    Text("Caret style")
                    Text(preferences.caretPreset.detail).settingsSubtitle()
                }
                .pickerStyle(.menu)
                if model.systemReduceMotion {
                    SettingsNote(
                        "Reduce Motion is on in macOS, so the native caret is used. Turn it off in System Settings → Accessibility → Display to see animation.",
                        systemImage: "info.circle"
                    )
                }
            } header: {
                Text("Caret")
            } footer: {
                SectionFooter(
                    "The animated caret switches back to the system caret while you compose text with an input method and while text is selected."
                )
            }
            Section("Sidebar") {
                Toggle(isOn: $preferences.showSidebarBrand) {
                    Text("Show the app name")
                    Text("The Daily Workspace mark at the top of the sidebar.").settingsSubtitle()
                }
            }
        }
    }
}
