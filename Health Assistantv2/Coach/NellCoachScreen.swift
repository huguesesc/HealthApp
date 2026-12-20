import SwiftUI

struct NellCoachScreen: View {
    /// Externally-owned engine so the conversation survives tab switches.
    @Binding var sharedEngine: ChatEngine?
    @State private var confirmingClear = false

    var body: some View {
        VStack(spacing: 0) {
            coachHeader
            if let state = sharedEngine?.availability, state.grant != nil {
                Text(state.message)
                    .font(Theme.FontToken.caption)
                    .foregroundStyle(NellPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, NellLayout.screenPadding)
                    .padding(.bottom, Theme.Spacing.xs)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(NellPalette.surface)
            }
            Divider()
            ChatView(sharedEngine: $sharedEngine)
                .toolbar(.hidden, for: .navigationBar)
        }
        .background(Theme.GradientToken.screen)
    }

    private var coachHeader: some View {
        HStack(spacing: Theme.Spacing.md) {
            NellMascotView(pose: .thoughtful)
                .frame(width: 54, height: 54)

            Text("Nell")
                .font(Theme.FontToken.navigationTitle)
                .foregroundStyle(NellPalette.textPrimary)
                .accessibilityAddTraits(.isHeader)

            Spacer(minLength: 0)
            if let engine = sharedEngine, !engine.items.isEmpty || !engine.draft.isEmpty {
                Button {
                    confirmingClear = true
                } label: {
                    Image(systemName: "square.and.pencil")
                        .foregroundStyle(NellPalette.primary)
                        .frame(minWidth: NellLayout.minimumTouchTarget, minHeight: NellLayout.minimumTouchTarget)
                }
                .disabled(engine.isThinking)
                .accessibilityLabel("New conversation")
                .confirmationDialog("Start a new conversation?", isPresented: $confirmingClear, titleVisibility: .visible) {
                    Button("Clear conversation", role: .destructive) { engine.clearConversation() }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("This clears chat, your draft and unsaved proposals. Your saved health records and provider data stay unchanged.")
                }
            }
            NellSettingsLogoButton()
        }
        .padding(.horizontal, NellLayout.screenPadding)
        .padding(.vertical, Theme.Spacing.sm)
        .background(NellPalette.surface)
        .accessibilityElement(children: .contain)
    }
}

#Preview {
    NavigationStack { NellCoachScreen(sharedEngine: .constant(nil)) }
        .modelContainer(PersistenceController.preview.container)
}
