import SwiftUI

struct NellPrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.FontToken.button)
            .foregroundStyle(isEnabled ? Theme.ColorToken.onBrandPrimary : Theme.ColorToken.textTertiary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, Theme.Spacing.sm)
            .frame(minHeight: NellLayout.primaryButtonHeight)
            .padding(.horizontal, Theme.Spacing.md)
            .background(
                Theme.GradientToken.primary(
                    pressed: configuration.isPressed,
                    enabled: isEnabled
                ),
                in: RoundedRectangle(cornerRadius: NellLayout.buttonRadius, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: NellLayout.buttonRadius, style: .continuous)
                    .strokeBorder(LinearGradient(colors: [.white.opacity(0.5), .clear],
                                                 startPoint: .top, endPoint: .bottom), lineWidth: 1)
                    .allowsHitTesting(false)
            }
            .scaleEffect(reduceMotion || !configuration.isPressed
                ? 1
                : Theme.Motion.buttonPressedScale)
            .animation(
                reduceMotion ? nil : .easeOut(duration: Theme.Motion.buttonPress),
                value: configuration.isPressed
            )
    }
}

struct NellSecondaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.FontToken.button)
            .foregroundStyle(isEnabled
                ? Theme.ColorToken.brandPrimary
                : Theme.ColorToken.textTertiary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, Theme.Spacing.sm)
            .frame(minHeight: NellLayout.primaryButtonHeight)
            .padding(.horizontal, Theme.Spacing.md)
            .background(
                configuration.isPressed ? Theme.ColorToken.brandPrimary.opacity(0.14) : Theme.ColorToken.surfaceSecondary,
                in: RoundedRectangle(cornerRadius: NellLayout.buttonRadius, style: .continuous)
            )
            .scaleEffect(reduceMotion || !configuration.isPressed
                ? 1
                : Theme.Motion.buttonPressedScale)
            .animation(
                reduceMotion ? nil : .easeOut(duration: Theme.Motion.buttonPress),
                value: configuration.isPressed
            )
    }
}

struct NellDestructiveButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.FontToken.button)
            .foregroundStyle(isEnabled ? Theme.ColorToken.onDestructive : Theme.ColorToken.textTertiary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, Theme.Spacing.sm)
            .frame(minHeight: NellLayout.primaryButtonHeight)
            .padding(.horizontal, Theme.Spacing.md)
            .background(
                isEnabled ? Theme.ColorToken.destructive : Theme.ColorToken.surfaceSecondary,
                in: RoundedRectangle(cornerRadius: NellLayout.buttonRadius, style: .continuous)
            )
            .brightness(configuration.isPressed && isEnabled ? -0.05 : 0)
    }
}

struct NellTextField: View {
    let title: String
    @Binding var text: String
    var prompt: String?
    var axis: Axis = .horizontal
    var lineLimit: ClosedRange<Int> = 1...1

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            Text(title)
                .font(Theme.FontToken.eyebrow)
                .foregroundStyle(NellPalette.textSecondary)

            TextField(prompt ?? title, text: $text, axis: axis)
                .lineLimit(lineLimit)
                .accessibilityLabel(title)
                .font(Theme.FontToken.body)
                .foregroundStyle(NellPalette.textPrimary)
                .padding(.horizontal, Theme.Spacing.md)
                .padding(.vertical, Theme.Spacing.sm)
                .frame(minHeight: NellLayout.minimumTouchTarget)
                .background(
                    NellPalette.elevatedSurface,
                    in: RoundedRectangle(cornerRadius: NellLayout.buttonRadius, style: .continuous)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: NellLayout.buttonRadius, style: .continuous)
                        .stroke(NellPalette.textTertiary, lineWidth: Theme.Border.standard)
                }
        }
    }
}

enum NellStatusTone: Sendable {
    case neutral
    case positive
    case attention
    case destructive
    case informational

    var colour: Color {
        switch self {
        case .neutral: return NellPalette.textSecondary
        case .positive: return NellPalette.nutrition
        case .attention: return NellPalette.warning
        case .destructive: return NellPalette.destructive
        case .informational: return NellPalette.sleep
        }
    }

