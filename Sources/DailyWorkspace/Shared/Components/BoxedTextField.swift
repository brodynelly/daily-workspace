import SwiftUI

/// A single-line text input in the native macOS bezel (`.roundedBorder`): the system focus ring, disabled look
/// and Increase Contrast, body text and a muted placeholder. `secure` hides the text (tokens); `monospaced` is for
/// paths, URLs and ids. It fills the width it is offered.
struct BoxedTextField: View {
    let prompt: String
    @Binding var text: String
    var secure = false
    var monospaced = false
    var onSubmit: () -> Void = {}

    @FocusState private var focused: Bool

    init(
        _ prompt: String, text: Binding<String>, secure: Bool = false, monospaced: Bool = false,
        onSubmit: @escaping () -> Void = {}
    ) {
        self.prompt = prompt
        self._text = text
        self.secure = secure
        self.monospaced = monospaced
        self.onSubmit = onSubmit
    }

    var body: some View {
        Group {
            if secure {
                SecureField(prompt, text: $text, prompt: placeholder)
            } else {
                TextField(prompt, text: $text, prompt: placeholder)
            }
        }
        .textFieldStyle(.roundedBorder)
        .font(monospaced ? TextRole.mono.font : TextRole.body.font)
        .focused($focused)
        .onSubmit(onSubmit)
        .frame(maxWidth: .infinity)
    }

    private var placeholder: Text { Text(prompt) }
}
