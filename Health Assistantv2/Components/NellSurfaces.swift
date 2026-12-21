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
        .background(NellAtmosphere())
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
            .nellGlassHero(tint: tint)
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
                    NellIconBadge(symbol: systemImage, tint: tint, size: 28)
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
                    .foregroundStyle(NellPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(tint.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 116, maxHeight: .infinity, alignment: .topLeading)
        .background(alignment: .topTrailing) {
            NellShellPattern(tint: tint)
                .frame(width: 68, height: 58)
                .clipShape(RoundedRectangle(cornerRadius: NellLayout.cardRadius))
        }
        .nellGlassCard(tint: tint)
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

            if clampedProgress > 0 {
                Circle()
                    .trim(from: 0, to: CGFloat(clampedProgress))
                    .stroke(
                        AngularGradient(colors: [tint, Color.teal, tint, NellPalette.moss, tint], center: .center),
                        style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                    )
                    .rotationEffect(.degrees(-90))
                    .shadow(color: tint.opacity(0.36), radius: 3)

                GeometryReader { geometry in
                    Circle()
                        .fill(NellPalette.surface)
                        .frame(width: lineWidth * 0.62, height: lineWidth * 0.62)
                        .position(x: geometry.size.width / 2, y: 0)
                        .rotationEffect(.degrees(360 * clampedProgress))
                }
            }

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
        VStack(spacing: Theme.Spacing.xs) {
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
                                .fill(LinearGradient(colors: [tint, .teal.opacity(0.68), tint.opacity(0.15)],
                                                     startPoint: .top, endPoint: .bottom))
                                .frame(width: 16, height: day.count == 0 ? 2 : 76 * CGFloat(day.count) / maximum)
                                .overlay(alignment: .top) {
                                    if day.count > 0 {
                                        Capsule().fill(tint).frame(height: 5)
                                            .shadow(color: tint.opacity(0.52), radius: 5)
                                    }
                                }
                                .opacity(day.count == 0 ? 0.24 : 1)
                        }
                    }
                    .font(Theme.FontToken.caption)
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text(day.date, format: .dateTime.weekday(.wide).month().day().year()))
                    .accessibilityValue(Text(day.count == 1 ? "1 workout" : "\(day.count) workouts"))
                }
            }
            .background(alignment: .bottom) {
                if !stacked {
                    activityArea(maximum: maximum)
                }
            }
            if !stacked {
                HStack(spacing: Theme.Spacing.xxs) {
                    ForEach(days) { day in
                        VStack(spacing: Theme.Spacing.xxs) {
                            Text(day.date, format: .dateTime.weekday(.narrow))
                            Text(day.date, format: .dateTime.day())
                                .foregroundStyle(NellPalette.textSecondary)
                        }
                        .font(Theme.FontToken.caption.monospacedDigit())
                        .frame(maxWidth: .infinity)
                    }
                }
                .accessibilityHidden(true)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Recorded workouts by day")
    }

    // Equal-width calendar days only. Cubic segments meet with horizontal
    // tangents so the area cannot overshoot the adjacent daily counts.
    private func activityArea(maximum: CGFloat) -> some View {
        let fractions = days.map { CGFloat($0.count) / maximum }
        let gap = Theme.Spacing.xxs
        return Canvas { context, size in
            guard fractions.count > 1 else { return }
            let pitch = (size.width + gap) / CGFloat(fractions.count)
            let points = fractions.enumerated().map { index, fraction in
                CGPoint(x: (CGFloat(index) + 0.5) * pitch - gap / 2, y: size.height * (1 - fraction))
            }
            guard let first = points.first, let last = points.last else { return }
            var area = Path()
            area.move(to: first)
            for (left, right) in zip(points, points.dropFirst()) {
                let mid = (left.x + right.x) / 2
                area.addCurve(to: right, control1: CGPoint(x: mid, y: left.y),
                              control2: CGPoint(x: mid, y: right.y))
            }
            area.addLine(to: CGPoint(x: last.x, y: size.height))
            area.addLine(to: CGPoint(x: first.x, y: size.height))
            area.closeSubpath()
            context.fill(area, with: .linearGradient(Gradient(colors: [tint.opacity(0.22), .clear]),
                                                     startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
        }
        .frame(height: 76)
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}
