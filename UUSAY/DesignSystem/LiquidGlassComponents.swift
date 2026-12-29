import SwiftUI

// MARK: - Native Liquid Glass Helpers (with Reduce Transparency support)

public extension View {
    @ViewBuilder
    func uusayGlassCapsule(interactive: Bool = false, tint: Color? = nil) -> some View {
        modifier(UUSAYGlassModifier(shapeKind: .capsule, interactive: interactive, tint: tint))
    }

    @ViewBuilder
    func uusayGlassCircle(interactive: Bool = false, tint: Color? = nil) -> some View {
        modifier(UUSAYGlassModifier(shapeKind: .circle, interactive: interactive, tint: tint))
    }

    @ViewBuilder
    func uusayGlassRect(cornerRadius: CGFloat = UUSAYTheme.popoverCornerRadius, interactive: Bool = false, tint: Color? = nil) -> some View {
        modifier(UUSAYGlassModifier(shapeKind: .rect(cornerRadius), interactive: interactive, tint: tint))
    }
}

private enum UUSAYGlassShapeKind {
    case capsule
    case circle
    case rect(CGFloat)
}

private struct UUSAYGlassModifier: ViewModifier {
    let shapeKind: UUSAYGlassShapeKind
    let interactive: Bool
    let tint: Color?

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let baseGlass: Glass = {
            var g = Glass.regular
            if let tint { g = g.tint(tint) }
            if interactive { g = g.interactive() }
            return g
        }()

        switch shapeKind {
        case .capsule:
            if reduceTransparency {
                content
                    .background(Capsule().fill(UUSAYTheme.elevatedBackground(scheme)))
                    .overlay(Capsule().strokeBorder(UUSAYTheme.hairline(scheme), lineWidth: 0.75))
            } else {
                content.glassEffect(baseGlass, in: Capsule())
            }
        case .circle:
            if reduceTransparency {
                content
                    .background(Circle().fill(UUSAYTheme.elevatedBackground(scheme)))
                    .overlay(Circle().strokeBorder(UUSAYTheme.hairline(scheme), lineWidth: 0.75))
            } else {
                content.glassEffect(baseGlass, in: Circle())
            }
        case .rect(let radius):
            let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
            if reduceTransparency {
                content
                    .background(shape.fill(UUSAYTheme.elevatedBackground(scheme)))
                    .overlay(shape.strokeBorder(UUSAYTheme.hairline(scheme), lineWidth: 0.75))
            } else {
                content.glassEffect(baseGlass, in: shape)
            }
        }
    }
}

// MARK: - Native Liquid Glass Button Styles (outer Button owns tap; filled hit area)

public struct UUSAYGlassCircleButtonStyle: ButtonStyle {
    public let tint: Color?

    public init(tint: Color? = nil) {
        self.tint = tint
    }

    public func makeBody(configuration: Configuration) -> some View {
        BodyView(configuration: configuration, tint: tint)
    }

    private struct BodyView: View {
        let configuration: Configuration
        let tint: Color?
        @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

        var body: some View {
            configuration.label
                .background(Circle().fill(Color.black.opacity(0.001)))
                .uusayGlassCircle(interactive: true, tint: tint)
                .opacity(reduceTransparency && configuration.isPressed ? 0.72 : 1.0)
                .contentShape(Circle())
        }
    }
}

public struct UUSAYGlassCapsuleButtonStyle: ButtonStyle {
    public let tint: Color?

    public init(tint: Color? = nil) {
        self.tint = tint
    }

    public func makeBody(configuration: Configuration) -> some View {
        BodyView(configuration: configuration, tint: tint)
    }

    private struct BodyView: View {
        let configuration: Configuration
        let tint: Color?
        @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

        var body: some View {
            configuration.label
                .background(Capsule().fill(Color.black.opacity(0.001)))
                .uusayGlassCapsule(interactive: true, tint: tint)
                .opacity(reduceTransparency && configuration.isPressed ? 0.72 : 1.0)
                .contentShape(Capsule())
        }
    }
}

// MARK: - Glass Orb Button (>= 44x44 pt HIG baseline)

public struct GlassOrbButton: View {
    let symbolName: String
    let accessibilityLabel: String
    var badgeDotColor: Color? = nil
    var tint: Color? = nil
    var size: CGFloat = 44
    let action: () -> Void

