import SwiftUI

enum NellOfflineAction: String, CaseIterable, Sendable {
    case meal, workout, sleep, checkIn, progress

    var destination: NellLogDestination {
        switch self {
        case .meal: return .meal("")
        case .workout: return .workout("") // Non-nil opens the new workout sheet.
        case .sleep: return .sleep
        case .checkIn: return .checkIn
        case .progress: return .progress
        }
    }

    var title: String {
        switch self {
        case .meal: return "Log a meal"
        case .workout: return "Record a workout"
        case .sleep: return "Log sleep"
        case .checkIn: return "Check in"
        case .progress: return "View progress"
        }
    }

    var tint: Color {
        switch self {
        case .meal: return NellPalette.nutrition
        case .workout: return NellPalette.training
        case .sleep: return NellPalette.sleep
        case .checkIn: return NellPalette.primary
        case .progress: return NellPalette.amberInk
        }
    }

    var symbol: String {
        switch self {
        case .meal: return "fork.knife"
        case .workout: return "figure.strengthtraining.traditional"
        case .sleep: return "moon.zzz"
        case .checkIn: return "face.smiling"
        case .progress: return "chart.line.uptrend.xyaxis"
        }
    }
}

struct NellOfflineActions: View {
    let availability: NellChatAvailability
    let hasDraft: Bool
    let open: (NellLogDestination) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.md) {
            NellCompanionStage(pose: .coaching, size: 132) {
                VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                    Text("Your records are available on this device.")
                        .font(Theme.FontToken.sectionTitle)
                        .foregroundStyle(NellPalette.textPrimary)
                    Text(availability.message)
                        .font(Theme.FontToken.secondaryBody)
                        .lineSpacing(2)
                        .foregroundStyle(NellPalette.textSecondary)
                        .accessibilityIdentifier("coach.offline.status")
                    if hasDraft {
                        Text("Your unsent draft is here for this session. It won’t send automatically.")
                            .font(Theme.FontToken.caption)
                            .foregroundStyle(NellPalette.textSecondary)
                    }
                }
            }

            NellCard(padding: 0) {
                VStack(spacing: 0) {
                    ForEach(NellOfflineAction.allCases, id: \.self) { action in
                        if action != .meal { Divider().padding(.leading, 64) }
                        Button {
                            open(action.destination)
                        } label: {
                            HStack(spacing: Theme.Spacing.sm) {
                                NellIconBadge(symbol: action.symbol, tint: action.tint)
                                Text(action.title)
                                    .font(Theme.FontToken.cardTitle)
                                    .foregroundStyle(NellPalette.textPrimary)
                                    .multilineTextAlignment(.leading)
                                    .fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 0)
                                Image(systemName: "chevron.forward")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(NellPalette.textSecondary)
                            }
                            .padding(.horizontal, Theme.Spacing.md)
                            .padding(.vertical, Theme.Spacing.xs)
                            .frame(minHeight: NellLayout.minimumTouchTarget + Theme.Spacing.sm)
                            .background(alignment: .trailing) {
                                NellShellPattern(tint: action.tint).frame(width: 54, height: 42)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(action.title)
                        .accessibilityHint(action == .progress
                            ? "Shows workouts recorded on this device"
                            : "Opens a manual form. Nothing is saved until you choose Save.")
                        .accessibilityIdentifier("coach.local.\(action.rawValue)")
                    }
                }
            }
        }
        .padding(.vertical, Theme.Spacing.xs)
    }
}
