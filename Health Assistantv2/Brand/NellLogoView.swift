import SwiftUI

/// Small-size, single-colour Care Companion mark used for the Coach tab,
/// confirmations, loading, and compact brand moments.
struct NellCoachMark: View {
    var body: some View {
        GeometryReader { proxy in
            let size = min(proxy.size.width, proxy.size.height)

            ZStack {
                Circle()
                    .frame(width: size * 0.22, height: size * 0.22)
                    .offset(y: -size * 0.28)

                HStack(spacing: size * 0.03) {
                    NellCompanionLeaf()
                    NellCompanionLeaf()
                        .scaleEffect(x: -1, y: 1)
                }
                .frame(width: size * 0.72, height: size * 0.48)
                .offset(y: size * 0.13)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .accessibilityHidden(true)
    }
}

private struct NellCompanionLeaf: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addCurve(
            to: CGPoint(x: rect.minX, y: rect.maxY * 0.72),
            control1: CGPoint(x: rect.maxX * 0.72, y: rect.minY),
            control2: CGPoint(x: rect.minX, y: rect.maxY * 0.18)
        )
        path.addCurve(
            to: CGPoint(x: rect.maxX, y: rect.minY),
            control1: CGPoint(x: rect.maxX * 0.12, y: rect.maxY),
            control2: CGPoint(x: rect.maxX * 0.90, y: rect.maxY * 0.72)
        )
        path.closeSubpath()
        return path
    }
}

/// Flat SwiftUI reconstruction of the Shell Bowl mark. It remains the safe
/// fallback when a production raster asset is not available.
struct NellShellBowlMark: View {
    var body: some View {
        GeometryReader { proxy in
            let size = min(proxy.size.width, proxy.size.height)

            ZStack {
                ringSegment(from: 0.04, to: 0.16, diameter: size, colour: NellPalette.primary)
                ringSegment(from: 0.24, to: 0.36, diameter: size, colour: NellPalette.moss.opacity(0.86))
                ringSegment(from: 0.44, to: 0.56, diameter: size, colour: NellPalette.amber)
                ringSegment(from: 0.64, to: 0.76, diameter: size, colour: NellPalette.moss.opacity(0.72))
                ringSegment(from: 0.84, to: 0.96, diameter: size, colour: NellPalette.primary.opacity(0.80))

                Ellipse()
                    .fill(NellPalette.forest)
                    .frame(width: size * 0.46, height: size * 0.34)
                    .offset(y: -size * 0.03)

                RoundedRectangle(cornerRadius: size * 0.11, style: .continuous)
                    .fill(NellPalette.cream)
                    .frame(width: size * 0.43, height: size * 0.36)
                    .offset(y: size * 0.22)

                Ellipse()
                    .fill(NellPalette.primary.opacity(0.88))
                    .frame(width: size * 0.35, height: size * 0.14)
                    .offset(y: size * 0.07)

                NellCoachMark()
                    .foregroundStyle(NellPalette.primary)
                    .frame(width: size * 0.15, height: size * 0.15)
                    .offset(y: size * 0.26)
            }
            .frame(width: size, height: size)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(NellBrand.accessibilityDescription)
    }

    private func ringSegment(from: CGFloat, to: CGFloat, diameter: CGFloat, colour: Color) -> some View {
        Circle()
            .trim(from: from, to: to)
            .stroke(
                colour,
                style: StrokeStyle(lineWidth: 0.13 * diameter, lineCap: .round)
            )
            .rotationEffect(.degrees(-90))
            .padding(0.09 * diameter)
    }
}

struct NellBrandLockup: View {
    var compact = false
    var showsDescriptor = true

    var body: some View {
        HStack(spacing: compact ? Theme.Spacing.sm : Theme.Spacing.md) {
            NellShellBowlMark()
                .frame(width: compact ? 54 : 76, height: compact ? 54 : 76)

            VStack(alignment: .leading, spacing: compact ? 0 : 2) {
                Text(NellBrand.productName)
                    .font(.system(compact ? .title : .largeTitle, design: .serif).weight(.semibold))
                    .foregroundStyle(NellPalette.primary)

                if showsDescriptor {
                    Text(NellBrand.descriptor)
                        .font(compact ? Theme.FontToken.caption : Theme.FontToken.secondaryBody)
                        .foregroundStyle(NellPalette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(NellBrand.accessibilityDescription)
    }
}

/// Use the scalable shell mark to avoid the damaged bottom rows of the raster export.
struct NellSettingsLogoButton: View {
    var body: some View {
        NavigationLink {
            SettingsView()
                .toolbar(.visible, for: .navigationBar)
        } label: {
            NellShellBowlMark()
                .frame(width: 32, height: 32)
                .padding(6)
                .background(NellPalette.surface, in: Circle())
                .shadow(color: Color.black.opacity(0.06), radius: 5, y: 2)
                .overlay {
                    Circle()
                        .stroke(NellPalette.border, lineWidth: Theme.Border.standard)
                }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Profile and settings")
        .accessibilityIdentifier("settings.logo")
        .accessibilityHint("Open your Nell profile and app settings")
    }
}

#Preview("Nell marks") {
    VStack(spacing: 32) {
        NellBrandLockup()
        NellSettingsLogoButton()
        NellShellBowlMark()
            .frame(width: 120, height: 120)
        NellCoachMark()
            .foregroundStyle(NellPalette.primary)
            .frame(width: 52, height: 52)
    }
    .padding()
    .background(NellPalette.background)
}