    public init(
        symbolName: String,
        accessibilityLabel: String,
        badgeDotColor: Color? = nil,
        tint: Color? = nil,
        size: CGFloat = 44,
        action: @escaping () -> Void
    ) {
        self.symbolName = symbolName
        self.accessibilityLabel = accessibilityLabel
        self.badgeDotColor = badgeDotColor
        self.tint = tint
        self.size = size
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            ZStack(alignment: .topTrailing) {
                Image(systemName: symbolName)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(tint == nil ? AnyShapeStyle(.primary) : AnyShapeStyle(.white))
                    .frame(width: size, height: size)

                if let badgeDotColor {
                    Circle()
                        .fill(badgeDotColor)
                        .frame(width: 8, height: 8)
                        .overlay(Circle().strokeBorder(Color(.systemBackground), lineWidth: 1.5))
                        .offset(x: -7, y: 7)
                }
            }
            .frame(minWidth: UUSAYTheme.minTouchTarget, minHeight: UUSAYTheme.minTouchTarget)
        }
        .buttonStyle(UUSAYGlassCircleButtonStyle(tint: tint))
        .accessibilityLabel(accessibilityLabel)
    }
}

// MARK: - Minimal Two-Line Sidebar Icon (=)

public struct SidebarLinesIcon: View {
    @Environment(\.colorScheme) private var scheme

    public init() {}

    public var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Capsule()
                .fill(scheme == .dark ? Color.white.opacity(0.88) : Color(white: 0.28))
                .frame(width: 17, height: 2)
            Capsule()
                .fill(scheme == .dark ? Color.white.opacity(0.88) : Color(white: 0.28))
                .frame(width: 12, height: 2)
        }
    }
}

// MARK: - Flagship III Brand Mark: 一言声波 (Voice Ribbon)

public struct UUSAYPrismMark: View {
    var size: CGFloat = 28
    var accent: Color = .primary
    var bare: Bool = false
    var monochrome: Bool = false

    @Environment(\.colorScheme) private var scheme

    public init(
        size: CGFloat = 28,
        accent: Color = .primary,
        bare: Bool = false,
        monochrome: Bool = false
    ) {
        self.size = size
        self.accent = accent
        self.bare = bare
        self.monochrome = monochrome
    }

    public var body: some View {
        let ribbonColor = monochrome
            ? Color.primary
            : (scheme == .dark ? Color(red: 0.96, green: 0.97, blue: 0.99) : Color(red: 0.05, green: 0.06, blue: 0.08))
        let foldColor = scheme == .dark
            ? Color(red: 0.56, green: 0.63, blue: 0.73).opacity(0.90)
            : Color(red: 0.28, green: 0.35, blue: 0.45).opacity(0.88)

        if bare {
            VoiceRibbonShape()
                .fill(ribbonColor)
                .frame(width: size, height: size)
        } else {
            ZStack {
                Circle()
                    .fill(scheme == .dark ? Color(red: 0.09, green: 0.10, blue: 0.12) : Color.white)
                ZStack {
                    if !monochrome {
                        VoiceRibbonFoldShape()
                            .fill(foldColor)
                    }
                    VoiceRibbonShape()
                        .fill(ribbonColor)
                }
                .padding(size * 0.14)
            }
            .frame(width: size, height: size)
            .overlay(
                Circle()
                    .strokeBorder(
                        scheme == .dark ? Color.white.opacity(0.18) : Color.black.opacity(0.08),
                        lineWidth: 0.75
                    )
            )
        }
    }
}

/// Sculptural tapered voice-wave silhouette matching Flagship III (一言声波 / Voice Ribbon).
public struct VoiceRibbonShape: Shape {
    public init() {}

