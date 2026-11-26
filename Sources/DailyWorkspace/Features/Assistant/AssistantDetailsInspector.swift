import SwiftUI

/// The Assistant conversation's details in the window's inspector column (`ScreenInspector.conversationDetails`):
/// this conversation's questions, what it read, agent runs and where you left off (`AssistantRail`). Choosing a
/// question scrolls the Assistant screen's transcript to it (`AppNavigation.assistantReveal`). The Assistant
/// screen's Details toolbar toggle shows it with `navigation.inspectorToggle(.conversationDetails)`. It fills the
/// column and scrolls itself.
struct AssistantDetailsInspector: View {
    @EnvironmentObject private var navigation: AppNavigation

    var body: some View {
        ScrollView {
            AssistantRail(reveal: $navigation.assistantReveal)
                .padding(.horizontal, Space.s4)
                .padding(.top, Space.s2)
                .padding(.bottom, Space.s4)
                .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.surface)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Conversation details")
    }
}
