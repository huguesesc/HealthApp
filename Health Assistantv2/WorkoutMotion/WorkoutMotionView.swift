import SwiftUI
import UIKit

enum WorkoutMotionPresentation: Sendable {
    case compact
    case pair
    case hero
}

struct WorkoutMotionView: View {
    let definition: WorkoutMotionDefinition
    var presentation: WorkoutMotionPresentation = .pair
    var showsLabels = false
    /// References tried in order; the first with a designed illustration wins.
    private let illustrationReferences: [String]

    init(
        movementID: String,
        presentation: WorkoutMotionPresentation = .pair,
        showsLabels: Bool = false
    ) {
        self.definition = WorkoutMotionRegistry.definition(movementID: movementID)
            ?? WorkoutMotionRegistry.definition(for: movementID)
        self.presentation = presentation
        self.showsLabels = showsLabels
        self.illustrationReferences = [movementID]
    }

    init(
        title: String,
        type: WorkoutStepType? = nil,
        presentation: WorkoutMotionPresentation = .pair,
        showsLabels: Bool = false
    ) {
        self.definition = WorkoutMotionRegistry.definition(for: title, type: type)
        self.presentation = presentation
        self.showsLabels = showsLabels
        self.illustrationReferences = [title]
    }

    /// Shows the illustration of the first reference that matches a designed
    /// catalogue exercise. Useful for plan thumbnails whose first step (for
    /// example a warm-up) has no designed art of its own.
    init(
        references: [String],
        fallbackTitle: String,
        type: WorkoutStepType? = nil,
        presentation: WorkoutMotionPresentation = .compact,
        showsLabels: Bool = false
    ) {
        self.definition = WorkoutMotionRegistry.definition(for: fallbackTitle, type: type)
        self.presentation = presentation
        self.showsLabels = showsLabels
        self.illustrationReferences = references.isEmpty ? [fallbackTitle] : references
    }

    var body: some View {
        Group {
            switch presentation {
            case .compact:
                compact
            case .pair:
                pair
            case .hero:
                hero
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel)
    }

    private var illustration: WorkoutIllustrationLibrary.Illustration? {
        WorkoutIllustrationLibrary.firstIllustration(in: illustrationReferences)
    }

    private var compact: some View {
        Group {
            if let illustration {
                WorkoutDesignedIllustrationImage(illustration: illustration)
            } else {
                WorkoutNeutralMovementMark(symbol: neutralSymbol)
            }
        }
        .frame(width: 54, height: 70)
    }

    /// The designed composite already shows the start and finish positions side
    /// by side, so it replaces the former pair of drawn poses.
    private var pair: some View {
        VStack(spacing: Theme.Spacing.xxs) {
            Group {
                if let illustration {
                    WorkoutDesignedIllustrationImage(illustration: illustration)
                } else {
                    WorkoutNeutralMovementMark(symbol: neutralSymbol)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: presentation == .hero ? 180 : 120)

            if showsLabels, illustration != nil, definition.hasTwoPoses {
                Text("Start and finish")
                    .font(Theme.FontToken.caption)
                    .foregroundStyle(NellPalette.textTertiary)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var neutralSymbol: String { "dumbbell" }

    private var hero: some View {
        VStack(spacing: Theme.Spacing.sm) {
            pair
            Text(definition.displayName)
                .font(Theme.FontToken.cardTitle)
                .foregroundStyle(NellPalette.textPrimary)
        }
        .padding(Theme.Spacing.md)
        .background(
            NellPalette.elevatedSurface,
            in: RoundedRectangle(cornerRadius: NellLayout.featuredRadius, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: NellLayout.featuredRadius, style: .continuous)
                .stroke(NellPalette.border, lineWidth: Theme.Border.standard)
        }
    }

    private var accessibilityLabel: String {
        guard let illustration else {
            return definition.displayName
        }
        let name = illustrationReferences.count > 1 ? illustration.displayName : definition.displayName
        if definition.hasTwoPoses {
            return "\(name), start and finish movement guide"
        }
        return "\(name) movement guide"
    }
}

/// Designed catalogue illustration, cropped to its visible artwork.
struct WorkoutDesignedIllustrationImage: View {
    let illustration: WorkoutIllustrationLibrary.Illustration

    var body: some View {
        if let image = UIImage(named: illustration.assetName) {
            Image(uiImage: image.workoutIllustrationCroppedToContent(cacheKey: illustration.assetName))
                .resizable()
                .renderingMode(.original)
                .scaledToFit()
                .accessibilityHidden(true)
        } else {
            WorkoutNeutralMovementMark(symbol: "dumbbell")
        }
    }
}

/// Neutral, non-figure placeholder for movements without a designed
/// illustration. It never depicts a different exercise.
struct WorkoutNeutralMovementMark: View {
    var symbol: String = "dumbbell"

    var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            ZStack {
                RoundedRectangle(cornerRadius: side * 0.28, style: .continuous)
                    .fill(NellPalette.primary.opacity(0.10))
                Image(systemName: symbol)
                    .font(.system(size: max(side * 0.42, 12), weight: .semibold))
                    .foregroundStyle(NellPalette.primary)
            }
            .frame(width: side, height: side)
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .accessibilityHidden(true)
    }
}

struct WorkoutMotionRow: View {
    let title: String
    /// Stable catalogue ID saved with the step, tried before the title.
    var exerciseReference: String? = nil
    var type: WorkoutStepType? = nil
    var detail: String?
    var status: NellStatusTone = .neutral

    var body: some View {
        HStack(spacing: Theme.Spacing.sm) {
            WorkoutMotionView(
                references: [exerciseReference, title].compactMap { $0 },
                fallbackTitle: title,
                type: type,
                presentation: .compact
            )
                .frame(width: 58)

            VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                Text(title)
                    .font(Theme.FontToken.cardTitle)
                    .foregroundStyle(NellPalette.textPrimary)
                    .lineLimit(2)

                if let detail {
                    Text(detail)
                        .font(Theme.FontToken.caption)
                        .foregroundStyle(NellPalette.textSecondary)
                        .lineLimit(2)
                }
            }

            Spacer(minLength: Theme.Spacing.xs)

            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(NellPalette.textTertiary)
        }
        .contentShape(Rectangle())
    }
}

#Preview("Workout motion") {
    ScrollView {
        VStack(spacing: 20) {
            WorkoutMotionView(movementID: "goblet_squat", presentation: .hero, showsLabels: true)
            WorkoutMotionView(movementID: "bent_over_row", showsLabels: true)
            WorkoutMotionRow(title: "Overhead Press", detail: "3 sets · 8 reps")
        }
        .padding()
    }
    .background(NellPalette.background)
}