    public func path(in rect: CGRect) -> Path {
        var path = Path()
        let w = rect.width
        let h = rect.height
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x * w, y: rect.minY + y * h)
        }

        // Top outer edge: left tip -> trough -> left crest -> central valley -> tall right crest -> right tip
        path.move(to: pt(0.105, 0.498))
        path.addCurve(to: pt(0.195, 0.648), control1: pt(0.106, 0.585), control2: pt(0.135, 0.652))
        path.addCurve(to: pt(0.418, 0.335), control1: pt(0.275, 0.642), control2: pt(0.320, 0.336))
        path.addCurve(to: pt(0.558, 0.630), control1: pt(0.494, 0.334), control2: pt(0.498, 0.625))
        path.addCurve(to: pt(0.794, 0.252), control1: pt(0.628, 0.636), control2: pt(0.688, 0.252))
        path.addCurve(to: pt(0.895, 0.502), control1: pt(0.862, 0.252), control2: pt(0.892, 0.362))

        // Bottom outer edge returning right tip -> left tip
        path.addCurve(to: pt(0.796, 0.310), control1: pt(0.884, 0.405), control2: pt(0.858, 0.308))
        path.addCurve(to: pt(0.556, 0.742), control1: pt(0.712, 0.312), control2: pt(0.678, 0.742))
        path.addCurve(to: pt(0.412, 0.416), control1: pt(0.456, 0.742), control2: pt(0.470, 0.418))
        path.addCurve(to: pt(0.195, 0.688), control1: pt(0.336, 0.414), control2: pt(0.285, 0.692))
        path.addCurve(to: pt(0.105, 0.498), control1: pt(0.128, 0.684), control2: pt(0.098, 0.598))
        path.closeSubpath()

        return path
    }
}

/// Concave inner fold layer giving the Voice Ribbon subtle 3D depth underneath the left crest and inside the central valley.
public struct VoiceRibbonFoldShape: Shape {
    public init() {}

    public func path(in rect: CGRect) -> Path {
        var path = Path()
        let w = rect.width
        let h = rect.height
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x * w, y: rect.minY + y * h)
        }

        // Left crest inner fold
        path.move(to: pt(0.328, 0.525))
        path.addCurve(to: pt(0.416, 0.408), control1: pt(0.354, 0.455), control2: pt(0.382, 0.408))
        path.addCurve(to: pt(0.476, 0.585), control1: pt(0.448, 0.408), control2: pt(0.466, 0.486))
        path.addCurve(to: pt(0.412, 0.454), control1: pt(0.454, 0.505), control2: pt(0.438, 0.456))
        path.addCurve(to: pt(0.328, 0.525), control1: pt(0.384, 0.452), control2: pt(0.356, 0.492))
        path.closeSubpath()

        // Central valley inner fold wall (peeks cleanly above the front ribbon valley)
        path.move(to: pt(0.496, 0.470))
        path.addCurve(to: pt(0.558, 0.585), control1: pt(0.508, 0.545), control2: pt(0.526, 0.585))
        path.addCurve(to: pt(0.652, 0.450), control1: pt(0.594, 0.585), control2: pt(0.624, 0.520))
        path.addCurve(to: pt(0.558, 0.655), control1: pt(0.626, 0.575), control2: pt(0.595, 0.655))
        path.addCurve(to: pt(0.496, 0.470), control1: pt(0.524, 0.655), control2: pt(0.508, 0.578))
        path.closeSubpath()

        return path
    }
}

/// Pure geometric silhouette matching Flagship II (破界星轨 / Sovereign Eclipse):
/// a tapered orbital crescent split cleanly on a 45° diagonal by a sharp upward-right blade.
public struct SovereignEclipseShape: Shape {
    public init() {}

