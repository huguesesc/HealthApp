import SwiftUI

/// Stationary light behind the scroll plane. The two pools of light are
/// intentionally off axis so the centre remains quiet under long lists.
struct NellAtmosphere: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let dark = scheme == .dark
        ZStack {
            NellPalette.background
            if !opaque && contrast != .increased {
                Theme.GradientToken.screen
                EllipticalGradient(colors: [Color.teal.opacity(dark ? 0.26 : 0.21), .clear],
                                   center: UnitPoint(x: 0.95, y: 0.06),
                                   startRadiusFraction: 0, endRadiusFraction: 0.64)
                EllipticalGradient(colors: [Color.orange.opacity(dark ? 0.12 : 0.17), .clear],
                                   center: UnitPoint(x: 0, y: 0.4),
                                   startRadiusFraction: 0, endRadiusFraction: 0.47)
                EllipticalGradient(colors: [NellPalette.moss.opacity(0.12), .clear],
                                   center: .bottomTrailing, startRadiusFraction: 0, endRadiusFraction: 0.7)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct NellGlassGroup<Content: View>: View {
    var spacing: CGFloat = 4
    @ViewBuilder let content: () -> Content
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        if #available(iOS 26.0, *), !opaque, contrast != .increased {
            GlassEffectContainer(spacing: spacing) { content() }
        } else {
            content()
        }
    }
}

private struct NellGlass<S: InsettableShape>: ViewModifier {
    let shape: S
    let tint: Color
    let interactive: Bool
    let depth: CGFloat
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var solid: Bool { opaque || contrast == .increased }

    // Use a veil between the refracted backdrop and the foreground ink.
    // Text, charts and controls never inherit a blur, shadow or opacity.
    @ViewBuilder private func material(_ content: Content) -> some View {
        if solid {
            content.background(NellPalette.surface, in: shape)
        } else if #available(iOS 26.0, *) {
            if interactive && !reduceMotion {
                content.background(NellPalette.surface.opacity(0.76), in: shape)
                    .glassEffect(.regular.tint(tint.opacity(0.10)).interactive(), in: shape)
            } else {
                content.background(NellPalette.surface.opacity(0.76), in: shape)
                    .glassEffect(.regular.tint(tint.opacity(0.10)), in: shape)
            }
        } else {
            content
                .background(Theme.GradientToken.featuredTint(tint), in: shape)
                .background(NellPalette.surface.opacity(0.76), in: shape)
                .background(.ultraThinMaterial, in: shape)
        }
    }

    func body(content: Content) -> some View {
        let dark = scheme == .dark
        material(content)
            .overlay {
                if solid {
                    shape.strokeBorder(NellPalette.textTertiary, lineWidth: 1.25)
                        .allowsHitTesting(false)
                } else {
                    shape.strokeBorder(
                        LinearGradient(colors: [.white.opacity(dark ? 0.54 : 1), tint.opacity(0.13),
                                                .clear, tint.opacity(0.24), .white.opacity(0.45)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing),
                        lineWidth: 1
                    )
                    .allowsHitTesting(false)
                }
            }
            .background {
                if !solid {
                    shape.fill(NellPalette.surface.opacity(0.12))
                        .shadow(color: .black.opacity(dark ? 0.4 : 0.16), radius: depth, y: depth / 2)
                        .shadow(color: tint.opacity(0.22), radius: depth * 1.5, y: depth / 3)
                }
            }
    }
}

extension View {
    func nellGlassCard(radius: CGFloat = NellLayout.cardRadius, tint: Color = NellPalette.primary,
                       interactive: Bool = false) -> some View {
        modifier(NellGlass(shape: RoundedRectangle(cornerRadius: radius, style: .continuous),
                           tint: tint, interactive: interactive, depth: 10))
    }

    func nellGlassPill(tint: Color = NellPalette.primary, interactive: Bool = false) -> some View {
        modifier(NellGlass(shape: Capsule(), tint: tint, interactive: interactive, depth: 4))
    }

    func nellGlassHero(tint: Color = NellPalette.primary) -> some View {
        background { NellLagoon(tint: tint).clipShape(RoundedRectangle(cornerRadius: NellLayout.featuredRadius)) }
            .nellGlassCard(radius: NellLayout.featuredRadius, tint: tint)
    }
}

