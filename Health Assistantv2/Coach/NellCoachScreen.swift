import SwiftUI

struct NellCoachScreen: View {
    /// Externally-owned engine so the conversation survives tab switches.
    @Binding var sharedEngine: ChatEngine?
    @State private var confirmingClear = false

    var body: some View {
        VStack(spacing: 0) {
            coachHeader
            Divider()
            ChatView(sharedEngine: $sharedEngine)
                .padding(.bottom, Theme.Size.tabBarHeight + Theme.Spacing.sm)
                .toolbar(.hidden, for: .navigationBar)
        }
        .background(Theme.GradientToken.screen)
    }

    private var coachHeader: some View {
        HStack(spacing: Theme.Spacing.md) {
            NellMascotView(pose: .thoughtful)
                .frame(width: 54, height: 54)

            VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                Text("Nell")
                    .font(Theme.FontToken.navigationTitle)
                    .foregroundStyle(NellPalette.textPrimary)
                    .accessibilityAddTraits(.isHeader)

                Text("Your health and training companion.")
                    .font(Theme.FontToken.caption)
                    .foregroundStyle(NellPalette.textSecondary)
                    .lineLimit(2)
            }

            Spacer(minLength: 0)
            if let engine = sharedEngine, !engine.items.isEmpty {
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
                    Text("This clears chat and unsaved proposals, not your saved health records. It does not erase provider-side data.")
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