    public func path(in rect: CGRect) -> Path {
        var path = Path()
        let w = rect.width
        let h = rect.height
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x * w, y: rect.minY + y * h)
        }

        // Upper-left crescent wing rising smoothly into inner arrow-left flank
        path.move(to: pt(0.55, 0.09))
        path.addCurve(to: pt(0.09, 0.56), control1: pt(0.24, 0.09), control2: pt(0.07, 0.30))
        path.addCurve(to: pt(0.22, 0.80), control1: pt(0.10, 0.66), control2: pt(0.14, 0.74))
        // Clean cut up-right along 45° channel toward left blade wing
        path.addLine(to: pt(0.58, 0.44))
        path.addLine(to: pt(0.49, 0.42))
        path.addLine(to: pt(0.29, 0.62))
        path.addCurve(to: pt(0.20, 0.50), control1: pt(0.23, 0.59), control2: pt(0.20, 0.55))
        path.addCurve(to: pt(0.55, 0.14), control1: pt(0.20, 0.28), control2: pt(0.35, 0.15))
        path.closeSubpath()

        // Lower-right crescent wing sweeping up into inner arrow-right flank
        path.move(to: pt(0.30, 0.86))
        path.addCurve(to: pt(0.88, 0.51), control1: pt(0.56, 0.96), control2: pt(0.88, 0.80))
        path.addCurve(to: pt(0.85, 0.44), control1: pt(0.88, 0.48), control2: pt(0.87, 0.46))
        path.addCurve(to: pt(0.75, 0.63), control1: pt(0.84, 0.52), control2: pt(0.80, 0.59))
        path.addCurve(to: pt(0.43, 0.79), control1: pt(0.67, 0.72), control2: pt(0.55, 0.79))
        path.addLine(to: pt(0.63, 0.59))
        path.addLine(to: pt(0.56, 0.55))
        path.closeSubpath()

        // Sharp directional blade pointing top-right (left facet)
        path.move(to: pt(0.36, 0.42))
        path.addLine(to: pt(0.92, 0.08))
        path.addLine(to: pt(0.57, 0.40))
        path.addLine(to: pt(0.44, 0.41))
        path.closeSubpath()

        // Sharp directional blade pointing top-right (right facet)
        path.move(to: pt(0.92, 0.08))
        path.addLine(to: pt(0.66, 0.68))
        path.addLine(to: pt(0.62, 0.48))
        path.closeSubpath()

        return path
    }
}

// MARK: - Living Aurora Wash (Subtle top refraction during thinking + bottom aura)

public struct AuroraThinkingWash: View {
    let active: Bool
    let mode: AutonomyMode
    let rootTakeover: Bool

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    public init(active: Bool, mode: AutonomyMode, rootTakeover: Bool) {
        self.active = active
        self.mode = mode
        self.rootTakeover = rootTakeover
    }