    var symbol: String {
        switch self {
        case .neutral: return "circle.fill"
        case .positive: return "checkmark.circle.fill"
        case .attention: return "exclamationmark.triangle.fill"
        case .destructive: return "xmark.octagon.fill"
        case .informational: return "info.circle.fill"
        }
    }
}

struct NellStatusChip: View {
    let title: String
    var tone: NellStatusTone = .neutral
    var showsSymbol = true
    var symbol: String?

    var body: some View {
        HStack(spacing: Theme.Spacing.xxs) {
            if showsSymbol {
                Image(systemName: symbol ?? tone.symbol)
                    .font(.caption2)
                    .accessibilityHidden(true)
            }
            Text(title)
                .font(Theme.FontToken.eyebrow)
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(tone.colour)
        .padding(.horizontal, Theme.Spacing.sm)
        .padding(.vertical, 6)
        .nellGlassPill(tint: tone.colour)
        .accessibilityElement(children: .combine)
    }
}

extension ButtonStyle where Self == NellPrimaryButtonStyle {
    static var nellPrimary: NellPrimaryButtonStyle { NellPrimaryButtonStyle() }
}

extension ButtonStyle where Self == NellSecondaryButtonStyle {
    static var nellSecondary: NellSecondaryButtonStyle { NellSecondaryButtonStyle() }
}

extension ButtonStyle where Self == NellDestructiveButtonStyle {
    static var nellDestructive: NellDestructiveButtonStyle { NellDestructiveButtonStyle() }
}

struct NellIconBadge: View {
    let symbol: String
    var tint: Color = NellPalette.primary
    var size: CGFloat = 36

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.47, weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: size, height: size)
            .background {
                RoundedRectangle(cornerRadius: size * 0.38, style: .continuous)
                    .fill(LinearGradient(colors: [tint.opacity(0.17), tint.opacity(0.045)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                    .overlay {
                        RoundedRectangle(cornerRadius: size * 0.38, style: .continuous)
                            .strokeBorder(tint.opacity(0.16), lineWidth: 0.75)
                    }
            }
            .accessibilityHidden(true)
    }
}

/// Keep native ProgressView semantics, including custom accessibility values.
struct NellBarStyle: ProgressViewStyle {
    var tint: Color = NellPalette.primary

    func makeBody(configuration: Configuration) -> some View {
        let fraction = CGFloat(min(max(configuration.fractionCompleted ?? 0, 0), 1))
        Capsule()
            .fill(tint.opacity(0.12))
            .frame(height: 7)
            .overlay(alignment: .leading) {
                GeometryReader { geometry in
                    HStack(spacing: 0) {
                        Capsule()
                            .fill(LinearGradient(colors: [tint.opacity(0.84), tint],
                                                 startPoint: .leading, endPoint: .trailing))
                            .frame(width: geometry.size.width * fraction)
                            .overlay(alignment: .trailing) {
                                if geometry.size.width * fraction > 8 {
                                    Circle().fill(.white.opacity(0.86)).frame(width: 4, height: 4)
                                        .padding(.trailing, 2)
                                }
                            }
                            .shadow(color: tint.opacity(0.32), radius: 3, y: 1)
                        Spacer(minLength: 0)
                    }
                }
            }
    }
}

/// Hosts supply a native menu for larger Dynamic Type sizes.
struct NellMetricSegments<Metric: Hashable & RawRepresentable>: View where Metric.RawValue == String {
    let label: String
    let values: [Metric]
    @Binding var selection: Metric
    var tint: Color = NellPalette.primary
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 2) {
            ForEach(values, id: \.self) { value in
                let selected = selection == value
                Button {
                    selection = value
                } label: {
                    Text(value.rawValue)
                        .font(.system(.footnote, design: .rounded).weight(.semibold))
                        .minimumScaleFactor(0.84)
                        .foregroundStyle(selected ? NellPalette.onPrimary : NellPalette.textSecondary)
                        .frame(maxWidth: .infinity, minHeight: NellLayout.minimumTouchTarget)
                        .background {
                            if selected {
                                Capsule().fill(tint)
                                    .shadow(color: tint.opacity(0.26), radius: 4, y: 2)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(3)
        .nellGlassPill(tint: tint)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: selection)
        .sensoryFeedback(.selection, trigger: selection)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }
}
