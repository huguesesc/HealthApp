import SwiftUI
import UIKit

/// Semantic colours resolve at display time, including inside sheets and previews.
enum Theme {
    enum ColorToken {
        static let brandPrimary = dynamic(light: 0x00594F, dark: 0x72E7C3)
        static let brandPrimaryHighlight = dynamic(light: 0x087064, dark: 0xA5F4D6)
        static let brandPrimaryPressed = dynamic(light: 0x003F39, dark: 0x76B99C)
        static let brandSecondary = dynamic(light: 0x88470B, dark: 0xFFCA7C)
        static let onBrandPrimary = dynamic(light: 0xFFFFFF, dark: 0x10241E)
        static let onDestructive = dynamic(light: 0xFFFFFF, dark: 0x291419)
        static let amberInk = brandSecondary
        static let nutrition = dynamic(light: 0x386245, dark: 0xACD39F)
        static let training = dynamic(light: 0x924326, dark: 0xF2AA86)
        static let sleep = dynamic(light: 0x514D89, dark: 0xBDB9F9)
        static let warning = dynamic(light: 0x804B0E, dark: 0xF3C47F)
        static let destructive = dynamic(light: 0xA32D48, dark: 0xFF97A8)

        static let backgroundGlow = dynamic(light: 0xE2F5EF, dark: 0x0C2023)
        static let backgroundPrimary = dynamic(light: 0xFBF8EF, dark: 0x070F13)
        static let backgroundSecondary = dynamic(light: 0xF0F5EF, dark: 0x0C161B)
        static let surfacePrimary = dynamic(light: 0xFFFFFF, dark: 0x122228)
        static let surfaceSecondary = dynamic(light: 0xF1F4F2, dark: 0x21343A)
        static let surfaceHighlight = dynamic(light: 0xFFFFFF, dark: 0x192D33)
        static let border = dynamic(light: 0xD5DED8, dark: 0x454C56)
        static let textPrimary = dynamic(light: 0x092E2B, dark: 0xF3F4F1)
        static let textSecondary = dynamic(light: 0x314C4A, dark: 0xD1E4E1)
        static let textTertiary = dynamic(light: 0x405855, dark: 0xB4C9CB)

        private static func dynamic(light: UInt32, dark: UInt32) -> Color {
            Color(uiColor: UIColor { traits in
                UIColor(hex: traits.userInterfaceStyle == .dark ? dark : light)
            })
        }
    }

