import Combine
import SwiftUI
import UIKit

/// Refresh local calendar screens at midnight, on clock or zone changes,
/// and after returning from the background. No model writes or polling.
private struct NellCalendarRefresh: ViewModifier {
    @Environment(\.scenePhase) private var phase
    @Binding var reference: Date

    func body(content: Content) -> some View {
        content
            .onAppear { reference = .now }
            .onChange(of: phase) { _, value in
                if value == .active { reference = .now }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
                reference = .now
            }
    }
}

extension View {
    func refreshCalendarDate(_ reference: Binding<Date>) -> some View {
        modifier(NellCalendarRefresh(reference: reference))
    }
}

struct NellScreen<Content: View>: View {
    private let content: Content
    private let showsScrollIndicators: Bool

    init(
        showsScrollIndicators: Bool = false,
        @ViewBuilder content: () -> Content
    ) {
        self.showsScrollIndicators = showsScrollIndicators
        self.content = content()
    }

    var body: some View {
        ScrollView(showsIndicators: showsScrollIndicators) {
            VStack(alignment: .leading, spacing: NellLayout.sectionSpacing) {
                content
            }
            .padding(.horizontal, NellLayout.screenPadding)
            .padding(.top, Theme.Spacing.sm)
            .padding(.bottom, Theme.Spacing.xl)
            .frame(maxWidth: 700, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.GradientToken.screen)
    }
}

struct NellCard<Content: View>: View {
    private let padding: CGFloat
    private let content: Content

    init(
        padding: CGFloat = NellLayout.cardPadding,
        @ViewBuilder content: () -> Content
    ) {
        self.padding = padding
        self.content = content()
    }

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .nellSurface()
            .contentShape(RoundedRectangle(cornerRadius: NellLayout.cardRadius, style: .continuous))
    }
}

struct NellFeaturedCard<Content: View>: View {
    let tint: Color
    private let content: Content

    init(
        tint: Color = NellPalette.primary,
        @ViewBuilder content: () -> Content
    ) {
        self.tint = tint
        self.content = content()
    }

    var body: some View {
        content
            .padding(Theme.Spacing.screen)
            .frame(maxWidth: .infinity, alignment: .leading)
            .nellSurface(radius: NellLayout.featuredRadius, tint: tint)
            .contentShape(RoundedRectangle(cornerRadius: NellLayout.featuredRadius, style: .continuous))
    }
}

/// Pair short metrics at equal heights, then reflow before labels get cramped.
struct NellMetricRow<Content: View>: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @ViewBuilder let content: () -> Content

    var body: some View {
        let layout = typeSize >= .xxLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Theme.Spacing.sm))
            : AnyLayout(HStackLayout(alignment: .top, spacing: Theme.Spacing.sm))
        layout { content() }
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Keep related labels and controls together when large text needs another line.
struct NellAdaptiveRow<Content: View>: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    var spacing: CGFloat = Theme.Spacing.sm
    @ViewBuilder let content: () -> Content

    var body: some View {
        let layout = typeSize >= .xxLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Theme.Spacing.xs))
            : AnyLayout(HStackLayout(spacing: spacing))
        layout { content() }
    }
}

struct NellSectionHeader: View {
    let title: String
    var subtitle: String?
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        NellAdaptiveRow {
            VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                Text(title)
                    .font(Theme.FontToken.sectionTitle)
                    .foregroundStyle(NellPalette.textPrimary)
                    .accessibilityAddTraits(.isHeader)

                if let subtitle {
                    Text(subtitle)
                        .lineSpacing(2)
                        .font(.footnote)
                        .foregroundStyle(NellPalette.textSecondary)
                }
            }

            if let actionTitle, let action {
                Spacer(minLength: 0)
                Button(actionTitle, action: action)
                    .font(Theme.FontToken.secondaryBody.weight(.semibold))
                    .foregroundStyle(NellPalette.primary)
            }
        }
    }
}

