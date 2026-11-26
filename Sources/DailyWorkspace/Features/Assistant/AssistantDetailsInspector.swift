import SwiftUI

/// The Assistant conversation's details in the window's inspector column (`ScreenInspector.conversationDetails`):
/// this conversation's questions, what it read, agent runs and the restart record. Choosing a question scrolls the
/// Assistant screen's transcript to it (`AppNavigation.assistantReveal`). The Assistant screen's toolbar toggle
/// shows it with `navigation.inspectorToggle(.conversationDetails)`; the screen then drops its own rail.
struct AssistantDetailsInspector: View {
    @EnvironmentObject private var navigation: AppNavigation

    var body: some View {
        AssistantRail(reveal: $navigation.assistantReveal)
            .padding(Space.s4)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Theme.surface)
    }
}