    enum GradientToken {
        static var screen: LinearGradient {
            LinearGradient(
                stops: [
                    .init(color: ColorToken.backgroundGlow, location: 0),
                    .init(color: ColorToken.backgroundPrimary, location: 0.55),
                    .init(color: ColorToken.backgroundPrimary, location: 1)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }

        static var grouped: LinearGradient {
            LinearGradient(
                colors: [ColorToken.backgroundGlow, ColorToken.backgroundSecondary],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }

        static var surface: LinearGradient {
            LinearGradient(
                colors: [ColorToken.surfaceHighlight, ColorToken.surfacePrimary],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }

        static func featuredTint(_ tint: Color) -> LinearGradient {
            // Composited over the opaque card surface. Keep semantic tint
            // recognizable without making the card a saturated colour block.
            LinearGradient(
                colors: [tint.opacity(0.09), tint.opacity(0.01)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }

        static func primary(pressed: Bool = false, enabled: Bool = true) -> LinearGradient {
            let colors: [Color]
            if !enabled {
                let disabled = ColorToken.surfaceSecondary
                colors = [disabled, disabled]
            } else if pressed {
                colors = [ColorToken.brandPrimaryPressed, ColorToken.brandPrimaryPressed]
            } else {
                // Both endpoints retain WCAG AA normal-text contrast with
                // the existing adaptive onBrandPrimary foreground.
                colors = [ColorToken.brandPrimaryHighlight, ColorToken.brandPrimary]
            }
            return LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }

    enum FontToken {
        static let largeScreenTitle = Font.system(.title, design: .rounded).weight(.bold)
        static let navigationTitle = Font.title2.weight(.bold)
        static let sectionTitle = Font.system(.title3, design: .rounded).weight(.bold)
        static let cardTitle = Font.headline
        static let body = Font.body
        static let secondaryBody = Font.subheadline
        static let caption = Font.caption.weight(.medium)
        static let eyebrow = Font.caption.weight(.semibold)
        static let tileValue = Font.system(.title, design: .rounded).weight(.semibold).monospacedDigit()
        static let metric = Font.system(.largeTitle, design: .rounded).weight(.semibold).monospacedDigit()
        static let button = Font.headline
        static let tabLabel = Font.caption2.weight(.medium)
        static let coachResponse = Font.body
    }

    enum Spacing {
        static let xxs: CGFloat = 4
        static let xs: CGFloat = 8
        static let sm: CGFloat = 12
        static let md: CGFloat = 16
        static let screen: CGFloat = 20
        static let section: CGFloat = 20
        static let xl: CGFloat = 32
        static let xxl: CGFloat = 40
    }

    enum Radius {
        static let small: CGFloat = 12
        static let medium: CGFloat = 20
        static let large: CGFloat = 30
        static let button: CGFloat = 14
    }

    enum Size {
        static let minimumTouchTarget: CGFloat = 44
        static let buttonHeight: CGFloat = 50
        static let compactButtonHeight: CGFloat = 36
        static let icon: CGFloat = 20
        static let tabIcon: CGFloat = 22
        static let prominentIcon: CGFloat = 28
        static let coachIcon: CGFloat = 26
        static let tabBarHeight: CGFloat = 66
        static let coachTabDiameter: CGFloat = 36
    }

    enum Border {
        static let standard: CGFloat = 0.5
        static let focused: CGFloat = 2
        static let coachKeyline: CGFloat = 1.5
    }

    enum Motion {
        static let tabTransition: Double = 0.20
        static let buttonPress: Double = 0.08
        static let buttonRelease: Double = 0.14
        static let buttonPressedScale: CGFloat = 0.98
        static let coachPressedScale: CGFloat = 0.96
    }

    enum Opacity {
        static let disabled: Double = 0.45
        static let subtleTint: Double = 0.10
        static let lightShadow: Double = 0.065
        static let darkShadow: Double = 0.24
    }

    // Compatibility aliases used by existing screens while they are migrated.
    static let evergreen = ColorToken.brandPrimary
    static let moss = ColorToken.nutrition
    static let clay = ColorToken.training
    static let honey = ColorToken.brandSecondary

    static func statFont(size: CGFloat = 28) -> Font {
        .system(size: size, weight: .semibold, design: .rounded).monospacedDigit()
    }
}

private extension UIColor {
    convenience init(hex: UInt32) {
        let red = CGFloat((hex >> 16) & 0xFF) / 255
        let green = CGFloat((hex >> 8) & 0xFF) / 255
        let blue = CGFloat(hex & 0xFF) / 255
        self.init(red: red, green: green, blue: blue, alpha: 1)
    }
}

/// Apply depth only to the shape, keeping text and symbols sharp.
private struct ElevatedSurface: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var opaque
    let radius: CGFloat
    let tint: Color

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let dark = scheme == .dark
        let distinctEdge = opaque || contrast == .increased
        let edge = dark ? Color.white.opacity(0.15) : Theme.ColorToken.border.opacity(0.72)
        content.background {
            shape.fill(Theme.GradientToken.surface)
                .overlay { shape.fill(Theme.GradientToken.featuredTint(tint)) }
                .overlay {
                    shape.strokeBorder(distinctEdge ? Theme.ColorToken.textTertiary : edge,
                                       lineWidth: distinctEdge ? 1 : Theme.Border.standard)
                }
                .shadow(color: Color.black.opacity(dark ? Theme.Opacity.darkShadow : Theme.Opacity.lightShadow),
                        radius: 10, y: 4)
                .allowsHitTesting(false)
        }
    }
}

struct CardBackground: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(Theme.Spacing.md)
            .frame(maxWidth: .infinity, alignment: .leading)
            .nellSurface()
    }
}

extension View {
    func nellSurface(radius: CGFloat = Theme.Radius.medium, tint: Color = .clear) -> some View {
        modifier(ElevatedSurface(radius: radius, tint: tint))
    }

    func card() -> some View {
        modifier(CardBackground())
    }
}