struct NellMetricTile: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let title: String
    let value: String
    var detail: String?
    var systemImage: String?
    var tint: Color = NellPalette.primary

    // Keep the original formatted number and its grouping separators intact.
    private var displayValue: Text {
        let units = [" kg × reps", " kcal", " min", " g", " h"]
        guard let unit = units.first(where: { value.hasSuffix($0) }) else {
            return Text(value).font(Theme.FontToken.tileValue)
        }
        let number = Text(String(value.dropLast(unit.count))).font(Theme.FontToken.tileValue)
        let suffix = Text(unit).font(Theme.FontToken.secondaryBody.weight(.semibold))
        return Text("\(number)\(suffix)")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            HStack(spacing: Theme.Spacing.xs) {
                if let systemImage {
                    NellIconBadge(symbol: systemImage, tint: tint, size: 30)
                }
                Text(title)
                    .font(Theme.FontToken.eyebrow)
                    .foregroundStyle(NellPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            displayValue
                .accessibilityLabel(value)
                .foregroundStyle(value == "—" ? NellPalette.textTertiary : NellPalette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .minimumScaleFactor(dynamicTypeSize.isAccessibilitySize ? 1 : 0.8)

            if let detail {
                Text(detail)
                    .font(Theme.FontToken.caption)
                    .foregroundStyle(NellPalette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(Theme.Spacing.md)
        .frame(maxWidth: .infinity, minHeight: 116, maxHeight: .infinity, alignment: .topLeading)
        .nellSurface()
        .accessibilityElement(children: .combine)
    }
}

struct NellProgressRing: View {
    let progress: Double
    var lineWidth: CGFloat = 10
    var tint: Color = NellPalette.primary
    var centreText: String?

    private var clampedProgress: Double {
        progress.isFinite ? min(max(progress, 0), 1) : 0
    }

    var body: some View {
        ZStack {
            Circle()
                .stroke(tint.opacity(0.13), lineWidth: lineWidth)

            Circle()
                .trim(from: 0, to: CGFloat(clampedProgress))
                .stroke(
                    AngularGradient(colors: [tint.opacity(0.78), tint, tint], center: .center),
                    style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))

            if let centreText {
                Text(centreText)
                    .font(.subheadline.weight(.bold).monospacedDigit())
                    .lineLimit(1)
                    .padding(.horizontal, lineWidth)
                    .foregroundStyle(NellPalette.textPrimary)
                    .minimumScaleFactor(0.7)
            }
        }
        .padding(lineWidth / 2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Progress")
        .accessibilityValue("\(Int(clampedProgress * 100)) percent")
    }
}

struct NellMiniBarChart: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let days: [NellWorkoutDay]
    var tint: Color = NellPalette.primary

    var body: some View {
        let maximum = CGFloat(max(days.map(\.count).max() ?? 0, 1))
        let stacked = typeSize >= .xxLarge
        let layout = stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Theme.Spacing.sm))
            : AnyLayout(HStackLayout(alignment: .bottom, spacing: Theme.Spacing.xxs))
        layout {
            ForEach(days) { day in
                VStack(spacing: Theme.Spacing.xxs) {
                    if stacked {
                        LabeledContent {
                            Text("\(day.count)").monospacedDigit()
                        } label: {
                            Text(day.date, format: .dateTime.weekday(.abbreviated).day())
                        }
                        ProgressView(value: Double(day.count), total: Double(maximum))
                            .progressViewStyle(NellBarStyle(tint: tint))
                    } else {
                        Text("\(day.count)")
                            .font(Theme.FontToken.eyebrow.monospacedDigit())
                            .foregroundStyle(day.count == 0 ? NellPalette.textTertiary : tint)
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(LinearGradient(colors: [tint, tint.opacity(0.76)],
                                                 startPoint: .top, endPoint: .bottom))
                            .frame(width: 16, height: day.count == 0 ? 2 : 76 * CGFloat(day.count) / maximum)
                            .opacity(day.count == 0 ? 0.24 : 1)
                        Text(day.date, format: .dateTime.weekday(.narrow))
                            .padding(.top, Theme.Spacing.xxs)
                        Text(day.date, format: .dateTime.day())
                            .foregroundStyle(NellPalette.textSecondary)
                    }
                }
                .font(Theme.FontToken.caption)
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(day.date, format: .dateTime.weekday(.wide).month().day().year()))
                .accessibilityValue(Text(day.count == 1 ? "1 workout" : "\(day.count) workouts"))
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Recorded workouts by day")
    }
}