/// Soft headlands and waterlines stay on the artwork side of a stage.
private struct NellLagoon: View {
    let tint: Color
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.layoutDirection) private var direction

    var body: some View {
        if !opaque && contrast != .increased {
            ZStack {
                EllipticalGradient(colors: [Color.yellow.opacity(0.28), tint.opacity(0.14), .clear],
                                   center: UnitPoint(x: 0.8, y: 0.4),
                                   startRadiusFraction: 0, endRadiusFraction: 0.64)
                Canvas { context, size in
                    let w = size.width
                    let h = size.height
                    for i in 0..<3 {
                        let dy = CGFloat(i) * h * 0.15
                        var bank = Path()
                        bank.move(to: CGPoint(x: 0, y: h))
                        bank.addCurve(to: CGPoint(x: w, y: h * 0.36 + dy),
                                      control1: CGPoint(x: w * 0.65, y: h * 0.4 + dy),
                                      control2: CGPoint(x: w * 0.6, y: h * 0.95 + dy))
                        bank.addLine(to: CGPoint(x: w, y: h))
                        bank.closeSubpath()
                        context.fill(bank, with: .linearGradient(
                            Gradient(colors: [.clear, tint.opacity(0.14)]),
                            startPoint: CGPoint(x: w * 0.4, y: 0), endPoint: CGPoint(x: w, y: 0)))
                        context.stroke(bank, with: .color(.white.opacity(0.22)), lineWidth: 0.7)
                    }
                }
            }
            .mask(LinearGradient(colors: [.clear, .white], startPoint: UnitPoint(x: 0.32, y: 0.5),
                                 endPoint: UnitPoint(x: 0.73, y: 0.5)))
            .opacity(scheme == .dark ? 0.72 : 1)
            .scaleEffect(x: direction == .rightToLeft ? -1 : 1, y: 1)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

/// A single illustration and a flexible text column. Stack the illustration
/// below the copy at large type instead of reducing text or hiding Nell.
struct NellCompanionStage<Content: View>: View {
    let pose: NellMascotPose
    var size: CGFloat = 116
    var tint: Color = NellPalette.primary
    @ViewBuilder let content: () -> Content

    var body: some View {
        NellAdaptiveRow(spacing: 6) {
            content()
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            NellPortrait(pose: pose, size: size)
        }
        .padding(.leading, Theme.Spacing.screen)
        .padding(.trailing, Theme.Spacing.sm)
        .padding(.vertical, Theme.Spacing.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .nellGlassHero(tint: tint)
    }
}

struct NellPortrait: View {
    let pose: NellMascotPose
    let size: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var phase
    @State private var lifted = false

    private var moving: Bool {
        #if DEBUG
        if NellScreenshotDemo.isActive { return false }
        #endif
        return !reduceMotion && phase == .active && size >= 110
    }

    var body: some View {
        ZStack {
            Circle().fill(RadialGradient(colors: [.white.opacity(0.46), .clear],
                                         center: .center, startRadius: 0, endRadius: size / 2))
            ForEach(0..<6, id: \.self) { index in
                Circle().trim(from: 0.015, to: 0.15)
                    .stroke(index == 4 ? NellPalette.amber.opacity(0.65) : NellPalette.primary.opacity(0.25),
                            style: StrokeStyle(lineWidth: size * 0.014, lineCap: .round))
                    .rotationEffect(.degrees(Double(index) * 60))
                    .padding(size * 0.055)
            }
            NellMascotView(pose: pose)
                .offset(y: moving && lifted ? -3 : 0)
                .animation(moving ? .easeInOut(duration: 2.6).repeatForever(autoreverses: true) : nil,
                           value: lifted)
        }
        .frame(width: size, height: size)
        .onChange(of: moving, initial: true) { _, active in lifted = active }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// A cluster of shell plates, fading into the edge of the surface.
struct NellShellPattern: View {
    let tint: Color
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var opaque

    var body: some View {
        if !opaque && contrast != .increased {
            Canvas { context, size in
                let radius = size.height / 3
                for row in 0...2 {
                    for column in 0...2 {
                        let x = size.width - radius * (CGFloat(column) * 1.73 + (row == 1 ? 0.865 : 0))
                        let y = CGFloat(row) * radius * 1.5
                        var plate = Path()
                        for corner in 0..<6 {
                            let a = CGFloat(corner) * .pi / 3
                            let point = CGPoint(x: x + radius * sin(a), y: y + radius * cos(a))
                            if corner == 0 { plate.move(to: point) } else { plate.addLine(to: point) }
                        }
                        plate.closeSubpath()
                        context.stroke(plate, with: .color(tint.opacity(0.14)), lineWidth: 0.7)
                    }
                }
            }
            .mask(LinearGradient(colors: [.white, .clear], startPoint: .topTrailing, endPoint: .bottomLeading))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}
