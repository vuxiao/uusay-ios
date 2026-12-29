import SwiftUI


// MARK: - Design Variables (4/8 grid, 16/24/32/40 size ladder, concentric radii)
// Every spacing value is a multiple of 4; layout groups use the 8pt rhythm.
// Icon and avatar containers use one of 16 / 24 / 32 / 40 so equal-level
// surfaces never drift into ad-hoc numbers such as 17, 28 or 34.
public enum UUSAYSpacing {
    public static let xxs: CGFloat = 4
    public static let xs: CGFloat = 8
    public static let sm: CGFloat = 12
    public static let md: CGFloat = 16
    public static let lg: CGFloat = 24
    public static let xl: CGFloat = 32
    public static let xxl: CGFloat = 40
    public static let hud: CGFloat = 48
}

public enum UUSAYSize {
    public static let icon16: CGFloat = 16
    public static let icon24: CGFloat = 24
    public static let icon32: CGFloat = 32
    public static let icon40: CGFloat = 40
    public static let avatar24: CGFloat = 24
    public static let avatar32: CGFloat = 32
    public static let avatar40: CGFloat = 40
    public static let control: CGFloat = 44
    public static let tile: CGFloat = 64
}

public enum UUSAYRadius {
    public static let sm: CGFloat = 12
    public static let md: CGFloat = 16
    public static let lg: CGFloat = 24
    public static let xl: CGFloat = 28
    public static let xxl: CGFloat = 32

    /// Inner radius that shares the same curve centre as the outer surface.
    public static func concentric(outer: CGFloat, inset: CGFloat) -> CGFloat {
        max(0, outer - inset)
    }
}

public enum UUSAYMotion {
    public static let quick: Animation = .snappy(duration: 0.22, extraBounce: 0.0)
    public static let standard: Animation = .snappy(duration: 0.28, extraBounce: 0.02)
    public static let reveal: Animation = .spring(response: 0.36, dampingFraction: 0.86)
}

public enum UUSAYTheme {
    // Concentric Geometry Tokens: inner = outer - padding
    public static let islandOuterRadius: CGFloat = UUSAYRadius.xl
    public static let islandPadding: CGFloat = UUSAYSpacing.xs
    public static let islandInnerRadius: CGFloat = UUSAYRadius.concentric(outer: UUSAYRadius.xl, inset: UUSAYSpacing.xs) // 20 = 28 - 8

    public static let cardCornerRadius: CGFloat = UUSAYRadius.lg
    public static let popoverCornerRadius: CGFloat = UUSAYRadius.lg
    public static let sheetCornerRadius: CGFloat = UUSAYRadius.xxl
    public static let drawerCardRadius: CGFloat = 55
    public static let screenSideMargin: CGFloat = UUSAYSpacing.md
    public static let minTouchTarget: CGFloat = UUSAYSize.control

    // Pure Unified Canvas (identical across Chat, Sidebar, Settings, Workspaces)
    public static func surfaceBackground(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.black : Color.white
    }

    // Pure Hairline Card Surface (matches ChatGPT iOS 26 unified aesthetic)
    public static func cardBackground(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(white: 0.085) : Color.white
    }

    public static func cardStroke(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.13) : Color.black.opacity(0.08)
    }

    public static func subtleFill(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.045)
    }

    public static func elevatedBackground(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(white: 0.11) : Color(red: 0.96, green: 0.965, blue: 0.975)
    }

    public static func hairline(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.11) : Color.black.opacity(0.08)
    }

    /// WCAG AA (>= 4.5:1 on both pure surfaces) secondary text.
    public static func secondaryText(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(white: 0.74) : Color(white: 0.36)
    }

    public static func tertiaryText(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(white: 0.60) : Color(white: 0.48)
    }

    public static func permissionColor(_ mode: AutonomyMode, rootTakeover: Bool) -> Color {
        if rootTakeover {
            return Color(red: 0.95, green: 0.50, blue: 0.12)
        }
        switch mode {
        case .observeOnly:
            return Color(red: 0.48, green: 0.52, blue: 0.60)
        case .strictOutbox:
            return Color(red: 0.16, green: 0.46, blue: 0.96)
        case .sovereignVerified:
            return Color(red: 0.07, green: 0.65, blue: 0.49)
        }
    }

    public static func auroraPalette(for mode: AutonomyMode, rootTakeover: Bool, scheme: ColorScheme) -> [Color] {
        let opacity = scheme == .dark ? 0.30 : 0.22
        if rootTakeover {
            return [
                Color(red: 0.98, green: 0.55, blue: 0.18).opacity(opacity),
                Color(red: 0.96, green: 0.36, blue: 0.30).opacity(opacity * 0.85),
                Color(red: 0.99, green: 0.72, blue: 0.24).opacity(opacity * 0.80),
            ]
        }
        switch mode {
        case .observeOnly:
            return [
                Color(red: 0.58, green: 0.65, blue: 0.78).opacity(opacity * 0.75),
                Color(red: 0.68, green: 0.72, blue: 0.82).opacity(opacity * 0.60),
                Color(red: 0.50, green: 0.60, blue: 0.76).opacity(opacity * 0.70),
            ]
        case .strictOutbox:
            return [
                Color(red: 0.18, green: 0.52, blue: 0.98).opacity(opacity),
                Color(red: 0.40, green: 0.78, blue: 0.98).opacity(opacity * 0.85),
                Color(red: 0.42, green: 0.38, blue: 0.95).opacity(opacity * 0.80),
            ]
        case .sovereignVerified:
            return [
                Color(red: 0.08, green: 0.72, blue: 0.54).opacity(opacity),
                Color(red: 0.16, green: 0.74, blue: 0.88).opacity(opacity * 0.85),
                Color(red: 0.18, green: 0.56, blue: 0.92).opacity(opacity * 0.75),
            ]
        }
    }
}
