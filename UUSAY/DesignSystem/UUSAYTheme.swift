import SwiftUI

public enum UUSAYTheme {
    // Concentric Geometry Tokens: inner = outer - padding
    public static let islandOuterRadius: CGFloat = 28
    public static let islandPadding: CGFloat = 8
    public static let islandInnerRadius: CGFloat = 20 // 28 - 8

    public static let cardCornerRadius: CGFloat = 22
    public static let popoverCornerRadius: CGFloat = 24
    public static let sheetCornerRadius: CGFloat = 32
    public static let screenSideMargin: CGFloat = 16
    public static let minTouchTarget: CGFloat = 44

    public static func surfaceBackground(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.black : Color.white
    }

    public static func elevatedBackground(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(white: 0.08) : Color(red: 0.965, green: 0.969, blue: 0.980)
    }

    public static func hairline(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.08)
    }

    public static func permissionColor(_ mode: AutonomyMode, rootTakeover: Bool) -> Color {
        if rootTakeover {
            return Color(red: 0.95, green: 0.52, blue: 0.12)
        }
        switch mode {
        case .observeOnly:
            return Color(red: 0.52, green: 0.56, blue: 0.64)
        case .strictOutbox:
            return Color(red: 0.18, green: 0.48, blue: 0.96)
        case .sovereignVerified:
            return Color(red: 0.08, green: 0.68, blue: 0.50)
        }
    }

    public static func auroraPalette(for mode: AutonomyMode, rootTakeover: Bool, scheme: ColorScheme) -> [Color] {
        let opacity = scheme == .dark ? 0.34 : 0.28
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
                Color(red: 0.58, green: 0.65, blue: 0.78).opacity(opacity * 0.8),
                Color(red: 0.68, green: 0.72, blue: 0.82).opacity(opacity * 0.65),
                Color(red: 0.50, green: 0.60, blue: 0.76).opacity(opacity * 0.75),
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
