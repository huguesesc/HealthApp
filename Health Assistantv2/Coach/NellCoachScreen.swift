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
                    .lineSpacing(2)
            }
            ChatView(sharedEngine: $sharedEngine)
                .toolbar(.hidden, for: .navigationBar)
        }
        .background(NellAtmosphere())
    }

    private var coachHeader: some View {
        HStack(spacing: Theme.Spacing.xs) {
            if let engine = sharedEngine, engine.availability.grant != nil, !engine.items.isEmpty {
                NellPortrait(pose: .coaching, size: 54)
            }

            Text("Nell")
                .font(Theme.FontToken.largeScreenTitle)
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
                .nellGlassPill(interactive: true)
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
        .padding(.vertical, Theme.Spacing.xs)
        .accessibilityElement(children: .contain)
    }
}

#Preview {
    NavigationStack { NellCoachScreen(sharedEngine: .constant(nil)) }
        .modelContainer(PersistenceController.preview.container)
}