    public var body: some View {
        let colors = UUSAYTheme.auroraPalette(for: mode, rootTakeover: rootTakeover, scheme: scheme)
        Group {
            if !reduceTransparency {
                if active && !reduceMotion {
                    TimelineView(.animation(minimumInterval: 1.0 / 24.0)) { timeline in
                        let t = timeline.date.timeIntervalSinceReferenceDate
                        let sx = Float(0.45 + 0.18 * sin(t * 0.9))
                        let sy = Float(0.42 + 0.14 * cos(t * 0.7))
                        MeshGradient(
                            width: 3,
                            height: 3,
                            points: [
                                SIMD2<Float>(0.0, 0.0), SIMD2<Float>(0.5, 0.0), SIMD2<Float>(1.0, 0.0),
                                SIMD2<Float>(0.0, 0.5), SIMD2<Float>(sx, sy), SIMD2<Float>(1.0, 0.5),
                                SIMD2<Float>(0.0, 1.0), SIMD2<Float>(0.5, 1.0), SIMD2<Float>(1.0, 1.0),
                            ],
                            colors: [
                                colors[0].opacity(1.15), colors[1].opacity(1.05), colors[2].opacity(1.15),
                                colors[1].opacity(0.60), colors[2].opacity(0.50), colors[0].opacity(0.55),
                                .clear, .clear, .clear,
                            ]
                        )
                    }
                    .mask(
                        LinearGradient(
                            stops: [
                                .init(color: .black, location: 0.0),
                                .init(color: .black.opacity(0.62), location: 0.52),
                                .init(color: .clear, location: 1.0),
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .transition(.opacity)
                } else {
                    LinearGradient(
                        colors: [colors[0].opacity(active ? 0.78 : 0.0), .clear],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .transition(.opacity)
                }
            }
        }
        .frame(height: 240)
        .frame(maxWidth: .infinity)
        .allowsHitTesting(false)
        .animation(.easeInOut(duration: 0.55), value: active)
    }
}

public struct BottomPermissionAura: View {
    let mode: AutonomyMode
    let rootTakeover: Bool

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    public init(mode: AutonomyMode, rootTakeover: Bool) {
        self.mode = mode
        self.rootTakeover = rootTakeover
    }

    public var body: some View {
        let colors = UUSAYTheme.auroraPalette(for: mode, rootTakeover: rootTakeover, scheme: scheme)
        if !reduceTransparency {
            LinearGradient(
                stops: [
                    .init(color: .clear, location: 0.0),
                    .init(color: colors[1].opacity(scheme == .dark ? 0.34 : 0.24), location: 0.58),
                    .init(color: colors[0].opacity(scheme == .dark ? 0.54 : 0.36), location: 1.0),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: 120)
            .frame(maxWidth: .infinity)
            .allowsHitTesting(false)
            .animation(.easeInOut(duration: 0.4), value: mode)
            .animation(.easeInOut(duration: 0.4), value: rootTakeover)
        }
    }
}

// MARK: - Progressive Optical Edge Blur (zero hard seam, respects Reduce Transparency)

public struct ProgressiveEdgeMist: View {
    public let edge: VerticalEdge
    public let height: CGFloat
    public var intensity: CGFloat = 1.0

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    public init(edge: VerticalEdge, height: CGFloat, intensity: CGFloat = 1.0) {
        self.edge = edge
        self.height = height
        self.intensity = intensity
    }

    public var body: some View {
        let surface = UUSAYTheme.surfaceBackground(scheme)
        let startPoint: UnitPoint = edge == .top ? .top : .bottom
        let endPoint: UnitPoint = edge == .top ? .bottom : .top
        let clamped = max(0, min(1, intensity))

        ZStack {
            if !reduceTransparency {
                Rectangle()
                    .fill(.regularMaterial)
                    .mask(
                        LinearGradient(
                            stops: [
                                .init(color: .black, location: 0.0),
                                .init(color: .black.opacity(0.92), location: 0.34),
                                .init(color: .black.opacity(0.62), location: 0.58),
                                .init(color: .black.opacity(0.24), location: 0.80),
                                .init(color: .clear, location: 1.0),
                            ],
                            startPoint: startPoint,
                            endPoint: endPoint
                        )
                    )
            }

            LinearGradient(
                stops: [
                    .init(color: surface.opacity(reduceTransparency ? 0.98 : 0.90), location: 0.0),
                    .init(color: surface.opacity(reduceTransparency ? 0.94 : 0.72), location: 0.36),
                    .init(color: surface.opacity(reduceTransparency ? 0.70 : 0.36), location: 0.64),
                    .init(color: surface.opacity(0.10), location: 0.86),
                    .init(color: surface.opacity(0.0), location: 1.0),
                ],
                startPoint: startPoint,
                endPoint: endPoint
            )
        }
        .frame(height: max(0, height))
        .frame(maxWidth: .infinity)
        .opacity(clamped)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - Breathing Thinking Dots

public struct BreathingDotsView: View {
    var color: Color = .secondary
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(color: Color = .secondary) {
        self.color = color
    }

    public var body: some View {
        if reduceMotion {
            HStack(spacing: 3) {
                ForEach(0..<3, id: \.self) { _ in
                    Circle().fill(color).frame(width: 5, height: 5)
                }
            }
        } else {
            TimelineView(.animation(minimumInterval: 1.0 / 20.0)) { timeline in
                let t = timeline.date.timeIntervalSinceReferenceDate
                HStack(spacing: 3.5) {
                    ForEach(0..<3, id: \.self) { idx in
                        let wave = 0.5 + 0.5 * sin(t * 4.2 - Double(idx) * 0.9)
                        Circle()
                            .fill(color.opacity(0.35 + 0.65 * wave))
                            .frame(width: 5, height: 5)
                            .scaleEffect(0.82 + 0.32 * wave)
                    }
                }
            }
        }
    }
}

// MARK: - Top Safe-Area Toast Banner

public struct ToastMessage: Identifiable, Equatable, Sendable {
    public let id = UUID()
    public let text: String
    public let isError: Bool

    public init(text: String, isError: Bool = false) {
        self.text = text
        self.isError = isError
    }
}

public struct ToastBannerView: View {
    let toast: ToastMessage

    public init(toast: ToastMessage) {
        self.toast = toast
    }

    public var body: some View {
        HStack(spacing: 8) {
            Image(systemName: toast.isError ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(toast.isError ? Color.orange : Color.primary)
            Text(toast.text)
                .font(.subheadline.weight(.medium))
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .lineLimit(2)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .uusayGlassCapsule()
        .shadow(color: .black.opacity(0.08), radius: 12, y: 4)
        .padding(.horizontal, 36)
    }
}
